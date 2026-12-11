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
    adopt)      _git_cli_adopt_candidates "$1" "$2" ;;
    active)     _git_cli_active_dir "$1" ;;
    store)      _git_cli_store_dir "$1" "$2" ;;
    infer)      _git_infer_cli "$1" ;;
    auth)       _git_cli_auth_state "$1" "$2" "${3:-}" ;;
    present)    _git_cli_present "$1" && echo yes || echo no ;;
    any)        _git_cli_any_present && echo yes || echo no ;;
    write-cred) _git_write_credential_helper "$1" "$2" "${3:-}"; echo "RC $?" ;;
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
for tool in cat chmod dirname git grep head ls mkdir rm tr; do
    tool_path="$(command -v "${tool}" 2>/dev/null)"
    [[ -n "${tool_path}" ]] && ln -s "${tool_path}" "${WORK}/bin/${tool}"
done
PROBE_PATH="${WORK}/bin"

CLIS="gh glab"

run_suite() { # <shell>
    local sh_name="$1" sh got cli
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — descriptor checks not run under it"; return 0; }
    local tag="[${sh_name}]"

    # ── 1. the list and its renderings ──────────────────────────────────────
    got="$(drive "${sh}" list)"
    [[ "${got}" == "${CLIS}" ]] && ok "${tag} _git_cli_list is '${CLIS}'" || fail "${tag} _git_cli_list printed '${got}'"
    got="$(drive "${sh}" choices /)"
    [[ "${got}" == "gh/glab" ]] && ok "${tag} _git_cli_choices / is gh/glab" || fail "${tag} _git_cli_choices / printed '${got}'"
    got="$(drive "${sh}" choices '|')"
    [[ "${got}" == "gh|glab" ]] && ok "${tag} _git_cli_choices '|' is gh|glab" || fail "${tag} _git_cli_choices '|' printed '${got}'"
    got="$(drive "${sh}" or-list)"
    [[ "${got}" == "gh or glab" ]] && ok "${tag} _git_cli_or_list is 'gh or glab' (the text the availability header has always shown)" || fail "${tag} _git_cli_or_list printed '${got}'"

    # ── 2. known ────────────────────────────────────────────────────────────
    for cli in ${CLIS}; do
        [[ "$(drive "${sh}" known "${cli}")" == "yes" ]] && ok "${tag} ${cli} is known" || fail "${tag} ${cli} is not known"
    done
    for cli in GH '' 'gh;rm' none 'gh glab'; do
        [[ "$(drive "${sh}" known "${cli}")" == "no" ]] && ok "${tag} '${cli}' is rejected" || fail "${tag} '${cli}' was accepted"
    done

    # ── 3. default host, 4. credential helper ───────────────────────────────
    for cli in ${CLIS}; do
        [[ -n "$(drive "${sh}" host "${cli}")" ]] && ok "${tag} ${cli} has a default host" || fail "${tag} ${cli} has no default host"
    done
    [[ "$(drive "${sh}" host gh)" == "github.com" && "$(drive "${sh}" host glab)" == "gitlab.com" ]] \
        && ok "${tag} default hosts are github.com and gitlab.com" || fail "${tag} unexpected default hosts"
    for cli in ${CLIS}; do
        [[ "$(drive "${sh}" cred "${cli}")" == "!${cli} auth git-credential" ]] \
            && ok "${tag} ${cli} credential helper is '!${cli} auth git-credential'" \
            || fail "${tag} ${cli} credential helper printed '$(drive "${sh}" cred "${cli}")'"
    done

    # ── 5. adopt candidates, in order ───────────────────────────────────────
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
    [[ -z "$(drive "${sh}" active gh)" ]] && ok "${tag} no active dir when the variable is unset" || fail "${tag} active dir printed without the variable"

    # ── store layout, inference ─────────────────────────────────────────────
    for cli in ${CLIS}; do
        [[ "$(drive "${sh}" store "${cli}" /x)" == "/x" ]] && ok "${tag} ${cli} keeps its files directly in the Context directory" || fail "${tag} ${cli} store dir is not /x"
    done
    [[ "$(drive "${sh}" infer GitHub)" == "gh" && "$(drive "${sh}" infer gitlab)" == "glab" && -z "$(drive "${sh}" infer AzureDevOps)" ]] \
        && ok "${tag} Provider inference: GitHub→gh, GitLab→glab, AzureDevOps→none" || fail "${tag} Provider inference changed"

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
named="$(echo "${outside}" | grep -E '\bglab\b|"gh"|\bgh\)|gh\|glab|gh/glab|\bgh\b' | grep -Ev "${EXEMPT}")"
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

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
