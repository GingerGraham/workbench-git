#!/usr/bin/env bash
# ~/.config/direnv/lib/workbench-git-context.sh
# Deployed by workbench-git — do not edit; regenerated on every sync.
# No user content lives here; per-project overrides belong in .envrc.local.
#
# direnv sources every *.sh in $XDG_CONFIG_HOME/direnv/lib/ into its own
# stdlib before evaluating any .envrc, and dispatches `use foo <args>` to a
# function named `use_foo`. This file backs:
#
#   use git_context <gh|glab|gt|fj> <context-slug> [host]
#
# See this repo's README.md#cli-context.
#
# NOTE: .envrc files — and this stdlib file — run inside direnv's own bash
# subshell, not the user's interactive shell. workbench-core's log_info/
# log_warn are never loaded here, so log_status/log_error (direnv's own
# stdlib) are used instead. This is the one place in workbench-git where
# that substitution is correct — do not "fix" it to use the usual helpers.

use_git_context() {
    local cli="${1:-}" ctx="${2:-}" host="${3:-}"
    # Hardcoded to ${HOME}/.config/git, matching shell/git.sh exactly (e.g.
    # _git_cli_config_dir) — not XDG-driven, unlike this file's own path
    # under $XDG_CONFIG_HOME/direnv/lib/. If XDG_CONFIG_HOME were honoured
    # here instead, a user with it set to a non-default location would get
    # GH_CONFIG_DIR pointed at an empty directory while git.sh keeps
    # writing to ${HOME}/.config/git, silently breaking CLI context wiring.
    local base="${HOME}/.config/git"

    [[ -z "${cli}" || -z "${ctx}" ]] && {
        log_status "use git_context: usage: use git_context <gh|glab|gt|fj> <context> [host]"
        return 1
    }

    case "${cli}" in
        gh)
            export GH_CONFIG_DIR="${base}/gh/${ctx}"
            [[ -n "${host}" ]] && export GH_HOST="${host}"

            # Context-aware token export — opt-in (security review M7), off
            # by default. Enable with
            #   export WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN=true
            # in ~/.config/workbench/local/settings.sh. It must be exported:
            # direnv evaluates .envrc in a child bash process. Costs one
            # keyring read per entry into a project tree. No glab
            # equivalent: glab has no non-interactive token-print command
            # matching `gh auth token`.
            #
            # Whenever opt-in is on, always take ownership of
            # GITHUB_PERSONAL_ACCESS_TOKEN below — an unauthenticated
            # context (no gh token, or gh itself missing) must not leave
            # the previous context's (or the out-of-tree fallback's) token
            # exported, or anything reading the variable silently acts as
            # the wrong account. direnv snapshots and restores the outer
            # value on leaving the tree, so the unset is scoped correctly.
            if [[ "${WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN:-false}" == "true" ]]; then
                local _tok=""
                command -v gh >/dev/null 2>&1 && _tok="$(gh auth token 2>/dev/null)"
                if [[ -n "${_tok}" ]]; then
                    export GITHUB_PERSONAL_ACCESS_TOKEN="${_tok}"
                else
                    unset GITHUB_PERSONAL_ACCESS_TOKEN
                fi
            fi
            ;;
        glab)
            export GLAB_CONFIG_DIR="${base}/glab/${ctx}"
            [[ -n "${host}" ]] && export GITLAB_HOST="${host}"
            :
            ;;
        gt)
            export GITEA_CLI_CONFIG_DIR="${base}/gt/${ctx}"
            # gt takes the instance as a URL; workbench-git hosts are
            # hostname[:port] and https (workbench-core D153).
            [[ -n "${host}" ]] && export GITEA_CLI_HOST="https://${host}"
            :
            ;;
        fj)
            # fj has no variable for its keys file; it uses
            # $XDG_DATA_HOME/forgejo-cli/keys.json. Exporting XDG_DATA_HOME
            # here would move every tool's data in the project tree, so a
            # workbench-git shim, first on PATH, sets it for fj's own process
            # only (files/shims/fj). macOS fj ignores XDG_DATA_HOME, so no
            # shim there. fj picks its host from the git remote; there is no
            # host variable to set.
            export WORKBENCH_GIT_FJ_DATA_HOME="${base}/fj/${ctx}"
            if [[ "$(uname -s)" == "Linux" ]]; then
                PATH_add "${HOME}/.local/share/workbench/modules/git/files/shims"
            fi
            :
            ;;
        *)
            log_status "use git_context: unknown CLI '${cli}'"
            return 1
            ;;
    esac
}

# _wb_git_projects_displaced — true when ~/.gitconfig has settings after
# workbench-git's project block. git takes the last value, so those settings
# beat every project profile. `gh auth login` and `gh auth setup-git` append a
# credential helper there, and 1Password's "Edit Automatically" a signing key.
_wb_git_projects_displaced() {
    local config="${HOME}/.gitconfig"
    [[ -f "${config}" ]] || return 1
    awk '
        $0 == "# <<< workbench git/gitconfig over <<<" { past_block = 1; next }
        past_block && NF && $0 !~ /^[[:space:]]*[#;]/ { displaced = 1; exit }
        END { exit (displaced ? 0 : 1) }
    ' "${config}"
}

# _wb_git_projects_settle — put the block back at the end when it's displaced.
# Runs as you enter a project. It costs one awk when nothing is wrong. Never
# fails the .envrc.
_wb_git_projects_settle() {
    _wb_git_projects_displaced || return 0
    command -v wb >/dev/null 2>&1 && wb files settle git </dev/null >/dev/null 2>&1
    if _wb_git_projects_displaced; then
        log_status "workbench-git: settings at the end of ~/.gitconfig override this project's. Check: wb files status git"
    else
        log_status "workbench-git: moved the project settings back to the end of ~/.gitconfig"
    fi
    return 0
}

# use workbench_context <context-slug>
# Written into every generated .envrc, after any `use git_context` line and
# before .envrc.local is sourced. Exports WORKBENCH_CONTEXT, then runs each
# _wb_context_hook_<name> function that another module's file in this
# directory defines, in name order, passing the slug. A hook that fails is
# reported, and the others still run. workbench-ai is the first module to
# add one (Claude Contexts; workbench-core docs/decisions-log.md).
use_workbench_context() {
    local ctx="${1:-}" hooks hook
    case "${ctx}" in
        ''|*[!a-z0-9._-]*)
            log_error "use workbench_context: usage: use workbench_context <context> (a-z 0-9 . _ -)"
            return 1
            ;;
    esac
    export WORKBENCH_CONTEXT="${ctx}"
    _wb_git_projects_settle
    # declare -F: direnv evaluates in bash, never zsh. awk variable names
    # avoid gawk keywords (no `func`).
    hooks="$(declare -F | awk '{ print $3 }' | grep '^_wb_context_hook_' | sort)"
    # shellcheck disable=SC2086  # function names: one word each
    for hook in ${hooks}; do
        "${hook}" "${ctx}" || log_error "use workbench_context: ${hook} failed for '${ctx}'"
    done
}
