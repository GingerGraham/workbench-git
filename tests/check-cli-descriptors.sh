#!/usr/bin/env bash
# tests/check-cli-descriptors.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# Every per-CLI difference in CLI-context wiring lives in the "CLI
# descriptors" block of shell/git.sh (workbench-core D153). This suite proves
# the descriptors answer correctly under bash and, when installed, zsh, and
# that nothing outside the block (or the other files a CLI needs) names a CLI
# on its own, so adding a CLI cannot silently miss a call site.
#
# Standalone: core's helpers are stubbed and nothing touches the network.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# Driver, sourced by whichever shell is under test: core's helpers stubbed,
# shell/git.sh sourced, then one probe. "$1" = probe, the rest are its args.
# A probe prints what the descriptor answered; the caller compares it.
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
_read_prompt() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# shellcheck disable=SC1090
. "${GIT_SH}"
probe="$1"; shift
case "${probe}" in
    list)       _git_cli_list ;;
    choices)    _git_cli_choices "$1" ;;
    or-list)    _git_cli_or_list ;;
    known)      _git_cli_known "$1" && echo yes || echo no ;;
    host)       _git_cli_default_host "$1" ;;
    cred)       _git_cli_cred_cmd "$1" ;;
    dirvar)     _git_cli_dir_var "$1" ;;
    helper)     _git_cred_helper_value "$1" "${2:-}" ;;
    adopt)      _git_cli_adopt_candidates "$1" "$2" ;;
    active)     _git_cli_active_dir "$1" ;;
    store)      _git_cli_store_dir "$1" "$2" ;;
    infer)      _git_infer_cli "$1" ;;
    auth)       _git_cli_auth_state "$1" "$2" "${3:-}" ;;
    present)    _git_cli_present "$1" && echo yes || echo no ;;
    any)        _git_cli_any_present && echo yes || echo no ;;
    identity)   _git_cli_identity_ok "$1" && echo yes || echo no ;;
    present-fast) _git_cli_present "$1" fast && echo yes || echo no ;;
    login-hint) _git_cli_login_hint "$1" "${2:-}" ;;
    verify-hint) _git_cli_verify_hint "$1" ;;
    wiring-note) _git_cli_wiring_note "$1" ;;
    rm-cred-state) :;;
    write-cred) _git_write_credential_helper "$1" "$2" "${3:-}" "${4:-}"; echo "RC $?" ;;
    rm-cred)    _git_remove_credential_helper "$1" "$2" "${3:-}"; echo "RC $?" ;;
esac
DRIVER

# drive <shell> <probe> [args...] — prints the probe's output.
drive() {
    local sh="$1"; shift
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell, deliberately unexpanded
    (cd "${WORK}" && env -i HOME="${HOME_FIXTURE}" PATH="${PROBE_PATH}" GIT_SH="${GIT_SH}" \
        ${EXTRA_ENV:+${EXTRA_ENV}} "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "$@") 2>/dev/null
}

HOME_FIXTURE="${WORK}/home"
mkdir -p "${HOME_FIXTURE}" "${WORK}/bin"
# A PATH with the tools the descriptors use and no gh/glab, so presence is
# whatever a check puts there.
for tool in cat chmod dirname git grep head ls mkdir rm tr uname; do
    tool_path="$(command -v "${tool}" 2>/dev/null)"
    [[ -n "${tool_path}" ]] && ln -s "${tool_path}" "${WORK}/bin/${tool}"
done
PROBE_PATH="${WORK}/bin"

CLIS="gh glab gt fj"

# uname stubs for the fj directory-variable checks, and a gh whose credential
# helper answers with the GH_CONFIG_DIR it was run with.
mkdir -p "${WORK}/linux-uname" "${WORK}/darwin-uname" "${WORK}/credgh"
printf '#!/bin/sh\necho Linux\n' > "${WORK}/linux-uname/uname"
printf '#!/bin/sh\necho Darwin\n' > "${WORK}/darwin-uname/uname"
cat > "${WORK}/credgh/gh" <<'GHSTUB'
#!/bin/sh
if [ "$1 $2 $3" = "auth git-credential get" ]; then
    cat >/dev/null
    printf 'protocol=https\nhost=github.com\nusername=x\npassword=%s\n' "${GH_CONFIG_DIR:-unset}"
fi
GHSTUB
chmod +x "${WORK}/linux-uname/uname" "${WORK}/darwin-uname/uname" "${WORK}/credgh/gh"

run_suite() { # <shell>
    local sh_name="$1" sh got cli
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — descriptor checks not run under it"; return 0; }
    local tag="[${sh_name}]"

    # ── 1. the list and its renderings ──────────────────────────────────────
    got="$(drive "${sh}" list)"
    [[ "${got}" == "${CLIS}" ]] && ok "${tag} _git_cli_list is '${CLIS}'" || fail "${tag} _git_cli_list printed '${got}'"
    got="$(drive "${sh}" choices /)"
    [[ "${got}" == "gh/glab/gt/fj" ]] && ok "${tag} _git_cli_choices / is gh/glab/gt/fj" || fail "${tag} _git_cli_choices / printed '${got}'"
    got="$(drive "${sh}" choices '|')"
    [[ "${got}" == "gh|glab|gt|fj" ]] && ok "${tag} _git_cli_choices '|' is gh|glab|gt|fj" || fail "${tag} _git_cli_choices '|' printed '${got}'"
    got="$(drive "${sh}" or-list)"
    [[ "${got}" == "gh, glab, gt or fj" ]] && ok "${tag} _git_cli_or_list is 'gh, glab, gt or fj'" || fail "${tag} _git_cli_or_list printed '${got}'"

    # ── 2. known ────────────────────────────────────────────────────────────
    for cli in ${CLIS}; do
        [[ "$(drive "${sh}" known "${cli}")" == "yes" ]] && ok "${tag} ${cli} is known" || fail "${tag} ${cli} is not known"
    done
    for cli in GH GT '' 'gh;rm' none 'gh glab' tea; do
        [[ "$(drive "${sh}" known "${cli}")" == "no" ]] && ok "${tag} '${cli}' is rejected" || fail "${tag} '${cli}' was accepted"
    done

    # ── 3. default host, 4. credential helper ───────────────────────────────
    for cli in ${CLIS}; do
        [[ -n "$(drive "${sh}" host "${cli}")" ]] && ok "${tag} ${cli} has a default host" || fail "${tag} ${cli} has no default host"
    done
    [[ "$(drive "${sh}" host gh)" == "github.com" && "$(drive "${sh}" host glab)" == "gitlab.com" \
        && "$(drive "${sh}" host gt)" == "gitea.com" && "$(drive "${sh}" host fj)" == "codeberg.org" ]] \
        && ok "${tag} default hosts are github.com, gitlab.com, gitea.com and codeberg.org" || fail "${tag} unexpected default hosts"
    for cli in gh glab gt; do
        [[ "$(drive "${sh}" cred "${cli}")" == "!${cli} auth git-credential" ]] \
            && ok "${tag} ${cli} credential helper is '!${cli} auth git-credential'" \
            || fail "${tag} ${cli} credential helper printed '$(drive "${sh}" cred "${cli}")'"
    done

    # ── 5. adopt candidates, in order ───────────────────────────────────────
    got="$(drive "${sh}" adopt gt acme)"
    [[ "${got}" == "${HOME_FIXTURE}/.config/gitea-cli-acme
${HOME_FIXTURE}/.config/gitea-cli" ]] && ok "${tag} gt adopt candidates, most specific first" || fail "${tag} gt adopt candidates: ${got}"
    got="$(drive "${sh}" adopt fj acme)"
    [[ "${got}" == "${HOME_FIXTURE}/.local/share/forgejo-cli" ]] && ok "${tag} fj adopt candidate is its data directory" || fail "${tag} fj adopt candidate: ${got}"
    got="$(EXTRA_ENV="XDG_DATA_HOME=/xdg" drive "${sh}" adopt fj acme)"
    [[ "${got}" == "/xdg/forgejo-cli" ]] && ok "${tag} ...and follows XDG_DATA_HOME" || fail "${tag} fj adopt candidate with XDG_DATA_HOME: ${got}"
    got="$(drive "${sh}" adopt gh acme)"
    [[ "${got}" == "${HOME_FIXTURE}/.config/gh-acme
${HOME_FIXTURE}/.config/gh" ]] && ok "${tag} gh adopt candidates, most specific first" || fail "${tag} gh adopt candidates: ${got}"
    got="$(drive "${sh}" adopt glab acme)"
    [[ "${got}" == "${HOME_FIXTURE}/.config/glab-acme
${HOME_FIXTURE}/.config/glab-cli" ]] && ok "${tag} glab adopt candidates, most specific first" || fail "${tag} glab adopt candidates: ${got}"

    # ── 6. active store ─────────────────────────────────────────────────────
    got="$(EXTRA_ENV="GH_CONFIG_DIR=${HOME_FIXTURE}/.config/git/gh/acme" drive "${sh}" active gh)"
    [[ "${got}" == "${HOME_FIXTURE}/.config/git/gh/acme" ]] && ok "${tag} active dir for gh follows GH_CONFIG_DIR" || fail "${tag} active dir for gh printed '${got}'"
    got="$(EXTRA_ENV="GLAB_CONFIG_DIR=/x" drive "${sh}" active glab)"
    [[ "${got}" == "/x" ]] && ok "${tag} active dir for glab follows GLAB_CONFIG_DIR" || fail "${tag} active dir for glab printed '${got}'"
    got="$(EXTRA_ENV="GITEA_CLI_CONFIG_DIR=/g" drive "${sh}" active gt)"
    [[ "${got}" == "/g" ]] && ok "${tag} active dir for gt follows GITEA_CLI_CONFIG_DIR" || fail "${tag} active dir for gt printed '${got}'"
    got="$(EXTRA_ENV="WORKBENCH_GIT_FJ_DATA_HOME=/f" drive "${sh}" active fj)"
    [[ "${got}" == "/f" ]] && ok "${tag} active dir for fj follows WORKBENCH_GIT_FJ_DATA_HOME" || fail "${tag} active dir for fj printed '${got}'"
    [[ -z "$(drive "${sh}" active gh)" ]] && ok "${tag} no active dir when the variable is unset" || fail "${tag} active dir printed without the variable"

    # ── store layout, inference ─────────────────────────────────────────────
    for cli in gh glab gt; do
        [[ "$(drive "${sh}" store "${cli}" /x)" == "/x" ]] && ok "${tag} ${cli} keeps its files directly in the Context directory" || fail "${tag} ${cli} store dir is not /x"
    done
    [[ "$(drive "${sh}" store fj /x)" == "/x/forgejo-cli" ]] && ok "${tag} fj keeps its files in <dir>/forgejo-cli" || fail "${tag} fj store dir is not /x/forgejo-cli"
    [[ "$(drive "${sh}" infer GitHub)" == "gh" && "$(drive "${sh}" infer gitlab)" == "glab" \
        && "$(drive "${sh}" infer Gitea)" == "gt" && "$(drive "${sh}" infer forgejo)" == "fj" \
        && "$(drive "${sh}" infer Codeberg)" == "fj" && -z "$(drive "${sh}" infer AzureDevOps)" ]] \
        && ok "${tag} Provider inference: GitHub→gh, GitLab→glab, Gitea→gt, Forgejo and Codeberg→fj, AzureDevOps→none" || fail "${tag} Provider inference is wrong"

    # ── auth state ──────────────────────────────────────────────────────────
    mkdir -p "${WORK}/ctx-with" "${WORK}/ctx-empty"
    echo "host: gitlab.com" > "${WORK}/ctx-with/config.yml"
    [[ "$(drive "${sh}" auth glab "${WORK}/ctx-with")" == "stored" && "$(drive "${sh}" auth glab "${WORK}/ctx-empty")" == "none" ]] \
        && ok "${tag} glab auth state reads config.yml" || fail "${tag} glab auth state is wrong"
    [[ "$(drive "${sh}" auth gh "${WORK}/ctx-with")" == "?" ]] \
        && ok "${tag} gh auth state is '?' when gh is not installed" || fail "${tag} gh auth state without gh printed '$(drive "${sh}" auth gh "${WORK}/ctx-with")'"
    # A gh that answers `auth token` only for the Context's own store and host.
    mkdir -p "${WORK}/ghbin"
    cat > "${WORK}/ghbin/gh" <<'GHSTUB'
#!/bin/sh
[ "$1 $2" = "auth token" ] && [ "${GH_HOST}" = "ghe.example.org" ] && [ -f "${GH_CONFIG_DIR}/hosts.yml" ] && exit 0
exit 1
GHSTUB
    chmod +x "${WORK}/ghbin/gh"
    echo "ghe.example.org:" > "${WORK}/ctx-with/hosts.yml"
    local saved_path="${PROBE_PATH}"
    PROBE_PATH="${WORK}/ghbin:${saved_path}"
    [[ "$(drive "${sh}" auth gh "${WORK}/ctx-with" ghe.example.org)" == "stored" && "$(drive "${sh}" auth gh "${WORK}/ctx-with")" == "none" ]] \
        && ok "${tag} gh auth state asks gh with the Context's store and host (default github.com)" || fail "${tag} gh auth state with a stub gh is wrong"
    [[ "$(drive "${sh}" present gh)" == "yes" && "$(drive "${sh}" any)" == "yes" ]] \
        && ok "${tag} gh on PATH: present, and some CLI is present" || fail "${tag} presence with a stub gh is wrong"
    PROBE_PATH="${saved_path}"
    [[ "$(drive "${sh}" present gh)" == "no" && "$(drive "${sh}" any)" == "no" ]] \
        && ok "${tag} no CLI on PATH: none present" || fail "${tag} presence without any CLI is wrong"

    # ── credential helper write/remove, through the descriptors ─────────────
    local profile="${WORK}/profile.inc"
    rm -f "${profile}"
    drive "${sh}" write-cred "${profile}" glab >/dev/null
    got="$(git config --file "${profile}" --get-all credential.https://gitlab.com.helper | tr '\n' '|')"
    [[ "${got}" == "|!glab auth git-credential|" ]] && ok "${tag} credential helper written: reset, then the CLI's own" || fail "${tag} credential helper section: '${got}'"
    drive "${sh}" rm-cred "${profile}" glab >/dev/null
    [[ -z "$(git config --file "${profile}" --get-all credential.https://gitlab.com.helper)" ]] && ok "${tag} credential helper removed" || fail "${tag} credential helper still present"
    got="$(drive "${sh}" write-cred "${profile}" foo)"
    echo "${got}" | grep -q '^ERROR ' && echo "${got}" | grep -qx 'RC 1' && ok "${tag} credential helper for an unknown CLI is an error" || fail "${tag} unknown CLI was not refused: ${got}"

    # ── D161: the helper carries the Context's directory ────────────────────
    [[ "$(drive "${sh}" dirvar gh)" == "GH_CONFIG_DIR" && "$(drive "${sh}" dirvar glab)" == "GLAB_CONFIG_DIR" \
        && "$(drive "${sh}" dirvar gt)" == "GITEA_CLI_CONFIG_DIR" ]] \
        && ok "${tag} directory variables: GH_CONFIG_DIR, GLAB_CONFIG_DIR, GITEA_CLI_CONFIG_DIR" || fail "${tag} directory variables wrong"
    PROBE_PATH="${WORK}/linux-uname:${saved_path}"
    [[ "$(drive "${sh}" dirvar fj)" == "XDG_DATA_HOME" ]] && ok "${tag} fj on Linux: XDG_DATA_HOME" || fail "${tag} fj on Linux: '$(drive "${sh}" dirvar fj)'"
    PROBE_PATH="${WORK}/darwin-uname:${saved_path}"
    [[ -z "$(drive "${sh}" dirvar fj)" ]] && ok "${tag} fj on macOS: none (fj ignores XDG_DATA_HOME there)" || fail "${tag} fj on macOS: '$(drive "${sh}" dirvar fj)'"
    PROBE_PATH="${saved_path}"
    got="$(drive "${sh}" helper gh Acme)"
    [[ "${got}" == "!GH_CONFIG_DIR='${HOME_FIXTURE}/.config/git/gh/acme' gh auth git-credential" ]] \
        && ok "${tag} with a Context, the gh helper sets GH_CONFIG_DIR to the Context's directory" || fail "${tag} gh helper with Context: '${got}'"
    [[ "$(drive "${sh}" helper gh)" == "!gh auth git-credential" ]] \
        && ok "${tag} without a Context, the helper is the plain command" || fail "${tag} plain helper: '$(drive "${sh}" helper gh)'"
    rm -f "${profile}"
    drive "${sh}" write-cred "${profile}" glab "" "Acme Corp" >/dev/null
    got="$(git config --file "${profile}" --get-all credential.https://gitlab.com.helper | tr '\n' '|')"
    [[ "${got}" == "|!GLAB_CONFIG_DIR='${HOME_FIXTURE}/.config/git/glab/acme-corp' glab auth git-credential|" ]] \
        && ok "${tag} written with a Context: reset, then the helper with GLAB_CONFIG_DIR (slugged Context)" || fail "${tag} Context helper section: '${got}'"
    drive "${sh}" rm-cred "${profile}" glab >/dev/null
    [[ -z "$(git config --file "${profile}" --get-all credential.https://gitlab.com.helper)" ]] \
        && ok "${tag} the Context form is removed like the plain one" || fail "${tag} Context helper not removed"
    git config --file "${profile}" --add credential.https://gitlab.com.helper "!OTHER='x' glab-wrapper auth git-credential"
    drive "${sh}" rm-cred "${profile}" glab >/dev/null
    [[ -n "$(git config --file "${profile}" --get-all credential.https://gitlab.com.helper)" ]] \
        && ok "${tag} a helper workbench-git did not write is left alone" || fail "${tag} a foreign helper was removed"
    rm -f "${profile}"
    got="$(HOME_FIXTURE="${WORK}/it's home" drive "${sh}" helper gh Acme)"
    [[ "${got}" == "!gh auth git-credential" ]] \
        && ok "${tag} a HOME with a quote in it gets the plain helper, not a broken one" || fail "${tag} quoted HOME: '${got}'"

    # git runs the helper with the Context's directory, outside any direnv.
    rm -f "${profile}"
    drive "${sh}" write-cred "${profile}" gh "" Acme >/dev/null
    PROBE_PATH="${WORK}/credgh:${saved_path}"
    got="$(cd "${WORK}" && printf 'protocol=https\nhost=github.com\n\n' \
        | env -i HOME="${HOME_FIXTURE}" PATH="${PROBE_PATH}" GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
            git -c include.path="${profile}" credential fill 2>/dev/null | sed -n 's/^password=//p')"
    PROBE_PATH="${saved_path}"
    [[ "${got}" == "${HOME_FIXTURE}/.config/git/gh/acme" ]] \
        && ok "${tag} git credential fill runs gh with GH_CONFIG_DIR set, with no direnv and no GH_CONFIG_DIR in the environment" \
        || fail "${tag} git credential fill gave '${got}'"
    rm -f "${profile}"

    # ── gt and fj: stores read without running anything ─────────────────────
    mkdir -p "${WORK}/gt-with" "${WORK}/gt-without" "${WORK}/fj-with/forgejo-cli" "${WORK}/fj-without"
    printf 'version: "1"\nhosts:\n    https://gitea.com:\n        user: me\n    https://git.example.org:8443:\n        user: me\n' > "${WORK}/gt-with/hosts.yml"
    printf 'version: "1"\nhosts:\n    https://other.example.org:\n        user: me\n' > "${WORK}/gt-without/hosts.yml"
    [[ "$(drive "${sh}" auth gt "${WORK}/gt-with")" == "stored" && "$(drive "${sh}" auth gt "${WORK}/gt-with" git.example.org:8443)" == "stored" \
        && "$(drive "${sh}" auth gt "${WORK}/gt-without")" == "none" && "$(drive "${sh}" auth gt "${WORK}/gt-with" example.org)" == "none" \
        && "$(drive "${sh}" auth gt "${WORK}/nowhere")" == "none" ]] \
        && ok "${tag} gt auth state reads hosts.yml for the Context's host (default gitea.com), whole host names only" || fail "${tag} gt auth state is wrong"
    printf '{\n  "hosts": {\n    "codeberg.org": {"type": "Application", "token": "x"},\n    "forge.example.org:3000": {"type": "Application", "token": "y"}\n  },\n  "aliases": {},\n  "default_ssh": []\n}\n' > "${WORK}/fj-with/forgejo-cli/keys.json"
    mkdir -p "${WORK}/fj-without/forgejo-cli"
    printf '{"hosts": {"example.org": {"type": "Application", "token": "z"}}, "aliases": {}, "default_ssh": []}\n' > "${WORK}/fj-without/forgejo-cli/keys.json"
    [[ "$(drive "${sh}" auth fj "${WORK}/fj-with")" == "stored" && "$(drive "${sh}" auth fj "${WORK}/fj-with" forge.example.org:3000)" == "stored" \
        && "$(drive "${sh}" auth fj "${WORK}/fj-without")" == "none" && "$(drive "${sh}" auth fj "${WORK}/fj-with" org)" == "none" \
        && "$(drive "${sh}" auth fj "${WORK}/nowhere")" == "none" ]] \
        && ok "${tag} fj auth state reads forgejo-cli/keys.json for the Context's host (default codeberg.org)" || fail "${tag} fj auth state is wrong"

    # ── gt and fj: identity, because other tools use the names ──────────────
    mkdir -p "${WORK}/graphite" "${WORK}/realgt" "${WORK}/foreignfj" "${WORK}/realfj" "${WORK}/realfj-cred"
    printf '#!/bin/sh\necho "gt version 1.0.0 (graphite)"\n' > "${WORK}/graphite/gt"
    printf '#!/bin/sh\nprintf "gt version 2.1.0 (2026-11-30)\\nhttps://gitea.com/gitea/cli/releases/tag/v2.1.0\\nbuilt with go1.27.4\\n"\n' > "${WORK}/realgt/gt"
    printf '#!/bin/sh\necho "fj: the Fast JSON tool"\n' > "${WORK}/foreignfj/fj"
    cat > "${WORK}/realfj/fj" <<'FJSTUB'
#!/bin/sh
case "$*" in
    "version --verbose") printf 'fj v0.7.0\nuser agent: forgejo-cli/0.7.0 (https://codeberg.org/forgejo-contrib/forgejo-cli/)\n' ;;
    "auth --help") printf 'Commands:\n  login\n  logout\n  add-token\n  use-ssh\n  list\n' ;;
    *) echo "unexpected: $*" >&2; exit 2 ;;
esac
FJSTUB
    sed 's/  list\\n/  list\\n  git-credential\\n/' "${WORK}/realfj/fj" > "${WORK}/realfj-cred/fj"
    chmod +x "${WORK}"/graphite/gt "${WORK}"/realgt/gt "${WORK}"/foreignfj/fj "${WORK}"/realfj/fj "${WORK}"/realfj-cred/fj
    PROBE_PATH="${saved_path}:${WORK}/graphite"
    [[ "$(drive "${sh}" present gt)" == "no" && "$(drive "${sh}" present-fast gt)" == "yes" && "$(drive "${sh}" identity gt)" == "no" ]] \
        && ok "${tag} a Graphite-style gt fails the identity check, and passes the fast (shell start) check that never runs it" \
        || fail "${tag} Graphite-style gt: present '$(drive "${sh}" present gt)', fast '$(drive "${sh}" present-fast gt)'"
    PROBE_PATH="${saved_path}:${WORK}/realgt"
    [[ "$(drive "${sh}" present gt)" == "yes" ]] && ok "${tag} Gitea's gt passes the identity check" || fail "${tag} Gitea's gt failed the identity check"
    PROBE_PATH="${saved_path}:${WORK}/foreignfj"
    [[ "$(drive "${sh}" present fj)" == "no" && "$(drive "${sh}" present-fast fj)" == "yes" ]] \
        && ok "${tag} an unrelated fj fails the identity check, and passes the fast check" || fail "${tag} unrelated fj identity"
    PROBE_PATH="${saved_path}:${WORK}/realfj"
    [[ "$(drive "${sh}" present fj)" == "yes" ]] && ok "${tag} forgejo-cli's fj passes the identity check (via 'fj version --verbose')" || fail "${tag} forgejo-cli's fj failed the identity check"

    # ── fj credential helper: probed, written only when fj has one ──────────
    PROBE_PATH="${saved_path}:${WORK}/realfj"
    [[ -z "$(drive "${sh}" cred fj)" ]] && ok "${tag} fj without 'git-credential' in 'fj auth --help' has no credential helper" || fail "${tag} fj cred printed '$(drive "${sh}" cred fj)'"
    git config --file "${WORK}/fixture.inc" user.email me@example.org
    git config --file "${WORK}/fixture.inc" --add credential.https://example.org.helper "!pass-helper"
    cp "${WORK}/fixture.inc" "${WORK}/fixture.before"
    got="$(drive "${sh}" write-cred "${WORK}/fixture.inc" fj)"
    cmp -s "${WORK}/fixture.inc" "${WORK}/fixture.before" && echo "${got}" | grep -q '^INFO fj has no git credential helper' && echo "${got}" | grep -qx 'RC 0' \
        && ok "${tag} writing fj's (absent) helper leaves the profile byte-identical and says git keeps the global helper" || fail "${tag} fj write-cred changed the profile or stayed silent: ${got}"
    drive "${sh}" rm-cred "${WORK}/fixture.inc" fj codeberg.org >/dev/null
    cmp -s "${WORK}/fixture.inc" "${WORK}/fixture.before" && ok "${tag} removing fj's helper leaves the profile alone when none was written" || fail "${tag} rm-cred changed the profile"
    PROBE_PATH="${saved_path}:${WORK}/realfj-cred"
    [[ "$(drive "${sh}" cred fj)" == "!fj auth git-credential" ]] && ok "${tag} fj with 'git-credential' in 'fj auth --help' gets '!fj auth git-credential'" || fail "${tag} fj cred printed '$(drive "${sh}" cred fj)'"
    drive "${sh}" write-cred "${WORK}/fixture.inc" fj >/dev/null
    got="$(git config --file "${WORK}/fixture.inc" --get-all credential.https://codeberg.org.helper | tr '\n' '|')"
    [[ "${got}" == "|!fj auth git-credential|" ]] && ok "${tag} ...and writes it under codeberg.org after the reset" || fail "${tag} fj helper section: '${got}'"
    PROBE_PATH="${saved_path}"
    drive "${sh}" rm-cred "${WORK}/fixture.inc" fj >/dev/null
    [[ -z "$(git config --file "${WORK}/fixture.inc" --get-all credential.https://codeberg.org.helper)" ]] \
        && git config --file "${WORK}/fixture.inc" --get-all credential.https://example.org.helper | grep -qx '!pass-helper' \
        && ok "${tag} ...and removes it even when fj is no longer installed, leaving other sections alone" || fail "${tag} fj helper not removed cleanly"
    PROBE_PATH="${saved_path}"

    # ── hints, notes ────────────────────────────────────────────────────────
    [[ "$(drive "${sh}" login-hint gh)" == "gh auth login" && "$(drive "${sh}" login-hint glab)" == "glab auth login" \
        && "$(drive "${sh}" login-hint gt)" == "gt auth login --host https://gitea.com" \
        && "$(drive "${sh}" login-hint gt git.example.org)" == "gt auth login --host https://git.example.org" \
        && "$(drive "${sh}" login-hint fj)" == "fj --host codeberg.org auth login    # or: auth add-token" \
        && "$(drive "${sh}" login-hint fj forge.example.org)" == "fj --host forge.example.org auth login    # or: auth add-token" ]] \
        && ok "${tag} login hints per CLI, with the Context's host or the default" || fail "${tag} login hints are wrong"
    [[ "$(drive "${sh}" verify-hint gh)" == "gh auth status" && "$(drive "${sh}" verify-hint gt)" == "gt auth status" && "$(drive "${sh}" verify-hint fj)" == "fj auth list" ]] \
        && ok "${tag} verify hints: '<cli> auth status', and 'fj auth list' for fj" || fail "${tag} verify hints are wrong"
    [[ -z "$(drive "${sh}" wiring-note fj)" && -z "$(drive "${sh}" wiring-note gt)" ]] && ok "${tag} no wiring note outside macOS" || fail "${tag} unexpected wiring note"
    got="$(EXTRA_ENV="WORKBENCH_OS=Mac" drive "${sh}" wiring-note fj)"
    echo "${got}" | grep -q '^WARN On macOS, fj keeps one login store' && ok "${tag} fj on macOS says its logins are shared across Contexts" || fail "${tag} no macOS note for fj: ${got}"
    [[ -z "$(EXTRA_ENV="WORKBENCH_OS=Mac" drive "${sh}" wiring-note gt)" ]] && ok "${tag} ...and only fj does" || fail "${tag} gt printed a macOS note"
}

run_suite bash
run_suite zsh

# ── 7. drift, source text ─────────────────────────────────────────────────
# Outside "CLI descriptors" … "end CLI descriptors", shell/git.sh must not
# name a CLI in code. Comments are not code. The copilot block and the
# WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN block are gh-only by design; their lines
# are exempt by these patterns (the `command -v gh` guard is the copilot
# predicate's first line).
EXEMPT='copilot|command -v gh &>/dev/null [|][|] return 1|gh auth token|WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN|_gh_token|gh present but|--install gh'
outside="$(awk '
    /^# ── CLI descriptors/     { skip = 1 }
    !skip                       { print NR ": " $0 }
    /^# ── end CLI descriptors/ { skip = 0 }
' "${GIT_SH}" | grep -Ev '^[0-9]+: *#')"
named="$(echo "${outside}" | grep -E '\bglab\b|"gh"|\bgh\)|gh\|glab|gh/glab|\bgh\b|"gt"|"fj"|\bgt\)|\bfj\)|gt\|fj' | grep -Ev "${EXEMPT}")"
if [[ -z "${named}" ]]; then
    ok "shell/git.sh names no CLI in code outside the descriptor block (gh-only blocks exempt)"
else
    fail "shell/git.sh names a CLI outside the descriptor block:"; echo "${named}"
fi
if grep -q '^# ── CLI descriptors' "${GIT_SH}" && grep -q '^# ── end CLI descriptors' "${GIT_SH}"; then
    ok "the descriptor block has both of its marker lines"
else
    fail "the descriptor block markers are missing from shell/git.sh"
fi

# ── 8. drift, other files ─────────────────────────────────────────────────
for cli in ${CLIS}; do
    grep -qE "^ *${cli}\)" "${REPO_ROOT}/files/workbench-git-context.sh" \
        && ok "files/workbench-git-context.sh has a ${cli}) arm" || fail "files/workbench-git-context.sh has no ${cli}) arm"
    grep -qE "^install-${cli}\(\)" "${REPO_ROOT}/shell/installers.sh" && grep -qE "^installed-${cli}\(\)" "${REPO_ROOT}/shell/installers.sh" \
        && ok "shell/installers.sh defines install-${cli} and installed-${cli}" || fail "shell/installers.sh lacks install-${cli} or installed-${cli}"
    [[ -f "${REPO_ROOT}/shell/completions/${cli}.sh" ]] && grep -qF "src: shell/completions/${cli}.sh" "${REPO_ROOT}/workbench.yml" \
        && ok "shell/completions/${cli}.sh exists and workbench.yml registers it" || fail "shell/completions/${cli}.sh is missing or not registered"
done

# The identity probes for gt and fj exist in three places that can't share
# code (git.sh, the installers, the completions), so each must carry the same
# probe string and the same command.
for probe in "gt|gitea|--version" "fj|forgejo-cli|version --verbose"; do
    cli="${probe%%|*}"; rest="${probe#*|}"; needle="${rest%%|*}"; cmd="${rest#*|}"
    in_git="$(grep -c "${cli} ${cmd}.*\|${needle}" "${GIT_SH}")"
    in_inst="$(grep -cE "_git_forge_version_matches ${needle} ${cli} ${cmd}|_git_foreign_same_name ${cli} ${needle} ${cli} ${cmd}" "${REPO_ROOT}/shell/installers.sh")"
    in_comp="$(grep -c "${cli} ${cmd}" "${REPO_ROOT}/shell/completions/${cli}.sh")"
    if grep -q "${cli})" "${GIT_SH}" && grep -q "grep -qi \"${needle}\"" "${GIT_SH}" \
        && [[ "${in_inst}" -ge 2 && "${in_comp}" -ge 1 ]] && grep -q "grep -qi \"${needle}\"" "${REPO_ROOT}/shell/completions/${cli}.sh"; then
        ok "${cli}: git.sh, installers.sh and completions/${cli}.sh all probe '${cli} ${cmd}' for '${needle}'"
    else
        fail "${cli}: the identity probe differs between git.sh, installers.sh and completions/${cli}.sh (${in_git}/${in_inst}/${in_comp})"
    fi
done

# The shim directory: the direnv function puts on PATH the directory the
# manifest deploys the shim into.
shim_dest="$(grep -A2 'src: files/shims/fj' "${REPO_ROOT}/workbench.yml" | sed -n 's/^ *dest: *~\(.*\)\/fj$/\1/p')"
if [[ -n "${shim_dest}" ]] && grep -qF "PATH_add \"\${HOME}${shim_dest}\"" "${REPO_ROOT}/files/workbench-git-context.sh"; then
    ok "the fj shim directory in workbench.yml (~${shim_dest}) is the one files/workbench-git-context.sh adds to PATH"
else
    fail "files/workbench-git-context.sh does not PATH_add the directory workbench.yml deploys the fj shim into (~${shim_dest})"
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
