#!/usr/bin/env bash
# tests/check-signing-format.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# workbench-core D160: every user.signingkey workbench-git writes comes with
# the gpg.format that key needs, so a project never inherits ~/.gitconfig's
# format. The case that prompted it: 1Password's commit signing sets a global
# gpg.format = ssh, and a project's GPG key ID was handed to the SSH signer.
# This suite proves:
#   - _git_signing_format tells SSH keys (key text, key::, a path) from GPG
#     key IDs and fingerprints;
#   - git-add-project and git-update-project --signing-key write the format,
#     and git resolves it inside the project over a global "ssh";
#   - git-sync-projects adds a missing format to an existing profile and
#     never changes one that is set; --status reports both;
#   - signing is turned on only when that format's signer is installed;
#   - an SSH key is never passed to gpg-resolve-signing-key;
#   - add, update and sync put the project block back last (settle), and
#     --status does not.
#
# The command-level checks need mikefarah yq v4 and are skipped, loudly,
# without it. Set WB_TEST_YQ to point at one that is not on PATH.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: snippets for run_driver are single-quoted on purpose.
# SC2088: "~/.ssh/…" is the literal text a user passes as a key path.
# shellcheck disable=SC2015,SC2016,SC2088
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# pwd -P: git matches gitdir: patterns against the real path (macOS /var).
WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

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

# A bin dir with git and nothing else, for "signer not installed" checks.
NOSIGNER_BIN="${WORK}/nosigner-bin"
mkdir -p "${NOSIGNER_BIN}"
ln -s "$(command -v git)" "${NOSIGNER_BIN}/git"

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
_wb_layers_settle() { echo "SETTLE $*"; }
_read_prompt() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# shellcheck disable=SC1090
. "${GIT_SH}"
eval "$1"
DRIVER

# run_driver <shell> <snippet> — fresh HOME whose ~/.gitconfig has a global
# gpg.format = ssh (what 1Password writes) and includes project-includes
# last, as workbench's project block does. Output in ${WORK}/out.log.
run_driver() {
    local sh="$1" snippet="$2"
    rm -rf "${WORK:?}/home" "${WORK:?}/cwd"
    mkdir -p "${WORK}/home/.config/git" "${WORK}/cwd"
    printf '[gpg]\n    format = ssh\n[user]\n    signingkey = ssh-ed25519 AAAAglobal\n[include]\n    path = ~/.config/git/project-includes\n' \
        > "${WORK}/home/.gitconfig"
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell
    (cd "${WORK}/cwd" && env -i HOME="${WORK}/home" PATH="${YQ_DIR}:${PATH}" \
        GIT_CONFIG_NOSYSTEM=1 GIT_SH="${GIT_SH}" NOSIGNER_BIN="${NOSIGNER_BIN}" \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${snippet}") >"${WORK}/out.log" 2>&1
}
show() { echo "--- output:"; cat "${WORK}/out.log"; }

HOME_DIR="${WORK}/home"
PROFILE="${HOME_DIR}/.config/git/profiles/personal-github.inc"
pf() { git config --file "${PROFILE}" --get "$1" 2>/dev/null; }

# git_in <dir> <key> — the value git resolves there, with the run's HOME.
git_in() {
    env -i HOME="${HOME_DIR}" PATH="${PATH}" GIT_CONFIG_NOSYSTEM=1 \
        git -C "$1" config --get "$2" 2>/dev/null
}

run_suite() { # <shell>
    local sh_name="$1" sh got k
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — signing checks not run under it"; return 0; }
    local tag="[${sh_name}]"

    # ── 1. key type → format ─────────────────────────────────────────────────
    got=""
    for k in 'ssh-ed25519 AAAAC3Nz me@x' 'ssh-rsa AAAAB3' 'sk-ssh-ed25519@openssh.com AAAA' \
             'ecdsa-sha2-nistp256 AAAA' 'key::ssh-ed25519 AAAA' '~/.ssh/id_ed25519.pub' '/home/me/.ssh/id_sign'; do
        run_driver "${sh}" "_git_signing_format '${k}'"
        [[ "$(cat "${WORK}/out.log")" == "ssh" ]] || got="${got} [${k}]"
    done
    [[ -z "${got}" ]] && ok "${tag} SSH key text, key::, sk- keys and key paths are format ssh" || fail "${tag} not ssh:${got}"
    got=""
    for k in 'AAAA1111BBBB2222' '0xAAAA1111BBBB2222' 'ABCDEF0123456789ABCDEF0123456789ABCDEF01' 'aaaa1111bbbb2222!'; do
        run_driver "${sh}" "_git_signing_format '${k}'"
        [[ "$(cat "${WORK}/out.log")" == "openpgp" ]] || got="${got} [${k}]"
    done
    [[ -z "${got}" ]] && ok "${tag} GPG key IDs, 0x IDs, fingerprints and '!'-suffixed IDs are format openpgp" || fail "${tag} not openpgp:${got}"

    # ── 2. the writer: format always, signing only with a signer ─────────────
    run_driver "${sh}" '_git_write_signing --file "${HOME}/p.inc" -- AAAA1111BBBB2222'
    [[ "$(git config --file "${HOME_DIR}/p.inc" gpg.format)" == "openpgp" \
        && "$(git config --file "${HOME_DIR}/p.inc" user.signingkey)" == "AAAA1111BBBB2222" ]] \
        && ok "${tag} a GPG key is written with gpg.format openpgp" || { fail "${tag} GPG key written without openpgp"; show; }
    run_driver "${sh}" 'PATH="${NOSIGNER_BIN}"; _git_write_signing --file "${HOME}/p.inc" -- AAAA1111BBBB2222'
    [[ "$(git config --file "${HOME_DIR}/p.inc" gpg.format)" == "openpgp" \
        && -z "$(git config --file "${HOME_DIR}/p.inc" commit.gpgsign)" ]] && grep -q '^WARN gpg is not installed' "${WORK}/out.log" \
        && ok "${tag} without gpg: key and format saved, signing left off, warned" || { fail "${tag} no-gpg case wrong"; show; }
    run_driver "${sh}" 'PATH="${NOSIGNER_BIN}"; _git_write_signing --file "${HOME}/p.inc" -- "ssh-ed25519 AAAAkey"'
    [[ "$(git config --file "${HOME_DIR}/p.inc" gpg.format)" == "ssh" && -z "$(git config --file "${HOME_DIR}/p.inc" commit.gpgsign)" ]] \
        && grep -q '^WARN ssh-keygen is not installed' "${WORK}/out.log" \
        && ok "${tag} an SSH key without ssh-keygen: format ssh saved, signing left off, warned" || { fail "${tag} no-ssh-keygen case wrong"; show; }
    run_driver "${sh}" 'PATH="${NOSIGNER_BIN}"; git config --global gpg.ssh.program /opt/x/op-ssh-sign; _git_write_signing --file "${HOME}/p.inc" -- "ssh-ed25519 AAAAkey"'
    [[ "$(git config --file "${HOME_DIR}/p.inc" commit.gpgsign)" == "true" ]] \
        && ok "${tag} an SSH key with gpg.ssh.program set and no ssh-keygen: signing turned on" || { fail "${tag} gpg.ssh.program not trusted"; show; }

    # ── 3. an SSH key never goes to gpg-resolve-signing-key ──────────────────
    run_driver "${sh}" 'gpg() { :; }; gpg-resolve-signing-key() { echo RESOLVED; }; _git_resolve_signing_key "ssh-ed25519 AAAAkey"; _git_resolve_signing_key AAAA1111BBBB2222'
    [[ "$(sed -n 1p "${WORK}/out.log")" == "ssh-ed25519 AAAAkey" && "$(sed -n 2p "${WORK}/out.log")" == "RESOLVED" ]] \
        && ok "${tag} SSH keys pass through unresolved; GPG keys still go to gpg-resolve-signing-key" || { fail "${tag} resolve routing wrong"; show; }

    if [[ -z "${YQ_FOUND}" ]]; then
        echo "SKIP: mikefarah yq v4 not found — command-level signing checks not run under ${sh_name}"
        return 0
    fi

    # ── 4. git-add-project: format in the profile, and git resolves it ───────
    run_driver "${sh}" 'git-add-project Personal GitHub me@example.com AAAA1111BBBB2222 --no-cli >/dev/null 2>&1
        mkdir -p "$(git-projects-base)/Personal/GitHub/repo" && git -C "$(git-projects-base)/Personal/GitHub/repo" init -q
        echo "BASE $(git-projects-base)"'
    local base repo
    base="$(sed -n 's/^BASE //p' "${WORK}/out.log")"
    repo="${base}/Personal/GitHub/repo"
    [[ "$(pf gpg.format)" == "openpgp" ]] && ok "${tag} git-add-project writes gpg.format openpgp for a GPG key" || { fail "${tag} add: profile gpg.format '$(pf gpg.format)'"; show; }
    [[ "$(git_in "${repo}" gpg.format)" == "openpgp" && "$(git_in "${repo}" user.signingkey)" == "AAAA1111BBBB2222" \
        && "$(git_in "${WORK}/cwd" gpg.format)" == "ssh" ]] \
        && ok "${tag} inside the project git resolves openpgp and the project key over the global ssh; outside, the global stays" \
        || fail "${tag} effective format in project: '$(git_in "${repo}" gpg.format)', key '$(git_in "${repo}" user.signingkey)'"

    # ── 5. git-update-project --signing-key switches the format ──────────────
    run_driver "${sh}" 'git-add-project Personal GitHub me@example.com AAAA1111BBBB2222 --no-cli >/dev/null 2>&1
        git-update-project Personal GitHub --signing-key "ssh-ed25519 AAAAproj" >/dev/null 2>&1'
    [[ "$(pf gpg.format)" == "ssh" && "$(pf user.signingkey)" == "ssh-ed25519 AAAAproj" ]] \
        && ok "${tag} --signing-key with an SSH key sets gpg.format ssh" || { fail "${tag} update to ssh: '$(pf gpg.format)'"; show; }

    # ── 6. sync adds a missing format and keeps a set one ────────────────────
    run_driver "${sh}" 'git-add-project Personal GitHub me@example.com AAAA1111BBBB2222 --no-cli >/dev/null 2>&1
        git config --file "${HOME}/.config/git/profiles/personal-github.inc" --unset gpg.format
        git-sync-projects --status; echo ----; git-sync-projects; echo ----; git-sync-projects --status'
    [[ "$(pf gpg.format)" == "openpgp" ]] && grep -q "^INFO Set gpg.format openpgp in " "${WORK}/out.log" \
        && ok "${tag} git-sync-projects adds gpg.format to a pre-D160 profile, and says so" || { fail "${tag} backfill: '$(pf gpg.format)'"; show; }
    awk '/^----$/{n++} n==0' "${WORK}/out.log" | grep -q 'signing: ✗ no gpg.format' \
        && awk '/^----$/{n++} n==2' "${WORK}/out.log" | grep -q 'signing: ✓ openpgp' \
        && ok "${tag} --status shows the missing format before the sync and ✓ after" || { fail "${tag} status signing lines"; show; }
    run_driver "${sh}" 'git-add-project Personal GitHub me@example.com AAAA1111BBBB2222 --no-cli >/dev/null 2>&1
        git config --file "${HOME}/.config/git/profiles/personal-github.inc" gpg.format x509
        git-sync-projects >/dev/null 2>&1; git-sync-projects --status'
    [[ "$(pf gpg.format)" == "x509" ]] && grep -q 'signing: ✗ gpg.format x509, but the key looks like openpgp' "${WORK}/out.log" \
        && ok "${tag} a gpg.format the user set is never changed; --status flags the mismatch" || { fail "${tag} user format changed or not flagged"; show; }

    # ── 7. settle after add, update and sync; not after --status ─────────────
    run_driver "${sh}" 'git-add-project Personal GitHub me@example.com --no-cli 2>&1 | grep "^SETTLE" | sed "s/^/ADD /"
        git-update-project Personal GitHub --name Me 2>&1 | grep "^SETTLE" | sed "s/^/UPD /"
        git-update-project Personal GitHub 2>&1 | grep "^SETTLE" | sed "s/^/NOOP /"
        git-sync-projects 2>&1 | grep "^SETTLE" | sed "s/^/SYNC /"
        git-sync-projects --status 2>&1 | grep "^SETTLE" | sed "s/^/STATUS /"'
    grep -qx 'ADD SETTLE git' "${WORK}/out.log" && grep -qx 'UPD SETTLE git' "${WORK}/out.log" \
        && grep -qx 'SYNC SETTLE git' "${WORK}/out.log" && ! grep -q '^NOOP\|^STATUS' "${WORK}/out.log" \
        && ok "${tag} add, update and sync settle the git layers; a no-op update and --status don't" || { fail "${tag} settle calls"; show; }
}

run_suite bash
run_suite zsh

echo ""
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
