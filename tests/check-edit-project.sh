#!/usr/bin/env bash
# tests/check-edit-project.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, no framework.
#
# git-edit-project opens the user's own settings file for one project. This
# suite proves, in bash and zsh, with real git and yq and a stub editor: the
# file is created once and never rewritten; its values win inside the project
# and nowhere else; a mistake can be undone or fixed; identity keys are
# warned about; the current project is found; it never asks without a
# terminal; and git-remove-project keeps the file.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the snippets are expanded by the shell under test, not here.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

case "$(yq --version 2>&1)" in
    *mikefarah*) ;;
    *) echo "SKIP: mikefarah yq v4 not installed — git-edit-project not checked"; exit 0 ;;
esac

# Stub editor: appends the next file named in $EDITS (one per line) to the
# file it is given; "-" changes nothing.
mkdir -p "${WORK}/bin"
cat > "${WORK}/bin/stub-editor" <<'STUB'
#!/bin/sh
n=$(cat "${EDIT_POS}"); n=$((n + 1)); echo "${n}" > "${EDIT_POS}"
src=$(sed -n "${n}p" "${EDITS}")
[ "${src}" = "-" ] || [ -z "${src}" ] || cat "${src}" >> "$1"
STUB
chmod +x "${WORK}/bin/stub-editor"
printf '[pull]\n\trebase = merges\n' > "${WORK}/rebase"
printf '[broken\n' > "${WORK}/broken"
printf '[user]\n\temail = other@example.invalid\n[credential "https://github.com"]\n\thelper = x\n' > "${WORK}/identity"

cat > "${WORK}/driver.sh" <<'DRIVER'
log_info()  { echo "INFO $*"; }
log_warn()  { echo "WARN $*"; }
log_error() { echo "ERROR $*"; }
log_debug() { :; }
_wb_alias_availability()   { :; }
_wb_declare_availability() { :; }
_wb_availability_needs()   { :; }
_wb_prompt_hook_registered() { return 1; }
workbench_alias_define() { :; }
_str_lower() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'; }
. "${GIT_SH}"
_git_can_ask() { [ "${T_ASK:-1}" = 1 ]; }
_read_prompt() { echo "PROMPT $1"; eval "$2=\${T_ANSWER:-}"; }
workbench_pick() { cat >/dev/null; echo "PICKED" >&2; echo "Acme/GitHub"; }
eval "$1"
DRIVER

# run <edits, space-separated> <snippet> [NAME=value...]
run() {
    local snippet="$2" flags="--norc --noprofile" e
    : > "${WORK}/edits"; echo 0 > "${WORK}/pos"
    for e in $1; do
        if [[ "${e}" == "-" ]]; then echo "-"; else echo "${WORK}/${e}"; fi
    done > "${WORK}/edits"
    shift 2
    [[ "${SH}" == "zsh" ]] && flags="-f"
    # shellcheck disable=SC2086
    OUT="$(env -i HOME="${H}" PATH="${WORK}/bin:${PATH}" GIT_CONFIG_NOSYSTEM=1 GIT_SH="${REPO_ROOT}/shell/git.sh" \
        EDITOR=stub-editor EDITS="${WORK}/edits" EDIT_POS="${WORK}/pos" "$@" \
        "${SH}" ${flags} "${WORK}/driver.sh" "${snippet}" 2>&1)"
    RC=$?
}
has()     { case "${OUT}" in *"$2"*) ok "${SH}: $1" ;; *) fail "${SH}: $1 — no '$2' in: ${OUT}" ;; esac; }
hasnt()   { case "${OUT}" in *"$2"*) fail "${SH}: $1 — found '$2' in: ${OUT}" ;; *) ok "${SH}: $1" ;; esac; }
setting() { env -i HOME="${H}" PATH="${PATH}" GIT_CONFIG_NOSYSTEM=1 git -C "$1" config --get "$2" 2>&1; }

SHELLS="bash"
if command -v zsh >/dev/null 2>&1; then
    SHELLS="bash zsh"
elif [[ -n "${CI:-}" ]]; then
    fail "zsh is not installed; the zsh checks did not run"
else
    echo "SKIP: zsh not installed — zsh checks not run"
fi

for SH in ${SHELLS}; do
    H="${WORK}/home-${SH}"
    P="${H}/Projects/Acme/GitHub"
    S="${H}/.config/git/project-settings/acme-github.inc"
    mkdir -p "${H}/.config/git/profiles" "${P}/repo/sub" "${H}/other"
    git init -q "${P}/repo"; git init -q "${H}/other"
    cat > "${H}/.config/git/projects.yml" <<'YAML'
projects_base: ~/Projects
projects:
  - context: Acme
    provider: GitHub
    email: you@acme.example
YAML
    printf '[user]\n\temail = you@acme.example\n' > "${H}/.config/git/profiles/acme-github.inc"
    printf '[pull]\n\trebase = false\n[include]\n\tpath = ~/.config/git/project-includes\n' > "${H}/.gitconfig"
    # project-includes as an older version wrote it
    printf '[includeIf "gitdir:%s/"]\n    path = ~/.config/git/profiles/acme-github.inc\n' "${P}" > "${H}/.config/git/project-includes"

    run "-" 'git-edit-project Acme GitHub' T_ASK=0
    [[ "${RC}" -ne 0 && ! -e "${S}" ]] && ok "${SH}: no terminal: refuses, creates nothing" || fail "${SH}: no terminal: rc=${RC} ${OUT}"

    run "-" 'git-edit-project Acme GitHub'
    has "no change is reported, with the --wait hint" "No changes"
    [[ -f "${S}" && "$(setting "${P}/repo" pull.rebase)" == "false" ]] && ok "${SH}: the new file is comments only" || fail "${SH}: template sets something"

    run "rebase" 'git-edit-project Acme GitHub'
    [[ "${RC}" -eq 0 && "$(setting "${P}/repo" pull.rebase)" == "merges" ]] && ok "${SH}: the setting wins inside the project" || fail "${SH}: rc=${RC} pull.rebase=$(setting "${P}/repo" pull.rebase) ${OUT}"
    [[ "$(setting "${H}/other" pull.rebase)" == "false" ]] && ok "${SH}: and nowhere else" || fail "${SH}: leaked outside the project"
    [[ "$(setting "${P}/repo" user.email)" == "you@acme.example" ]] && ok "${SH}: the profile still applies" || fail "${SH}: profile lost"
    hasnt "no identity warning for an ordinary setting" "WARN"

    # What the profile says and the settings file overrides is shown.
    run "-" 'git-sync-projects --status; git-list-projects'
    hasnt "a file that overrides nothing: no extra line" "overridden:"
    hasnt "... and no mark in the list" "(*)"
    cp "${S}" "${WORK}/plain-${SH}"
    printf '[user]\n\tsigningkey = FEDCBA9876543210\n[commit]\n\tgpgsign = false\n[core]\n\tsshCommand = ssh -i ~/.ssh/other\n[include]\n\tpath = extra.inc\n' >> "${S}"
    printf '[user]\n\tname = Someone\n' > "$(dirname "${S}")/extra.inc"
    run "-" 'git-sync-projects --status'
    has "--status lists what is overridden, included files too" "overridden: commit.gpgsign, core.sshcommand, user.name, user.signingkey (your settings: git-edit-project Acme GitHub)"
    run "-" 'git-list-projects'
    has "git-list-projects explains its mark" "(*) your settings file for the project"
    hasnt "... and leaves the email unmarked" "you@acme.example (*)"
    run "-" 'git-update-project Acme GitHub --email new@acme.example'
    hasnt "git-update-project --email: no warning when the email isn't overridden" "Not in effect"
    printf '[user]\n\temail = other@acme.example\n' >> "${S}"
    run "-" 'git-update-project Acme GitHub --email you@acme.example'
    has "git-update-project --email: warns when it is" "sets user.email, and it wins"
    hasnt "... about the email only" "user.signingkey"
    run "-" 'git-list-projects'
    has "git-list-projects marks the email" "you@acme.example (*)"
    printf '[user]\n\temail = you@acme.example\n' > "${S}"
    run "-" 'git-sync-projects --status'
    hasnt "the same value as the profile is not an override" "overridden:"
    printf '[commit]\n\tgpgsign = false\n' > "${WORK}/nosign"
    run "nosign" 'git-edit-project Acme GitHub'
    has "git-edit-project warns about commit.gpgsign" "commit.gpgsign"
    rm -f "$(dirname "${S}")/extra.inc"; cp "${WORK}/plain-${SH}" "${S}"

    cp "${S}" "${WORK}/kept-${SH}"
    run "broken" 'git-edit-project Acme GitHub' T_ANSWER=p
    [[ "${RC}" -ne 0 ]] && cmp -s "${S}" "${WORK}/kept-${SH}" && ok "${SH}: a mistake: previous version restored" || fail "${SH}: restore: rc=${RC} ${OUT}"
    has "the mistake is shown" "bad config line"
    run "broken -" 'cat() { command cat "$@"; }; _read_prompt() { echo "PROMPT $1"; command cp "'"${WORK}/kept-${SH}"'" "'"${S}"'"; eval "$2="; }; git-edit-project Acme GitHub'
    [[ "${RC}" -eq 0 && "$(cat "${WORK}/pos")" == 2 ]] && ok "${SH}: Enter reopens the editor until it parses" || fail "${SH}: reopen: rc=${RC} ${OUT}"

    run "identity" 'git-edit-project Acme GitHub'
    has "identity keys: warned about" "user.email"
    has "identity keys: the login helper too" "credential.https://github.com.helper"
    has "identity keys: points to git-update-project" "git-update-project Acme GitHub"

    cp "${S}" "${WORK}/kept-${SH}"
    run "-" 'cd ~/Projects/Acme/GitHub/repo/sub && git-edit-project'
    has "no arguments inside a project: that project" "Editing Acme/GitHub"
    hasnt "... without the list" "PICKED"
    run "-" 'cd ~/other && git-edit-project'
    has "no arguments elsewhere: the list" "PICKED"
    run "-" 'git-edit-project Nope GitHub'
    [[ "${RC}" -ne 0 ]] && has "unknown project: refused" "not found" || fail "${SH}: unknown project accepted"
    run "-" 'git-edit-project Acme'
    [[ "${RC}" -ne 0 ]] && ok "${SH}: a Context alone: usage" || fail "${SH}: Context alone accepted"

    run "-" 'git-remove-project Acme GitHub' T_ANSWER=y
    [[ "${RC}" -eq 0 ]] && cmp -s "${S}" "${WORK}/kept-${SH}" && ok "${SH}: git-remove-project keeps the file" || fail "${SH}: remove: rc=${RC} ${OUT}"
    has "... and says where it is" "project-settings/acme-github.inc"
done

echo
if [[ "${FAILED}" -eq 0 ]]; then
    echo "All ${check_no} checks passed."
    exit 0
fi
echo "${FAILED} of ${check_no} checks failed."
exit 1
