#!/usr/bin/env bash
# tests/check-fj-shim.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# fj has no variable for where it keeps its logins, so inside a project wired
# to fj, files/shims/fj (first on PATH, put there by direnv) runs the real fj
# with XDG_DATA_HOME set to the Context's directory, for fj's process only
# (workbench-core D153). This suite proves the shim, called from bash and,
# when installed, zsh; and, when direnv is installed, the
# files/workbench-git-context.sh arms for fj and gt end to end.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: '$HOME' and '${VAR}' in single quotes are for the inner shell or the
# real fj to see, deliberately unexpanded.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SHIM="${REPO_ROOT}/files/shims/fj"
CONTEXT_FN="${REPO_ROOT}/files/workbench-git-context.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

# with_timeout <seconds> <command...> — runs the command and kills it after
# <seconds>, returning 124. `timeout` is not on macOS, and a recursing shim
# would otherwise hang this suite. The watcher's output goes to /dev/null so
# it never holds a $(...) capture open.
with_timeout() {
    local seconds="$1" pid watcher rc
    shift
    "$@" &
    pid=$!
    ( sleep "${seconds}"; kill "${pid}" ) >/dev/null 2>&1 &
    watcher=$!
    wait "${pid}"
    rc=$?
    kill "${watcher}" >/dev/null 2>&1
    wait "${watcher}" >/dev/null 2>&1
    [[ "${rc}" -ge 128 ]] && rc=124
    return "${rc}"
}

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# A directory laid out like the deployed one, holding the shim; a real fj that
# reports what it was given; a link to the shim directory.
SHIMS="${WORK}/shims"; REAL="${WORK}/real"
mkdir -p "${SHIMS}" "${REAL}"
cp "${SHIM}" "${SHIMS}/fj"
chmod +x "${SHIMS}/fj"
cat > "${REAL}/fj" <<'FAKEFJ'
#!/bin/sh
echo "XDG_DATA_HOME=${XDG_DATA_HOME:-unset}"
for a in "$@"; do echo "arg=[$a]"; done
FAKEFJ
chmod +x "${REAL}/fj"
ln -s "${SHIMS}" "${WORK}/shims-link"

# call <shell> <PATH> <extra env words...> -- args... : run `fj args` the way a
# user's shell would, with a clean environment.
call() {
    local sh="$1" path="$2"; shift 2
    local -a envs=()
    while [[ "$1" != "--" ]]; do envs+=("$1"); shift; done
    shift
    env -i HOME="${WORK}" PATH="${path}" ${envs[@]+"${envs[@]}"} "${sh}" -c 'fj "$@"' sh "$@" 2>&1
}

run_suite() { # <shell>
    local sh_name="$1" sh got tag
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — shim checks not run from it"; return 0; }
    tag="[${sh_name}]"
    local p="${SHIMS}:${REAL}:/usr/bin:/bin"

    # ── 1. with the Context variable: XDG_DATA_HOME set, args intact ────────
    got="$(call "${sh}" "${p}" WORKBENCH_GIT_FJ_DATA_HOME=/tmp/ctx -- auth add-token "a b" '$HOME' --host codeberg.org)"
    [[ "${got}" == "XDG_DATA_HOME=/tmp/ctx
arg=[auth]
arg=[add-token]
arg=[a b]
arg=[\$HOME]
arg=[--host]
arg=[codeberg.org]" ]] && ok "${tag} with WORKBENCH_GIT_FJ_DATA_HOME, the real fj sees XDG_DATA_HOME=<it>, and every argument (one with a space) unchanged" \
        || fail "${tag} shim output wrong: ${got}"

    # ── 2. without it: whatever the caller had ──────────────────────────────
    got="$(call "${sh}" "${p}" -- one | head -1)"
    [[ "${got}" == "XDG_DATA_HOME=unset" ]] && ok "${tag} variable unset, XDG_DATA_HOME unset: stays unset" || fail "${tag} unset case printed: ${got}"
    got="$(call "${sh}" "${p}" XDG_DATA_HOME=/caller -- one | head -1)"
    [[ "${got}" == "XDG_DATA_HOME=/caller" ]] && ok "${tag} variable unset, the caller's XDG_DATA_HOME passes through" || fail "${tag} caller XDG_DATA_HOME printed: ${got}"
    got="$(call "${sh}" "${p}" WORKBENCH_GIT_FJ_DATA_HOME= XDG_DATA_HOME=/caller -- one | head -1)"
    [[ "${got}" == "XDG_DATA_HOME=/caller" ]] && ok "${tag} variable empty counts as unset" || fail "${tag} empty variable printed: ${got}"

    # ── 3. no other fj on PATH ──────────────────────────────────────────────
    got="$(call "${sh}" "${SHIMS}:/usr/bin:/bin" -- version)"
    rc=0; call "${sh}" "${SHIMS}:/usr/bin:/bin" -- version >/dev/null || rc=$?
    [[ "${rc}" -eq 127 ]] && echo "${got}" | grep -qF 'wb tools install fj' \
        && ok "${tag} with no real fj the shim exits 127 and names 'wb tools install fj'" || fail "${tag} no-fj case: rc=${rc}, output: ${got}"

    # ── 4. the shim directory twice on PATH, once through a symlink ─────────
    local looped="${SHIMS}:${WORK}/shims-link:${REAL}:/usr/bin:/bin"
    rc=0
    got="$(with_timeout 5 env -i HOME="${WORK}" PATH="${looped}" WORKBENCH_GIT_FJ_DATA_HOME=/tmp/ctx "${sh}" -c 'fj one' 2>&1)" || rc=$?
    [[ "${rc}" -eq 0 && "${got}" == *"XDG_DATA_HOME=/tmp/ctx"* ]] \
        && ok "${tag} the shim directory twice on PATH (once a symlink): no recursion, real fj reached" \
        || fail "${tag} duplicate-PATH case: rc=${rc} (124 = looped), output: ${got}"
    rc=0
    got="$(cd "${WORK}" && with_timeout 5 env -i HOME="${WORK}" PATH="shims:${REAL}:/usr/bin:/bin" WORKBENCH_GIT_FJ_DATA_HOME=/tmp/ctx "${sh}" -c 'fj one' 2>&1)" || rc=$?
    [[ "${rc}" -eq 0 && "${got}" == *"XDG_DATA_HOME=/tmp/ctx"* ]] \
        && ok "${tag} ...and with the shim directory spelled as a relative PATH entry" \
        || fail "${tag} relative-PATH case: rc=${rc}, output: ${got}"
}

run_suite bash
run_suite zsh

# ── 5. the executable bit, as git records it ──────────────────────────────
if git -C "${REPO_ROOT}" rev-parse --git-dir >/dev/null 2>&1; then
    mode="$(git -C "${REPO_ROOT}" ls-files -s files/shims/fj | awk '{print $1}')"
    [[ "${mode}" == "100755" ]] && ok "files/shims/fj is mode 100755 in git" || fail "files/shims/fj is mode '${mode}' in git, not 100755"
else
    [[ -x "${SHIM}" ]] && ok "files/shims/fj is executable (not a git checkout, so the git mode can't be read)" || fail "files/shims/fj is not executable"
fi

# ── 6. syntax and lint ────────────────────────────────────────────────────
bash -n "${SHIM}" && ok "bash -n: the shim parses" || fail "bash -n failed on the shim"
if command -v shellcheck &>/dev/null; then
    shellcheck "${SHIM}" && ok "shellcheck: the shim is clean" || fail "shellcheck found problems in the shim"
else
    echo "SKIP: shellcheck not installed — shim not linted here (module CI lints it)"
fi

# ── 7. the direnv function, with real direnv ──────────────────────────────
# `use git_context <cli> <context> [host]` inside a project, then outside it.
if ! command -v direnv &>/dev/null; then
    echo "SKIP: direnv not installed — use_git_context not run end to end"
elif [[ "$(uname -s)" != "Linux" ]]; then
    echo "SKIP: not Linux — the fj shim is Linux-only"
else
    DH="${WORK}/dhome"
    mkdir -p "${DH}/.config/direnv/lib" "${DH}/.local/share/workbench/modules/git/files/shims" "${DH}/p/fjproj" "${DH}/p/gtproj" "${DH}/p/gtproj-host"
    cp "${CONTEXT_FN}" "${DH}/.config/direnv/lib/workbench-git-context.sh"
    cp "${SHIMS}/fj" "${DH}/.local/share/workbench/modules/git/files/shims/fj"
    printf 'use git_context fj acme\n' > "${DH}/p/fjproj/.envrc"
    printf 'use git_context gt acme\n' > "${DH}/p/gtproj/.envrc"
    printf 'use git_context gt acme git.example.org:8443\n' > "${DH}/p/gtproj-host/.envrc"
    denv() { env -i HOME="${DH}" PATH="${REAL}:/usr/bin:/bin" "$@"; }
    for d in fjproj gtproj gtproj-host; do denv direnv allow "${DH}/p/${d}" >/dev/null 2>&1; done

    got="$(cd "${DH}/p/fjproj" && denv direnv exec . sh -c 'echo "$(command -v fj)|${WORKBENCH_GIT_FJ_DATA_HOME:-unset}|${XDG_DATA_HOME:-unset}"' 2>/dev/null | tail -1)"
    [[ "${got}" == "${DH}/.local/share/workbench/modules/git/files/shims/fj|${DH}/.config/git/fj/acme|unset" ]] \
        && ok "direnv, fj project: fj is the shim, WORKBENCH_GIT_FJ_DATA_HOME is the Context directory, XDG_DATA_HOME is not exported" \
        || fail "direnv fj project printed: ${got}"
    got="$(cd "${DH}/p/fjproj" && denv direnv exec . fj one 2>/dev/null | head -1)"
    [[ "${got}" == "XDG_DATA_HOME=${DH}/.config/git/fj/acme" ]] \
        && ok "direnv, fj project: running fj reaches the real fj with XDG_DATA_HOME at the Context directory" \
        || fail "direnv fj project, running fj, printed: ${got}"
    got="$(cd "${DH}" && denv sh -c 'command -v fj')"
    [[ "${got}" == "${REAL}/fj" ]] && ok "outside the project, fj is the real binary" || fail "outside the project, fj is '${got}'"

    got="$(cd "${DH}/p/gtproj" && denv direnv exec . sh -c 'echo "${GITEA_CLI_CONFIG_DIR:-unset}|${GITEA_CLI_HOST:-unset}"' 2>/dev/null | tail -1)"
    [[ "${got}" == "${DH}/.config/git/gt/acme|unset" ]] && ok "direnv, gt project: GITEA_CLI_CONFIG_DIR is the Context directory, no host variable without a host" || fail "direnv gt project printed: ${got}"
    got="$(cd "${DH}/p/gtproj-host" && denv direnv exec . sh -c 'echo "${GITEA_CLI_HOST:-unset}"' 2>/dev/null | tail -1)"
    [[ "${got}" == "https://git.example.org:8443" ]] && ok "direnv, gt project with a host: GITEA_CLI_HOST is https://<host>" || fail "direnv gt project with a host printed: ${got}"
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
