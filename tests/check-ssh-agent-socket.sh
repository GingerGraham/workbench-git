#!/usr/bin/env bash
# tests/check-ssh-agent-socket.sh — workbench-git
# _git_ssh_agent_socket (shell/git.sh), in bash and zsh: Bitwarden's socket as
# a native app, Flathub Flatpak and snap, and a socket file a closed app left
# behind never wins over a newer one. Separate from check-ssh-signing.sh
# because it needs no yq. Plain bash, numbered OK:/FAIL: checks.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the -c body is single-quoted on purpose; the clean shell expands it.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

if ! command -v ssh-agent >/dev/null 2>&1; then
    echo "SKIP: ssh-agent not installed — agent socket checks not run"
    exit 0
fi

# Short base path: a unix socket path must fit in ~100 bytes.
WORK="$(mktemp -d /tmp/wbsock.XXXXXX)"
trap 'rm -rf "${WORK}"' EXIT

# Only the agent block, so nothing else in git.sh has to load.
sed -n '/^# ── SSH signing agents ──/,/^# ── end SSH signing agents ──/p' \
    "${REPO_ROOT}/shell/git.sh" > "${WORK}/agents.sh"

NATIVE="${WORK}/.bitwarden-ssh-agent.sock"
FLATPAK="${WORK}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
SNAP="${WORK}/snap/bitwarden/current/.bitwarden-ssh-agent.sock"

# socket_file <path> <touch -t time> — a socket file with a set age. Nothing
# has to answer: the function under test only looks at files.
socket_file() {
    local out pid
    mkdir -p "$(dirname "$1")"
    out="$(ssh-agent -s -a "$1")"
    pid="${out#*SSH_AGENT_PID=}"
    pid="${pid%%;*}"
    kill -9 "${pid}"
    touch -t "$2" "$1"
}
clear_sockets() { rm -rf "${NATIVE}" "${WORK}/.var" "${WORK}/snap"; }

# picked <bash|zsh> — the socket chosen for Bitwarden.
picked() {
    local flags="--norc"
    [[ "$1" == "zsh" ]] && flags="-f"
    HOME="${WORK}" "$1" "${flags}" -c '. "$1"; _git_ssh_agent_socket bitwarden' t "${WORK}/agents.sh" 2>&1
}

SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then SHELLS="bash zsh"; else echo "SKIP: zsh not installed — zsh checks skipped"; fi

for sh in ${SHELLS}; do
    clear_sockets
    socket_file "${NATIVE}" 202601010000
    [[ "$(picked "${sh}")" == "${NATIVE}" ]] && ok "${sh}: native app" || fail "${sh} native: $(picked "${sh}")"

    socket_file "${FLATPAK}" 202602010000
    [[ "$(picked "${sh}")" == "${FLATPAK}" ]] \
        && ok "${sh}: an older native socket doesn't hide the Flatpak's" || fail "${sh} moved to Flatpak: $(picked "${sh}")"

    touch -t 202603010000 "${NATIVE}"
    [[ "$(picked "${sh}")" == "${NATIVE}" ]] \
        && ok "${sh}: an older Flatpak socket doesn't hide the native app's" || fail "${sh} moved to native: $(picked "${sh}")"

    clear_sockets
    socket_file "${SNAP}" 202601010000
    [[ "$(picked "${sh}")" == "${SNAP}" ]] && ok "${sh}: snap" || fail "${sh} snap: $(picked "${sh}")"
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks FAILED."
exit 1
