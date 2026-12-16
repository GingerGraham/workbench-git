#!/usr/bin/env bash
# tests/check-ssh-signing.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# workbench-core D168: a project that signs with an SSH key names its signer,
# so signing works through 1Password's or Bitwarden's agent from a terminal,
# an IDE or a script, and verifies locally. This suite runs real ssh-agents
# on the sockets 1Password (Linux) and Bitwarden (Flathub Flatpak) use, inside
# a throwaway HOME, and a stand-in for 1Password's op-ssh-sign. It proves:
#   - auto finds the agent holding the key (1Password only when op-ssh-sign
#     is installed, Bitwarden, SSH_AUTH_SOCK), says so when an agent lists no
#     keys, and explicit values are taken as given;
#   - each signer is written to the profile, the choice is stored in
#     projects.yml, and allowed_signers is generated, but never over a file
#     workbench-git didn't write;
#   - real commits sign with SSH_AUTH_SOCK unset (an IDE) and verify;
#   - switching to a GPG key clears the SSH signer settings;
#   - git-sync-projects rewrites signers from projects.yml, and neither it
#     nor --status runs ssh-add;
#   - the picker, git-signing-keys, git-test-sign and git-push-signing-key;
#   - a global gpg.ssh.program is never replaced;
#   - wb-ssh-sign passes SSH_AUTH_SOCK, arguments and exit code through.
#
# Needs OpenSSH (ssh-agent, ssh-add, ssh-keygen) and mikefarah yq v4; skips,
# loudly, without them. Set WB_TEST_YQ to point at a yq that is not on PATH.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: snippets for run_driver are single-quoted on purpose.
# SC2088: "~/.ssh/…" is the literal text a user passes as a key path.
# shellcheck disable=SC2015,SC2016,SC2088
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"
WRAPPER="${REPO_ROOT}/files/bin/wb-ssh-sign"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

for tool in ssh-agent ssh-add ssh-keygen; do
    if ! command -v "${tool}" >/dev/null 2>&1; then
        echo "SKIP: ${tool} not installed — SSH signing checks not run"
        exit 0
    fi
done

# Short base path: a unix socket path must fit in ~100 bytes.
WORK="$(cd "$(mktemp -d /tmp/wbssh.XXXXXX)" && pwd -P)"
AGENT_PIDS=""
cleanup() {
    local pid
    for pid in ${AGENT_PIDS}; do kill "${pid}" 2>/dev/null; done
    rm -rf "${WORK}"
}
trap cleanup EXIT

YQ_DIR="${WORK}/yq-bin"
mkdir -p "${YQ_DIR}"
YQ_FOUND=""
for candidate in "${WB_TEST_YQ:-}" "$(command -v yq 2>/dev/null)"; do
    [[ -n "${candidate}" && -x "${candidate}" ]] || continue
    if "${candidate}" --version 2>&1 | grep -q 'mikefarah'; then
        YQ_FOUND="${candidate}"
        ln -s "${candidate}" "${YQ_DIR}/yq"
        break
    fi
done
if [[ -z "${YQ_FOUND}" ]]; then
    echo "SKIP: mikefarah yq v4 not found — SSH signing checks not run"
    exit 0
fi

# ── fixtures: keys, agents, op-ssh-sign stand-in, stubs ───────────────────────
H="${WORK}/h"                                   # the test HOME
OP_SOCK="${H}/.1password/agent.sock"
BW_SOCK="${H}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
DEF_SOCK="${WORK}/def.sock"
H2="${WORK}/h2"                                 # a HOME whose Bitwarden agent is empty
EMPTY_SOCK="${H2}/.bitwarden-ssh-agent.sock"
mkdir -p "${H}/.1password" "$(dirname "${BW_SOCK}")" "${H}/.ssh" "${H2}" "${WORK}/keys"

for k in op bw def none file; do
    ssh-keygen -q -t ed25519 -N '' -C "key-${k}" -f "${WORK}/keys/${k}"
done
start_agent() { # <socket> [key...]
    local sock="$1" out pid k n=0 want
    shift
    want=$#
    out="$(ssh-agent -a "${sock}")"
    pid="$(sed -n 's/.*SSH_AGENT_PID=\([0-9]*\);.*/\1/p' <<< "${out}")"
    AGENT_PIDS="${AGENT_PIDS} ${pid}"
    # ssh-agent forks before its socket is ready: wait for it.
    while [[ ! -S "${sock}" && "${n}" -lt 100 ]]; do sleep 0.1; n=$((n + 1)); done
    for k in "$@"; do SSH_AUTH_SOCK="${sock}" ssh-add -q "${k}" 2>/dev/null; done
    out="$(SSH_AUTH_SOCK="${sock}" ssh-add -L 2>/dev/null)"
    if [[ "${want}" -gt 0 && "$(grep -c . <<< "${out}")" -ne "${want}" ]]; then
        echo "FAIL: setup: the agent at ${sock} did not take its keys"; exit 1
    fi
}
start_agent "${OP_SOCK}"    "${WORK}/keys/op"
start_agent "${BW_SOCK}"    "${WORK}/keys/bw"
start_agent "${DEF_SOCK}"   "${WORK}/keys/def"
start_agent "${EMPTY_SOCK}"
# The private keys of agent-held keys exist only in their agents from now on.
for k in op bw def none; do rm -f "${WORK}/keys/${k}"; done
KEY_OP="$(cat "${WORK}/keys/op.pub")"
KEY_BW="$(cat "${WORK}/keys/bw.pub")"
KEY_DEF="$(cat "${WORK}/keys/def.pub")"
KEY_NONE="$(cat "${WORK}/keys/none.pub")"
cp "${WORK}/keys/file" "${WORK}/keys/file.pub" "${H}/.ssh/"
cp "${WORK}/keys/bw.pub" "${H}/.ssh/dup-of-bw.pub"   # same key as Bitwarden's: listed once
KEY_FILE_PATH="~/.ssh/file.pub"

# 1Password's op-ssh-sign stand-in: signs through the 1Password socket, as
# the real one does, and records that it ran.
OP_STUB="${WORK}/op-ssh-sign"
cat > "${OP_STUB}" <<EOF
#!/bin/sh
echo "op-ssh-sign \$*" >> "${WORK}/op.log"
SSH_AUTH_SOCK="${OP_SOCK}" exec ssh-keygen "\$@"
EOF
chmod +x "${OP_STUB}"

# The wrapper where the manifest deploys it.
mkdir -p "${H}/.local/share/workbench/modules/git/files/bin"
ln -s "${WRAPPER}" "${H}/.local/share/workbench/modules/git/files/bin/wb-ssh-sign"
WRAPPER_DEST="${H}/.local/share/workbench/modules/git/files/bin/wb-ssh-sign"

# ssh-add that records calls and fails, for "never asks an agent" checks.
NOASK="${WORK}/noask"
mkdir -p "${NOASK}"
printf '#!/bin/sh\necho "ssh-add $*" >> "%s/ssh-add.log"\nexit 2\n' "${WORK}" > "${NOASK}/ssh-add"
chmod +x "${NOASK}/ssh-add"

# Forge CLI stand-ins for git-push-signing-key.
FORGE="${WORK}/forge"
mkdir -p "${FORGE}"
cat > "${FORGE}/gh" <<EOF
#!/bin/sh
{ echo "gh \$* GH_CONFIG_DIR=\${GH_CONFIG_DIR:-} GH_HOST=\${GH_HOST:-}"; [ -f "\$3" ] && cat "\$3"; } >> "${WORK}/forge.log"
case "\${FORGE_MODE:-ok}" in
    scope) echo "HTTP 404: This API operation needs the \"admin:ssh_signing_key\" scope." >&2; exit 1 ;;
esac
exit 0
EOF
cat > "${FORGE}/glab" <<EOF
#!/bin/sh
echo "glab \$* GLAB_CONFIG_DIR=\${GLAB_CONFIG_DIR:-}" >> "${WORK}/forge.log"
case "\${FORGE_MODE:-ok}" in
    taken) echo "POST https://gitlab.com/api/v4/user/keys: 400 {fingerprint: [has already been taken]}" >&2; exit 1 ;;
esac
exit 0
EOF
chmod +x "${FORGE}/gh" "${FORGE}/glab"

cat > "${WORK}/driver.sh" <<'DRIVER'
log_info()  { echo "INFO $*"; }
log_warn()  { echo "WARN $*"; }
log_error() { echo "ERROR $*"; }
log_debug() { :; }
workbench_alias_define()   { :; }
_wb_alias_availability()   { :; }
_wb_declare_availability() { :; }
_wb_availability_needs()   { :; }
_wb_prompt_hook_registered() { return 1; }
_wb_layers_settle() { :; }
_read_prompt() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# shellcheck disable=SC1090
. "${GIT_SH}"
eval "$1"
DRIVER

# reset — fresh git config and projects; agents and keys stay.
reset() {
    rm -rf "${H:?}/.config" "${H:?}/Projects" "${WORK:?}/op.log" "${WORK:?}/ssh-add.log" "${WORK:?}/forge.log"
    mkdir -p "${H}/.config/git"
    printf '[user]\n    name = Tester\n[include]\n    path = ~/.config/git/project-includes\n' > "${H}/.gitconfig"
}

# run_driver <shell> <snippet> [extra env...] — output in ${WORK}/out.log.
run_driver() {
    local sh="$1" snippet="$2"
    shift 2
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell
    (cd "${H}" && env -i HOME="${H}" PATH="${YQ_DIR}:${PATH}" GIT_CONFIG_NOSYSTEM=1 \
        GIT_SH="${GIT_SH}" WORKBENCH_GIT_OP_SSH_SIGN="${OP_STUB}" \
        KEY_OP="${KEY_OP}" KEY_BW="${KEY_BW}" KEY_DEF="${KEY_DEF}" KEY_NONE="${KEY_NONE}" \
        KEY_FILE_PATH="${KEY_FILE_PATH}" DEF_SOCK="${DEF_SOCK}" BW_SOCK="${BW_SOCK}" \
        NOASK="${NOASK}" FORGE="${FORGE}" WORK="${WORK}" \
        "$@" \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${snippet}") >"${WORK}/out.log" 2>&1
    return 0
}
show() { echo "--- output:"; cat "${WORK}/out.log"; }
out_is() { [[ "$(cat "${WORK}/out.log")" == "$1" ]]; }
last_line_is() { [[ "$(tail -n 1 "${WORK}/out.log")" == "$1" ]]; }
pf() { git config --file "${H}/.config/git/profiles/$1.inc" --get "$2" 2>/dev/null; }
mf() { "${YQ_FOUND}" ".projects[] | select(.context == \"$1\") | .$2 // \"\"" "${H}/.config/git/projects.yml"; }

# commit_and_verify <context> <provider> — a signed commit in a new repo under
# the project, with SSH_AUTH_SOCK unset, as an IDE would run it. Prints the
# log entry with its signature check.
commit_and_verify() {
    local repo="${H}/Projects/$1/$2/repo"
    rm -rf "${repo}"
    mkdir -p "${repo}"
    (cd "${repo}" && env -i HOME="${H}" PATH="${PATH}" GIT_CONFIG_NOSYSTEM=1 sh -c '
        git init -q . && git commit -q --allow-empty -m signed 2>&1 && git log --show-signature -1 2>&1')
}

run_suite() { # <shell>
    local sh_name="$1" sh tag got
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — checks not run under it"; return 0; }
    tag="[${sh_name}]"

    # ── 1. key text, key::, paths ────────────────────────────────────────────
    reset
    run_driver "${sh}" '_git_ssh_key_line "ssh-ed25519 AAAA/BB+C/D me@x"; _git_ssh_key_line "key::ssh-ed25519 AAAA/E me"; _git_ssh_key_line "${KEY_FILE_PATH}"; _git_ssh_key_line "~/.ssh/file"; _git_ssh_key_blob "ssh-ed25519 AAAA/BB+C/D me@x"; _git_ssh_key_line "0xABCD"; echo "RC $?"'
    [[ "$(sed -n 1p "${WORK}/out.log")" == "ssh-ed25519 AAAA/BB+C/D me@x" && "$(sed -n 2p "${WORK}/out.log")" == "ssh-ed25519 AAAA/E me" \
        && "$(sed -n 3p "${WORK}/out.log")" == "$(cat "${WORK}/keys/file.pub")" && "$(sed -n 4p "${WORK}/out.log")" == "$(cat "${WORK}/keys/file.pub")" \
        && "$(sed -n 5p "${WORK}/out.log")" == "ssh-ed25519 AAAA/BB+C/D" ]] && last_line_is "RC 1" \
        && ok "${tag} key text with '/' in its base64 stays key text; key::, a .pub path and a private key's path all give the public key; a GPG ID gives none" || { fail "${tag} key line"; show; }

    # ── 2. auto resolution ───────────────────────────────────────────────────
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_OP}" auto'
    last_line_is "1password" && ok "${tag} auto: a key in 1Password's agent → 1password" || { fail "${tag} auto 1Password"; show; }
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_BW}" auto 2>/dev/null'
    out_is "bitwarden" && ok "${tag} auto: a key in Bitwarden's Flatpak agent → bitwarden" || { fail "${tag} auto Bitwarden"; show; }
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_DEF}" auto 2>/dev/null' SSH_AUTH_SOCK="${DEF_SOCK}"
    out_is "default" && ok "${tag} auto: a key in SSH_AUTH_SOCK's agent → default" || { fail "${tag} auto default"; show; }
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_NONE}" auto'
    last_line_is "default" && grep -q "^WARN The key isn't in any SSH agent" "${WORK}/out.log" \
        && ok "${tag} auto: a key no agent holds → default, with a warning" || { fail "${tag} auto none"; show; }
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_OP}" auto' WORKBENCH_GIT_OP_SSH_SIGN="${WORK}/missing"
    last_line_is "default" && ! grep -q "Looking for the key in 1Password" "${WORK}/out.log" \
        && ok "${tag} auto: without op-ssh-sign, 1Password's agent isn't asked" || { fail "${tag} 1Password probed without op-ssh-sign"; show; }
    run_driver "${sh}" 'HOME="${WORK}/h2"; _git_ssh_signer_resolve "${KEY_BW}" auto'
    last_line_is "default" && grep -q "^WARN Bitwarden: the SSH agent is running but lists no keys. Unlock the app once" "${WORK}/out.log" \
        && ok "${tag} auto: an agent that lists no keys is named, with \"unlock the app once\"" || { fail "${tag} empty agent"; show; }
    run_driver "${sh}" '_git_ssh_signer_resolve "${KEY_NONE}" bitwarden; _git_ssh_signer_resolve "${KEY_NONE}" "${DEF_SOCK}"; _git_ssh_signer_resolve x bogus; echo "RC $?"'
    [[ "$(sed -n 1p "${WORK}/out.log")" == "bitwarden" && "$(sed -n 2p "${WORK}/out.log")" == "${DEF_SOCK}" ]] \
        && grep -q '^ERROR --signing-agent must be' "${WORK}/out.log" && last_line_is "RC 1" \
        && ok "${tag} explicit bitwarden and a socket path are taken as given; anything else is refused" || { fail "${tag} explicit values"; show; }

    # ── 2b. an allowed_signers file that isn't ours ──────────────────────────
    reset
    printf 'someone@example.org namespaces="git" ssh-ed25519 AAAAmine\n' > "${H}/.config/git/allowed_signers"
    cp "${H}/.config/git/allowed_signers" "${WORK}/mine"
    run_driver "${sh}" 'git-add-project Acme GitHub me@acme.example "${KEY_BW}" --no-cli
        _read_prompt() { eval "$2=y"; }; git-remove-project Acme GitHub'
    [[ -z "$(mf Acme email)" ]] && cmp -s "${WORK}/mine" "${H}/.config/git/allowed_signers" && grep -q "^WARN .*allowed_signers wasn't written by workbench-git" "${WORK}/out.log" \
        && ok "${tag} an allowed_signers file workbench-git didn't write is kept, with a warning, and not removed" || { fail "${tag} user's allowed_signers"; show; cat "${H}/.config/git/allowed_signers"; }

    # ── 3. profiles, manifest, allowed signers; real commits ─────────────────
    reset
    run_driver "${sh}" 'git-add-project Acme GitHub me@acme.example "${KEY_BW}" --no-cli >/dev/null 2>&1
        git-add-project Corp GitHub me@corp.example "${KEY_OP}" --no-cli >/dev/null 2>&1
        git-add-project Home GitHub me@home.example "${KEY_DEF}" --no-cli >/dev/null 2>&1' SSH_AUTH_SOCK="${DEF_SOCK}"
    [[ "$(pf acme-github gpg.ssh.program)" == "${WRAPPER_DEST}" && "$(pf acme-github workbench.sshSigningAgent)" == "${BW_SOCK}" \
        && "$(mf Acme signing_agent)" == "bitwarden" ]] \
        && ok "${tag} Bitwarden project: wb-ssh-sign + the Flatpak socket in the profile, signing_agent bitwarden stored" || { fail "${tag} Bitwarden profile"; cat "${H}/.config/git/profiles/acme-github.inc"; }
    [[ "$(pf corp-github gpg.ssh.program)" == "${OP_STUB}" && -z "$(pf corp-github workbench.sshSigningAgent)" && "$(mf Corp signing_agent)" == "1password" ]] \
        && ok "${tag} 1Password project: op-ssh-sign in the profile, no socket, signing_agent 1password" || { fail "${tag} 1Password profile"; cat "${H}/.config/git/profiles/corp-github.inc"; }
    [[ -z "$(pf home-github gpg.ssh.program)" && "$(mf Home signing_agent)" == "default" ]] \
        && ok "${tag} SSH_AUTH_SOCK project: no program in the profile, signing_agent default" || { fail "${tag} default profile"; cat "${H}/.config/git/profiles/home-github.inc"; }
    got="$(cat "${H}/.config/git/allowed_signers" 2>/dev/null)"
    [[ "$(pf acme-github gpg.ssh.allowedSignersFile)" == "${H}/.config/git/allowed_signers" ]] \
        && grep -qxF "me@acme.example namespaces=\"git\" $(cut -d' ' -f1,2 <<< "${KEY_BW}")" <<< "${got}" \
        && grep -qxF "me@corp.example namespaces=\"git\" $(cut -d' ' -f1,2 <<< "${KEY_OP}")" <<< "${got}" \
        && [[ "$(grep -c namespaces <<< "${got}")" == "3" ]] && [[ -z "$(git config --file "${H}/.gitconfig" --get gpg.ssh.allowedSignersFile)" ]] \
        && ok "${tag} allowed_signers: one line per SSH project, each profile points at it, the global config doesn't" || { fail "${tag} allowed_signers"; echo "${got}"; }
    got="$(commit_and_verify Acme GitHub)"
    grep -q "^Good \"git\" signature for me@acme.example with ED25519 key" <<< "${got}" \
        && ok "${tag} Bitwarden project: a commit with SSH_AUTH_SOCK unset signs, and verifies" || fail "${tag} Bitwarden commit: ${got}"
    got="$(commit_and_verify Corp GitHub)"
    grep -q "^Good \"git\" signature for me@corp.example with ED25519 key" <<< "${got}" && grep -q '^op-ssh-sign -Y sign' "${WORK}/op.log" \
        && ok "${tag} 1Password project: the commit is signed by op-ssh-sign, and verifies" || fail "${tag} 1Password commit: ${got}"

    # ── 4. changing the signer, and moving to a GPG key ──────────────────────
    run_driver "${sh}" 'git-update-project Acme GitHub --signing-agent "${DEF_SOCK}"'
    [[ "$(pf acme-github gpg.ssh.program)" == "${WRAPPER_DEST}" && "$(pf acme-github workbench.sshSigningAgent)" == "${DEF_SOCK}" \
        && "$(mf Acme signing_agent)" == "${DEF_SOCK}" ]] \
        && ok "${tag} --signing-agent <socket> alone: wrapper + that socket, stored" || { fail "${tag} --signing-agent socket"; show; }
    run_driver "${sh}" 'git-update-project Corp GitHub --signing-key AAAA1111BBBB2222'
    [[ "$(pf corp-github gpg.format)" == "openpgp" && -z "$(pf corp-github gpg.ssh.program)" && -z "$(pf corp-github gpg.ssh.allowedSignersFile)" \
        && -z "$(mf Corp signing_agent)" ]] && ! grep -q "me@corp.example" "${H}/.config/git/allowed_signers" \
        && ok "${tag} switching to a GPG key clears the SSH signer, the stored agent and its allowed_signers line" || { fail "${tag} switch to GPG"; cat "${H}/.config/git/profiles/corp-github.inc"; }
    run_driver "${sh}" 'git-update-project Corp GitHub --signing-agent bitwarden; echo "RC $?"'
    last_line_is "RC 1" && grep -q '^ERROR --signing-agent applies to an SSH signing key' "${WORK}/out.log" \
        && ok "${tag} --signing-agent on a GPG project is refused" || { fail "${tag} --signing-agent on GPG"; show; }

    # ── 5. sync and status never ask an agent ────────────────────────────────
    git config --file "${H}/.config/git/profiles/acme-github.inc" gpg.ssh.program /broken
    run_driver "${sh}" 'PATH="${NOASK}:${PATH}"; git-sync-projects >/dev/null 2>&1; git-sync-projects --status'
    [[ "$(pf acme-github gpg.ssh.program)" == "${WRAPPER_DEST}" && ! -s "${WORK}/ssh-add.log" ]] \
        && ok "${tag} git-sync-projects rewrites the signer from projects.yml, without running ssh-add" || { fail "${tag} sync signer"; cat "${WORK}/ssh-add.log" 2>/dev/null; }
    grep -qF "signing: ✓ ssh, ${DEF_SOCK} agent (${DEF_SOCK})" "${WORK}/out.log" \
        && grep -qF "signing: ✓ ssh, ssh-keygen with SSH_AUTH_SOCK" "${WORK}/out.log" \
        && grep -qF "signing: ✓ openpgp" "${WORK}/out.log" \
        && ok "${tag} --status names each project's signer" || { fail "${tag} status lines"; show; }
    run_driver "${sh}" 'PATH="${NOASK}:${PATH}"; git-update-project Acme GitHub --signing-agent "${WORK}/gone.sock" >/dev/null 2>&1
        _git_manifest_del_field Home GitHub signing_agent; git-sync-projects --status'
    grep -qF "signing: ✗ ssh, ${WORK}/gone.sock agent not running (${WORK}/gone.sock)" "${WORK}/out.log" \
        && grep -qF "signing: ⚠ ssh, signer not chosen (uses ~/.gitconfig's): git-update-project Home GitHub --signing-agent auto" "${WORK}/out.log" \
        && [[ ! -s "${WORK}/ssh-add.log" ]] \
        && ok "${tag} --status flags a missing socket and an SSH project with no stored signer, still without ssh-add" || { fail "${tag} status problems"; show; }

    # With core's workbench_pick, the same rows go through it, key hidden.
    reset
    run_driver "${sh}" '_git_can_ask() { return 0; }
        workbench_pick() { echo "$*" > "${WORK}/pick.args"; cat > "${WORK}/pick.in"; printf "%s\n" "${KEY_BW}"; }
        git-add-project Pick GitHub me@pick.example ssh --no-cli >/dev/null 2>&1'
    [[ "$(pf pick-github user.signingkey)" == "${KEY_BW}" ]] \
        && grep -qx -- '--prompt Signing key --value-column 4 --hide-value' "${WORK}/pick.args" \
        && [[ "$(head -n 1 "${WORK}/pick.in")" == $'WHERE\tTYPE\tCOMMENT\tKEY' ]] \
        && grep -qxF -- "Bitwarden"$'\t'"ssh-ed25519"$'\t'"key-bw"$'\t'"${KEY_BW}" "${WORK}/pick.in" \
        && ok "${tag} ssh as the key goes through workbench_pick: where, type and comment, with the key hidden" || { fail "${tag} workbench_pick rows"; show; cat "${WORK}/pick.in"; }
    reset
    run_driver "${sh}" '_git_can_ask() { return 0; }; workbench_pick() { cat >/dev/null; return 1; }
        git-add-project Quit GitHub me@quit.example ssh --no-cli; echo "RC $?"'
    last_line_is "RC 1" && [[ -z "$(mf Quit email)" ]] \
        && ok "${tag} quitting the picker creates nothing" || { fail "${tag} picker quit"; show; }
    # ── 6. picker and git-signing-keys ───────────────────────────────────────
    reset
    run_driver "${sh}" 'git-signing-keys' SSH_AUTH_SOCK="${DEF_SOCK}"
    grep -q '^1) 1Password  ssh-ed25519  key-op$' "${WORK}/out.log" && grep -q '^2) Bitwarden  ssh-ed25519  key-bw$' "${WORK}/out.log" \
        && grep -q '^3) SSH_AUTH_SOCK  ssh-ed25519  key-def$' "${WORK}/out.log" && grep -q '^4) ~/.ssh/file.pub  ssh-ed25519  key-file$' "${WORK}/out.log" \
        && ! grep -q 'dup-of-bw' "${WORK}/out.log" && grep -qF "   ${KEY_BW}" "${WORK}/out.log" \
        && ok "${tag} git-signing-keys: 1Password, Bitwarden, SSH_AUTH_SOCK, then files; a key seen twice is listed once" || { fail "${tag} git-signing-keys"; show; }
    run_driver "${sh}" 'git-signing-keys BITWARDEN'
    [[ "$(grep -c '^[0-9])' "${WORK}/out.log")" == "1" ]] && grep -q 'Bitwarden' "${WORK}/out.log" \
        && ok "${tag} git-signing-keys <filter> matches any case" || { fail "${tag} filter"; show; }
    run_driver "${sh}" '_git_can_ask() { return 0; }; _read_prompt() { eval "$2=2"; }
        git-add-project Pick GitHub me@pick.example ssh --no-cli >/dev/null 2>&1'
    [[ "$(pf pick-github user.signingkey)" == "${KEY_BW}" && "$(mf Pick signing_agent)" == "bitwarden" ]] \
        && ok "${tag} ssh as the key: the picked key (2 = Bitwarden's) and its agent are saved" || { fail "${tag} picker"; show; }
    run_driver "${sh}" '_git_can_ask() { return 1; }; git-add-project NoTty GitHub me@x.example ssh --no-cli; echo "RC $?"'
    last_line_is "RC 1" && grep -q "needs a terminal" "${WORK}/out.log" && [[ -z "$(mf NoTty email)" ]] \
        && ok "${tag} ssh as the key without a terminal: refused before anything is created" || { fail "${tag} picker no tty"; show; }

    # ── 7. git-test-sign ─────────────────────────────────────────────────────
    run_driver "${sh}" 'mkdir -p "$(git-projects-base)/Pick/GitHub/r" && cd "$(git-projects-base)/Pick/GitHub/r" && git init -q && git-test-sign; echo "RC $?"'
    last_line_is "RC 0" && grep -q '^INFO Signing a test message with ssh-ed25519  key-bw through the agent at ' "${WORK}/out.log" \
        && grep -q '^INFO Signing works$' "${WORK}/out.log" \
        && ok "${tag} git-test-sign signs through the project's signer" || { fail "${tag} git-test-sign ok"; show; }
    run_driver "${sh}" 'git-update-project Pick GitHub --signing-agent "${WORK}/gone.sock" >/dev/null 2>&1
        cd "$(git-projects-base)/Pick/GitHub/r" && git-test-sign; echo "RC $?"'
    last_line_is "RC 1" && grep -q '^ERROR Signing failed. Is the password manager' "${WORK}/out.log" \
        && ok "${tag} git-test-sign with the agent gone: exit 1 and what to check" || { fail "${tag} git-test-sign fail"; show; }
    run_driver "${sh}" 'cd "${HOME}" && git-test-sign; echo "RC $?"'
    last_line_is "RC 1" && grep -q 'user.signingkey is unset' "${WORK}/out.log" \
        && ok "${tag} git-test-sign outside a project: says the key is unset" || { fail "${tag} git-test-sign no key"; show; }

    # ── 8. git-push-signing-key ──────────────────────────────────────────────
    reset
    run_driver "${sh}" 'PATH="${FORGE}:${PATH}"
        git-add-project Acme GitHub me@acme.example "${KEY_BW}" --no-cli >/dev/null 2>&1
        _git_manifest_update_field Acme GitHub cli gh
        git-push-signing-key Acme GitHub; echo "RC $?"'
    last_line_is "RC 0" && grep -q "^gh ssh-key add .*/key.pub --type signing --title workbench Acme/GitHub signing (.*) GH_CONFIG_DIR=${H}/.config/git/gh/acme GH_HOST=\$" "${WORK}/forge.log" \
        && grep -qxF "${KEY_BW}" "${WORK}/forge.log" \
        && ok "${tag} push, SSH key, gh: added as a signing key with the Context's GH_CONFIG_DIR" || { fail "${tag} push gh"; show; cat "${WORK}/forge.log"; }
    run_driver "${sh}" 'PATH="${FORGE}:${PATH}"; git-push-signing-key Acme GitHub; echo "RC $?"' FORGE_MODE=scope
    last_line_is "RC 1" && grep -q 'gh auth refresh -s admin:ssh_signing_key' "${WORK}/out.log" \
        && ok "${tag} push, gh without the scope: says how to add it" || { fail "${tag} push gh scope"; show; }
    run_driver "${sh}" 'PATH="${FORGE}:${PATH}"; _git_manifest_update_field Acme GitHub cli glab; git-push-signing-key Acme GitHub; echo "RC $?"' FORGE_MODE=taken
    last_line_is "RC 1" && grep -q "^glab ssh-key add .* --usage-type signing GLAB_CONFIG_DIR=${H}/.config/git/glab/acme\$" "${WORK}/forge.log" \
        && grep -q 'Authentication & Signing' "${WORK}/out.log" \
        && ok "${tag} push, glab: --usage-type signing; a key GitLab already has gets the usage-type fix" || { fail "${tag} push glab"; show; cat "${WORK}/forge.log"; }
    run_driver "${sh}" '_git_manifest_del_field Acme GitHub cli; git-push-signing-key Acme GitHub; echo "RC $?"'
    last_line_is "RC 0" && grep -qxF "${KEY_BW}" "${WORK}/out.log" && grep -q "There's no CLI route" "${WORK}/out.log" \
        && ok "${tag} push without a CLI: prints the key and where to add it" || { fail "${tag} push no cli"; show; }
    run_driver "${sh}" 'gpg-push-github() { echo "PUSHED $1 ${GH_CONFIG_DIR:-}"; }
        git-update-project Acme GitHub --signing-key 0xaaaa1111bbbb2222cccc3333dddd4444eeee5555 >/dev/null 2>&1
        _git_manifest_update_field Acme GitHub cli gh
        git-push-signing-key Acme GitHub; echo "RC $?"; echo "AFTER ${GH_CONFIG_DIR:-unset}"'
    grep -qx "PUSHED DDDD4444EEEE5555 ${H}/.config/git/gh/acme" "${WORK}/out.log" && grep -qx 'AFTER unset' "${WORK}/out.log" \
        && ok "${tag} push, GPG key, gh: gpg-push-github gets the 16-digit ID, with GH_CONFIG_DIR only for that call" || { fail "${tag} push gpg"; show; }

    # ── 9. the global signer is the user's ───────────────────────────────────
    reset
    run_driver "${sh}" 'git config --global gpg.ssh.program /Applications/1Password.app/x/op-ssh-sign
        _git_write_signing --global -- "${KEY_BW}" bitwarden'
    [[ "$(git config --file "${H}/.gitconfig" gpg.ssh.program)" == "/Applications/1Password.app/x/op-ssh-sign" \
        && -z "$(git config --file "${H}/.gitconfig" workbench.sshSigningAgent)" ]] && grep -q '^INFO Kept your global gpg.ssh.program' "${WORK}/out.log" \
        && ok "${tag} a global gpg.ssh.program is kept" || { fail "${tag} global kept"; show; }
    reset
    run_driver "${sh}" '_git_write_signing --global -- "${KEY_BW}" bitwarden'
    [[ "$(git config --file "${H}/.gitconfig" gpg.ssh.program)" == "${WRAPPER_DEST}" \
        && "$(git config --file "${H}/.gitconfig" workbench.sshSigningAgent)" == "${BW_SOCK}" \
        && -z "$(git config --file "${H}/.gitconfig" gpg.ssh.allowedSignersFile)" ]] \
        && ok "${tag} with none set, the global signer is written (no allowed_signers globally)" || { fail "${tag} global written"; show; }
}

run_suite bash
run_suite zsh

# ── wb-ssh-sign on its own ────────────────────────────────────────────────────
FAKE="${WORK}/fake-keygen"
mkdir -p "${FAKE}"
printf '#!/bin/sh\necho "SOCK=${SSH_AUTH_SOCK:-unset} ARGS=$*"\nexit 7\n' > "${FAKE}/ssh-keygen"
chmod +x "${FAKE}/ssh-keygen"
mkdir -p "${WORK}/wr" && git -C "${WORK}/wr" init -q && git -C "${WORK}/wr" config workbench.sshSigningAgent /x/agent.sock
got="$(cd "${WORK}/wr" && env -u SSH_AUTH_SOCK PATH="${FAKE}:${PATH}" "${WRAPPER}" -Y sign -n git -f "a b.pub")"; rc=$?
[[ "${got}" == "SOCK=/x/agent.sock ARGS=-Y sign -n git -f a b.pub" && "${rc}" -eq 7 ]] \
    && ok "wb-ssh-sign: socket from git config, arguments and exit code passed through" || fail "wb-ssh-sign with socket: '${got}' rc=${rc}"
got="$(cd "${WORK}" && SSH_AUTH_SOCK=/mine.sock PATH="${FAKE}:${PATH}" "${WRAPPER}" -Y verify)"
[[ "${got}" == "SOCK=/mine.sock ARGS=-Y verify" ]] \
    && ok "wb-ssh-sign: with no workbench.sshSigningAgent, SSH_AUTH_SOCK is left alone" || fail "wb-ssh-sign without socket: '${got}'"

echo ""
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
