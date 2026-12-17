#!/usr/bin/env bash
# tests/check-project-commands.sh — workbench-git
# Plain bash, numbered OK:/FAIL: checks, matching workbench-core's
# tests/check-*.sh convention (no framework).
#
# git-add-project, git-update-project and git-remove-project ask for what
# they need when run in a terminal, check what they are given, and never ask
# when there is no terminal. This suite proves, in bash and in zsh:
#   - the validators: an email (and a GPG key ID in its place), a name, and
#     the question helper that re-asks, takes a default and gives up on q;
#   - git-add-project refuses a key in the email slot, an unknown option,
#     more than five arguments, a field given twice, and a pair whose profile
#     file would be shared; --email, --name and --signing-key give the same
#     result as the positional form; --help needs no yq;
#   - what it asks: only for what is missing, a name only when none would
#     apply, the whole walkthrough when run bare, and nothing without a
#     terminal (a missing name is then a warning);
#   - the gpg signing-key keyword and the check of a GPG key against the
#     project's email;
#   - git-update-project keeps a recreated profile's name, validates --email,
#     and its picker and field menu; git-remove-project's picker;
#   - git-list-projects shows a NAME column and git-sync-projects --status
#     flags a project with no name.
#
# The terminal is faked: _git_can_ask follows T_ASK, and _git_read_answer and
# workbench_pick take their answers, one per line, from T_ANSWERS ('|'
# between answers; an empty answer is Enter). Every question is logged as
# "PROMPT: <text>" and every list as "PICK: <prompt>".
#
# The command-level checks need mikefarah yq v4 (the manifest is real); they
# are skipped, loudly, where it is not installed. Set WB_TEST_YQ to point at
# one that is not on PATH.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the snippets handed to run are single-quoted on purpose, so the
# shell under test expands $HOME rather than this one.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
GIT_SH="${REPO_ROOT}/shell/git.sh"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "${WORK}"' EXIT

# ── mikefarah yq v4, if there is one ────────────────────────────────────────
YQ_DIR="${WORK}/yq-bin"
STUB_BIN="${WORK}/stub-bin"
NOYQ_BIN="${WORK}/noyq-bin"
mkdir -p "${YQ_DIR}" "${STUB_BIN}" "${NOYQ_BIN}"
YQ_FOUND=""
for candidate in "${WB_TEST_YQ:-}" "$(command -v yq 2>/dev/null)"; do
    [[ -n "${candidate}" && -x "${candidate}" ]] || continue
    if "${candidate}" --version 2>&1 | grep -q 'mikefarah'; then
        YQ_FOUND="${candidate}"
        ln -s "${candidate}" "${YQ_DIR}/yq"
        break
    fi
done

# A gpg that lists one user ID, T_GPG_UID, for any key.
cat > "${STUB_BIN}/gpg" <<'STUB'
#!/bin/sh
case "$*" in
    *--list-keys*)
        [ -n "${T_GPG_UID:-}" ] && printf 'uid:u::::1765756800::H1::%s::::::::::0:\n' "${T_GPG_UID}"
        ;;
esac
exit 0
STUB
chmod +x "${STUB_BIN}/gpg"

# The few tools git.sh needs to load, and nothing else: yq is not among them.
for tool in git cat tr sed grep awk cut uname id dirname basename mkdir rm head tail sort wc date ls mktemp ln cp mv env getent; do
    path="$(command -v "${tool}" 2>/dev/null)"
    [[ -n "${path}" && -x "${path}" ]] && ln -sf "${path}" "${NOYQ_BIN}/${tool}"
done

# Driver, sourced by whichever shell is under test: core's helpers stubbed,
# shell/git.sh sourced, then the terminal faked, then the snippet in "$1" run.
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
# shellcheck disable=SC1090
. "${GIT_SH}"

# The faked terminal. Positions are kept in a file, not a variable: some
# questions are asked inside $(...), where a variable would be lost.
_git_can_ask() { [ "${T_ASK:-0}" = 1 ]; }
_t_next_answer() {
    local _t_pos _t_total _t_line
    _t_pos="$(cat "${T_POS}")"
    _t_total="$(wc -l < "${T_ANSWERS_FILE}")"
    if [ "$((_t_pos))" -ge "$((_t_total))" ]; then
        return 1
    fi
    _t_line="$(sed -n "$((_t_pos + 1))p" "${T_ANSWERS_FILE}")"
    echo "$((_t_pos + 1))" > "${T_POS}"
    eval "$1=\${_t_line}"
}
_git_read_answer() {
    printf 'PROMPT: %s\n' "$1" >&2
    _t_next_answer "$2"
}
_read_prompt() { _git_read_answer "$1" "$2" || eval "$2=''"; }
workbench_pick() {
    local _t_col=1 _t_def="" _t_prompt="" _t_row=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --prompt)        _t_prompt="$2"; shift 2 ;;
            --value-column)  _t_col="$2"; shift 2 ;;
            --default)       _t_def="$2"; shift 2 ;;
            --title-columns) shift 2 ;;
            *)               shift ;;
        esac
    done
    cat > "${T_PICK_ROWS}"
    printf 'PICK: %s\n' "${_t_prompt}" >&2
    _t_next_answer _t_row || return 1
    [ -z "${_t_row}" ] && _t_row="${_t_def}"
    case "${_t_row}" in
        ''|q|Q) return 1 ;;
    esac
    awk -F '\t' -v r="$((_t_row + 1))" -v c="${_t_col}" 'NR == r { print $c }' "${T_PICK_ROWS}"
}
eval "$1"
DRIVER

# run <shell> <snippet> [NAME=value...]
# Fresh HOME and cwd per run; output (stdout and stderr) in ${WORK}/out.log.
#   T_ASK=1        a terminal is there (default: none)
#   T_GNAME=1      ~/.gitconfig has a user.name (it always has a user.email)
#   T_ANSWERS=...  the answers, '|' between them
#   T_GPG_UID=...  the user ID the stub gpg lists
#   NO_YQ=1        yq is not on PATH
run() {
    local sh="$1" snippet="$2" arg gname=0 answers="" path_dir
    shift 2
    path_dir="${YQ_DIR}:${STUB_BIN}:${PATH}"
    for arg in "$@"; do
        case "${arg}" in
            T_GNAME=1)    gname=1 ;;
            T_ANSWERS=*)  answers="${arg#T_ANSWERS=}" ;;
            NO_YQ=1)      path_dir="${NOYQ_BIN}:${STUB_BIN}" ;;
        esac
    done
    rm -rf "${WORK:?}/home" "${WORK:?}/cwd"
    mkdir -p "${WORK}/home/.config/git" "${WORK}/cwd"
    {
        printf '[user]\n    email = global@example.com\n'
        [[ "${gname}" == 1 ]] && printf '    name = Global Person\n'
        printf '[include]\n    path = ~/.config/git/project-includes\n'
    } > "${WORK}/home/.gitconfig"
    : > "${WORK}/answers"
    [[ -n "${answers}" ]] && printf '%s\n' "${answers}" | tr '|' '\n' > "${WORK}/answers"
    echo 0 > "${WORK}/answers.pos"
    # shellcheck disable=SC2016  # $0/$@ are for the inner shell, deliberately unexpanded
    (cd "${WORK}/cwd" && env -i HOME="${WORK}/home" PATH="${path_dir}" \
        GIT_CONFIG_NOSYSTEM=1 GIT_SH="${GIT_SH}" \
        T_ANSWERS_FILE="${WORK}/answers" T_POS="${WORK}/answers.pos" T_PICK_ROWS="${WORK}/pick.rows" \
        "$@" \
        "${sh}" -c '. "$0" "$@"' "${WORK}/driver.sh" "${snippet}") >"${WORK}/out.log" 2>&1
}
show() { echo "--- output:"; cat "${WORK}/out.log"; }

HOME_DIR="${WORK}/home"
MANIFEST="${HOME_DIR}/.config/git/projects.yml"
PROFILES="${HOME_DIR}/.config/git/profiles"

has()    { grep -qF -- "$1" "${WORK}/out.log"; }
hasx()   { grep -qxF -- "$1" "${WORK}/out.log"; }
count()  { grep -cF -- "$1" "${WORK}/out.log"; }
# prof <file> <key> — a value from a profile
prof()   { git config --file "${PROFILES}/$1.inc" --get "$2" 2>/dev/null; }
# mf <yq expression> — from the manifest
mf()     { "${YQ_FOUND}" "$1" "${MANIFEST}" 2>/dev/null; }

# ── The validators, and the question helper ─────────────────────────────────

helper_checks() {
    local sh_name="$1" sh
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — helper checks not run under it"; return 0; }

    run "${sh}" 'printf "%s\n" me@acme.example 34165628+GingerGraham@users.noreply.github.com a.b-c@sub.example.co.uk | while IFS= read -r v; do _git_email_ok "$v" >/dev/null 2>&1 && echo "accepted $v" || echo "refused $v"; done'
    [[ "$(count 'accepted ')" -eq 3 && "$(count 'refused ')" -eq 0 ]] \
        && ok "[${sh_name}] _git_email_ok accepts ordinary and noreply addresses" \
        || { fail "[${sh_name}] _git_email_ok refused a good address"; show; }

    run "${sh}" 'printf "%s\n" 85C1DEDEF20E5B0C 0x85C1DEDEF20E5B0C "a b@c.d" a@b@c.d @c.d a@ a@localhost a@.c a@c. a@c..d x | while IFS= read -r v; do _git_email_ok "$v" >/dev/null 2>&1 && echo "accepted $v" || echo "refused $v"; done'
    [[ "$(count 'refused ')" -eq 11 && "$(count 'accepted ')" -eq 0 ]] \
        && ok "[${sh_name}] _git_email_ok refuses a key ID, spaces, two @, no text either side, no dot, and 'x'" \
        || { fail "[${sh_name}] _git_email_ok accepted a bad address"; show; }

    run "${sh}" '_git_email_ok 85C1DEDEF20E5B0C'
    has "looks like a GPG key ID" && has "leave the email out" \
        && ok "[${sh_name}] a key ID in the email slot gets its own message" \
        || { fail "[${sh_name}] no key ID message"; show; }

    run "${sh}" '_git_person_name_ok "Graham Watts" && echo fine; _git_person_name_ok "$(printf "two\nlines")" || echo refused'
    hasx "fine" && hasx "refused" \
        && ok "[${sh_name}] _git_person_name_ok takes a name and refuses a newline" \
        || { fail "[${sh_name}] _git_person_name_ok wrong"; show; }

    run "${sh}" 'v=old; _git_ask v "Email" "" _git_email_ok; echo "RC $? v=$v"' T_ANSWERS='|bad|me@acme.example'
    hasx "RC 0 v=me@acme.example" && [[ "$(count 'PROMPT: Email')" -eq 3 ]] \
        && ok "[${sh_name}] _git_ask asks again after an empty answer with no default, and after an invalid one" \
        || { fail "[${sh_name}] _git_ask did not re-ask"; show; }

    run "${sh}" 'v=old; _git_ask v "Email" "x@y.example" _git_email_ok; echo "RC $? v=$v"' T_ANSWERS='|'
    hasx "RC 0 v=x@y.example" && has "PROMPT: Email [x@y.example]: " \
        && ok "[${sh_name}] _git_ask: Enter takes the default, shown in brackets" \
        || { fail "[${sh_name}] _git_ask default"; show; }

    run "${sh}" 'v=old; _git_ask v "Name" "" _git_person_name_ok optional; echo "RC $? v=[$v]"' T_ANSWERS='|'
    hasx "RC 0 v=[]" \
        && ok "[${sh_name}] _git_ask optional: Enter with no default sets an empty value" \
        || { fail "[${sh_name}] _git_ask optional"; show; }

    run "${sh}" 'v=old; _git_ask v "Email" "" _git_email_ok; echo "RC $? v=$v"' T_ANSWERS='q'
    hasx "RC 1 v=old" \
        && ok "[${sh_name}] _git_ask: q gives up and leaves the variable alone" \
        || { fail "[${sh_name}] _git_ask q"; show; }

    run "${sh}" 'v=old; _git_ask v "Email" "" _git_email_ok; echo "RC $? v=$v"'
    hasx "RC 1 v=old" \
        && ok "[${sh_name}] _git_ask: end of input gives up, so a question cannot loop forever" \
        || { fail "[${sh_name}] _git_ask end of input"; show; }
}

# ── The commands ────────────────────────────────────────────────────────────

command_checks() {
    local sh_name="$1" sh
    sh="$(command -v "${sh_name}" 2>/dev/null)"
    [[ -n "${sh}" ]] || { echo "SKIP: ${sh_name} not installed — command checks not run under it"; return 0; }

    # 1. A key ID where the email goes, with no terminal.
    run "${sh}" 'git-add-project project github 85C1DEDEF20E5B0C; echo "RC $?"'
    if hasx "RC 1" && has "looks like a GPG key ID" && [[ ! -e "${MANIFEST}" && ! -e "${PROFILES}" && ! -d "${HOME_DIR}/Projects/project" ]]; then
        ok "[${sh_name}] a key ID in the email slot: exit 1, says so, and creates nothing"
    else
        fail "[${sh_name}] a key ID in the email slot was accepted, or something was created"; show
    fi

    # 2. An unknown option.
    run "${sh}" 'git-add-project acme github me@acme.example --nmae X; echo "RC $?"'
    if hasx "RC 1" && has "Unknown option: --nmae" && [[ ! -e "${MANIFEST}" && ! -e "${PROFILES}" ]]; then
        ok "[${sh_name}] an unknown option: exit 1, and nothing is created"
    else
        fail "[${sh_name}] an unknown option was accepted"; show
    fi

    # 3. Six positional arguments.
    run "${sh}" 'git-add-project acme github me@acme.example "" "Me" extra; echo "RC $?"'
    if hasx "RC 1" && has "at most 5" && [[ ! -e "${MANIFEST}" ]]; then
        ok "[${sh_name}] six positional arguments: exit 1, naming the limit"
    else
        fail "[${sh_name}] six positional arguments were accepted"; show
    fi

    # 4. The option forms equal the positional form.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example ABCDEF1234567890 "Alice Example" --no-cli; echo "RC $?"'
    local want_prof want_mf
    want_prof="$(command cat "${PROFILES}/acme-github.inc" 2>/dev/null)"
    want_mf="$(command cat "${MANIFEST}" 2>/dev/null)"
    run "${sh}" 'git-add-project Acme GitHub --email me@acme.example --signing-key ABCDEF1234567890 --name "Alice Example" --no-cli; echo "RC $?"'
    if hasx "RC 0" && [[ -n "${want_prof}" && "$(command cat "${PROFILES}/acme-github.inc")" == "${want_prof}" \
        && "$(command cat "${MANIFEST}")" == "${want_mf}" ]] \
        && [[ "$(prof acme-github user.name)" == "Alice Example" && "$(prof acme-github user.signingkey)" == "ABCDEF1234567890" ]]; then
        ok "[${sh_name}] --email, --name and --signing-key give the same profile and manifest as the positional form"
    else
        fail "[${sh_name}] the option form differs from the positional form"; show
    fi

    # 5. A field given twice.
    run "${sh}" 'git-add-project a b e@x.example --email f@x.example; echo "RC $?"'
    if hasx "RC 1" && has "given twice" && [[ ! -e "${MANIFEST}" ]]; then
        ok "[${sh_name}] a field given both ways: exit 1"
    else
        fail "[${sh_name}] a field given twice was accepted"; show
    fi

    # 6. Names that differ only in case share one profile file.
    run "${sh}" 'git-add-project Acme GitHub a@acme.example "" "Me" --no-cli >/dev/null; git-add-project acme github b@acme.example "" "Me" --no-cli; echo "RC $?"'
    if hasx "RC 1" && has "Acme/GitHub" && [[ "$(mf '.projects | length')" -eq 1 && "$(prof acme-github user.email)" == "a@acme.example" ]]; then
        ok "[${sh_name}] a pair that differs only in case is refused, naming Acme/GitHub; one entry remains"
    else
        fail "[${sh_name}] the case clash was accepted"; show
    fi

    # 7. No name, no global name, no terminal: a warning, not an error.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example --no-cli; echo "RC $?"'
    if hasx "RC 0" && has "git will refuse to commit" && [[ "$(mf '.projects | length')" -eq 1 ]] && [[ -z "$(prof acme-github user.name)" ]]; then
        ok "[${sh_name}] no name and no global name, no terminal: created, and warns that git will refuse to commit"
    else
        fail "[${sh_name}] a missing name without a terminal was not a warning"; show
    fi

    # 8. No name, no global name, a terminal: one question, the name.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example --no-cli; echo "RC $?"' T_ASK=1 T_ANSWERS='Typed Name'
    if hasx "RC 0" && [[ "$(count 'PROMPT:')" -eq 1 ]] && has "PROMPT: Name for commits in Acme/GitHub" \
        && [[ "$(prof acme-github user.name)" == "Typed Name" && "$(mf '.projects[0].name')" == "Typed Name" ]]; then
        ok "[${sh_name}] no name and no global name, a terminal: asks only for the name, and stores it"
    else
        fail "[${sh_name}] the name question was not the only one, or the answer was lost"; show
    fi

    # 9. No name, but a global one, a terminal: nothing to ask.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example --no-cli; echo "RC $?"' T_ASK=1 T_GNAME=1
    if hasx "RC 0" && [[ "$(count 'PROMPT:')" -eq 0 && "$(count 'PICK:')" -eq 0 ]] && [[ -z "$(prof acme-github user.name)" ]] \
        && has "Done: Acme/GitHub → Global Person <me@acme.example> (your global name)"; then
        ok "[${sh_name}] a global name applies: nothing is asked, the profile has no name, Done: shows the global one"
    else
        fail "[${sh_name}] a global name did not apply quietly"; show
    fi

    # 10. Partial arguments: only the email, defaulting to the Context's.
    run "${sh}" 'git-add-project acme gitlab a@acme.example "" "Me" --no-cli >/dev/null; git-add-project acme github --no-cli; echo "RC $?"' T_ASK=1 T_GNAME=1 T_ANSWERS='|'
    if hasx "RC 0" && [[ "$(count 'PROMPT:')" -eq 1 ]] && has "PROMPT: Email for commits in acme/github [a@acme.example]: " \
        && [[ "$(prof acme-github user.email)" == "a@acme.example" ]]; then
        ok "[${sh_name}] partial arguments: asks for the email only, defaulting to another project's in the Context"
    else
        fail "[${sh_name}] the partial-argument question was wrong"; show
    fi

    # 11. The bare walkthrough.
    run "${sh}" 'git-add-project --no-cli; echo "RC $?"' T_ASK=1 T_GNAME=1 T_ANSWERS='Acme|GitHub|||1||'
    if hasx "RC 0" && [[ "$(mf '.projects | length')" -eq 1 && "$(mf '.projects[0].email')" == "global@example.com" ]] \
        && [[ -z "$(prof acme-github user.name)" && -z "$(prof acme-github user.signingkey)" ]] \
        && has "Create this project?" && has "Project:  Acme/GitHub" && has "Name:     Global Person (your global name)"; then
        ok "[${sh_name}] the bare walkthrough creates a project with the default email, no name of its own and no signing key"
    else
        fail "[${sh_name}] the bare walkthrough did not create the expected project"; show
    fi

    # 12. ... and "n" at the confirmation creates nothing.
    run "${sh}" 'git-add-project --no-cli; echo "RC $?"' T_ASK=1 T_GNAME=1 T_ANSWERS='Acme|GitHub|||1||n'
    if hasx "RC 1" && [[ ! -e "${MANIFEST}" && ! -e "${PROFILES}" && ! -d "${HOME_DIR}/Projects/Acme" ]]; then
        ok "[${sh_name}] n at the confirmation: exit 1, nothing is created"
    else
        fail "[${sh_name}] n at the confirmation still created something"; show
    fi

    # 13. The walkthrough stops at a project that is already there.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example "" "Me" --no-cli >/dev/null; git-add-project --no-cli; echo "RC $?"' T_ASK=1 T_ANSWERS='Acme|GitHub'
    if hasx "RC 0" && has "already configured" && [[ "$(count 'PROMPT:')" -eq 2 ]]; then
        ok "[${sh_name}] the walkthrough stops after the Provider question when the project exists, and exits 0"
    else
        fail "[${sh_name}] the walkthrough went on past an existing project"; show
    fi

    # 14. Bare, no terminal.
    run "${sh}" 'git-add-project; echo "RC $?"'
    if hasx "RC 1" && has "Missing: the context" && has "Missing: the provider" && has "Missing: the email" && has "Usage: git-add-project"; then
        ok "[${sh_name}] bare with no terminal: exit 1, each missing field named, then the usage"
    else
        fail "[${sh_name}] bare with no terminal did not list what is missing"; show
    fi

    # 15. --help needs no yq.
    run "${sh}" 'git-add-project --help; echo "RC $?"' NO_YQ=1
    if hasx "RC 0" && has "Usage: git-add-project" && has "--signing-key"; then
        ok "[${sh_name}] --help exits 0 and prints the usage with no yq on PATH"
    else
        fail "[${sh_name}] --help failed without yq"; show
    fi

    # 16. gpg as the key, without workbench-gpg's picker.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example gpg "Me" --no-cli; echo "RC $?"' T_ASK=1
    if hasx "RC 1" && has "workbench-gpg" && [[ ! -e "${MANIFEST}" ]]; then
        ok "[${sh_name}] gpg as the key without gpg-pick-signing-key: exit 1, mentioning workbench-gpg"
    else
        fail "[${sh_name}] the gpg keyword without the picker did not fail cleanly"; show
    fi

    # 17. ... and with it.
    run "${sh}" 'gpg-pick-signing-key() { echo ABCDEF1234567890; }; git-add-project Acme GitHub me@acme.example gpg "Me" --no-cli; echo "RC $?"' T_ASK=1
    if hasx "RC 0" && [[ "$(prof acme-github user.signingkey)" == "ABCDEF1234567890" && "$(mf '.projects[0].signing_key')" == "ABCDEF1234567890" ]]; then
        ok "[${sh_name}] gpg as the key with gpg-pick-signing-key: the picked ID is in the profile and the manifest"
    else
        fail "[${sh_name}] the picked GPG key did not reach the profile"; show
    fi

    # 18. A GPG key with no user ID for the project's email.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example ABCDEF1234567890 "Me" --no-cli; echo "RC $?"' T_ASK=1 T_ANSWERS='n' 'T_GPG_UID=Other <other@x.example>'
    if hasx "RC 1" && has "Unverified" && [[ ! -e "${MANIFEST}" && ! -e "${PROFILES}" ]]; then
        ok "[${sh_name}] a GPG key without the project's email, answer n: exit 1, nothing is created"
    else
        fail "[${sh_name}] the key/email check did not stop on n"; show
    fi
    run "${sh}" 'git-add-project Acme GitHub me@acme.example ABCDEF1234567890 "Me" --no-cli; echo "RC $?"' 'T_GPG_UID=Other <other@x.example>'
    if hasx "RC 0" && has "Unverified" && [[ "$(mf '.projects | length')" -eq 1 ]]; then
        ok "[${sh_name}] ... with no terminal the project is created, with the warning"
    else
        fail "[${sh_name}] the key/email warning stopped a run with no terminal"; show
    fi
    run "${sh}" 'git-add-project Acme GitHub me@acme.example ABCDEF1234567890 "Me" --no-cli; echo "RC $?"' 'T_GPG_UID=Me <ME@acme.example>'
    if hasx "RC 0" && ! has "Unverified"; then
        ok "[${sh_name}] ... and a user ID with the email, in any case, is not warned about"
    else
        fail "[${sh_name}] a matching user ID was warned about"; show
    fi

    # 19. git-update-project recreates a missing profile with its name.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example "" "Alice Example" --no-cli >/dev/null; rm "${HOME}/.config/git/profiles/acme-github.inc"; git-update-project Acme GitHub --email c@acme.example; echo "RC $?"'
    if hasx "RC 0" && [[ "$(prof acme-github user.name)" == "Alice Example" && "$(prof acme-github user.email)" == "c@acme.example" ]]; then
        ok "[${sh_name}] git-update-project recreates a missing profile with the manifest's name"
    else
        fail "[${sh_name}] the recreated profile lost its name"; show
    fi

    # 20. --email is checked.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example "" "Me" --no-cli >/dev/null; git-update-project Acme GitHub --email notanemail; echo "RC $?"'
    if hasx "RC 1" && [[ "$(prof acme-github user.email)" == "me@acme.example" && "$(mf '.projects[0].email')" == "me@acme.example" ]]; then
        ok "[${sh_name}] git-update-project --email notanemail: exit 1, profile and manifest unchanged"
    else
        fail "[${sh_name}] git-update-project accepted a bad email"; show
    fi

    # 21. Guided git-update-project.
    run "${sh}" 'T_ASK=0 git-add-project Acme GitHub me@acme.example "" "Old Name" --no-cli >/dev/null; git-update-project; echo "RC $?"' T_ASK=1 T_ANSWERS='1|2|New Name|'
    if hasx "RC 0" && [[ "$(prof acme-github user.name)" == "New Name" && "$(mf '.projects[0].name')" == "New Name" ]] \
        && has "PICK: Project to change" && has "PICK: Change Acme/GitHub"; then
        ok "[${sh_name}] guided git-update-project: pick the project, choose Name, type it, Enter applies"
    else
        fail "[${sh_name}] the guided update did not change the name"; show
    fi
    run "${sh}" 'T_ASK=0 git-add-project Acme GitHub me@acme.example "" "Old Name" --no-cli >/dev/null; git-update-project Acme GitHub; echo "RC $?"' T_ASK=1 T_ANSWERS='q'
    if hasx "RC 1" && has "Nothing changed" && [[ "$(prof acme-github user.name)" == "Old Name" ]]; then
        ok "[${sh_name}] guided git-update-project: q at the menu changes nothing"
    else
        fail "[${sh_name}] q at the update menu changed something"; show
    fi

    # 22. Guided git-remove-project.
    run "${sh}" 'T_ASK=0 git-add-project Acme GitHub me@acme.example "" "Me" --no-cli >/dev/null; git-remove-project; echo "RC $?"' T_ASK=1 T_ANSWERS='1|y'
    if hasx "RC 0" && [[ "$(mf '.projects | length')" -eq 0 && ! -e "${PROFILES}/acme-github.inc" ]] && has "PICK: Project to remove"; then
        ok "[${sh_name}] guided git-remove-project: pick the project, confirm y, and it is gone"
    else
        fail "[${sh_name}] the guided remove did not remove the project"; show
    fi

    # 23. The NAME column.
    local tab; tab="$(printf '\t')"
    run "${sh}" 'workbench_table() { command cat; }; git-add-project Acme GitHub me@acme.example "" "Alice Example" --no-cli >/dev/null; git-add-project Plain GitHub me@plain.example --no-cli >/dev/null; git-list-projects' T_GNAME=1
    if grep -qF "CONTEXT${tab}PROVIDER${tab}NAME${tab}EMAIL" "${WORK}/out.log" \
        && grep -qF "Acme${tab}GitHub${tab}Alice Example${tab}me@acme.example" "${WORK}/out.log" \
        && grep -qF "Plain${tab}GitHub${tab}(global)${tab}me@plain.example" "${WORK}/out.log"; then
        ok "[${sh_name}] git-list-projects: NAME shows the project's name, or (global)"
    else
        fail "[${sh_name}] the NAME column is wrong"; show
    fi
    run "${sh}" 'workbench_table() { command cat; }; git-add-project Plain GitHub me@plain.example --no-cli >/dev/null; git-list-projects'
    if grep -qF "Plain${tab}GitHub${tab}✗ none${tab}me@plain.example" "${WORK}/out.log"; then
        ok "[${sh_name}] git-list-projects: NAME shows ✗ none when no name applies"
    else
        fail "[${sh_name}] a project with no name is not marked"; show
    fi

    # 24. git-sync-projects --status.
    run "${sh}" 'git-add-project Acme GitHub me@acme.example "" "Alice Example" --no-cli >/dev/null; git-add-project Plain GitHub me@plain.example --no-cli >/dev/null; git-sync-projects --status'
    if [[ "$(count 'name: ✗ none')" -eq 1 ]] && grep -q 'name: ✗ none, so git refuses to commit here: git-update-project Plain GitHub --name' "${WORK}/out.log"; then
        ok "[${sh_name}] git-sync-projects --status flags only the project with no name"
    else
        fail "[${sh_name}] --status did not flag exactly the project with no name"; show
    fi
    run "${sh}" 'git-add-project Plain GitHub me@plain.example --no-cli >/dev/null; git-sync-projects --status' T_GNAME=1
    if [[ "$(count 'name: ✗ none')" -eq 0 ]]; then
        ok "[${sh_name}] ... and flags nothing when a global name applies"
    else
        fail "[${sh_name}] --status flagged a project while a global name applies"; show
    fi
}

SHELLS="bash"
if command -v zsh &>/dev/null; then
    SHELLS="bash zsh"
elif [[ -n "${CI:-}" ]]; then
    fail "zsh is not installed; the zsh checks did not run"
else
    echo "SKIP: zsh not installed — zsh checks not run"
fi

for sh_name in ${SHELLS}; do
    helper_checks "${sh_name}"
done

if [[ -z "${YQ_FOUND}" ]]; then
    echo "SKIP: mikefarah yq v4 not installed — the command checks did not run (set WB_TEST_YQ to run them)"
else
    for sh_name in ${SHELLS}; do
        command_checks "${sh_name}"
    done
fi

echo
echo "==============================="
echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
echo "==============================="
[[ "${FAILED}" -eq 0 ]]
