#!/usr/bin/env bash
# tests/check-hunk.sh — workbench-git, workbench-core D139.
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# Covers hunk as git's difftool (the gitconfig layer's definition and
# `git-use-hunk`), install-hunk (ownership, the verified-archive route and the
# install.sh fallback) and install-lazygit's routes. A temporary HOME,
# GIT_CONFIG_NOSYSTEM=1, stub hunk/curl/pacman binaries on PATH, and core's
# helpers stubbed. Nothing is downloaded or installed. The shell-function
# cases run under bash and, when installed, zsh.
#
# What no test here can show: that lazygit's and hunk's real release assets
# have the names the code looks for (api.github.com was unreachable when this
# was written) — see the UNVERIFIED notes in shell/installers.sh.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the driver snippets and fake scripts are expanded by the shell they
# run in, not this one.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(builtin cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(builtin cd -- "${SCRIPT_DIR}/.." >/dev/null 2>&1 && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"
INSTALLERS_SH="${REPO_ROOT}/shell/installers.sh"
LAYER="${REPO_ROOT}/files/gitconfig"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(builtin cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

# ── fixtures ─────────────────────────────────────────────────────────────────
HOME_DIR="${WORK}/home"
REPO_DIR="${WORK}/repo"
NOREPO_DIR="${WORK}/norepo"
HUNKBIN="${WORK}/hunkbin"      # a hunk on PATH
STUBBIN="${WORK}/stubbin"      # curl, pacman, sysctl stand-ins
mkdir -p "${HUNKBIN}" "${STUBBIN}" "${NOREPO_DIR}"
printf '#!/bin/sh\necho "hunk 0.0.0 (stub)"\n' > "${HUNKBIN}/hunk"
chmod +x "${HUNKBIN}/hunk"

# curl: serves FAKE_API_JSON for the GitHub API, fails anything else, and
# records every call.
cat > "${STUBBIN}/curl" <<'STUB'
#!/bin/sh
echo "curl $*" >> "${CURL_LOG:-/dev/null}"
case "$*" in
    *api.github.com*) [ -n "${FAKE_API_JSON:-}" ] && cat "${FAKE_API_JSON}" && exit 0 ;;
esac
exit 22
STUB
# pacman: -Si succeeds when PACMAN_HAS_LAZYGIT=1; everything is logged.
cat > "${STUBBIN}/pacman" <<'STUB'
#!/bin/sh
echo "pacman $*" >> "${CALLS_LOG:-/dev/null}"
case "$1" in
    -Si) [ "${PACMAN_HAS_LAZYGIT:-0}" = "1" ] && exit 0; exit 1 ;;
esac
exit 0
STUB
chmod +x "${STUBBIN}/curl" "${STUBBIN}/pacman"

# A release archive shaped as upstream's: one hunkdiff-linux-x64/ folder
# holding hunk, skills/ and metadata.json.
ARCHIVE_SRC="${WORK}/archive-src/hunkdiff-linux-x64"
mkdir -p "${ARCHIVE_SRC}/skills/hunk-review"
printf '#!/bin/sh\necho "hunk 9.9.9 (archive)"\n' > "${ARCHIVE_SRC}/hunk"
chmod +x "${ARCHIVE_SRC}/hunk"
echo "skill" > "${ARCHIVE_SRC}/skills/hunk-review/SKILL.md"
echo '{"packageName":"hunkdiff-linux-x64"}' > "${ARCHIVE_SRC}/metadata.json"
tar -czf "${WORK}/hunkdiff-linux-x64.tar.gz" -C "${WORK}/archive-src" hunkdiff-linux-x64

# upstream's install.sh, as far as the installer cares: records how it was
# called, then installs a hunk where upstream would.
cat > "${WORK}/fake-install.sh" <<'FAKE'
#!/bin/sh
{
    echo "args=$#"
    echo "no_modify=${HUNK_NO_MODIFY_PATH:-}"
    echo "install_dir=${HUNK_INSTALL_DIR:-}"
    echo "allow=${HUNK_ALLOW_CONFLICTING_INSTALLS:-}"
} > "${SCRIPT_LOG}"
mkdir -p "${HOME}/.hunk/bin"
printf '#!/bin/sh\necho "hunk 1.2.3 (script)"\n' > "${HOME}/.hunk/bin/hunk"
chmod +x "${HOME}/.hunk/bin/hunk"
FAKE

# Release JSON as the GitHub API serves it: "digest" before
# "browser_download_url" inside each asset.
cat > "${WORK}/api-with-digest.json" <<'JSON'
{"tag_name":"v9.9.9","assets":[
{"name":"SHA256SUMS","digest":"sha256:0000000000000000000000000000000000000000000000000000000000000001","browser_download_url":"https://example.invalid/dl/SHA256SUMS"},
{"name":"hunkdiff-linux-x64.tar.gz","digest":"sha256:1111111111111111111111111111111111111111111111111111111111111111","browser_download_url":"https://example.invalid/dl/hunkdiff-linux-x64.tar.gz"}
]}
JSON
cat > "${WORK}/api-no-digest.json" <<'JSON'
{"tag_name":"v9.9.9","assets":[
{"name":"hunkdiff-linux-x64.tar.gz","digest":null,"browser_download_url":"https://example.invalid/dl/hunkdiff-linux-x64.tar.gz"}
]}
JSON
printf 'processor\t: 0\nflags\t\t: fpu sse sse4_1 sse4_2 avx\n' > "${WORK}/cpuinfo-sse42"
printf 'processor\t: 0\nflags\t\t: fpu sse sse4_1 avx\n' > "${WORK}/cpuinfo-nosse42"

# Driver, sourced by whichever shell is under test: core's helpers stubbed,
# the file under test sourced, then the snippet in "$1" run.
cat > "${WORK}/driver.sh" <<'DRIVER'
# Like core's: to stderr, so a log line inside $(...) is not captured.
log_info()  { echo "INFO $*" >&2; }
log_warn()  { echo "WARN $*" >&2; }
log_error() { echo "ERROR $*" >&2; }
log_debug() { :; }
workbench_alias_define()   { :; }
_wb_alias_availability()   { :; }
_wb_declare_availability() { :; }
_wb_availability_needs()   { :; }
_wb_prompt_hook_registered() { return 1; }
_wb_layers_settle() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
get-elevation-command() { echo ""; }
_wb_have_tty() { [ "${TTY_RC:-1}" -eq 0 ]; }
_read_prompt() { eval "$2=\${PROMPT_ANSWER:-}"; }
_git_brew_missing() { echo "BREW_MISSING"; }
# Copies of workbench-core's lib/core/installers-common.sh helpers, so the
# asset-matching and digest logic under test is the real thing.
_wb_gh_release_asset_url() {
    printf '%s' "$1" \
        | grep -Eo '"browser_download_url": *"[^"]+"' \
        | sed -E 's/.*"(https[^"]+)"/\1/' \
        | grep -E "$2" \
        | head -1
}
_wb_gh_asset_digest() {
    printf '%s' "$1" \
        | grep -oE '"(digest|browser_download_url)"[[:space:]]*:[[:space:]]*("[^"]*"|null)' \
        | sed -E 's/^"(digest|browser_download_url)"[[:space:]]*:[[:space:]]*"?([^"]*)"?$/\1 \2/' \
        | awk -v want="$2" '
            $1 == "digest" { last_digest = $2; next }
            $1 == "browser_download_url" {
                if ($2 == want) { print last_digest; exit }
                last_digest = ""
            }
          ' \
        | sed -n 's/^sha256://p'
}
# Fetch = copy the fixture archive; the digest is not recomputed here (core
# tests that), but a call is recorded.
_wb_fetch_verified() { echo "fetch $1 $3" >> "${CALLS_LOG}"; cp "${ARCHIVE_TGZ}" "$2"; }
_download_file_robust() { echo "download $1" >> "${CALLS_LOG}"; cp "${FAKE_INSTALL_SCRIPT}" "$2"; }
# shellcheck disable=SC1090
. "${SOURCE_UNDER_TEST}"
eval "$1"
DRIVER

# run <shell> <source-file> <snippet> [VAR=value ...]
# A fresh HOME and a fresh repo per run; output in ${WORK}/out.log. The
# VAR=value arguments go into the environment of the shell under test, except
# two that steer this harness: RUN_PATH_PREFIX (directories put first on
# PATH, with a trailing colon) and RUN_CWD (the working directory, a fresh
# repo by default).
run() {
    local sh="$1" src="$2" snippet="$3" arg prefix="" cwd="${REPO_DIR}"
    local -a extra=()
    shift 3
    for arg in "$@"; do
        case "${arg}" in
            RUN_PATH_PREFIX=*) prefix="${arg#RUN_PATH_PREFIX=}" ;;
            RUN_CWD=*)         cwd="${arg#RUN_CWD=}" ;;
            *)                 extra+=("${arg}") ;;
        esac
    done
    rm -rf "${HOME_DIR}" "${REPO_DIR}"
    mkdir -p "${HOME_DIR}/.local/bin" "${REPO_DIR}"
    : > "${WORK}/calls.log"
    : > "${WORK}/curl.log"
    rm -f "${WORK}/script.log"
    git init -q "${REPO_DIR}"
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell, deliberately unexpanded
    (builtin cd "${cwd}" && env -i HOME="${HOME_DIR}" \
        PATH="${prefix}${STUBBIN}:${HOME_DIR}/.local/bin:/usr/bin:/bin:/usr/local/bin" \
        GIT_CONFIG_NOSYSTEM=1 SOURCE_UNDER_TEST="${src}" CALLS_LOG="${WORK}/calls.log" \
        CURL_LOG="${WORK}/curl.log" SCRIPT_LOG="${WORK}/script.log" \
        ARCHIVE_TGZ="${WORK}/hunkdiff-linux-x64.tar.gz" \
        FAKE_INSTALL_SCRIPT="${WORK}/fake-install.sh" \
        WORKBENCH_OS=Linux WORKBENCH_ARCH=x86_64 WORKBENCH_DISTRO=debian \
        _GIT_HUNK_CPUINFO="${WORK}/cpuinfo-sse42" \
        ${extra[@]+"${extra[@]}"} \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${snippet}") >"${WORK}/out.log" 2>&1
}
out() { cat "${WORK}/out.log"; }
gitcfg() { git config --file "${HOME_DIR}/.gitconfig" "$@" 2>/dev/null; }

# ── 1. the layer's definition ────────────────────────────────────────────────
got="$(GIT_CONFIG_NOSYSTEM=1 git config -f "${LAYER}" --get difftool.hunk.cmd 2>&1)"
want='hunk difftool "$LOCAL" "$REMOTE" "$MERGED"'
[[ "${got}" == "${want}" ]] \
    && ok "files/gitconfig: difftool.hunk.cmd reads back exactly: ${want}" \
    || fail "files/gitconfig: difftool.hunk.cmd is '${got}', want '${want}'"
[[ -z "$(GIT_CONFIG_NOSYSTEM=1 git config -f "${LAYER}" --get diff.tool 2>/dev/null)" ]] \
    && ok "files/gitconfig: defines the tool but does not select it (no diff.tool)" \
    || fail "files/gitconfig: sets diff.tool — it must only define difftool.hunk"

for sh in bash zsh; do
    if ! command -v "${sh}" &>/dev/null; then
        echo "SKIP: ${sh} not installed"
        continue
    fi

    # ── git-use-hunk ─────────────────────────────────────────────────────────
    # 2. In a repo: on, status, off.
    run "${sh}" "${GIT_SH}" 'git-use-hunk; echo "rc=$?"; git config --local --get diff.tool; git-use-hunk --status; git-use-hunk --off; echo "rc=$?"; echo "after-off=[$(git config --local --get diff.tool)]"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    o="$(out)"
    if grep -q '^rc=0$' <<<"${o}" && grep -qx 'hunk' <<<"${o}" \
        && grep -q 'diff.tool = hunk  (set in file:.*\.git/config)' <<<"${o}" \
        && grep -q 'after-off=\[\]' <<<"${o}"; then
        ok "${sh}: git-use-hunk sets the repo's diff.tool; --status names .git/config; --off removes it"
    else
        fail "${sh}: local on/status/off"; echo "${o}"
    fi

    # 3. Global with a previous value, then back.
    run "${sh}" "${GIT_SH}" 'git config --global diff.tool vimdiff; git-use-hunk --global; echo "rc=$?"; echo "tool=$(git config --global --get diff.tool) prev=$(git config --global --get workbench.previousDiffTool)"; git-use-hunk --global --off; echo "rc=$?"; echo "tool=$(git config --global --get diff.tool) prev=[$(git config --global --get workbench.previousDiffTool)]"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    o="$(out)"
    if grep -q '^tool=hunk prev=vimdiff$' <<<"${o}" && grep -q '^tool=vimdiff prev=\[\]$' <<<"${o}" \
        && [[ "$(grep -c '^rc=0$' <<<"${o}")" -eq 2 ]]; then
        ok "${sh}: --global keeps the previous diff.tool; --global --off puts it back and removes the key"
    else
        fail "${sh}: global with a previous value"; echo "${o}"
    fi

    # 4. Global with nothing before: --off leaves diff.tool unset, no stored value.
    run "${sh}" "${GIT_SH}" 'git-use-hunk --global; echo "prev=[$(git config --global --get workbench.previousDiffTool)]"; git-use-hunk --global --off; echo "tool=[$(git config --global --get diff.tool)]"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    o="$(out)"
    if grep -q '^prev=\[\]$' <<<"${o}" && grep -q '^tool=\[\]$' <<<"${o}"; then
        ok "${sh}: with no previous diff.tool, --global --off leaves it unset and stores nothing"
    else
        fail "${sh}: global with no previous value"; echo "${o}"
    fi

    # 5. Twice: the stored previous value is not overwritten by hunk itself.
    run "${sh}" "${GIT_SH}" 'git config --global diff.tool vimdiff; git-use-hunk --global; git-use-hunk --global; git-use-hunk --global --off; echo "tool=$(git config --global --get diff.tool)"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    grep -q '^tool=vimdiff$' "${WORK}/out.log" \
        && ok "${sh}: --global twice, then --off, still restores the original tool" \
        || { fail "${sh}: --global twice loses the previous tool"; out; }

    # 6. --off leaves a diff.tool that is not hunk alone (global and local).
    run "${sh}" "${GIT_SH}" 'git config --global diff.tool vimdiff; git-use-hunk --global --off; echo "g=$(git config --global --get diff.tool)"; git config --local diff.tool meld; git-use-hunk --off; echo "l=$(git config --local --get diff.tool)"'
    if grep -q '^g=vimdiff$' "${WORK}/out.log" && grep -q '^l=meld$' "${WORK}/out.log"; then
        ok "${sh}: --off never removes a diff.tool that is not hunk, and works without hunk installed"
    else
        fail "${sh}: --off touched a diff.tool that is not hunk"; out
    fi

    # 7. The definition: written when no layer defines it, not when it does.
    run "${sh}" "${GIT_SH}" 'git-use-hunk --global; echo "cmd=$(git config --global --get difftool.hunk.cmd)"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    if grep -qxF "cmd=${want}" "${WORK}/out.log"; then
        ok "${sh}: with no layer, --global also writes difftool.hunk.cmd, the same value as the layer's"
    else
        fail "${sh}: --global did not write the difftool definition"; out
    fi
    run "${sh}" "${GIT_SH}" 'printf "[include]\n\tpath = %s\n" "${LAYER_FILE}" > "${HOME}/.gitconfig"; git-use-hunk --global; echo "own=[$(git config --global --get difftool.hunk.cmd)]"; echo "seen=$(git config --global --includes --get difftool.hunk.cmd)"; echo "tool=$(git config --global --get diff.tool)"' \
        RUN_PATH_PREFIX="${HUNKBIN}:" LAYER_FILE="${LAYER}"
    if grep -q '^own=\[\]$' "${WORK}/out.log" && grep -q '^tool=hunk$' "${WORK}/out.log"; then
        ok "${sh}: with the layer included, --global sets diff.tool and does not copy the definition into ~/.gitconfig"
    else
        fail "${sh}: --global wrote the definition although the layer has it"; out
    fi
    run "${sh}" "${GIT_SH}" 'git-use-hunk; echo "cmd=$(git config --local --get difftool.hunk.cmd)"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    grep -qxF "cmd=${want}" "${WORK}/out.log" \
        && ok "${sh}: with no layer, the local mode writes difftool.hunk.cmd into the repo" \
        || { fail "${sh}: local mode did not write the difftool definition"; out; }

    # 8. Refusals.
    run "${sh}" "${GIT_SH}" 'git-use-hunk; echo "rc=$?"; git-use-hunk --global; echo "rc=$?"; echo "local=[$(git config --local --get diff.tool)] global=[$(git config --global --get diff.tool)]"'
    if [[ "$(grep -c '^rc=1$' "${WORK}/out.log")" -eq 2 ]] \
        && grep -q "hunk isn't installed — wb tools install hunk" "${WORK}/out.log" \
        && grep -q 'local=\[\] global=\[\]' "${WORK}/out.log"; then
        ok "${sh}: without hunk on PATH, git-use-hunk and --global return 1 and write nothing"
    else
        fail "${sh}: no-hunk refusal"; out
    fi
    run "${sh}" "${GIT_SH}" 'git-use-hunk; echo "rc=$?"; git-use-hunk --off; echo "rc=$?"' \
        RUN_PATH_PREFIX="${HUNKBIN}:" RUN_CWD="${NOREPO_DIR}"
    [[ "$(grep -c '^rc=1$' "${WORK}/out.log")" -eq 2 ]] \
        && ok "${sh}: outside a work tree, the local modes return 1" \
        || { fail "${sh}: local mode outside a repo"; out; }
    run "${sh}" "${GIT_SH}" 'git-use-hunk --bogus; echo "rc=$?"; git-use-hunk --status --off; echo "rc=$?"; git-use-hunk extra; echo "rc=$?"' \
        RUN_PATH_PREFIX="${HUNKBIN}:"
    [[ "$(grep -c '^rc=2$' "${WORK}/out.log")" -eq 3 ]] \
        && ok "${sh}: an unknown option, --status with another option, or a stray argument returns 2 with the usage" \
        || { fail "${sh}: usage errors"; out; }

    # ── install-hunk ─────────────────────────────────────────────────────────
    # 9. A hunk that is not ours: nothing downloaded, nothing installed, rc 0.
    run "${sh}" "${INSTALLERS_SH}" 'install-hunk; echo "rc=$?"' \
        RUN_PATH_PREFIX="${HUNKBIN}:" FAKE_API_JSON="${WORK}/api-with-digest.json"
    if grep -q '^rc=0$' "${WORK}/out.log" && [[ ! -s "${WORK}/curl.log" ]] && [[ ! -s "${WORK}/calls.log" ]] \
        && [[ ! -e "${HOME_DIR}/.hunk" ]] && [[ ! -e "${HOME_DIR}/.local/bin/hunk" ]] \
        && grep -q 'hunk is already installed (.*hunkbin/hunk) — leaving it' "${WORK}/out.log"; then
        ok "${sh}: install-hunk leaves a foreign hunk alone: returns 0, no curl, no download, nothing written"
    else
        fail "${sh}: install-hunk touched a foreign hunk"; out; cat "${WORK}/curl.log"
    fi
    # ... and still offers the difftool: without a terminal, it says how.
    grep -q "git-use-hunk --global" "${WORK}/out.log" \
        && ok "${sh}: ... and, without a terminal, prints how to use hunk for git difftool" \
        || { fail "${sh}: no difftool hint for a foreign hunk"; out; }
    # With a terminal and a yes: global diff.tool becomes hunk.
    run "${sh}" "${INSTALLERS_SH}" 'git config --global diff.tool vimdiff; install-hunk; echo "tool=$(git config --global --get diff.tool) prev=$(git config --global --get workbench.previousDiffTool)"' \
        RUN_PATH_PREFIX="${HUNKBIN}:" TTY_RC=0 PROMPT_ANSWER=y
    grep -q '^tool=hunk prev=vimdiff$' "${WORK}/out.log" \
        && ok "${sh}: answering yes to the difftool offer sets global diff.tool=hunk and keeps the old value" \
        || { fail "${sh}: difftool offer, yes"; out; }
    run "${sh}" "${INSTALLERS_SH}" 'install-hunk; echo "tool=[$(git config --global --get diff.tool)]"' \
        RUN_PATH_PREFIX="${HUNKBIN}:" TTY_RC=0 PROMPT_ANSWER=n
    if grep -q '^tool=\[\]$' "${WORK}/out.log" && grep -q "git-use-hunk --global" "${WORK}/out.log"; then
        ok "${sh}: answering no leaves diff.tool alone and prints how to switch later"
    else
        fail "${sh}: difftool offer, no"; out
    fi
    run "${sh}" "${INSTALLERS_SH}" 'git config --global diff.tool hunk; install-hunk' RUN_PATH_PREFIX="${HUNKBIN}:" TTY_RC=0 PROMPT_ANSWER=y
    ! grep -q 'git-use-hunk' "${WORK}/out.log" \
        && ok "${sh}: with diff.tool already hunk, the offer says nothing" \
        || { fail "${sh}: offer shown although diff.tool is already hunk"; out; }

    # 10. The verified archive route.
    run "${sh}" "${INSTALLERS_SH}" 'printf "# mine\n" > "${HOME}/.bashrc"; printf "# mine\n" > "${HOME}/.zshrc"; install-hunk; echo "rc=$?"; echo "foreign=$(_git_hunk_foreign_on_path && echo yes || echo no)"; hunk --version; echo "rcfiles=$(cat "${HOME}/.bashrc" "${HOME}/.zshrc" | tr "\n" " ")"' \
        FAKE_API_JSON="${WORK}/api-with-digest.json"
    if grep -q '^rc=0$' "${WORK}/out.log" && grep -qx 'rcfiles=# mine # mine ' "${WORK}/out.log" \
        && [[ -x "${HOME_DIR}/.hunk/bin/hunk" && -f "${HOME_DIR}/.hunk/skills/hunk-review/SKILL.md" && -f "${HOME_DIR}/.hunk/metadata.json" ]] \
        && [[ "$(readlink "${HOME_DIR}/.local/bin/hunk")" == "${HOME_DIR}/.hunk/bin/hunk" ]] \
        && grep -q '^foreign=no$' "${WORK}/out.log" && grep -q 'hunk 9.9.9 (archive)' "${WORK}/out.log" \
        && grep -q "fetch https://example.invalid/dl/hunkdiff-linux-x64.tar.gz 1111111111111111111111111111111111111111111111111111111111111111" "${WORK}/calls.log" \
        && ! grep -q '^download' "${WORK}/calls.log"; then
        ok "${sh}: install-hunk lays the verified archive out as ~/.hunk/{bin/hunk,skills,metadata.json}, links ~/.local/bin/hunk, owns the result and leaves .bashrc/.zshrc alone"
    else
        fail "${sh}: install-hunk verified archive route"; out; cat "${WORK}/calls.log"; find "${HOME_DIR}/.hunk" 2>&1 | head -20
    fi
    # Run again as an upgrade: still fine, the old skills tree is replaced.
    run "${sh}" "${INSTALLERS_SH}" 'mkdir -p "${HOME}/.hunk/skills/old" "${HOME}/.hunk/bin"; install-hunk; echo "rc=$?"; install-hunk; echo "rc=$?"' \
        FAKE_API_JSON="${WORK}/api-with-digest.json"
    if [[ "$(grep -c '^rc=0$' "${WORK}/out.log")" -eq 2 ]] && [[ ! -e "${HOME_DIR}/.hunk/skills/old" ]] \
        && [[ -f "${HOME_DIR}/.hunk/skills/hunk-review/SKILL.md" ]] && [[ ! -e "${HOME_DIR}/.hunk/skills.old" ]]; then
        ok "${sh}: install-hunk run again (the upgrade) succeeds and replaces the skills tree"
    else
        fail "${sh}: install-hunk upgrade"; out
    fi

    # 11. No published digest: the fallback is upstream's script, run safely.
    run "${sh}" "${INSTALLERS_SH}" 'install-hunk; echo "rc=$?"' \
        FAKE_API_JSON="${WORK}/api-no-digest.json" HUNK_INSTALL_DIR=/elsewhere HUNK_ALLOW_CONFLICTING_INSTALLS=1
    if grep -q '^rc=0$' "${WORK}/out.log" \
        && grep -qx 'args=0' "${WORK}/script.log" && grep -qx 'no_modify=1' "${WORK}/script.log" \
        && grep -qx 'install_dir=' "${WORK}/script.log" && grep -qx 'allow=' "${WORK}/script.log" \
        && grep -q 'download https://hunk.dev/install.sh' "${WORK}/calls.log" \
        && [[ "$(readlink "${HOME_DIR}/.local/bin/hunk")" == "${HOME_DIR}/.hunk/bin/hunk" ]] \
        && grep -q "install.sh" "${WORK}/out.log"; then
        ok "${sh}: with no published digest, install-hunk runs hunk.dev/install.sh with HUNK_NO_MODIFY_PATH=1, no arguments, no --force, no inherited HUNK_INSTALL_DIR/ALLOW, then links it"
    else
        fail "${sh}: install.sh fallback"; out; cat "${WORK}/script.log" 2>&1; cat "${WORK}/calls.log"
    fi
    run "${sh}" "${INSTALLERS_SH}" 'install-hunk; echo "rc=$?"' FAKE_API_JSON="${WORK}/missing.json"
    if grep -q '^rc=0$' "${WORK}/out.log" && grep -qx 'no_modify=1' "${WORK}/script.log"; then
        ok "${sh}: a failed GitHub API request also falls back to the install script"
    else
        fail "${sh}: API failure fallback"; out
    fi

    # 12. Refusals before anything is fetched.
    run "${sh}" "${INSTALLERS_SH}" 'install-hunk; echo "rc=$?"' \
        FAKE_API_JSON="${WORK}/api-with-digest.json" _GIT_HUNK_CPUINFO="${WORK}/cpuinfo-nosse42"
    if grep -q '^rc=1$' "${WORK}/out.log" && grep -q 'SSE4.2' "${WORK}/out.log" \
        && [[ ! -s "${WORK}/curl.log" && ! -e "${HOME_DIR}/.hunk" ]]; then
        ok "${sh}: on a Linux x86-64 CPU without SSE4.2, install-hunk refuses before downloading anything"
    else
        fail "${sh}: SSE4.2 refusal"; out
    fi
    # A ~/.local/bin/hunk that is not our link: on PATH it is a foreign hunk
    # (left alone, step 2); with ~/.local/bin off PATH, the install refuses to
    # link over it rather than replace it.
    run "${sh}" "${INSTALLERS_SH}" 'printf "mine\n" > "${HOME}/.local/bin/hunk"; PATH=/usr/bin:/bin; install-hunk; echo "rc=$?"; echo "kept=$(cat "${HOME}/.local/bin/hunk")"' \
        FAKE_API_JSON="${WORK}/api-with-digest.json"
    if grep -q '^rc=1$' "${WORK}/out.log" && grep -q '^kept=mine$' "${WORK}/out.log" && [[ ! -s "${WORK}/curl.log" ]] \
        && grep -q 'is not a link into ~/.hunk' "${WORK}/out.log"; then
        ok "${sh}: a ~/.local/bin/hunk that is not our link is never replaced, even off PATH (refused before any download)"
    else
        fail "${sh}: install-hunk replaced someone's ~/.local/bin/hunk"; out
    fi
    run "${sh}" "${INSTALLERS_SH}" 'printf "#!/bin/sh\necho mine\n" > "${HOME}/.local/bin/hunk"; chmod +x "${HOME}/.local/bin/hunk"; install-hunk; echo "rc=$?"; echo "kept=$("${HOME}/.local/bin/hunk")"' \
        FAKE_API_JSON="${WORK}/api-with-digest.json"
    if grep -q '^rc=0$' "${WORK}/out.log" && grep -q '^kept=mine$' "${WORK}/out.log" && [[ ! -s "${WORK}/curl.log" ]]; then
        ok "${sh}: an executable ~/.local/bin/hunk that is not our link counts as a foreign hunk and is left alone"
    else
        fail "${sh}: install-hunk handled a foreign ~/.local/bin/hunk wrongly"; out
    fi
    run "${sh}" "${INSTALLERS_SH}" 'echo "arm=$(WORKBENCH_ARCH=aarch64 _git_hunk_package_name)"; echo "mac=$(WORKBENCH_OS=Mac WORKBENCH_ARCH=arm64 _git_hunk_package_name)"; WORKBENCH_ARCH=riscv64 _git_hunk_package_name; echo "rc=$?"'
    if grep -q '^arm=hunkdiff-linux-arm64$' "${WORK}/out.log" && grep -q '^mac=hunkdiff-darwin-arm64$' "${WORK}/out.log" \
        && grep -q '^rc=1$' "${WORK}/out.log"; then
        ok "${sh}: _git_hunk_package_name maps linux/darwin and x64/arm64, and rejects other CPUs"
    else
        fail "${sh}: hunk package names"; out
    fi

    # ── install-lazygit ──────────────────────────────────────────────────────
    # 13. Definitions.
    run "${sh}" "${INSTALLERS_SH}" 'for f in install-lazygit installed-lazygit install-hunk installed-hunk; do type "$f" >/dev/null 2>&1 && echo "def $f"; done'
    [[ "$(grep -c '^def ' "${WORK}/out.log")" -eq 4 ]] \
        && ok "${sh}: install-lazygit, installed-lazygit, install-hunk and installed-hunk are defined" \
        || { fail "${sh}: installer functions missing"; out; }

    # 14. Ownership: a lazygit that is not ours is left alone, on every route.
    mkdir -p "${WORK}/foreign"
    printf '#!/bin/sh\necho lazygit foreign\n' > "${WORK}/foreign/lazygit"
    chmod +x "${WORK}/foreign/lazygit"
    run "${sh}" "${INSTALLERS_SH}" 'install-lazygit; echo "rc=$?"' \
        RUN_PATH_PREFIX="${WORK}/foreign:" FAKE_API_JSON="${WORK}/api-with-digest.json"
    if grep -q '^rc=0$' "${WORK}/out.log" && [[ ! -s "${WORK}/curl.log" && ! -s "${WORK}/calls.log" ]] \
        && grep -q 'lazygit is already installed (.*foreign/lazygit) — leaving it; workbench installs only its own copy' "${WORK}/out.log"; then
        ok "${sh}: install-lazygit leaves a lazygit that is not workbench's alone (binary route): no curl, rc 0"
    else
        fail "${sh}: install-lazygit touched a foreign lazygit"; out
    fi
    run "${sh}" "${INSTALLERS_SH}" 'WORKBENCH_DISTRO=arch; install-lazygit; echo "rc=$?"' \
        RUN_PATH_PREFIX="${WORK}/foreign:" PACMAN_HAS_LAZYGIT=1
    if grep -q '^rc=0$' "${WORK}/out.log" && ! grep -q '^pacman -S --needed' "${WORK}/calls.log"; then
        ok "${sh}: ... and /home-style copies are foreign on the pacman route too (only /usr/bin is ours)"
    else
        fail "${sh}: pacman route foreign check"; out; cat "${WORK}/calls.log"
    fi
    # Ours on the binary route: ~/.local/bin/lazygit is refreshed, not skipped.
    run "${sh}" "${INSTALLERS_SH}" 'printf "#!/bin/sh\necho old\n" > "${HOME}/.local/bin/lazygit"; chmod +x "${HOME}/.local/bin/lazygit"; _git_tool_is_foreign lazygit binary && echo foreign || echo ours'
    grep -qx 'ours' "${WORK}/out.log" \
        && ok "${sh}: ~/.local/bin/lazygit counts as workbench's own on the binary route" \
        || { fail "${sh}: own copy treated as foreign"; out; }

    # 15. Routes.
    run "${sh}" "${INSTALLERS_SH}" 'echo "debian=$(_git_lazygit_route)"; echo "fedora=$(WORKBENCH_DISTRO=rhel _git_lazygit_route)"; echo "suse=$(WORKBENCH_DISTRO=suse _git_lazygit_route)"; echo "mac=$(WORKBENCH_OS=Mac _git_lazygit_route)"; echo "arch=$(WORKBENCH_DISTRO=arch _git_lazygit_route)"' \
        PACMAN_HAS_LAZYGIT=1
    if grep -qx 'debian=binary' "${WORK}/out.log" && grep -qx 'fedora=binary' "${WORK}/out.log" \
        && grep -qx 'suse=binary' "${WORK}/out.log" && grep -qx 'mac=brew' "${WORK}/out.log" \
        && grep -qx 'arch=pacman' "${WORK}/out.log"; then
        ok "${sh}: lazygit routes: binary on Debian/Fedora/SUSE, brew on macOS, pacman on Arch"
    else
        fail "${sh}: lazygit routes"; out
    fi
    run "${sh}" "${INSTALLERS_SH}" 'echo "arch-nopkg=$(WORKBENCH_DISTRO=arch _git_lazygit_route)"' PACMAN_HAS_LAZYGIT=0
    grep -qx 'arch-nopkg=binary' "${WORK}/out.log" \
        && ok "${sh}: Arch falls back to the binary route when pacman has no lazygit" \
        || { fail "${sh}: Arch fallback route"; out; }
    run "${sh}" "${INSTALLERS_SH}" 'WORKBENCH_DISTRO=arch; install-lazygit; echo "rc=$?"' PACMAN_HAS_LAZYGIT=1
    grep -qx 'pacman -S --needed --noconfirm lazygit' "${WORK}/calls.log" \
        && ok "${sh}: the Arch route runs 'pacman -S --needed --noconfirm lazygit'" \
        || { fail "${sh}: Arch pacman command"; out; cat "${WORK}/calls.log"; }

    # 16. The release-asset regex picks the tarball for this CPU, nothing else.
    run "${sh}" "${INSTALLERS_SH}" 'json="{\"assets\":[{\"browser_download_url\":\"https://x/lazygit_0.44.1_checksums.txt\"},{\"browser_download_url\":\"https://x/lazygit_0.44.1_Darwin_x86_64.tar.gz\"},{\"browser_download_url\":\"https://x/lazygit_0.44.1_linux_arm64.tar.gz\"},{\"browser_download_url\":\"https://x/lazygit_0.44.1_linux_x86_64.tar.gz\"},{\"browser_download_url\":\"https://x/lazygit_0.44.1_linux_x86_64.tar.gz.sig\"}]}"; echo "x86=$(_wb_gh_release_asset_url "${json}" "$(_git_lazygit_asset_regex)")"; echo "arm=$(_wb_gh_release_asset_url "${json}" "$(WORKBENCH_ARCH=aarch64 _git_lazygit_asset_regex)")"'
    if grep -qx 'x86=https://x/lazygit_0.44.1_linux_x86_64.tar.gz' "${WORK}/out.log" \
        && grep -qx 'arm=https://x/lazygit_0.44.1_linux_arm64.tar.gz' "${WORK}/out.log"; then
        ok "${sh}: the lazygit asset regex matches only the Linux tarball for this CPU (lowercase, as lazygit's goreleaser template names it)"
    else
        fail "${sh}: lazygit asset regex"; out
    fi

    # 16b. Releases before the template dropped the capital still match.
    run "${sh}" "${INSTALLERS_SH}" 'json="{\"assets\":[{\"browser_download_url\":\"https://x/lazygit_0.40.2_Linux_x86_64.tar.gz\"}]}"; echo "old=$(_wb_gh_release_asset_url "${json}" "$(_git_lazygit_asset_regex)")"'
    if grep -qx 'old=https://x/lazygit_0.40.2_Linux_x86_64.tar.gz' "${WORK}/out.log"; then
        ok "${sh}: the lazygit asset regex also matches the older capitalised name"
    else
        fail "${sh}: lazygit asset regex, capitalised name"; out
    fi

    # 16c. A missing tar is named before anything is downloaded. PATH is cut
    #      down to the stub directory plus basename, which has no tar.
    run "${sh}" "${INSTALLERS_SH}" 'd="${HOME}/notar"; mkdir -p "${d}"; ln -sf "$(command -v basename)" "${d}/basename"; PATH="${d}:$(dirname "$(command -v curl)")"; curl() { echo "{}"; }; _wb_gh_release_asset_url() { echo "https://x/lazygit_0.44.1_linux_x86_64.tar.gz"; }; _wb_gh_asset_digest() { echo 0000000000000000000000000000000000000000000000000000000000000000; }; _wb_fetch_verified() { echo FETCHED; }; _git_gh_binary_install jesseduffield/lazygit x lazygit; echo "rc=$?"'
    if grep -q 'lazygit: tar is required to unpack lazygit_0.44.1_linux_x86_64.tar.gz' "${WORK}/out.log" \
        && grep -qx 'rc=1' "${WORK}/out.log" && ! grep -q FETCHED "${WORK}/out.log"; then
        ok "${sh}: no tar on PATH: the binary helper names tar before downloading"
    else
        fail "${sh}: binary helper without tar"; out
    fi

    # ── git.sh ───────────────────────────────────────────────────────────────
    # 17. `lg` is defined only with lazygit present.
    run "${sh}" "${GIT_SH}" 'workbench_alias_define() { echo "alias $1"; }; . "${SOURCE_UNDER_TEST}"' RUN_PATH_PREFIX="${WORK}/foreign:"
    with="$(grep -c '^alias lg$' "${WORK}/out.log")"
    run "${sh}" "${GIT_SH}" 'workbench_alias_define() { echo "alias $1"; }; . "${SOURCE_UNDER_TEST}"'
    without="$(grep -c '^alias lg$' "${WORK}/out.log")"
    [[ "${with}" -eq 1 && "${without}" -eq 0 ]] \
        && ok "${sh}: the lg alias is defined when lazygit is on PATH and not otherwise" \
        || fail "${sh}: lg alias (with=${with} without=${without})"
done

# ── the repo-wide guard ──────────────────────────────────────────────────────
if bash "${SCRIPT_DIR}/check-no-bare-cd.sh" >"${WORK}/bare-cd.log" 2>&1; then
    ok "tests/check-no-bare-cd.sh passes with the new code"
else
    fail "tests/check-no-bare-cd.sh fails:"; cat "${WORK}/bare-cd.log"
fi

echo
echo "==============================="
echo "Checks run: ${check_no}"
echo "Failed:     ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
