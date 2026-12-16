#!/usr/bin/env bash
# tests/check-config-isolation.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# No suite may write to the git config of whoever runs it. git finds the
# global config through HOME and XDG_CONFIG_HOME, so a suite that redirects
# only HOME still writes to the runner's $XDG_CONFIG_HOME/git/config, and
# replaces their name and email with its fixtures. This runs each suite that
# mentions --global with a decoy HOME and a decoy XDG_CONFIG_HOME, each
# holding a git config, and fails if either file changes. The suites' own
# results are not judged here.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="$(basename "${BASH_SOURCE[0]}")"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

command -v git >/dev/null 2>&1 || { echo "SKIP: git is not installed"; exit 0; }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

DECOY=$'[user]\n\tname = Decoy'

# leaves_config_alone <script> — run it with the decoys in place; succeed
# when both are still exactly as written.
leaves_config_alone() {
    local d="${WORK}/decoy"
    rm -rf "${d}"
    mkdir -p "${d}/home" "${d}/xdg/git"
    printf '%s\n' "${DECOY}" > "${d}/home/.gitconfig"
    printf '%s\n' "${DECOY}" > "${d}/xdg/git/config"
    (unset GIT_CONFIG GIT_CONFIG_GLOBAL
     HOME="${d}/home" XDG_CONFIG_HOME="${d}/xdg" bash "$1") >/dev/null 2>&1 </dev/null
    [[ "$(cat "${d}/home/.gitconfig" 2>/dev/null)" == "${DECOY}" \
        && "$(cat "${d}/xdg/git/config" 2>/dev/null)" == "${DECOY}" ]]
}

# The check has to see what it claims to see: the exact mistake it guards
# against must be caught.
cat > "${WORK}/leaky.sh" <<'LEAKY'
export HOME="$(mktemp -d "${0%/*}/leaky-home.XXXXXX")"
git config --global user.name "Fixture User"
LEAKY
leaves_config_alone "${WORK}/leaky.sh" \
    && fail "self-test: a suite that redirects only HOME was not caught" \
    || ok "self-test: a suite that redirects only HOME is caught"

ran=0
for suite in "${SCRIPT_DIR}"/check-*.sh; do
    [[ "${suite##*/}" == "${SELF}" ]] && continue
    grep -q -e '--global' "${suite}" || continue
    ran=$((ran + 1))
    leaves_config_alone "${suite}" \
        && ok "${suite##*/} leaves the runner's git config alone" \
        || fail "${suite##*/} wrote to the runner's git config: unset XDG_CONFIG_HOME, GIT_CONFIG and GIT_CONFIG_GLOBAL, or run git under env -i"
done
[[ "${ran}" -gt 0 ]] && ok "found ${ran} suites that use --global" \
    || fail "found no suite that uses --global: the check is looking in the wrong place"

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
else
    echo "${FAILED} of ${check_no} checks failed."
    exit 1
fi
