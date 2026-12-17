#!/usr/bin/env bash
# tests/check-workbench-context.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks (workbench-core's tests/check-*.sh
# convention).
#
# Every project gets a generated .envrc that calls `use workbench_context
# <slug>`, so other modules can follow the Context (workbench-ai's Claude
# Contexts first). This suite proves:
#   - a project without a CLI gets one, allowed, with no git CLI line;
#   - a CLI project's .envrc keeps its `use git_context` line first;
#   - a hand-written .envrc in a project without a CLI is left alone;
#   - without direnv, a project without a CLI is written quietly;
#   - use_workbench_context exports WORKBENCH_CONTEXT, runs every
#     _wb_context_hook_* in name order, survives a failing hook, and
#     refuses a bad slug.
# The .envrc checks run under bash and, when installed, zsh. The direnv
# stdlib check runs under bash only: direnv evaluates in bash.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"
CONTEXT_LIB="${REPO_ROOT}/files/workbench-git-context.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

BARE_BIN="${WORK}/bin"
mkdir -p "${BARE_BIN}"
for tool in awk cat chmod dirname grep head ls mkdir rm sort tr; do
    tool_path="$(command -v "${tool}" 2>/dev/null)"
    if [[ -z "${tool_path}" ]]; then
        fail "'${tool}' is not on this runner's PATH"
        continue
    fi
    ln -s "${tool_path}" "${BARE_BIN}/${tool}"
done

STUB_BIN="${WORK}/stub-bin"
mkdir -p "${STUB_BIN}"
cat > "${STUB_BIN}/yq" <<EOF
#!${BASH}
[[ "\$1" == "--version" ]] && { echo "yq (https://github.com/mikefarah/yq/) version v4.44.1"; exit 0; }
echo "unexpected yq call: \$*" >&2; exit 1
EOF
cat > "${STUB_BIN}/direnv" <<EOF
#!${BASH}
printf '%s\n' "\$*" >> "\${DIRENV_LOG}"
EOF
chmod +x "${STUB_BIN}/yq" "${STUB_BIN}/direnv"
YQ_ONLY_BIN="${WORK}/yq-only"
mkdir -p "${YQ_ONLY_BIN}"
ln -s "${STUB_BIN}/yq" "${YQ_ONLY_BIN}/yq"

cat > "${WORK}/driver.sh" <<'DRIVER'
log_info()  { echo "INFO $*"; }
log_warn()  { echo "WARN $*"; }
log_error() { echo "ERROR $*"; }
log_debug() { :; }
_wb_alias_availability()   { :; }
_wb_declare_availability() { :; }
_wb_availability_needs()   { :; }
_wb_prompt_hook_registered() { return 1; }
_read_prompt() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
# shellcheck disable=SC1090
. "${GIT_SH}"
case "$1" in
    plain)
        mkdir -p "${HOME}/Projects/Acme Ltd/GitHub"
        _git_write_envrc "Acme Ltd" GitHub "" ""
        echo "RC $?"
        ;;
    cli)
        mkdir -p "${HOME}/Projects/acme/GitHub"
        _git_write_envrc acme GitHub gh ""
        echo "RC $?"
        ;;
    hand-written)
        mkdir -p "${HOME}/Projects/acme/GitHub"
        printf 'export MINE=1\n' > "${HOME}/Projects/acme/GitHub/.envrc"
        _git_write_envrc acme GitHub "" ""
        echo "RC $?"
        ;;
    cli-removed)
        mkdir -p "${HOME}/Projects/acme/GitHub"
        _git_write_envrc acme GitHub gh ""
        _git_write_envrc acme GitHub "" ""
        echo "RC $?"
        ;;
esac
DRIVER

run_driver() { # <shell> <scenario> <with-direnv: yes|no>
    local sh="$1" scenario="$2" with_direnv="$3" path
    rm -rf "${WORK:?}/home" "${WORK:?}/cwd" "${WORK:?}/direnv.log"
    mkdir -p "${WORK}/home" "${WORK}/cwd"
    : > "${WORK}/direnv.log"
    if [[ "${with_direnv}" == "yes" ]]; then
        path="${STUB_BIN}:${BARE_BIN}"
    else
        path="${YQ_ONLY_BIN}:${BARE_BIN}"
    fi
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell
    (cd "${WORK}/cwd" && env -i HOME="${WORK}/home" PATH="${path}" \
        GIT_SH="${GIT_SH}" DIRENV_LOG="${WORK}/direnv.log" \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${scenario}") >"${WORK}/out.log" 2>&1
}
show() { echo "--- output:"; cat "${WORK}/out.log"; echo "--- direnv calls:"; cat "${WORK}/direnv.log"; }

# The use-lines of an .envrc, in order, one per line.
use_lines() { grep -E '^(use |source_env_if_exists )' "$1"; }

run_suite() { # <shell>
    local sh_name="$1" sh envrc expected
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — .envrc checks not run under it"; return 0; }

    # ── 1. a project without a CLI gets an .envrc, allowed ──────────────────
    run_driver "${sh}" plain yes
    envrc="${WORK}/home/Projects/Acme Ltd/GitHub/.envrc"
    expected="$(printf 'use workbench_context acme-ltd\nsource_env_if_exists .envrc.local')"
    [[ -f "${envrc}" && "$(use_lines "${envrc}")" == "${expected}" ]] \
        && ok "[${sh_name}] a project without a CLI gets 'use workbench_context acme-ltd', no git CLI line" \
        || { fail "[${sh_name}] wrong or missing .envrc for a project without a CLI"; show; }
    [[ "$(cat "${WORK}/direnv.log")" == "allow ${envrc}" ]] \
        && ok "[${sh_name}] ...and it is allowed" \
        || { fail "[${sh_name}] direnv was not called as 'allow ${envrc}'"; show; }

    # ── 2. a CLI project: git CLI line first, then the Context ──────────────
    run_driver "${sh}" cli yes
    envrc="${WORK}/home/Projects/acme/GitHub/.envrc"
    expected="$(printf 'use git_context gh acme\nuse workbench_context acme\nsource_env_if_exists .envrc.local')"
    [[ "$(use_lines "${envrc}")" == "${expected}" ]] \
        && ok "[${sh_name}] a CLI project: git_context, then workbench_context, then .envrc.local" \
        || { fail "[${sh_name}] wrong line order in a CLI project's .envrc"; show; }

    # ── 3. a hand-written .envrc is left alone ──────────────────────────────
    run_driver "${sh}" hand-written yes
    [[ "$(cat "${envrc}")" == "export MINE=1" ]] && grep -qx 'RC 0' "${WORK}/out.log" \
        && grep -q '^INFO .*use workbench_context acme$' "${WORK}/out.log" && [[ ! -s "${WORK}/direnv.log" ]] \
        && ok "[${sh_name}] a hand-written .envrc is kept, named the line to add, and not allowed" \
        || { fail "[${sh_name}] a hand-written .envrc was changed or allowed, or the line wasn't named"; show; }

    # ── 4. the CLI removed: rewritten without the git CLI line ──────────────
    run_driver "${sh}" cli-removed yes
    expected="$(printf 'use workbench_context acme\nsource_env_if_exists .envrc.local')"
    [[ "$(use_lines "${envrc}")" == "${expected}" ]] \
        && ok "[${sh_name}] dropping the CLI rewrites the .envrc without 'use git_context'" \
        || { fail "[${sh_name}] the .envrc still has the git CLI line, or is gone"; show; }

    # ── 5. no direnv, no CLI: written without a warning ─────────────────────
    run_driver "${sh}" plain no
    envrc="${WORK}/home/Projects/Acme Ltd/GitHub/.envrc"
    [[ -f "${envrc}" ]] && ! grep -q '^WARN ' "${WORK}/out.log" \
        && ok "[${sh_name}] without direnv, a project without a CLI is written with no warning" \
        || { fail "[${sh_name}] missing .envrc, or a warning without direnv"; show; }
}

run_suite bash
run_suite zsh

# ── 6. use_workbench_context (bash: direnv's evaluator) ─────────────────────
# shellcheck disable=SC2016  # the inner script is single-quoted on purpose
out="$(env -i HOME="${WORK}/home" PATH="${BARE_BIN}" CONTEXT_LIB="${CONTEXT_LIB}" "${BASH}" -c '
    log_status() { echo "STATUS $*"; }
    log_error()  { echo "ERROR $*"; }
    PATH_add()   { :; }
    . "${CONTEXT_LIB}"
    _wb_context_hook_zeta()  { echo "zeta $1 ${WORKBENCH_CONTEXT}"; }
    _wb_context_hook_alpha() { echo "alpha $1"; return 1; }
    use_workbench_context acme
    echo "RC $?"
    use_workbench_context "a b"
    echo "RC $?"
' 2>&1)"
expected="$(printf 'alpha acme\nERROR use workbench_context: _wb_context_hook_alpha failed for '"'"'acme'"'"'\nzeta acme acme\nRC 0')"
[[ "$(printf '%s\n' "${out}" | head -n 4)" == "${expected}" ]] \
    && ok "use_workbench_context runs every hook in name order with the slug, exports WORKBENCH_CONTEXT, and survives a failing hook" \
    || { fail "use_workbench_context hook run wrong"; printf '%s\n' "${out}"; }
grep -q '^ERROR use workbench_context: usage' <<< "$(printf '%s\n' "${out}" | tail -n 2)" \
    && [[ "$(printf '%s\n' "${out}" | tail -n 1)" == "RC 1" ]] \
    && ok "use_workbench_context refuses a slug with a space" \
    || { fail "use_workbench_context accepted 'a b'"; printf '%s\n' "${out}"; }

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
