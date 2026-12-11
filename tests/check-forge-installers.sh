#!/usr/bin/env bash
# tests/check-forge-installers.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# install-gt and install-fj (workbench-core D153): which asset each distro
# gets, that every gt download is checked against the release's checksums.txt,
# that a different tool of the same name stops the install (Graphite's gt,
# unrelated fj binaries), and that fj's release binary, for which upstream
# publishes no checksums, is only fetched after the user is told and agrees.
# curl serves trimmed real releases/latest responses from tests/fixtures/;
# every package manager, brew, the elevation helper and core's download
# helpers are stubs that log their arguments. Nothing is installed and
# nothing touches the network. Runs under bash and, when installed, zsh.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# shellcheck disable=SC2015
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC="${REPO_ROOT}/shell/installers.sh"
FIXTURES="${SCRIPT_DIR}/fixtures"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK:?}"' EXIT

# A tarball with an executable `fj` in it, for the stubbed download.
mkdir -p "${WORK}/tarsrc"
printf '#!/bin/sh\necho fake fj\n' > "${WORK}/tarsrc/fj"
chmod +x "${WORK}/tarsrc/fj"
tar -czf "${WORK}/fj.tar.gz" -C "${WORK}/tarsrc" fj

# gt's release without its checksums.txt asset (the asset's URL renamed).
sed 's#/checksums\.txt"#/checksums.removed"#' "${FIXTURES}/gitea-cli-latest.json" > "${WORK}/gitea-cli-no-sums.json"

# Driver, run by the shell under test. Configured through the environment:
#   FUNC DISTRO ARCH OS PM GLIBC BREW(yes|no) TERMINAL(yes|no) ANSWER POLICY
#   PACMAN_SI_RC FIXTURE FJ_TARBALL CALLS_LOG SRC
# Every stubbed command appends "<command> <args>" to calls.log.
cat > "${WORK}/driver.sh" <<'DRIVER'
log_info()  { echo "INFO $*"; }
log_warn()  { echo "WARN $*"; }
log_error() { echo "ERROR $*"; }
get-elevation-command() { echo stubsudo; }
stubsudo() { "$@"; }
detect-package-manager() { return 0; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
dnf()     { echo "dnf $*"     >> "${CALLS_LOG}"; }
yum()     { echo "yum $*"     >> "${CALLS_LOG}"; }
zypper()  { echo "zypper $*"  >> "${CALLS_LOG}"; }
apt-get() { echo "apt-get $*" >> "${CALLS_LOG}"; }
pacman()  { echo "pacman $*"  >> "${CALLS_LOG}"; [[ "$1" == "-Si" ]] && return "${PACMAN_SI_RC:-1}"; return 0; }
apt-cache() { echo "apt-cache $*" >> "${CALLS_LOG}"; printf '%s\n' "${POLICY:-}"; }
getconf() { echo "glibc ${GLIBC:-2.39}"; }
curl() { echo "curl $*" >> "${CALLS_LOG}"; command cat "${FIXTURE}"; }
_wb_fetch_verified() {
    echo "fetch_verified $1 $3" >> "${CALLS_LOG}"
    printf '#!/bin/sh\necho fake\n' > "$2"
}
_download_file_robust() {
    echo "download_unverified $1" >> "${CALLS_LOG}"
    command cp "${FJ_TARBALL}" "$2"
}
_read_prompt() { echo "prompt $1" >> "${CALLS_LOG}"; eval "$2=\${ANSWER:-}"; }
if [[ "${BREW:-no}" == "yes" ]]; then
    brew() { echo "brew $*" >> "${CALLS_LOG}"; [[ "$1" == "list" ]] && return 1; return 0; }
fi
. "${SRC}"
_git_have_terminal() { [[ "${TERMINAL:-no}" == "yes" ]]; }
export WORKBENCH_OS="${OS:-Linux}" WORKBENCH_DISTRO="${DISTRO:-rhel}" WORKBENCH_ARCH="${ARCH:-x86_64}" PACKAGE_MANAGER="${PM:-dnf}"
"${FUNC}"
echo "RC $?"
DRIVER

# Standard tools the code under test calls, linked into a private bin dir so
# the scenarios can run with a PATH that holds nothing else.
mkdir -p "${WORK}/bin" "${WORK}/graphite" "${WORK}/otherfj" "${WORK}/silent" "${WORK}/realgt" "${WORK}/realfj"
for tool in cat cp mkdir mktemp rm dirname tr grep head find install mv chmod tar gzip awk sed ls printf env sort; do
    tool_path=""
    for dir in /usr/bin /bin; do
        [[ -x "${dir}/${tool}" ]] && { tool_path="${dir}/${tool}"; break; }
    done
    [[ -n "${tool_path}" ]] || tool_path="$(command -v "${tool}" 2>/dev/null)"
    if [[ -n "${tool_path}" && ! -e "${WORK}/bin/${tool}" ]]; then
        ln -s "${tool_path}" "${WORK}/bin/${tool}"
    fi
done

# Binaries that may already be on PATH, one directory each.
printf '#!/bin/sh\necho "gt version 1.0.0 (graphite)"\n' > "${WORK}/graphite/gt"
printf '#!/bin/sh\necho "fj: the Fast JSON tool"\n' > "${WORK}/otherfj/fj"
printf '#!/bin/sh\nexit 127\n' > "${WORK}/silent/fj"
printf '#!/bin/sh\nprintf "gt version 2.1.0 (2026-11-30)\\nhttps://gitea.com/gitea/cli/releases/tag/v2.1.0\\n"\n' > "${WORK}/realgt/gt"
printf '#!/bin/sh\nprintf "fj v0.7.0\\nuser agent: forgejo-cli/0.7.0 (https://codeberg.org/forgejo-contrib/forgejo-cli/)\\n"\n' > "${WORK}/realfj/fj"
chmod +x "${WORK}/graphite/gt" "${WORK}/otherfj/fj" "${WORK}/silent/fj" "${WORK}/realgt/gt" "${WORK}/realfj/fj"

# run <shell> <VAR=value>... — one scenario; leaves calls.log and out.log.
# FOREIGN=graphite|otherfj|silent|realgt|realfj puts that binary on PATH.
run() {
    local sh="$1"; shift
    : > "${WORK}/calls.log"
    rm -rf "${WORK:?}/home"
    mkdir -p "${WORK}/home"
    local extra="" kv
    for kv in "$@"; do
        case "${kv}" in
            FOREIGN=graphite) extra="${WORK}/graphite" ;;
            FOREIGN=otherfj)  extra="${WORK}/otherfj" ;;
            FOREIGN=silent)   extra="${WORK}/silent" ;;
            FOREIGN=realgt)   extra="${WORK}/realgt" ;;
            FOREIGN=realfj)   extra="${WORK}/realfj" ;;
        esac
    done
    env -i HOME="${WORK}/home" PATH="${extra:+${extra}:}${WORK}/bin" \
        CALLS_LOG="${WORK}/calls.log" SRC="${SRC}" FJ_TARBALL="${WORK}/fj.tar.gz" \
        FIXTURE="${FIXTURE_FILE}" "$@" "${sh}" "${WORK}/driver.sh" > "${WORK}/out.log" 2>&1
}
show()   { echo "--- calls:"; cat "${WORK}/calls.log"; echo "--- output:"; cat "${WORK}/out.log"; }
rc_is()  { grep -qx "RC $1" "${WORK}/out.log"; }
called() { grep -q -- "$1" "${WORK}/calls.log"; }
said()   { grep -q -- "$1" "${WORK}/out.log"; }

GT_FIX="${FIXTURES}/gitea-cli-latest.json"
FJ_FIX="${FIXTURES}/forgejo-cli-latest.json"
GT_BASE="https://gitea.com/gitea/cli/releases/download/v2.1.0"
FJ_BASE="https://codeberg.org/forgejo-contrib/forgejo-cli/releases/download/v0.7.0"

FIXTURE_FILE="${GT_FIX}"
POLICY_WITH_PACKAGE="forgejo-cli:
  Installed: (none)
  Candidate: 0.5.0-1"
POLICY_WITHOUT_PACKAGE="forgejo-cli:
  Installed: (none)
  Candidate: (none)"

run_suite() { # <shell name>
    local sh_name="$1" sh tag
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    if [[ -z "${sh}" ]]; then
        echo "SKIP: ${sh_name} not installed, installer checks not run under it"
        return 0
    fi
    tag="[${sh_name}]"

    # ── gt ──────────────────────────────────────────────────────────────────
    FIXTURE_FILE="${GT_FIX}"

    run "${sh}" FUNC=install-gt DISTRO=rhel ARCH=x86_64 PM=dnf
    if called "fetch_verified ${GT_BASE}/gitea-cli-2.1.0-1.x86_64.rpm sums:${GT_BASE}/checksums.txt" \
        && called "^dnf install -y .*gitea-cli-2.1.0-1.x86_64.rpm" && rc_is 0; then
        ok "${tag} gt, Fedora x86_64: the x86_64 .rpm is fetched against checksums.txt, then 'dnf install -y <file>'"
    else fail "${tag} gt on Fedora x86_64"; show; fi

    run "${sh}" FUNC=install-gt DISTRO=rhel ARCH=aarch64 PM=dnf
    if called "fetch_verified ${GT_BASE}/gitea-cli-2.1.0-1.aarch64.rpm sums:" && called "^dnf install -y"; then
        ok "${tag} gt, Fedora aarch64: the aarch64 .rpm"
    else fail "${tag} gt on Fedora aarch64"; show; fi

    run "${sh}" FUNC=install-gt DISTRO=debian ARCH=aarch64 PM=apt
    if called "fetch_verified ${GT_BASE}/gitea-cli_2.1.0_arm64.deb sums:${GT_BASE}/checksums.txt" \
        && called "^apt-get install -y .*gitea-cli_2.1.0_arm64.deb" && rc_is 0; then
        ok "${tag} gt, Debian arm64: the arm64 .deb is fetched against checksums.txt, then 'apt-get install -y <file>'"
    else fail "${tag} gt on Debian arm64"; show; fi

    run "${sh}" FUNC=install-gt DISTRO=suse ARCH=x86_64 PM=zypper
    if called "fetch_verified ${GT_BASE}/gitea-cli-2.1.0-linux-amd64 sums:${GT_BASE}/checksums.txt" \
        && ! called "^zypper" && ! called "\.rpm" && [[ -x "${WORK}/home/.local/bin/gt" ]]; then
        ok "${tag} gt, openSUSE: the checksummed binary, not the unsigned .rpm, and no zypper call"
    else fail "${tag} gt on openSUSE"; show; fi

    run "${sh}" FUNC=install-gt DISTRO=arch ARCH=x86_64 PM=pacman
    if called "^pacman -S --noconfirm gitea-cli" && ! called "^curl"; then
        ok "${tag} gt, Arch: the official package through pacman, no download"
    else fail "${tag} gt on Arch"; show; fi

    run "${sh}" FUNC=install-gt OS=Mac BREW=yes
    if called "^brew install gitea-cli" && ! called "^curl"; then
        ok "${tag} gt, macOS: brew install gitea-cli, no download"
    else fail "${tag} gt on macOS"; show; fi

    run "${sh}" FUNC=install-gt DISTRO=unknown ARCH=x86_64 PM=dnf
    if called "fetch_verified ${GT_BASE}/gitea-cli-2.1.0-linux-amd64 sums:${GT_BASE}/checksums.txt" \
        && [[ -x "${WORK}/home/.local/bin/gt" ]] && rc_is 0; then
        ok "${tag} gt, no native path and no brew: the bare linux-amd64 binary, checked against checksums.txt, placed at ~/.local/bin/gt"
    else fail "${tag} gt fallback binary"; show; fi

    FIXTURE_FILE="${WORK}/gitea-cli-no-sums.json"
    run "${sh}" FUNC=install-gt DISTRO=rhel ARCH=x86_64 PM=dnf
    if rc_is 1 && ! called "^dnf" && ! called "fetch_verified" && said "^ERROR .*unverified"; then
        ok "${tag} gt, release without a checksums asset: rc 1, no download, no dnf, and the message says unverified"
    else fail "${tag} gt without checksums"; show; fi
    FIXTURE_FILE="${GT_FIX}"

    run "${sh}" FUNC=install-gt FOREIGN=graphite
    if rc_is 1 && ! called "^curl" && ! called "fetch_verified" && ! called "^dnf" && said "^ERROR .*Graphite"; then
        ok "${tag} gt, a Graphite-style gt on PATH: rc 1 before any query or download, and the message names Graphite"
    else fail "${tag} gt with Graphite on PATH"; show; fi

    # ── fj ──────────────────────────────────────────────────────────────────
    FIXTURE_FILE="${FJ_FIX}"

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.37 TERMINAL=yes ANSWER=y
    if rc_is 1 && ! called "download_unverified" && said "^ERROR .*Homebrew\|^ERROR .*brew install"; then
        ok "${tag} fj, Fedora, glibc 2.37: rc 1, nothing downloaded, and the message points to brew"
    else fail "${tag} fj on glibc 2.37"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 TERMINAL=yes ANSWER=y
    if called "download_unverified ${FJ_BASE}/forgejo-cli-x86_64-linux.tar.gz" && ! called "fetch_verified" \
        && [[ -x "${WORK}/home/.local/bin/fj" ]] && rc_is 0 \
        && said "^WARN .*publishes no checksums" && [[ "$(grep -c '^prompt ' "${WORK}/calls.log")" -eq 1 ]]; then
        ok "${tag} fj, glibc 2.40, no brew, user says y: warned, asked once, then the x86_64 tarball fetched without the checksum helper and fj placed in ~/.local/bin"
    else fail "${tag} fj on glibc 2.40 with consent"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 ARCH=aarch64 TERMINAL=yes ANSWER=yes
    if called "download_unverified ${FJ_BASE}/forgejo-cli-aarch64-linux.tar.gz"; then
        ok "${tag} fj, aarch64: the aarch64 tarball ('yes' also counts)"
    else fail "${tag} fj aarch64"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 TERMINAL=yes ANSWER=
    if rc_is 1 && ! called "download_unverified" && [[ ! -e "${WORK}/home/.local/bin/fj" ]] && said "^WARN .*publishes no checksums"; then
        ok "${tag} fj, user presses Enter: warned, asked, and nothing is downloaded or installed"
    else fail "${tag} fj with the default answer"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 TERMINAL=yes ANSWER=n
    if rc_is 1 && ! called "download_unverified"; then
        ok "${tag} fj, user says n: nothing is downloaded"
    else fail "${tag} fj with n"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 TERMINAL=no ANSWER=y
    if rc_is 1 && ! called "download_unverified" && ! called "^prompt " && said "^ERROR .*without a terminal"; then
        ok "${tag} fj, no terminal: refuses without asking, nothing downloaded"
    else fail "${tag} fj without a terminal"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=rhel GLIBC=2.40 BREW=yes TERMINAL=no
    if called "^brew install forgejo-cli" && ! called "download_unverified"; then
        ok "${tag} fj, Fedora with brew: Homebrew first, no unverified download, no question"
    else fail "${tag} fj with brew"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=debian PM=apt "POLICY=${POLICY_WITH_PACKAGE}"
    if called "^apt-get install -y forgejo-cli" && ! called "^curl" && ! called "download_unverified" && rc_is 0; then
        ok "${tag} fj, Debian with 'Candidate: 0.5.0-1': 'apt-get install -y forgejo-cli', nothing fetched"
    else fail "${tag} fj on Debian with a package"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=debian PM=apt GLIBC=2.40 TERMINAL=yes ANSWER=y "POLICY=${POLICY_WITHOUT_PACKAGE}"
    if ! called "^apt-get" && called "download_unverified" && [[ -x "${WORK}/home/.local/bin/fj" ]]; then
        ok "${tag} fj, Debian with 'Candidate: (none)' and no brew: the binary path, after asking"
    else fail "${tag} fj on Debian without a package"; show; fi

    run "${sh}" FUNC=install-fj DISTRO=arch PM=pacman PACMAN_SI_RC=0
    if called "^pacman -S --noconfirm forgejo-cli" && ! called "download_unverified"; then
        ok "${tag} fj, Arch with the package in the repositories: pacman"
    else fail "${tag} fj on Arch"; show; fi

    run "${sh}" FUNC=install-fj OS=Mac BREW=yes
    if called "^brew install forgejo-cli"; then
        ok "${tag} fj, macOS: brew install forgejo-cli"
    else fail "${tag} fj on macOS"; show; fi

    run "${sh}" FUNC=install-fj FOREIGN=otherfj DISTRO=rhel TERMINAL=yes ANSWER=y
    if rc_is 1 && ! called "^curl" && ! called "download_unverified" && said "^ERROR .*different fj"; then
        ok "${tag} fj, an unrelated fj on PATH: rc 1 before any query or download"
    else fail "${tag} fj with an unrelated fj"; show; fi

    run "${sh}" FUNC=install-fj FOREIGN=silent DISTRO=rhel GLIBC=2.40 TERMINAL=yes ANSWER=y
    if called "download_unverified"; then
        ok "${tag} fj, workbench's own shim with no real fj behind it (prints nothing): not treated as a different tool"
    else fail "${tag} fj with a silent shim"; show; fi

    # ── predicates ──────────────────────────────────────────────────────────
    run "${sh}" FUNC=installed-gt FOREIGN=graphite
    rc_is 1 && ok "${tag} installed-gt is 1 for a Graphite-style gt" || { fail "${tag} installed-gt, Graphite"; show; }
    run "${sh}" FUNC=installed-gt FOREIGN=realgt
    rc_is 0 && ok "${tag} installed-gt is 0 for Gitea's gt" || { fail "${tag} installed-gt, Gitea"; show; }
    run "${sh}" FUNC=installed-gt
    rc_is 1 && ok "${tag} installed-gt is 1 with no gt" || { fail "${tag} installed-gt, none"; show; }
    run "${sh}" FUNC=installed-fj FOREIGN=otherfj
    rc_is 1 && ok "${tag} installed-fj is 1 for an unrelated fj" || { fail "${tag} installed-fj, unrelated"; show; }
    run "${sh}" FUNC=installed-fj FOREIGN=realfj
    rc_is 0 && ok "${tag} installed-fj is 0 for forgejo-cli's fj" || { fail "${tag} installed-fj, forgejo-cli"; show; }
    run "${sh}" FUNC=installed-fj
    rc_is 1 && ok "${tag} installed-fj is 1 with no fj" || { fail "${tag} installed-fj, none"; show; }
}

run_suite bash
run_suite zsh

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
