#!/usr/bin/env bash
# shell/git.sh — workbench-git
# Git tool configuration — aliases and helper functions.
# Registered at tier: tools (workbench.yml) — sourced unconditionally by
# the loader; individual functions below guard on `command -v git` and on
# the CLI-context CLIs (gh, glab, …) themselves where it matters.
#
# Project management functions manage three things in sync:
#   1. ~/.config/git/projects.yml        — on-machine manifest (source of truth)
#   2. ~/.config/git/project-includes    — includeIf file sourced by ~/.gitconfig
#   3. ~/.config/git/profiles/<n>.inc    — per-project identity files
#
# Ported from workbench-precursor's tools/git.sh (ARCHITECTURE.md §3).
# Deliberate simplification from the donor: precursor also mirrored every
# manifest change into Ansible's `host_vars/localhost.yml` (gated on
# `DOTFILES_REPO_DIR`, set by `install.sh`) so a later Ansible re-run stayed
# convergent with live edits. workbench-core has no equivalent host_vars
# concept — `wb apply` never re-renders this module's config from a second
# source of truth — so that entire mirror (DOTFILES_REPO_DIR detection, the
# _git_host_vars_* helpers, and every call site invoking them) is dropped
# rather than carried forward as permanently-dead code. `projects.yml` is
# now the *only* source of truth. Ansible's one-time `~/.gitconfig`
# templating is replaced by two workbench-core gitconfig layers
# (workbench.yml `layers:`, workbench-core docs/decisions-log.md D82) for
# the module's defaults and project contexts, plus the interactive
# `git-setup-identity` below for the values only you can supply.
#
# Projects with a `cli` set (one of the CLI-context CLIs, see "CLI
# descriptors" below) additionally get, via the CLI wiring routine
# (_git_wire_project_cli):
#   4. ~/.config/git/<cli>/<context-slug>/  — per-context CLI config dir
#   5. <project-dir>/.envrc                 — direnv activation of it
#   6. the [credential] section in the profile .inc from #3
# See the "CLI context" section in this repo's README.md.
#
# Requires: yq v4 (mikefarah/yq) for manifest operations — see install-yq
# in shell/installers.sh.

# ── aliases ───────────────────────────────────────────────────────────────────
# Defined through workbench_alias_define (workbench-core, Core API 1.10), never
# a bare `alias`: a name that is already an alias or a function in the user's
# shell is left as it is, workbench's version is not defined, and the loader
# says so once. Keep each value's quoting as written.

workbench_alias_define gitgraph git "git log --oneline --graph --decorate --all"
workbench_alias_define gst git "git status"
workbench_alias_define gstp git "git status --porcelain"
workbench_alias_define gcl git "git clone"
workbench_alias_define gcm git "git commit -m"
workbench_alias_define gca git "git commit --amend --no-edit"
workbench_alias_define gco git "git checkout"
workbench_alias_define gcb git "git checkout -b"
workbench_alias_define gpl git "git pull"
workbench_alias_define gplr git "git pull --rebase"
workbench_alias_define gps git "git push"
workbench_alias_define gpsh git "git push"
workbench_alias_define gpf git "git push --force-with-lease"
workbench_alias_define gf git "git fetch"
workbench_alias_define gfa git "git fetch --all"
workbench_alias_define gfp git "git fetch --prune"
workbench_alias_define grs git "git restore"
workbench_alias_define grst git "git restore"
workbench_alias_define gsw git "git switch"
workbench_alias_define gswm git "git switch main"
workbench_alias_define gswc git "git switch -c"
workbench_alias_define gaa git "git add --all"
workbench_alias_define gap git "git add -p"
workbench_alias_define gd git "git diff"
workbench_alias_define gds git "git diff --staged"
workbench_alias_define glo git "git log --oneline --graph --decorate"
workbench_alias_define grb git "git rebase"
workbench_alias_define grbi git "git rebase -i"
workbench_alias_define gstash git "git stash"
workbench_alias_define gpop git "git stash pop"
workbench_alias_define gbr git "git branch"
workbench_alias_define gba git "git branch -a"
workbench_alias_define gbdl git "git branch -d"
workbench_alias_define gbd git "git branch -D"
workbench_alias_define gitkeep git 'find . -type d -empty -exec touch {}/.gitkeep \;'
workbench_alias_define gitcleanup git "git-cleanup"

# lazygit (wb tools install lazygit): `lg` opens it. Defined only when
# lazygit is installed, so the name stays free for anything else until then.
_wb_declare_availability lazygit lg
if command -v lazygit &>/dev/null; then
    workbench_alias_define lg git "lazygit"
fi

_git_gh_copilot_present() {
    command -v gh &>/dev/null || return 1
    [[ -d "${HOME}/.local/share/gh/extensions/gh-copilot" \
        || -d "${HOME}/.config/gh/extensions/gh-copilot" ]]
}
_wb_alias_availability --needs "gh with the gh-copilot extension" --install gh \
    _git_gh_copilot_present copilot upgrade-copilot

if _git_gh_copilot_present; then
    # Not over a real `copilot` on PATH: workbench-ai installs GitHub's
    # standalone Copilot CLI under that name.
    case "$(command -v copilot 2>/dev/null)" in
        /*) ;;
        *)  workbench_alias_define copilot git "gh copilot" ;;
    esac
    workbench_alias_define upgrade-copilot git "gh extension upgrade gh-copilot"
fi

# ── functions: git helpers ────────────────────────────────────────────────────

# Remove local branches whose remote tracking branch is gone.
git-cleanup() {
    local branch
    git fetch -p || return 1
    # %(upstream:track) is "[gone]" when the remote branch was deleted.
    while IFS= read -r branch; do
        [[ -z "${branch}" ]] && continue
        log_info "Deleting branch ${branch}"
        git branch -D "${branch}" \
            || log_warn "Could not delete ${branch} (checked out in a worktree? remove it with: git worktree remove <path>)"
    done < <(git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads \
                | awk '$2 == "[gone]" { print $1 }')
}

# The main worktree's path (the repository root), from any worktree or
# subdirectory of it. Empty outside a repository.
_git_main_worktree() { git worktree list --porcelain 2>/dev/null | awk '/^worktree /{ sub(/^worktree /, ""); print; exit }'; }

# Git worktree helper — checkout or create a worktree for a branch.
#
# Usage:
#   gwt <branch>                   Checkout existing branch into <repo root>/.worktrees/
#   gwt --local <branch>           Put it in ./<branch> in the current directory instead
#                                  (slashes become dashes: feat/x -> ./feat-x)
#   gwt -b <new-branch> [base]     Create new branch from base (default: current)
#
gwt() {
    local branch use_local=false create_new=false base_branch="" worktree_dir

    while [[ $# -gt 0 ]]; do
        case $1 in
            --local) use_local=true; shift ;;
            -b)
                create_new=true; shift
                branch="$1"; shift
                if [[ -n "$1" && "$1" != --* ]]; then
                    base_branch="$1"; shift
                fi
                ;;
            *)
                [[ -z "${branch}" ]] && branch="$1"
                shift
                ;;
        esac
    done

    if [[ -z "${branch}" ]]; then
        echo "Git worktree helper"
        echo "Create or checkout a git worktree for a branch."
        echo ""
        echo "Usage: gwt [--local] <branch-name>"
        echo "   or: gwt [--local] -b <new-branch> [base-branch]"
        echo ""
        echo "Worktrees go in <repo root>/.worktrees/<branch>; --local puts one in"
        echo "./<branch> in the current directory. Slashes become dashes (feat/x -> feat-x)."
        return 1
    fi

    worktree_dir="$(_git_main_worktree)"
    if [[ -z "${worktree_dir}" ]]; then
        echo "Not in a git repository"; return 1
    fi
    worktree_dir="${worktree_dir}/.worktrees"

    if [[ "${create_new}" == false ]]; then
        if ! git branch --list "${branch}" | grep -q "${branch}" && \
           ! git branch -r --list "origin/${branch}" | grep -q "${branch}"; then
            log_error "Branch '${branch}' not found locally or in origin."
            return 1
        fi
    fi

    local target_dir
    if "${use_local}"; then
        target_dir="./${branch//\//-}"
    else
        target_dir="${worktree_dir}/${branch//\//-}"
        mkdir -p "${worktree_dir}"
    fi

    if "${create_new}"; then
        if [[ -n "${base_branch}" ]]; then
            git worktree add -b "${branch}" "${target_dir}" "${base_branch}"
        else
            git worktree add -b "${branch}" "${target_dir}"
        fi
    else
        git worktree add "${target_dir}" "${branch}"
    fi
}

gwt-cd() {
    local branch="$1"

    if [[ -z "${branch}" ]]; then
        echo "Git worktree cd helper"
        echo "Change directory to the worktree for a branch."
        echo ""
        echo "Usage: gwt-cd <branch-name|main|master>"
        return 1
    fi

    if [[ "${branch}" == "main" || "${branch}" == "master" ]]; then
        # The main worktree, not --show-toplevel: from inside a linked
        # worktree that names the linked one.
        local repo_root
        repo_root="$(_git_main_worktree)"
        if [[ -n "${repo_root}" ]]; then
            builtin cd "${repo_root}" || return 1
        else
            echo "Not in a git repository"; return 1
        fi
    else
        # Not "path": in zsh that is PATH, so a local one would empty it.
        local wt_path
        wt_path="$(git worktree list --porcelain 2>/dev/null | awk -v b="refs/heads/${branch}" '
            /^worktree / { p = substr($0, 10) }
            $0 == "branch " b { print p; exit }')"
        if [[ -n "${wt_path}" ]]; then
            builtin cd "${wt_path}" || return 1
        else
            echo "Worktree for '${branch}' not found"; return 1
        fi
    fi
}

# _git_signing_format <key> — the gpg.format a user.signingkey value needs
# (workbench-core D160). git takes an SSH key as the public key text
# ("ssh-ed25519 AAAA…", "key::…") or as a path to a key file; a GPG key ID
# or fingerprint never contains a '/'. Everything else is OpenPGP.
_git_signing_format() {
    case "${1:-}" in
        ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*|key::*|*/*) echo "ssh" ;;
        *) echo "openpgp" ;;
    esac
}

# _git_signing_ready [format] [signing-agent] — the signer for that format
# is installed: gpg for openpgp; for ssh, op-ssh-sign when the agent is
# 1password, otherwise ssh-keygen (git's default gpg.ssh.program, and what
# workbench-git's wrapper runs; one set in your config is trusted as given).
# When it isn't, the key is still saved but signing is left off, so commits
# keep working.
_git_signing_ready() {
    if [[ "${1:-openpgp}" == "ssh" ]]; then
        if [[ "${2:-}" == "1password" ]]; then
            [[ -x "$(_git_op_ssh_sign_path)" ]] && return 0
            log_warn "1Password's op-ssh-sign is not at $(_git_op_ssh_sign_path): the signing key is saved, but commit and tag signing are left off. Install the 1Password app, or set WORKBENCH_GIT_OP_SSH_SIGN to where op-ssh-sign is, then re-run this."
            return 1
        fi
        command -v ssh-keygen &>/dev/null && return 0
        [[ -n "$(git config --get gpg.ssh.program 2>/dev/null)" ]] && return 0
        log_warn "ssh-keygen is not installed: the signing key is saved, but commit and tag signing are left off. Install OpenSSH, then re-run this to turn signing on."
        return 1
    fi
    command -v gpg &>/dev/null && return 0
    log_warn "gpg is not installed: the signing key is saved, but commit and tag signing are left off. Install gnupg, then re-run this to turn signing on."
    return 1
}

# _git_write_signing <config-file-args...> -- <key> [signing-agent]
# Writes user.signingkey and the gpg.format that key needs, then turns on
# commit and tag signing when the signer is installed. The format is always
# written: without it the key inherits gpg.format from ~/.gitconfig, and a
# global "ssh" (1Password's commit signing sets one) hands a GPG key ID to
# the SSH signer (D160). For an SSH key the signer for [signing-agent] is
# written too, see "SSH signing" below (D168). <config-file-args> is
# "--global" or "--file <path>".
_git_write_signing() {
    local -a where=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do
        where+=("$1")
        shift
    done
    shift
    local key="${1:-}" agent="${2:-}" format
    [[ -z "${key}" ]] && return 0
    format="$(_git_signing_format "${key}")"
    git config "${where[@]}" user.signingkey "${key}"
    git config "${where[@]}" gpg.format "${format}"
    if [[ "${format}" == "ssh" ]]; then
        _git_write_ssh_signer "${where[@]}" -- "${agent}"
    elif [[ "${where[*]}" != "--global" ]]; then
        # A profile that moves from an SSH key to a GPG key keeps no SSH
        # signer settings behind.
        git config "${where[@]}" --unset-all gpg.ssh.program 2>/dev/null || true
        git config "${where[@]}" --unset-all workbench.sshSigningAgent 2>/dev/null || true
        git config "${where[@]}" --unset-all gpg.ssh.allowedSignersFile 2>/dev/null || true
    fi
    if _git_signing_ready "${format}" "${agent}"; then
        git config "${where[@]}" commit.gpgsign true
        git config "${where[@]}" tag.gpgsign true
    fi
}

# _git_resolve_signing_key <key-id>
# Prints the key to save. With workbench-gpg loaded, gpg-resolve-signing-key
# (its public interface) turns a master key ID or fingerprint into its [S]
# signing subkey, the common mistake; it fails when the key has no signing
# subkey. Without workbench-gpg (or gpg), and for an SSH key, the key is
# used as given.
_git_resolve_signing_key() {
    if [[ -n "${1:-}" && "$(_git_signing_format "$1")" == "openpgp" ]] \
        && command -v gpg &>/dev/null && declare -f gpg-resolve-signing-key &>/dev/null; then
        gpg-resolve-signing-key "$1"
    else
        printf '%s\n' "${1:-}"
    fi
}

# _git_settle_layers — put workbench-git's project block back at the end of
# ~/.gitconfig, after anything appended since (1Password's "Edit
# Automatically" appends [user] signingkey and [gpg] format, which would
# otherwise win over every project profile). Core API 1.6; quiet, and a
# no-op where core isn't loaded.
_git_settle_layers() {
    command -v _wb_layers_settle &>/dev/null && _wb_layers_settle git
    return 0
}

# ── SSH signing (D168) ────────────────────────────────────────────────────────
#
# git signs with an SSH key through gpg.ssh.program (ssh-keygen by default),
# which finds the private key in the agent SSH_AUTH_SOCK names. Password
# managers run their own agents on their own sockets, and workbench-ssh routes
# hosts to them with IdentityAgent, which `ssh-keygen -Y sign` doesn't read;
# an IDE may have no SSH_AUTH_SOCK at all. So each project profile names its
# signer:
#
#   signing_agent   profile gets
#   1password       gpg.ssh.program = op-ssh-sign (1Password's own helper)
#   bitwarden       gpg.ssh.program = wb-ssh-sign, workbench.sshSigningAgent = <socket>
#   /abs/socket     gpg.ssh.program = wb-ssh-sign, workbench.sshSigningAgent = <socket>
#   default         nothing: ssh-keygen with SSH_AUTH_SOCK, or a key file
#
# wb-ssh-sign (files/bin/) reads workbench.sshSigningAgent from git config,
# sets SSH_AUTH_SOCK and runs ssh-keygen. git runs gpg.ssh.program without a
# shell, so the socket can't be set on the command the way D161 does for
# credential helpers. `auto` is resolved once, when a key is added or
# changed, and stored in projects.yml as signing_agent; git-sync-projects
# rewrites profiles from that and never asks an agent anything.

# ── SSH signing agents ──
# Known agents and where their sockets are. Paths with spaces are fine: every
# caller reads these one per line.

_git_ssh_agent_list() { echo "1password bitwarden"; }

# _git_ssh_agent_label <agent> — the name used in messages.
_git_ssh_agent_label() {
    case "${1:-}" in
        1password) echo "1Password" ;;
        bitwarden) echo "Bitwarden" ;;
        default)   echo "SSH_AUTH_SOCK" ;;
        *)         echo "${1:-}" ;;
    esac
}

# _git_ssh_agent_sockets <agent> — candidate socket paths, most likely first.
_git_ssh_agent_sockets() {
    local os; os="$(uname -s)"
    case "${1:-}" in
        1password)
            if [[ "${os}" == "Darwin" ]]; then
                printf '%s\n' "${HOME}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
            fi
            printf '%s\n' "${HOME}/.1password/agent.sock" ;;
        bitwarden)
            if [[ "${os}" == "Darwin" ]]; then
                printf '%s\n' "${HOME}/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock"
            fi
            # Native app, the Flathub Flatpak, then the snap. The Flatpak's
            # other socket, cache/com.bitwarden.desktop/s.bw, is not an SSH
            # agent.
            printf '%s\n' "${HOME}/.bitwarden-ssh-agent.sock"
            printf '%s\n' "${HOME}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
            printf '%s\n' "${HOME}/snap/bitwarden/current/.bitwarden-ssh-agent.sock" ;;
    esac
    return 0
}

# _git_ssh_agent_socket <agent> — the newest candidate that exists as a
# socket, else the first candidate. Checks files only; asks nothing. Newest,
# not first: Bitwarden leaves its socket file behind when it exits and
# recreates it when it starts, so after a move from the native app to the
# Flatpak both files exist and only the newer one answers.
_git_ssh_agent_socket() {
    local candidates sock first="" newest=""
    candidates="$(_git_ssh_agent_sockets "$1")"
    while IFS= read -r sock; do
        [[ -z "${sock}" ]] && continue
        [[ -z "${first}" ]] && first="${sock}"
        [[ -S "${sock}" ]] || continue
        if [[ -z "${newest}" || "${sock}" -nt "${newest}" ]]; then
            newest="${sock}"
        fi
    done <<< "${candidates}"
    printf '%s\n' "${newest:-${first}}"
}

# _git_op_ssh_sign_path — where 1Password's op-ssh-sign is.
# WORKBENCH_GIT_OP_SSH_SIGN overrides it, for an install elsewhere.
_git_op_ssh_sign_path() {
    if [[ -n "${WORKBENCH_GIT_OP_SSH_SIGN:-}" ]]; then
        printf '%s\n' "${WORKBENCH_GIT_OP_SSH_SIGN}"
    elif [[ "$(uname -s)" == "Darwin" ]]; then
        echo "/Applications/1Password.app/Contents/MacOS/op-ssh-sign"
    else
        echo "/opt/1Password/op-ssh-sign"
    fi
}

# ── end SSH signing agents ──

# _git_ssh_sign_wrapper — wb-ssh-sign, deployed by this module's manifest.
_git_ssh_sign_wrapper() {
    echo "${HOME}/.local/share/workbench/modules/git/files/bin/wb-ssh-sign"
}

# _git_allowed_signers_file — generated from projects.yml for local
# verification (git log --show-signature). Each SSH project's profile points
# gpg.ssh.allowedSignersFile at it; the global setting is never touched.
_git_allowed_signers_file() {
    echo "${HOME}/.config/git/allowed_signers"
}

# _git_ssh_key_line <key> — the public key line ("type base64 [comment]") for
# a user.signingkey value: key text, "key::<text>", or a path to a key file
# (a private key's ".pub" next to it is used). Fails when there is none.
_git_ssh_key_line() {
    local key="${1:-}" file line
    # Key text first: its base64 can contain '/', which would otherwise read
    # as a path.
    case "${key}" in
        key::*) key="${key#key::}" ;;
        ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*) ;;
        */*)
            file="$(_git_ssh_key_expand "${key}")"
            if [[ -f "${file}" ]]; then
                line="$(head -n 1 "${file}" 2>/dev/null)"
                case "${line}" in
                    -----BEGIN*) line="" ;;
                esac
            fi
            if [[ -z "${line}" && -f "${file}.pub" ]]; then
                line="$(head -n 1 "${file}.pub" 2>/dev/null)"
            fi
            [[ -z "${line}" ]] && return 1
            key="${line}" ;;
    esac
    case "${key}" in
        ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*) printf '%s\n' "${key}" ;;
        *) return 1 ;;
    esac
}

# _git_ssh_key_blob <key> — "type base64", the part that identifies a key.
_git_ssh_key_blob() {
    local line
    line="$(_git_ssh_key_line "$1")" || return 1
    awk '{ print $1 " " $2; exit }' <<< "${line}"
}

# _git_ssh_agent_keys <socket> — the agent's public keys, one per line.
# Returns 0 with keys, 1 when the agent answers with none, 2 when nothing
# answers on that socket.
_git_ssh_agent_keys() {
    local sock="$1" out rc
    [[ -S "${sock}" ]] || return 2
    command -v ssh-add &>/dev/null || return 2
    out="$(SSH_AUTH_SOCK="${sock}" ssh-add -L 2>/dev/null)"; rc=$?
    case "${rc}" in
        0) printf '%s\n' "${out}"; return 0 ;;
        1) return 1 ;;
        *) return 2 ;;
    esac
}

# _git_ssh_keys_have_blob <keys> <blob> — the agent's list holds the key.
_git_ssh_keys_have_blob() {
    local t b
    t="${2%% *}"
    b="${2#* }"
    awk -v t="${t}" -v b="${b}" '$1 == t && $2 == b { f = 1 } END { exit !f }' <<< "${1}"
}

# _git_ssh_signer_resolve <key> <requested>
# Prints the signing_agent to store: 1password, bitwarden, default, or an
# absolute socket path. <requested> is auto (or empty), or one of those.
# auto asks each known agent for its key list (ssh-add -L, which shows no
# prompt for Bitwarden even when locked), in this order: 1Password (only
# when op-ssh-sign is installed), Bitwarden, then SSH_AUTH_SOCK. Messages
# go to stderr; stdout is the value.
_git_ssh_signer_resolve() {
    local key="$1" requested="${2:-auto}"
    case "${requested}" in
        1password)
            [[ -x "$(_git_op_ssh_sign_path)" ]] \
                || log_warn "1Password's op-ssh-sign is not at $(_git_op_ssh_sign_path) yet; signing stays off until it is." >&2
            echo "1password"; return 0 ;;
        bitwarden|default)
            echo "${requested}"; return 0 ;;
        /*)
            case "${requested}" in
                *$'\n'*) log_error "--signing-agent must be one line" >&2; return 1 ;;
            esac
            [[ -S "${requested}" ]] || log_warn "No agent is listening on ${requested} right now. Saved anyway; start the agent before signing." >&2
            printf '%s\n' "${requested}"; return 0 ;;
        auto|"") ;;
        *)
            log_error "--signing-agent must be auto, 1password, bitwarden, default, or an absolute socket path (got '${requested}')" >&2
            return 1 ;;
    esac

    local blob
    if ! blob="$(_git_ssh_key_blob "${key}")"; then
        log_warn "Couldn't read the public key from '${key}', so its agent wasn't looked for. git will sign with ssh-keygen and SSH_AUTH_SOCK." >&2
        echo "default"; return 0
    fi

    local agent sock keys rc empty=""
    for agent in $(_git_ssh_agent_list); do
        if [[ "${agent}" == "1password" && ! -x "$(_git_op_ssh_sign_path)" ]]; then
            continue
        fi
        sock="$(_git_ssh_agent_socket "${agent}")"
        [[ -S "${sock}" ]] || continue
        log_info "Looking for the key in $(_git_ssh_agent_label "${agent}")'s SSH agent..." >&2
        keys="$(_git_ssh_agent_keys "${sock}")"; rc=$?
        if [[ "${rc}" -eq 0 ]] && _git_ssh_keys_have_blob "${keys}" "${blob}"; then
            log_info "Signing through $(_git_ssh_agent_label "${agent}")" >&2
            echo "${agent}"; return 0
        fi
        [[ "${rc}" -eq 1 ]] && empty="${empty:+${empty}, }$(_git_ssh_agent_label "${agent}")"
    done

    if [[ -n "${SSH_AUTH_SOCK:-}" ]]; then
        keys="$(_git_ssh_agent_keys "${SSH_AUTH_SOCK}")"; rc=$?
        if [[ "${rc}" -eq 0 ]] && _git_ssh_keys_have_blob "${keys}" "${blob}"; then
            log_info "Signing through the agent SSH_AUTH_SOCK names" >&2
            echo "default"; return 0
        fi
    fi

    if [[ -n "${empty}" ]]; then
        log_warn "${empty}: the SSH agent is running but lists no keys. Unlock the app once, then run this again with --signing-agent auto." >&2
    else
        log_warn "The key isn't in any SSH agent workbench-git knows (1Password, Bitwarden, SSH_AUTH_SOCK). git will sign with ssh-keygen and SSH_AUTH_SOCK. If another agent holds it, pass --signing-agent <socket path>." >&2
    fi
    echo "default"
}

# _git_write_ssh_signer <config-file-args...> -- <signing-agent>
# Writes the signer for an SSH key: see the table at the top of this section.
# In a profile it replaces whatever signer was there and points
# gpg.ssh.allowedSignersFile at the generated file. Globally it writes only
# when no gpg.ssh.program is set: one there (1Password's "Edit
# Automatically" writes one) is the user's.
_git_write_ssh_signer() {
    local -a where=()
    while [[ $# -gt 0 && "$1" != "--" ]]; do
        where+=("$1")
        shift
    done
    shift
    local agent="${1:-}" sock="" program=""

    if [[ "${where[*]}" == "--global" ]]; then
        if [[ -n "$(git config --global --get gpg.ssh.program 2>/dev/null)" ]]; then
            log_info "Kept your global gpg.ssh.program: $(git config --global --get gpg.ssh.program)"
            return 0
        fi
    else
        git config "${where[@]}" --unset-all gpg.ssh.program 2>/dev/null || true
        git config "${where[@]}" --unset-all workbench.sshSigningAgent 2>/dev/null || true
        git config "${where[@]}" gpg.ssh.allowedSignersFile "$(_git_allowed_signers_file)"
    fi

    case "${agent}" in
        1password) program="$(_git_op_ssh_sign_path)" ;;
        bitwarden) sock="$(_git_ssh_agent_socket bitwarden)" ;;
        /*)        sock="${agent}" ;;
    esac
    [[ -n "${sock}" ]] && program="$(_git_ssh_sign_wrapper)"

    [[ -n "${program}" ]] && git config "${where[@]}" gpg.ssh.program "${program}"
    [[ -n "${sock}" ]] && git config "${where[@]}" workbench.sshSigningAgent "${sock}"
    return 0
}

# _git_regenerate_allowed_signers — one line per SSH-signing project:
#   <email> namespaces="git" <type> <base64>
# Rebuilt whole every time, and removed when no project signs with SSH. Both
# only when it is the file workbench-git wrote (first line is its header): a
# non-empty file without it is the user's, and is left alone with a warning.
_git_regenerate_allowed_signers() {
    local manifest file tmp count
    manifest="$(_git_manifest)"
    file="$(_git_allowed_signers_file)"
    [[ -f "${manifest}" ]] || return 0
    count=$(yq '.projects | length' "${manifest}")
    tmp="$(mktemp)" || return 1
    printf '# Generated by workbench-git from ~/.config/git/projects.yml — edits are overwritten.\n' > "${tmp}"

    local i key email blob written=0
    for (( i=0; i<count; i++ )); do
        key=$(yq   ".projects[${i}].signing_key // \"\"" "${manifest}")
        email=$(yq ".projects[${i}].email // \"\""       "${manifest}")
        [[ -z "${key}" || -z "${email}" ]] && continue
        [[ "$(_git_signing_format "${key}")" == "ssh" ]] || continue
        blob="$(_git_ssh_key_blob "${key}")" || continue
        printf '%s namespaces="git" %s\n' "${email}" "${blob}" >> "${tmp}"
        written=$((written + 1))
    done

    if [[ -s "${file}" && "$(head -n 1 "${file}")" != "# Generated by workbench-git"* ]]; then
        command rm -f "${tmp}"
        [[ "${written}" -eq 0 ]] \
            || log_warn "${file} wasn't written by workbench-git, so it is left as it is and your projects' SSH keys aren't in it: git log --show-signature may not verify them. Move it aside and run git-sync-projects to have workbench-git write it."
        return 0
    fi
    if [[ "${written}" -eq 0 ]]; then
        command rm -f "${tmp}" "${file}"
        return 0
    fi
    mkdir -p "$(dirname "${file}")" || { command rm -f "${tmp}"; return 1; }
    command mv "${tmp}" "${file}"
}

# _git_ssh_keys_collect — every SSH public key workbench-git can see, one per
# line as "<source>\t<key line>", first sighting of each key only: 1Password
# (when op-ssh-sign is installed), Bitwarden, SSH_AUTH_SOCK, then
# ~/.ssh/*.pub. Asks the agents for their lists; never shows a prompt for
# Bitwarden.
_git_ssh_keys_collect() {
    local seen="" agent sock keys line blob src files f
    for agent in $(_git_ssh_agent_list) default; do
        if [[ "${agent}" == "1password" && ! -x "$(_git_op_ssh_sign_path)" ]]; then
            continue
        fi
        if [[ "${agent}" == "default" ]]; then
            sock="${SSH_AUTH_SOCK:-}"
        else
            sock="$(_git_ssh_agent_socket "${agent}")"
        fi
        [[ -n "${sock}" ]] || continue
        keys="$(_git_ssh_agent_keys "${sock}")" || continue
        src="$(_git_ssh_agent_label "${agent}")"
        while IFS= read -r line; do
            [[ -z "${line}" ]] && continue
            blob="$(awk '{ print $1 " " $2; exit }' <<< "${line}")"
            grep -qxF -- "${blob}" <<< "${seen}" && continue
            seen="${seen}${blob}"$'\n'
            printf '%s\t%s\n' "${src}" "${line}"
        done <<< "${keys}"
    done

    files="$(find "${HOME}/.ssh" -maxdepth 1 -type f -name '*.pub' 2>/dev/null | sort)"
    while IFS= read -r f; do
        [[ -z "${f}" ]] && continue
        line="$(head -n 1 "${f}" 2>/dev/null)"
        case "${line}" in
            ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*) ;;
            *) continue ;;
        esac
        blob="$(awk '{ print $1 " " $2; exit }' <<< "${line}")"
        grep -qxF -- "${blob}" <<< "${seen}" && continue
        seen="${seen}${blob}"$'\n'
        # shellcheck disable=SC2088  # a label for the list, not a path
        printf '%s\t%s\n' "~/.ssh/${f##*/}" "${line}"
    done <<< "${files}"
    return 0
}

# _git_can_ask — a person is there to answer a prompt.
_git_can_ask() { [[ -t 0 ]]; }

# _git_pick_ssh_key — asks which of _git_ssh_keys_collect's keys to use, and
# prints the chosen key line. Used when "ssh" is given as the key. Core's
# workbench_pick (Core API 1.17) does the asking; a host still on an older
# core gets a plain numbered list on stderr.
_git_pick_ssh_key() {
    if ! _git_can_ask; then
        log_error "'ssh' as the signing key picks from a list, which needs a terminal. Pass the key text instead; git-signing-keys lists them." >&2
        return 1
    fi
    local rows n=0 row ans line=""
    rows="$(_git_ssh_keys_collect)"
    if [[ -z "${rows}" ]]; then
        log_error "No SSH keys found in 1Password, Bitwarden, SSH_AUTH_SOCK or ~/.ssh/*.pub. Unlock your password manager's app, or create a key, and try again." >&2
        return 1
    fi
    if command -v workbench_pick &>/dev/null; then
        line="$({
            printf 'WHERE\tTYPE\tCOMMENT\tKEY\n'
            awk -F '\t' '{
                split($2, part, " ")
                comment = $2
                sub(/^[^ ]+ +[^ ]+ */, "", comment)
                if (comment == "") comment = substr(part[2], 1, 16) "..."
                print $1 "\t" part[1] "\t" comment "\t" $2
            }' <<< "${rows}"
        } | workbench_pick --prompt "Signing key" --value-column 4 --hide-value)" || {
            log_error "No signing key chosen" >&2
            return 1
        }
        printf '%s\n' "${line}"
        return 0
    fi
    echo "SSH keys:" >&2
    while IFS= read -r row; do
        n=$((n + 1))
        printf '  %2d) %-14s %s\n' "${n}" "${row%%$'\t'*}" "$(_git_ssh_key_summary "${row#*$'\t'}")" >&2
    done <<< "${rows}"
    _read_prompt "Signing key [1-${n}]: " ans
    case "${ans}" in
        ''|*[!0-9]*) log_error "Not a number from the list: '${ans}'" >&2; return 1 ;;
    esac
    if [[ "${ans}" -lt 1 || "${ans}" -gt "${n}" ]]; then
        log_error "Not a number from the list: '${ans}'" >&2
        return 1
    fi
    line="$(sed -n "${ans}p" <<< "${rows}")"
    printf '%s\n' "${line#*$'\t'}"
}

# _git_ssh_key_summary <key line> — "type comment" (or the start of the key
# when it has no comment), for lists.
_git_ssh_key_summary() {
    awk '{
        c = ""
        for (i = 3; i <= NF; i++) c = c (c == "" ? "" : " ") $i
        if (c == "") c = substr($2, 1, 16) "..."
        print $1 "  " c
        exit
    }' <<< "$1"
}

# git-signing-keys [filter]
# Lists the SSH keys you can sign with: those in 1Password's and Bitwarden's
# agents, the agent SSH_AUTH_SOCK names, and ~/.ssh/*.pub, each with the
# full key text to pass to git-add-project or git-update-project
# --signing-key. [filter] keeps keys whose source, type or comment contain
# it (any case).
git-signing-keys() {
    local filter="${1:-}" rows row n=0
    rows="$(_git_ssh_keys_collect)"
    if [[ -n "${filter}" && -n "${rows}" ]]; then
        rows="$(grep -iF -- "${filter}" <<< "${rows}")"
    fi
    if [[ -z "${rows}" ]]; then
        echo "No SSH keys found${filter:+ matching \"${filter}\"}."
        echo "Looked in 1Password's agent (when op-ssh-sign is installed), Bitwarden's agent, SSH_AUTH_SOCK and ~/.ssh/*.pub."
    else
        while IFS= read -r row; do
            n=$((n + 1))
            printf '%d) %s  %s\n   %s\n' "${n}" "${row%%$'\t'*}" "$(_git_ssh_key_summary "${row#*$'\t'}")" "${row#*$'\t'}"
        done <<< "${rows}"
        echo ""
        echo "Use one:  git-add-project <context> <provider> <email> \"<key text>\""
        echo "      or: git-update-project <context> <provider> --signing-key \"<key text>\""
        echo "Or pass ssh as the key to pick from this list."
    fi
    if declare -f gpg-list-signing-keys &>/dev/null; then
        echo "GPG signing keys: gpg-list-signing-keys"
    fi
    return 0
}

# git-test-sign
# Signs a test message the way a commit here would: with this folder's
# user.signingkey, gpg.format and signer. Run it inside a repository in a
# project, where the project's profile applies. It asks for approval or a
# passphrase just as a commit does, so it shows whether signing works from
# here before you commit. Nothing is written.
git-test-sign() {
    local key format program label tmp keyfile out rc line
    key="$(git config --get user.signingkey 2>/dev/null)"
    if [[ -z "${key}" ]]; then
        log_error "No signing key here: user.signingkey is unset. Inside a project, run this in one of its repositories."
        return 1
    fi
    format="$(git config --get gpg.format 2>/dev/null)"
    format="${format:-openpgp}"

    if [[ "${format}" == "openpgp" ]]; then
        if declare -f gpg-test-sign &>/dev/null; then
            gpg-test-sign "${key}"
            return $?
        fi
        command -v gpg &>/dev/null || { log_error "gpg not found"; return 1; }
        log_info "Signing a test message with ${key}..."
        out="$(printf 'workbench-git test\n' | gpg --clearsign --local-user "${key}" 2>&1 >/dev/null)"; rc=$?
    elif [[ "${format}" == "ssh" ]]; then
        program="$(git config --get gpg.ssh.program 2>/dev/null)"
        program="${program:-ssh-keygen}"
        if ! command -v "${program}" &>/dev/null; then
            log_error "The signer isn't there: ${program}"
            return 1
        fi
        tmp="$(mktemp -d)" || return 1
        case "${key}" in
            key::*|ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*)
                keyfile="${tmp}/key.pub"
                _git_ssh_key_line "${key}" > "${keyfile}" ;;
            *)
                keyfile="$(_git_ssh_key_expand "${key}")" ;;
        esac
        case "${program}" in
            */op-ssh-sign) label="1Password" ;;
            */wb-ssh-sign) label="the agent at $(git config --get workbench.sshSigningAgent 2>/dev/null)" ;;
            *)             label="ssh-keygen and SSH_AUTH_SOCK" ;;
        esac
        line="$(_git_ssh_key_line "${key}" 2>/dev/null)"
        log_info "Signing a test message with $(_git_ssh_key_summary "${line:-${key}}") through ${label}..."
        out="$(printf 'workbench-git test\n' | "${program}" -Y sign -n git -f "${keyfile}" 2>&1 >/dev/null)"; rc=$?
        command rm -rf "${tmp}"
    else
        log_error "gpg.format is ${format}; git-test-sign knows openpgp and ssh"
        return 1
    fi

    if [[ "${rc}" -eq 0 ]]; then
        log_info "Signing works"
        return 0
    fi
    [[ -n "${out}" ]] && printf '%s\n' "${out}" >&2
    if [[ "${format}" == "ssh" ]]; then
        log_error "Signing failed. Is the password manager's app running with its SSH agent on, and the key in it? git-sync-projects --status shows the signer each project uses."
    else
        log_error "Signing failed."
    fi
    return 1
}

# git-push-signing-key <context> <provider>
# Publishes the project's signing key to its forge, with the project's CLI
# login (its Context's config directory), so commits show as verified. An
# SSH key is added as a signing key. A GPG key goes through workbench-gpg's
# push function for that forge. Forges without a CLI route get the key and
# where to paste it.
git-push-signing-key() {
    local context="${1:-}" provider="${2:-}"
    if [[ -z "${context}" || -z "${provider}" ]]; then
        log_error "Usage: git-push-signing-key <context> <provider>"
        return 1
    fi
    _git_require_yq || return 1
    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_error "Project ${context}/${provider} not found. Use git-list-projects to review."
        return 1
    fi

    local profile_path key format cli host var dir hostvar
    profile_path="${HOME}/.config/git/profiles/$(_git_profile_name "${context}" "${provider}").inc"
    key="$(git config --file "${profile_path}" --get user.signingkey 2>/dev/null)"
    if [[ -z "${key}" ]]; then
        log_error "${context}/${provider} has no signing key. Set one with git-update-project ${context} ${provider} --signing-key <key>"
        return 1
    fi
    format="$(git config --file "${profile_path}" --get gpg.format 2>/dev/null)"
    format="${format:-$(_git_signing_format "${key}")}"
    cli="$(_git_manifest_field "${context}" "${provider}" cli)"
    host="$(_git_manifest_field "${context}" "${provider}" cli_host)"
    var=""; dir=""; hostvar=""
    if [[ -n "${cli}" ]]; then
        var="$(_git_cli_dir_var "${cli}")"
        dir="$(_git_cli_config_dir "${cli}" "${context}")"
        hostvar="$(_git_cli_host_var "${cli}")"
    fi

    if [[ "${format}" == "ssh" ]]; then
        _git_push_ssh_signing_key "${key}" "${cli}" "${var}" "${dir}" "${hostvar}" "${host}" "${context}" "${provider}"
    else
        _git_push_gpg_signing_key "${key}" "${cli}" "${var}" "${dir}" "${hostvar}" "${host}"
    fi
}

# _git_push_ssh_signing_key <key> <cli> <dir-var> <dir> <host-var> <host> <context> <provider>
_git_push_ssh_signing_key() {
    local key="$1" cli="$2" var="$3" dir="$4" hostvar="$5" host="$6" context="$7" provider="$8"
    local line tmp title out rc hint
    if ! line="$(_git_ssh_key_line "${key}")"; then
        log_error "Couldn't read the public key from '${key}'"
        return 1
    fi
    title="workbench ${context}/${provider} signing ($(uname -n))"
    tmp="$(mktemp -d)" || return 1
    printf '%s\n' "${line}" > "${tmp}/key.pub"
    rc=3
    if [[ -n "${cli}" ]] && _git_cli_present "${cli}"; then
        log_info "Adding the key to ${context}/${provider} as a signing key..."
        out="$(
            [[ -n "${var}" ]] && export "${var}=${dir}"
            [[ -n "${hostvar}" && -n "${host}" ]] && export "${hostvar}=${host}"
            _git_cli_signing_key_add "${cli}" "${tmp}/key.pub" "${title}" 2>&1
        )"; rc=$?
    fi
    command rm -rf "${tmp}"
    if [[ "${rc}" -eq 0 ]]; then
        log_info "Added: ${title}"
        return 0
    fi
    if [[ "${rc}" -ne 3 ]]; then
        [[ -n "${out}" ]] && printf '%s\n' "${out}" >&2
        hint="$(_git_cli_signing_key_hint "${cli}" "${out}")"
        if [[ -n "${hint}" ]]; then
            log_warn "${hint}"
        else
            log_error "Adding the key failed."
        fi
        return 1
    fi
    log_info "There's no CLI route for ${context}/${provider}${cli:+ (${cli})}. Add this key in the forge's SSH key settings, as a signing key:"
    printf '%s\n' "${line}"
    return 0
}

# _git_push_gpg_signing_key <key> <cli> <dir-var> <dir> <host-var> <host>
_git_push_gpg_signing_key() {
    local key="$1" cli="$2" var="$3" dir="$4" hostvar="$5" host="$6" fn id
    fn=""
    [[ -n "${cli}" ]] && fn="$(_git_cli_gpg_push_fn "${cli}")"
    # workbench-gpg matches the 16-digit key ID: drop 0x and a trailing !,
    # take the last 16 digits of a fingerprint, upper-case it.
    id="${key#0x}"; id="${id#0X}"; id="${id%!}"
    [[ "${#id}" -gt 16 ]] && id="$(printf '%s' "${id}" | tail -c 16)"
    id="$(printf '%s' "${id}" | tr '[:lower:]' '[:upper:]')"
    if [[ -n "${fn}" ]] && declare -f "${fn}" &>/dev/null; then
        (
            [[ -n "${var}" ]] && export "${var}=${dir}"
            [[ -n "${hostvar}" && -n "${host}" ]] && export "${hostvar}=${host}"
            "${fn}" "${id}"
        )
        return $?
    fi
    log_info "No route to publish GPG keys here${cli:+ for ${cli}}${fn:+ without workbench-gpg}. Export the public key and paste it in the forge's GPG key settings:"
    echo "  gpg --armor --export ${id}"
    return 0
}

# _git_sync_ssh_signer <profile> <context> <provider>
# git-sync-projects' half of the signer: rewrite an SSH key's signer from the
# stored signing_agent. Nothing is asked of any agent. A profile with an SSH
# key and no stored signing_agent (added before D168) is left as it is;
# --status says how to choose one.
_git_sync_ssh_signer() {
    local profile_path="$1" context="$2" provider="$3" key agent
    key="$(git config --file "${profile_path}" --get user.signingkey 2>/dev/null)"
    [[ -n "${key}" && "$(_git_signing_format "${key}")" == "ssh" ]] || return 0
    agent="$(_git_manifest_field "${context}" "${provider}" signing_agent)"
    [[ -n "${agent}" ]] || return 0
    _git_write_ssh_signer --file "${profile_path}" -- "${agent}"
}

# Interactive setup of your git identity — the values in ~/.gitconfig only
# you can supply. Idempotent: safe to re-run, Enter keeps the current value.
# It is never run automatically. workbench-git's own defaults
# (init.defaultBranch, push/pull behaviour, excludes and attributes files)
# are not written here: they come from its gitconfig layer
# (workbench-core docs/decisions-log.md D82), and anything you set wins.
git-setup-identity() {
    local cur_name cur_email cur_editor cur_difftool cur_mergetool cur_key
    cur_name="$(git config --global user.name 2>/dev/null)"
    cur_email="$(git config --global user.email 2>/dev/null)"
    cur_editor="$(git config --global core.editor 2>/dev/null)"
    cur_difftool="$(git config --global diff.tool 2>/dev/null)"
    cur_mergetool="$(git config --global merge.tool 2>/dev/null)"
    cur_key="$(git config --global user.signingkey 2>/dev/null)"

    local name email editor difftool mergetool key
    _read_prompt "Git display name${cur_name:+ [${cur_name}]}: " name
    name="${name:-${cur_name}}"
    _read_prompt "Default git email${cur_email:+ [${cur_email}]}: " email
    email="${email:-${cur_email}}"
    _read_prompt "Git editor [${cur_editor:-vim}]: " editor
    editor="${editor:-${cur_editor:-vim}}"
    _read_prompt "Diff tool [${cur_difftool:-vimdiff}]: " difftool
    difftool="${difftool:-${cur_difftool:-vimdiff}}"
    _read_prompt "Merge tool [${cur_mergetool:-vimdiff}]: " mergetool
    mergetool="${mergetool:-${cur_mergetool:-vimdiff}}"
    _read_prompt "Default signing key, GPG key ID or SSH public key${cur_key:+ [${cur_key}]} (Enter to skip): " key
    key="${key:-${cur_key}}"

    [[ -z "${name}" || -z "${email}" ]] && { log_error "Name and email are required."; return 1; }
    if [[ -n "${key}" ]]; then
        key="$(_git_resolve_signing_key "${key}")" || return 1
    fi

    # Only values you just chose are written to ~/.gitconfig. workbench-git's
    # own defaults (init.defaultBranch, push/pull behaviour, excludes and
    # attributes files) come from its gitconfig layer instead
    # (workbench-core docs/decisions-log.md D82).
    git config --global user.name "${name}"
    git config --global user.email "${email}"
    git config --global core.editor "${editor}"
    git config --global diff.tool "${difftool}"
    git config --global merge.tool "${mergetool}"

    if [[ -n "${key}" ]]; then
        local agent=""
        if [[ "$(_git_signing_format "${key}")" == "ssh" \
            && -z "$(git config --global --get gpg.ssh.program 2>/dev/null)" ]]; then
            agent="$(_git_ssh_signer_resolve "${key}" auto)"
        fi
        _git_write_signing --global -- "${key}" "${agent}"
    fi

    # A new [user] section lands at the end of ~/.gitconfig, after the
    # project-contexts block — put the block back last so per-project
    # identities still win inside each project.
    _wb_layers_settle git

    log_info "Base git identity configured: ${name} <${email}>"
}

# ── functions: hunk as the git difftool (workbench-core D139) ────────────────
#
# files/gitconfig defines difftool.hunk and selects nothing; these set which
# difftool `git difftool` uses. The same steps for every repo are in
# _git_hunk_use_global (shell/installers.sh), a deliberate copy: that file
# may not be loaded in this shell, and this one is not loaded in the
# `wb tools` process. Change them together. None of the keys written here
# are identity settings, so unlike git-setup-identity there is no need to
# put the project-contexts block back last.

# _git_use_hunk_cmd — the difftool.hunk.cmd value. hunk's own
# `difftool` command takes the pair git passes, plus the file name for the
# title. (`hunk diff <a> <b>` would read the two as revisions.)
_git_use_hunk_cmd() {
    # shellcheck disable=SC2016  # $LOCAL etc. are for git to expand, not this shell
    printf '%s\n' 'hunk difftool "$LOCAL" "$REMOTE" "$MERGED"'
}

_git_use_hunk_usage() {
    command cat <<'EOF'
Usage: git-use-hunk [--global] [--off] | --status
  git-use-hunk              this repo: set diff.tool=hunk in .git/config
  git-use-hunk --off        this repo: remove its diff.tool (the global one applies again)
  git-use-hunk --global     every repo: set diff.tool=hunk in ~/.gitconfig
  git-use-hunk --global --off
                            every repo: put back the diff.tool you had before
  git-use-hunk --status     show the diff.tool in effect here and which file sets it
EOF
}

# _git_use_hunk_status — what diff.tool is here, and where it is set.
_git_use_hunk_status() {
    local line value origin
    line="$(git config --show-origin --get diff.tool 2>/dev/null)"
    if [[ -n "${line}" ]]; then
        origin="${line%%$'\t'*}"
        value="${line#*$'\t'}"
        printf 'diff.tool = %s  (set in %s)\n' "${value}" "${origin}"
    else
        printf 'diff.tool is not set\n'
    fi
    if command -v hunk &>/dev/null; then
        printf 'hunk is on PATH: %s\n' "$(command -v hunk)"
    else
        printf "hunk isn't on PATH — wb tools install hunk\n"
    fi
}

# _git_use_hunk_on <--local|--global>
_git_use_hunk_on() {
    local scope="$1" previous cmd_defined
    previous="$(git config "${scope}" --get diff.tool 2>/dev/null)"

    # The tool must be defined where it will be used. Globally, ask with
    # --includes: --global alone doesn't follow the include that brings in
    # the gitconfig layer. In a repo, any scope counts.
    if [[ "${scope}" == "--global" ]]; then
        cmd_defined="$(git config --global --includes --get difftool.hunk.cmd 2>/dev/null)"
    else
        cmd_defined="$(git config --get difftool.hunk.cmd 2>/dev/null)"
    fi
    if [[ -z "${cmd_defined}" ]]; then
        # The gitconfig layer is skipped (`wb files policy git gitconfig skip`).
        git config "${scope}" difftool.hunk.cmd "$(_git_use_hunk_cmd)" || return 1
    fi

    if [[ "${scope}" == "--global" && -n "${previous}" && "${previous}" != "hunk" ]]; then
        git config --global workbench.previousDiffTool "${previous}" || return 1
    fi
    git config "${scope}" diff.tool hunk || return 1

    if [[ "${scope}" == "--global" ]]; then
        log_info "git difftool now opens hunk in every repo${previous:+ (was: ${previous})}. Undo with: git-use-hunk --global --off"
    else
        log_info "git difftool now opens hunk in this repo. Undo with: git-use-hunk --off"
    fi
}

# _git_use_hunk_off <--local|--global>
# Only a diff.tool that is hunk is touched: one you have set to something
# else since is yours.
_git_use_hunk_off() {
    local scope="$1" current previous
    current="$(git config "${scope}" --get diff.tool 2>/dev/null)"
    if [[ "${current}" != "hunk" ]]; then
        log_info "git-use-hunk: diff.tool is ${current:-not set} (not hunk) — nothing to undo"
        return 0
    fi

    if [[ "${scope}" == "--global" ]]; then
        previous="$(git config --global --get workbench.previousDiffTool 2>/dev/null)"
        if [[ -n "${previous}" ]]; then
            git config --global diff.tool "${previous}" || return 1
            log_info "git difftool is back to ${previous} in every repo"
        else
            git config --global --unset diff.tool || return 1
            log_info "git difftool: global diff.tool removed"
        fi
        # --unset fails when the key is not there; nothing to report.
        git config --global --unset workbench.previousDiffTool 2>/dev/null || true
    else
        git config --local --unset diff.tool || return 1
        log_info "git difftool in this repo follows the global diff.tool again"
    fi
}

# Use hunk for `git difftool`, per repo or everywhere; see _git_use_hunk_usage.
git-use-hunk() {
    local want_global=0 want_off=0 want_status=0 arg scope
    for arg in "$@"; do
        case "${arg}" in
            --global) want_global=1 ;;
            --off)    want_off=1 ;;
            --status) want_status=1 ;;
            -h|--help) _git_use_hunk_usage; return 0 ;;
            *)
                log_error "git-use-hunk: unknown option '${arg}'"
                _git_use_hunk_usage >&2
                return 2
                ;;
        esac
    done
    if [[ "${want_status}" -eq 1 && $((want_global + want_off)) -gt 0 ]]; then
        log_error "git-use-hunk: --status takes no other option"
        _git_use_hunk_usage >&2
        return 2
    fi

    command -v git &>/dev/null || { log_error "git-use-hunk: git isn't installed"; return 1; }
    if [[ "${want_status}" -eq 1 ]]; then
        _git_use_hunk_status
        return 0
    fi

    if [[ "${want_off}" -eq 0 ]] && ! command -v hunk &>/dev/null; then
        log_error "git-use-hunk: hunk isn't installed — wb tools install hunk"
        return 1
    fi

    if [[ "${want_global}" -eq 1 ]]; then
        scope="--global"
    else
        if ! git rev-parse --is-inside-work-tree &>/dev/null; then
            log_error "git-use-hunk: not inside a git work tree — run it in a repo, or use --global"
            return 1
        fi
        scope="--local"
    fi

    if [[ "${want_off}" -eq 1 ]]; then
        _git_use_hunk_off "${scope}"
    else
        _git_use_hunk_on "${scope}"
    fi
}
_wb_declare_availability hunk git-use-hunk

# ── functions: git project management ────────────────────────────────────────
#
# Internal helpers are prefixed with _git_. Do not call them directly.

# Quiet twin of the check in _git_require_yq's loud preflight — reused by
# both it and every gated function's silent predicate (see the
# availability block below), so "is yq usable" is defined exactly once.
_git_yq_present() {
    command -v yq &>/dev/null \
        && yq --version 2>&1 | grep -qE 'version v?4\.'
}

_git_require_yq() {
    if ! command -v yq &>/dev/null; then
        log_error "yq is required for git project management."
        log_error "Install: https://github.com/mikefarah/yq#install"
        return 1
    fi
    if ! _git_yq_present; then
        log_error "Wrong yq detected — mikefarah/yq v4 is required."
        log_error "Found: $(yq --version 2>&1)"
        log_error "Install: https://github.com/mikefarah/yq#install"
        log_error "On Ubuntu, python3-yq may be shadowing the correct binary."
        return 1
    fi
}

# Availability gating for wb functions/module getters: these project-
# management functions all require mikefarah/yq v4 and fail immediately
# without it (they all call _git_require_yq themselves), so they are not
# presented as usable when yq is missing or the wrong variant. They are
# still defined and callable. --needs/--install make the listing say what
# is missing and how to get it: "yq v4 (mikefarah/yq) — install: wb tools
# install yq". See workbench-core's docs/guide/module-authoring.md "Declaring
# function availability".
_wb_alias_availability --needs "yq v4 (mikefarah/yq)" --install yq \
    _git_yq_present \
    git-projects-base \
    git-list-projects \
    git-add-project \
    git-remove-project-cli \
    git-update-project \
    git-edit-project \
    git-remove-project \
    git-sync-projects

# ── CLI descriptors ───────────────────────────────────────────────────────────
# Every difference between the CLIs that CLI contexts support lives between
# this line and "end CLI descriptors" below. Nothing else in this module
# names a CLI in a case statement or a list of valid values
# (tests/check-cli-descriptors.sh). Adding a CLI = this block, the case in
# files/workbench-git-context.sh, install-/installed- in shell/installers.sh
# and a cached completion in shell/completions/ (workbench-core D153).
#
# This block sits above the _wb_alias_availability calls because one of them
# builds its --needs text from _git_cli_or_list at source time.

# _git_cli_list — supported CLIs, space-separated, in prompt order.
_git_cli_list() { echo "gh glab gt fj"; }

# _git_cli_known <cli> — 0 when <cli> is supported.
_git_cli_known() {
    case "${1:-}" in
        gh|glab|gt|fj) return 0 ;;
    esac
    return 1
}

# _git_cli_choices <char> — the list joined by one character: "/" for
# prompts, "|" for usage text.
_git_cli_choices() { _git_cli_list | tr ' ' "${1}"; }

# _git_cli_or_list — the list as prose: "gh or glab", "gh, glab, gt or fj".
# Plain bash, no external command: it runs at shell start.
_git_cli_or_list() {
    local c previous="" joined=""
    for c in $(_git_cli_list); do
        [[ -n "${previous}" ]] && joined="${joined:+${joined}, }${previous}"
        previous="${c}"
    done
    echo "${joined:+${joined} or }${previous}"
}

# _git_cli_identity_ok <cli> — 0 when the <cli> on PATH is the tool this
# module means. Only for names other tools also use: Graphite ships a `gt`,
# and several unrelated projects ship an `fj`. Callers check `command -v`
# first. The same probes are inlined in shell/installers.sh and
# shell/completions/ (they load before this file can be relied on);
# tests/check-cli-descriptors.sh keeps the three in step.
#   gt: its --version output names Gitea (in the release URL line).
#   fj: it has no --version flag; `fj version --verbose` prints a user agent
#       line, "forgejo-cli/<version> (...)".
_git_cli_identity_ok() {
    local out
    case "${1:-}" in
        gt)
            out="$(gt --version 2>/dev/null)"
            grep -qi "gitea" <<< "${out}"
            ;;
        fj)
            out="$(fj version --verbose 2>/dev/null)"
            grep -qi "forgejo-cli" <<< "${out}"
            ;;
        *) return 0 ;;
    esac
}

# _git_cli_present <cli> [fast] — 0 when the right <cli> is installed. The
# identity check runs the binary, so it is skipped at shell start
# (_git_cli_any_present passes "fast").
_git_cli_present() {
    command -v "${1}" &>/dev/null || return 1
    [[ "${2:-}" == "fast" ]] && return 0
    _git_cli_identity_ok "${1}"
}

# _git_cli_any_present — 0 when any supported CLI is installed. `command -v`
# only, because this runs at shell start through _git_cli_wiring_ready.
_git_cli_any_present() {
    local c
    for c in $(_git_cli_list); do
        _git_cli_present "${c}" fast && return 0
    done
    return 1
}

# Provider → inferred CLI. Case-insensitive. Empty output means "no inference".
# No cross-inference: gt needs Gitea 28 or newer, and Forgejo has diverged.
_git_infer_cli() {
    case "$(_str_lower "${1:-}")" in
        github)           echo "gh" ;;
        gitlab)           echo "glab" ;;
        gitea)            echo "gt" ;;
        forgejo|codeberg) echo "fj" ;;
        *) echo "" ;;
    esac
}

# _git_cli_default_host <cli> — the host used when cli_host is unset.
_git_cli_default_host() {
    case "${1:-}" in
        gh)   echo "github.com" ;;
        glab) echo "gitlab.com" ;;
        gt)   echo "gitea.com" ;;
        fj)   echo "codeberg.org" ;;
    esac
}

# _git_cli_cred_cmd <cli> — the value for git's credential.<url>.helper, or
# nothing when the CLI has no git credential helper. fj is probed, because
# upstream has none yet (forgejo-cli#434): this runs fj, so it is called only
# from wiring commands, never at shell start.
_git_cli_cred_cmd() {
    local auth_help=""
    case "${1:-}" in
        gh)   echo "!gh auth git-credential" ;;
        glab) echo "!glab auth git-credential" ;;
        gt)   echo "!gt auth git-credential" ;;
        fj)
            if _git_cli_present fj; then
                auth_help="$(fj auth --help 2>/dev/null)"
                case "${auth_help}" in
                    *git-credential*) echo "!fj auth git-credential" ;;
                esac
            fi
            ;;
    esac
}

# _git_cli_dir_var <cli> — the variable that points the CLI's own process
# at a Context's directory, for the credential helper (workbench-core D161).
# Empty when there is none: fj on macOS ignores XDG_DATA_HOME, which is why
# the direnv shim is Linux-only too.
_git_cli_dir_var() {
    case "${1:-}" in
        gh)   echo "GH_CONFIG_DIR" ;;
        glab) echo "GLAB_CONFIG_DIR" ;;
        gt)   echo "GITEA_CLI_CONFIG_DIR" ;;
        fj)   [[ "$(uname -s)" == "Linux" ]] && echo "XDG_DATA_HOME" ;;
    esac
    return 0
}

# _git_cli_host_var <cli> — the variable that points the CLI at a host other
# than its default; matches files/workbench-git-context.sh. Empty for fj.
_git_cli_host_var() {
    case "${1:-}" in
        gh)   echo "GH_HOST" ;;
        glab) echo "GITLAB_HOST" ;;
        gt)   echo "GITEA_CLI_HOST" ;;
    esac
    return 0
}

# _git_cli_signing_key_add <cli> <pub-file> <title>
# Uploads an SSH public key to the forge as a signing key, with whatever
# login the environment points the CLI at. Returns 3 when the CLI has no way
# to do it, so the caller prints the manual route instead.
_git_cli_signing_key_add() {
    case "${1:-}" in
        gh)   gh ssh-key add "$2" --type signing --title "$3" ;;
        glab) glab ssh-key add "$2" --title "$3" --usage-type signing ;;
        *)    return 3 ;;
    esac
}

# _git_cli_signing_key_hint <cli> <output> — a next step for a failed upload,
# from the CLI's own words; nothing when there is none to give.
_git_cli_signing_key_hint() {
    case "${1:-}" in
        gh)
            if grep -q 'admin:ssh_signing_key' <<< "${2:-}"; then
                echo "gh's login can't add signing keys yet. Inside the project folder, run: gh auth refresh -s admin:ssh_signing_key"
            elif grep -qi 'already' <<< "${2:-}"; then
                echo "GitHub already has this key as a signing key."
            fi ;;
        glab)
            if grep -qi 'already been taken' <<< "${2:-}"; then
                echo "GitLab already has this key. If its usage type is Authentication only, it can't verify commits: in GitLab, open Preferences, then SSH Keys, and change it to Authentication & Signing (or delete the key and run this again)."
            fi ;;
    esac
    return 0
}

# _git_cli_gpg_push_fn <cli> — workbench-gpg's function that publishes a GPG
# key with this CLI's login; empty when there is none.
_git_cli_gpg_push_fn() {
    case "${1:-}" in
        gh)   echo "gpg-push-github" ;;
        glab) echo "gpg-push-gitlab" ;;
    esac
    return 0
}

# _git_cli_active_dir <cli> — the store the current environment points the
# CLI at (empty when none). Used to skip the adopt probe inside a project.
_git_cli_active_dir() {
    case "${1:-}" in
        gh)   echo "${GH_CONFIG_DIR:-}" ;;
        glab) echo "${GLAB_CONFIG_DIR:-}" ;;
        gt)   echo "${GITEA_CLI_CONFIG_DIR:-}" ;;
        fj)   echo "${WORKBENCH_GIT_FJ_DATA_HOME:-}" ;;
    esac
}

# _git_cli_store_dir <cli> <cli-config-dir> — where the CLI's own files sit
# inside the per-Context directory. --adopt copies into this. fj keeps its
# logins in <XDG_DATA_HOME>/forgejo-cli/; the shim points XDG_DATA_HOME at
# the per-Context directory (workbench-core D153).
_git_cli_store_dir() {
    case "${1:-}" in
        fj) echo "${2}/forgejo-cli" ;;
        *)  echo "${2}" ;;
    esac
}

# _git_cli_adopt_candidates <cli> <slug> — places an existing login may be,
# most specific first, one per line.
_git_cli_adopt_candidates() {
    case "${1:-}" in
        gh)
            echo "${HOME}/.config/gh-${2}"
            echo "${HOME}/.config/gh"
            ;;
        glab)
            echo "${HOME}/.config/glab-${2}"
            echo "${HOME}/.config/glab-cli"
            ;;
        gt)
            echo "${HOME}/.config/gitea-cli-${2}"
            echo "${HOME}/.config/gitea-cli"
            ;;
        fj)
            echo "${XDG_DATA_HOME:-${HOME}/.local/share}/forgejo-cli"
            ;;
    esac
}

# _git_cli_auth_state <cli> <cli-config-dir> <host> — prints stored, none or
# ? (can't tell). Never prompts, never uses the network. gt and fj read their
# own files: no process runs, so there is no keyring prompt either.
_git_cli_auth_state() {
    local cli="$1" dir="$2" host="${3:-}"
    local want="${host:-$(_git_cli_default_host "${cli}")}"
    case "${cli}" in
        gh)
            _git_cli_present gh fast || { echo "?"; return 0; }
            if GH_CONFIG_DIR="${dir}" GH_HOST="${want}" gh auth token &>/dev/null; then
                echo "stored"
            else
                echo "none"
            fi
            ;;
        glab)
            [[ -s "${dir}/config.yml" ]] && echo "stored" || echo "none"
            ;;
        gt)
            # hosts.yml has one key per instance: "https://<host>[:port]:".
            # The token itself may be in the keyring.
            grep -qF "://${want}:" "${dir}/hosts.yml" 2>/dev/null && echo "stored" || echo "none"
            ;;
        fj)
            # keys.json has one entry per host: "<host>[:port]": {...}.
            grep -qF "\"${want}\":" "${dir}/forgejo-cli/keys.json" 2>/dev/null && echo "stored" || echo "none"
            ;;
        *)
            echo "?"
            ;;
    esac
}

# _git_cli_login_hint <cli> <host> — the command to log in from the project.
_git_cli_login_hint() {
    local cli="$1" host="${2:-}"
    case "${cli}" in
        gt) echo "gt auth login --host https://${host:-gitea.com}" ;;
        fj) echo "fj --host ${host:-codeberg.org} auth login    # or: auth add-token" ;;
        *)  echo "${cli} auth login" ;;
    esac
}

# _git_cli_verify_hint <cli> — the command that shows who is logged in.
_git_cli_verify_hint() {
    case "${1:-}" in
        fj) echo "fj auth list" ;;
        *)  echo "${1} auth status" ;;
    esac
}

# _git_cli_wiring_note <cli> — printed once after wiring, for what differs.
_git_cli_wiring_note() {
    case "${1:-}" in
        fj)
            if [[ "${WORKBENCH_OS:-}" == "Mac" ]]; then
                log_warn "On macOS, fj keeps one login store for every Context (it ignores XDG_DATA_HOME). Projects wired to fj share it."
            fi
            ;;
    esac
}
# ── end CLI descriptors ───────────────────────────────────────────────────────

# git-add-project-cli also needs the CLI it wires. --install names yq, the
# usual missing piece; each CLI has its own installer.
_git_cli_wiring_ready() { _git_yq_present && _git_cli_any_present; }
_wb_alias_availability --needs "yq v4 (mikefarah/yq), and $(_git_cli_or_list)" --install yq \
    _git_cli_wiring_ready git-add-project-cli

_git_manifest() {
    echo "${HOME}/.config/git/projects.yml"
}

# Creates the projects manifest the first time you add a project. Replaces
# the scaffolding the pre-D82 post-deploy hook did on install.
_git_manifest_ensure() {
    local manifest; manifest="$(_git_manifest)"
    [[ -f "${manifest}" ]] && return 0
    mkdir -p "$(dirname "${manifest}")" || return 1
    command cat > "${manifest}" <<'EOF'
# Git projects manifest — source of truth for the live system.
#
# Created by git-add-project on first use; never overwritten afterwards.
# Updated live by: git-add-project, git-update-project, git-remove-project.

projects_base: ~/Projects
projects: []
EOF
    log_info "Created ${manifest}"
}

_git_includes_file() {
    echo "${HOME}/.config/git/project-includes"
}

# Normalise context+provider to a profile filename stem: Personal GitHub → personal-github
_git_profile_name() {
    echo "${1}-${2}" | tr '[:upper:]' '[:lower:]' | tr ' ' '-'
}

# ── CLI context helpers ───────────────────────────────────────────────────────

# Context slug used to key CLI config directories: Personal → personal.
# Uses _str_lower (Core API, bash-3.2/zsh-safe — not ${var,,}).
# Must match the slug logic in _git_regenerate_includes below exactly — see
# tests/check-git-cli-contexts.sh.
_git_context_slug() { _str_lower "$1" | tr ' ' '-'; }

_git_project_dir() {
    echo "$(git-projects-base)/${1}/${2}"
}

_git_envrc_path() {
    echo "$(_git_project_dir "${1}" "${2}")/.envrc"
}

_git_cli_config_dir() {
    echo "${HOME}/.config/git/${1}/$(_git_context_slug "${2}")"
}

_git_cli_sentinel_file() {
    echo "${XDG_STATE_HOME:-${HOME}/.local/state}/workbench/git-cli-contexts"
}

_git_manifest_project_exists() {
    local manifest; manifest="$(_git_manifest)"
    [[ ! -f "${manifest}" ]] && return 1
    local result
    result=$(CTX="${1}" PROV="${2}" \
        yq '.projects[] | select(.context == env(CTX) and .provider == env(PROV)) | .context' \
        "${manifest}" 2>/dev/null)
    [[ -n "${result}" ]]
}

_git_manifest_add() {
    local context="$1" provider="$2" email="$3" signing_key="${4:-}" name="${5:-}" ssh_key="${6:-}"
    local manifest; manifest="$(_git_manifest)"
    [[ "$(yq '.projects' "${manifest}")" == "null" ]] && yq -i '.projects = []' "${manifest}"
    CTX="${context}" PROV="${provider}" EMAIL="${email}" \
        yq -i '.projects += [{"context": env(CTX), "provider": env(PROV), "email": env(EMAIL)}]' \
        "${manifest}"
    [[ -n "${signing_key}" ]] && CTX="${context}" PROV="${provider}" VAL="${signing_key}" \
        yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).signing_key = env(VAL)' \
        "${manifest}"
    [[ -n "${name}" ]] && CTX="${context}" PROV="${provider}" VAL="${name}" \
        yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).name = env(VAL)' \
        "${manifest}"
    [[ -n "${ssh_key}" ]] && CTX="${context}" PROV="${provider}" VAL="${ssh_key}" \
        yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).ssh_key = env(VAL)' \
        "${manifest}"
}

# field: email | signing_key | signing_agent | name | ssh_key | cli | cli_host
_git_manifest_update_field() {
    local context="$1" provider="$2" field="$3" value="$4"
    local manifest; manifest="$(_git_manifest)"
    case "${field}" in
        email)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).email = env(VAL)' \
                "${manifest}" ;;
        signing_key)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).signing_key = env(VAL)' \
                "${manifest}" ;;
        signing_agent)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).signing_agent = env(VAL)' \
                "${manifest}" ;;
        name)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).name = env(VAL)' \
                "${manifest}" ;;
        ssh_key)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).ssh_key = env(VAL)' \
                "${manifest}" ;;
        cli)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).cli = env(VAL)' \
                "${manifest}" ;;
        cli_host)
            CTX="${context}" PROV="${provider}" VAL="${value}" \
                yq -i '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))).cli_host = env(VAL)' \
                "${manifest}" ;;
        *) log_error "_git_manifest_update_field: unknown field '${field}'" ;;
    esac
}

# Read a single field for a context/provider from the manifest ("" if unset).
_git_manifest_field() {
    local context="$1" provider="$2" field="$3"
    local manifest; manifest="$(_git_manifest)"
    [[ ! -f "${manifest}" ]] && return 0
    CTX="${context}" PROV="${provider}" FIELD="${field}" \
        yq '(.projects[] | select(.context == env(CTX) and .provider == env(PROV))) | .[env(FIELD)] // ""' \
        "${manifest}" 2>/dev/null
}

_git_manifest_del_field() {
    local context="$1" provider="$2" field="$3"
    local manifest; manifest="$(_git_manifest)"
    CTX="${context}" PROV="${provider}" FIELD="${field}" \
        yq -i 'del((.projects[] | select(.context == env(CTX) and .provider == env(PROV))) | .[env(FIELD)])' \
        "${manifest}"
}

_git_manifest_remove() {
    local manifest; manifest="$(_git_manifest)"
    CTX="${1}" PROV="${2}" \
        yq -i 'del(.projects[] | select(.context == env(CTX) and .provider == env(PROV)))' \
        "${manifest}"
}

# ── SSH key helpers ───────────────────────────────────────────────────────────
#
# A project's optional `ssh_key` is written to its profile .inc as
# core.sshCommand, so git over SSH inside that project tree uses that key.
# The path is stored in the manifest as given (a leading ~/ stays portable)
# and expanded when the profile is written. core.sshCommand is run through a
# shell, so the path is single-quoted and anything that could break out of
# the quotes is refused first.

# _git_ssh_key_expand <path> — expand a leading ~/ only.
_git_ssh_key_expand() {
    # shellcheck disable=SC2088  # a literal leading ~/ is what is being matched
    case "$1" in
        '~/'*) printf '%s\n' "${HOME}/${1#\~/}" ;;
        *)     printf '%s\n' "$1" ;;
    esac
}

# _git_ssh_key_path_safe <expanded-path>
# Syntax only: absolute, and nothing that could escape the single quotes in
# core.sshCommand. Does not look at the filesystem.
_git_ssh_key_path_safe() {
    local key_path="$1"
    case "${key_path}" in
        /*) ;;
        *) log_error "SSH key path must be absolute or start with ~/, not $(printf '%q' "${key_path}")"; return 1 ;;
    esac
    case "${key_path}" in
        *[[:cntrl:]]*|*\'*|*\"*|*\`*|*\$*|*\\*)
            log_error "SSH key path must not contain quotes, backticks, \$, backslashes or control characters: $(printf '%q' "${key_path}")"
            return 1 ;;
    esac
}

# _git_ssh_key_check <expanded-path>
# What git-add-project and git-update-project require of a key the user
# names: a safe path to a readable file. A .pub file is warned about, not
# refused: ssh -i accepts one, but only to pick a key already loaded in
# ssh-agent.
_git_ssh_key_check() {
    local key_path="$1"
    _git_ssh_key_path_safe "${key_path}" || return 1
    if [[ ! -f "${key_path}" || ! -r "${key_path}" ]]; then
        log_error "SSH key is not a readable file: ${key_path}"
        return 1
    fi
    case "${key_path}" in
        *.pub) log_warn "${key_path} looks like a public key. ssh can use it only to pick a key already loaded in ssh-agent; to use a key file directly, give the private key (without .pub)." ;;
    esac
    return 0
}

# _git_write_ssh_command <profile-path> <ssh-key as stored in the manifest>
# IdentitiesOnly stops ssh-agent offering other keys first, which can
# authenticate as the wrong account on a forge.
_git_write_ssh_command() {
    local profile_path="$1" key_path
    key_path="$(_git_ssh_key_expand "$2")"
    if ! _git_ssh_key_path_safe "${key_path}"; then
        log_warn "SSH key not written to ${profile_path}"
        return 1
    fi
    git config --file "${profile_path}" core.sshCommand "ssh -i '${key_path}' -o IdentitiesOnly=yes"
}

# Write (or update) a profile .inc file using git's own config parser.
_git_write_profile() {
    local profile_path="$1" email="$2" signing_key="${3:-}" name="${4:-}" ssh_key="${5:-}" signing_agent="${6:-}"
    # profiles/ was created by the pre-D82 post-deploy hook; now on first use.
    mkdir -p "$(dirname "${profile_path}")" || return 1
    git config --file "${profile_path}" user.email "${email}"
    [[ -n "${name}" ]]        && git config --file "${profile_path}" user.name "${name}"
    if [[ -n "${signing_key}" ]]; then
        _git_write_signing --file "${profile_path}" -- "${signing_key}" "${signing_agent}"
    fi
    if [[ -n "${ssh_key}" ]]; then
        _git_write_ssh_command "${profile_path}" "${ssh_key}" || true
    fi
}

# ── includeIf value validation ────────────────────────────────────────────────
#
# context, provider and projects_base are written into ~/.config/git/
# project-includes, inside a quoted gitdir: pattern, and context and provider
# also become directory and profile file names. gitdir: patterns treat
# * ? [ ] and \ specially, and a quote or newline ends the value, so a stray
# character changes which directories a project's identity applies to, or
# breaks the file for every project. Check them before they are written.

# _git_name_ok <label> <value>
# For a context or provider: letters, digits, space, '.', '_' and '-', not
# starting with '-' or '.' (which also rules out '.' and '..' as a path
# part). The letters are listed out, not given as ranges: in some shells and
# locales a range matches more than ASCII letters.
_git_name_ok() {
    local label="$1" value="$2"
    case "${value}" in
        '')
            log_error "${label} must not be empty"
            return 1 ;;
        -*|.*)
            log_error "${label} $(printf '%q' "${value}") must not start with '-' or '.'"
            return 1 ;;
        *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789\ ._-]*)
            log_error "${label} $(printf '%q' "${value}") may only use letters, digits, space, '.', '_' and '-'"
            return 1 ;;
    esac
}

# _git_projects_base_ok <expanded-path>
# For projects_base after ~ expansion: spaces and '/' are fine, control
# characters (newline included), quotes, backslashes and the gitdir: glob
# characters * ? [ ] are not.
_git_projects_base_ok() {
    local value="$1"
    case "${value}" in
        '')
            log_error "projects_base must not be empty"
            return 1 ;;
        *[[:cntrl:]]*|*\"*|*\\*|*\**|*\?*|*\[*|*\]*)
            log_error "projects_base $(printf '%q' "${value}") must not contain control characters, quotes, backslashes, or the characters * ? [ ]"
            return 1 ;;
    esac
}

# Rebuild ~/.config/git/project-includes from the manifest.
#
# A bad projects_base fails the whole run and leaves the existing file as it
# was: it is in every pattern. A project with a bad context or provider is
# skipped with a warning and the rest are written, so one hand-edited entry
# can't take every other project's identity down with it.
_git_regenerate_includes() {
    local manifest; manifest="$(_git_manifest)"
    local includes_file; includes_file="$(_git_includes_file)"
    [[ ! -f "${manifest}" ]] && { log_error "Manifest not found: ${manifest}"; return 1; }

    local projects_base_raw projects_base_exp
    projects_base_raw=$(yq '.projects_base' "${manifest}")
    projects_base_exp="${projects_base_raw/\~/$HOME}"
    if ! _git_projects_base_ok "${projects_base_exp}"; then
        log_error "Not regenerating ${includes_file}; fix projects_base in ${manifest}"
        return 1
    fi

    local count; count=$(yq '.projects | length' "${manifest}")
    local tmp; tmp=$(mktemp)

    printf '# Generated by workbench-git — do not edit directly.\n' > "${tmp}"
    printf '# To add a project: git-add-project <context> <provider> <email>\n\n' >> "${tmp}"

    local i context provider profile_name written=0 skipped=0
    for (( i=0; i<count; i++ )); do
        context=$(yq  ".projects[${i}].context"  "${manifest}")
        provider=$(yq ".projects[${i}].provider" "${manifest}")
        if ! _git_name_ok context "${context}" || ! _git_name_ok provider "${provider}"; then
            log_warn "Skipping projects[${i}] in ${includes_file}; fix it in ${manifest}"
            skipped=$((skipped + 1))
            continue
        fi
        profile_name=$(_git_profile_name "${context}" "${provider}")
        {
            printf '[includeIf "gitdir:%s/%s/%s/"]\n' "${projects_base_exp}" "${context}" "${provider}"
            printf '    path = ~/.config/git/profiles/%s.inc\n' "${profile_name}"
            # The user's own settings for the project (git-edit-project), last
            # so they win. git skips it while it doesn't exist.
            printf '    path = ~/.config/git/project-settings/%s.inc\n\n' "${profile_name}"
        } >> "${tmp}"
        written=$((written + 1))
    done

    command mv "${tmp}" "${includes_file}"
    log_info "Regenerated: ${includes_file} (${written} projects)"
    _git_regenerate_allowed_signers
    [[ "${skipped}" -eq 0 ]] || log_warn "${skipped} project(s) left out of ${includes_file}: invalid context or provider"
    return 0
}

# ── functions: CLI context wiring ─────────────────────────────────────────────
#
# See "CLI context" in this repo's README.md for the full design.

_GIT_ENVRC_MARKER='# Generated by workbench-git — do not edit.'
# Shorter, stable substring used for *detecting* a generated .envrc (here and
# in workbench-shell's direnv-init-project, if defined). Deliberately
# narrower than the full marker line above so a punctuation-only tweak to
# that line can't silently break detection — keep both copies in sync if the
# wording ever changes.
_GIT_ENVRC_MARKER_PREFIX='# Generated by workbench-git'

_git_envrc_is_generated() {
    [[ -f "$1" ]] && head -n1 "$1" 2>/dev/null | grep -qF "${_GIT_ENVRC_MARKER_PREFIX}"
}

# _git_envrc_values_ok <slug> <cli> <host>
# The .envrc is allowed automatically (_git_allow_envrc), so refuse values
# that could carry shell syntax into it. <cli> and <host> are empty for a
# project without a git CLI: it still gets an .envrc, for
# `use workbench_context`.
_git_envrc_values_ok() {
    local slug="$1" cli="$2" host="$3"
    case "${slug}" in
        ''|*[!a-z0-9._-]*) log_error "Context '${slug}' must use only a-z 0-9 . _ - for its .envrc"; return 1 ;;
    esac
    if [[ -n "${cli}" ]]; then
        _git_cli_known "${cli}" || { log_error "CLI must be $(_git_cli_or_list), not '${cli}'"; return 1; }
    fi
    if [[ -n "${host}" ]] && ! grep -Eq '^[A-Za-z0-9.-]+(:[0-9]+)?$' <<< "${host}"; then
        log_error "CLI host '${host}' must be a hostname, optionally with :port"
        return 1
    fi
}

# _git_allow_envrc <path> [<cli>]
# direnv blocks a new or changed .envrc until it is allowed. This one was
# just generated by workbench-git, on the user's own command, from their own
# project settings, so allow it. Without this, the CLI in the project used
# its own default store instead of the context's.
# Without direnv, it warns only when the project has a git CLI, which needs
# direnv to work. Every project has an .envrc now; warning for each of them
# on every sync would be noise, and a module that needs direnv for its own
# feature says so itself.
_git_allow_envrc() {
    local envrc_path="$1" cli="${2:-}"
    if ! command -v direnv &>/dev/null; then
        if [[ -n "${cli}" ]]; then
            log_warn "direnv is not installed, so CLI contexts won't activate. Install it (wb tools install direnv, or your package manager), then run: direnv allow ${envrc_path}"
        fi
        return 0
    fi
    if direnv allow "${envrc_path}"; then
        log_info "Allowed: ${envrc_path}"
    else
        log_warn "direnv allow failed. Run it yourself before authenticating: direnv allow ${envrc_path}"
    fi
}

# Write the generated .envrc for a project. Every project gets one: it
# names the Context for other modules (`use workbench_context`, see
# files/workbench-git-context.sh), and wires the git CLI when the project
# has one. With a CLI it overwrites whatever is there, as before. Without
# one it never replaces an .envrc that workbench-git didn't write.
# Skips (rather than failing) when the project directory doesn't exist yet.
_git_write_envrc() {
    local context="$1" provider="$2" cli="${3:-}" host="${4:-}"
    local slug; slug="$(_git_context_slug "${context}")"
    local envrc_path; envrc_path="$(_git_envrc_path "${context}" "${provider}")"
    local project_dir; project_dir="$(dirname "${envrc_path}")"
    if [[ ! -d "${project_dir}" ]]; then
        if [[ -n "${cli}" ]]; then
            log_warn "Project directory not found — skipping .envrc: ${project_dir}"
        else
            log_debug "Project directory not found — skipping .envrc: ${project_dir}"
        fi
        return 0
    fi
    _git_envrc_values_ok "${slug}" "${cli}" "${host}" || return 1

    if [[ -z "${cli}" && -f "${envrc_path}" ]] && ! _git_envrc_is_generated "${envrc_path}"; then
        log_info "${envrc_path} isn't workbench-git's, so it's left as it is. For modules that follow the Context, add this line to it: use workbench_context ${slug}"
        return 0
    fi

    local cli_line=""
    if [[ -n "${cli}" ]]; then
        cli_line="use git_context ${cli} ${slug}"
        [[ -n "${host}" ]] && cli_line+=" ${host}"
        cli_line+=$'\n'
    fi

    local content
    content="$(command cat <<EOF
${_GIT_ENVRC_MARKER}
# Per-project overrides belong in .envrc.local (never touched by workbench-git).
# Regenerate: git-sync-projects   |   Add a project: git-add-project

${cli_line}use workbench_context ${slug}

source_env_if_exists .envrc.local
EOF
)"

    if [[ -f "${envrc_path}" && "$(command cat "${envrc_path}" 2>/dev/null)" == "${content}" ]]; then
        log_debug "Unchanged: ${envrc_path}"
        # Allowed again even when unchanged: a host set up before this fix
        # has the file but was never allowed. direnv allow is idempotent.
        _git_allow_envrc "${envrc_path}" "${cli}"
        return 0
    fi

    printf '%s\n' "${content}" > "${envrc_path}"
    log_info "Wrote: ${envrc_path}"
    _git_allow_envrc "${envrc_path}" "${cli}"
}

# _git_cred_helper_value <cli> <context> — the helper line for a project.
# With a Context, the CLI's directory variable is set on the helper command
# itself, so git over HTTPS uses the Context's login wherever the project's
# profile applies: IDEs, GUI clients and scripts don't load direnv
# (workbench-core D161). Without a Context, or where the path can't be
# single-quoted safely, the plain command — the pre-D161 form.
_git_cred_helper_value() {
    local cli="$1" context="${2:-}"
    local cred_cmd; cred_cmd="$(_git_cli_cred_cmd "${cli}")"
    [[ -z "${cred_cmd}" ]] && return 0
    local var; var="$(_git_cli_dir_var "${cli}")"
    if [[ -z "${context}" || -z "${var}" ]]; then
        printf '%s\n' "${cred_cmd}"
        return 0
    fi
    local dir; dir="$(_git_cli_config_dir "${cli}" "${context}")"
    case "${dir}" in
        *\'*|*$'\n'*)
            log_warn "${dir} can't be written into a credential helper safely; git over HTTPS outside direnv will use ${cli}'s default login" >&2
            printf '%s\n' "${cred_cmd}"
            return 0 ;;
    esac
    printf "!%s='%s' %s\n" "${var}" "${dir}" "${cred_cmd#!}"
}

# Reset and write the git credential helper for a CLI into a profile .inc.
# The bare "helper =" resets the inherited helper list so a globally
# configured libsecret/store/osxkeychain helper isn't consulted first inside
# the project tree — see the known limitation in this repo's README.
# A CLI with no helper (_git_cli_cred_cmd prints nothing) leaves the profile
# alone: a reset with nothing after it would leave git with no helper.
#
# Usage: _git_write_credential_helper <profile> <cli> [host] [context]
_git_write_credential_helper() {
    local profile_path="$1" cli="$2" host="${3:-}" context="${4:-}"
    _git_cli_known "${cli}" || { log_error "_git_write_credential_helper: unknown CLI '${cli}'"; return 1; }
    local cred_cmd; cred_cmd="$(_git_cred_helper_value "${cli}" "${context}")"
    if [[ -z "${cred_cmd}" ]]; then
        log_info "${cli} has no git credential helper. git over HTTPS in this project keeps using your global helper (or use SSH)."
        return 0
    fi
    local section_key="credential.https://${host:-$(_git_cli_default_host "${cli}")}.helper"

    git config --file "${profile_path}" --unset-all "${section_key}" 2>/dev/null || true
    git config --file "${profile_path}" --add "${section_key}" ""
    git config --file "${profile_path}" --add "${section_key}" "${cred_cmd}"
}

# Only a section holding this CLI's own helper is removed, so a CLI that has
# none (fj, for now) never takes out helper lines the user put there, and a
# helper written while fj had one is still removed after fj is uninstalled.
_git_remove_credential_helper() {
    local profile_path="$1" cli="$2" host="${3:-}"
    _git_cli_known "${cli}" || return 0
    [[ -f "${profile_path}" ]] || return 0
    local section="credential.https://${host:-$(_git_cli_default_host "${cli}")}"
    # Both forms workbench-git writes: plain, and with the Context's
    # directory variable in front (D161). cli is a known name, so it is
    # safe inside the pattern.
    git config --file "${profile_path}" --get-all "${section}.helper" 2>/dev/null \
        | grep -qxE "!([A-Z_]+='[^']*' )?${cli} auth git-credential" || return 0
    git config --file "${profile_path}" --remove-section "${section}" 2>/dev/null || true
}

# Create or drop the sentinel file whose existence gates the direnv-absent
# warning — a cheap [[ -f ]] test rather than a yq read at shell start.
_git_update_cli_sentinel() {
    local manifest; manifest="$(_git_manifest)"
    local sentinel; sentinel="$(_git_cli_sentinel_file)"
    [[ ! -f "${manifest}" ]] && return 0
    local any_cli; any_cli=$(yq '[.projects[] | select(.cli != null and .cli != "")] | length' "${manifest}" 2>/dev/null)
    if [[ "${any_cli:-0}" -gt 0 ]]; then
        mkdir -p "$(dirname "${sentinel}")"
        touch "${sentinel}"
    else
        rm -f "${sentinel}"
    fi
}

# The deploy (workbench.yml) writes the direnv stdlib file to
# ~/.config/direnv/lib, but direnv reads ${XDG_CONFIG_HOME:-~/.config}/direnv/lib.
# Check the deployed file, and when XDG_CONFIG_HOME points elsewhere and
# nothing is there, say how to link it — once per shell.
_git_check_direnv_lib() {
    local deployed="${HOME}/.config/direnv/lib/workbench-git-context.sh"
    [[ -f "${deployed}" ]] || log_warn "direnv stdlib function missing (${deployed}) — did workbench-git deploy correctly? Run: wb update git"
    local xdg="${XDG_CONFIG_HOME:-}"
    xdg="${xdg%/}"
    [[ -n "${xdg}" && "${xdg}" != "${HOME}/.config" ]] || return 0
    [[ -e "${xdg}/direnv/lib/workbench-git-context.sh" ]] && return 0
    [[ "${_GIT_DIRENV_LIB_WARNED:-}" == "true" ]] && return 0
    _GIT_DIRENV_LIB_WARNED=true
    log_warn "XDG_CONFIG_HOME is ${xdg}, so direnv looks in ${xdg}/direnv/lib, not ~/.config/direnv/lib where workbench-git deploys its stdlib file. Link it: mkdir -p ${xdg}/direnv/lib && ln -s ${deployed} ${xdg}/direnv/lib/workbench-git-context.sh"
}

# Idempotent: wire CLI config dir, credential helper, and .envrc for a project.
#
# Usage: _git_wire_project_cli <context> <provider> <cli> [host] [skip-adopt-probe]
#
# skip-adopt-probe (default false): pass "true" when the caller is about to
# run its own explicit adoption (git-add-project-cli --adopt), so the
# candidate probe below doesn't race it and populate the config dir first.
_git_wire_project_cli() {
    local context="$1" provider="$2" cli="$3" host="${4:-}" skip_adopt_probe="${5:-false}"

    _git_check_direnv_lib

    local cli_dir; cli_dir="$(_git_cli_config_dir "${cli}" "${context}")"
    mkdir -p "${cli_dir}"
    chmod 0700 "${cli_dir}"
    log_info "CLI config dir: ${cli_dir}"

    local profile_name; profile_name="$(_git_profile_name "${context}" "${provider}")"
    local profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"
    if [[ -f "${profile_path}" ]]; then
        if ! _git_cli_present "${cli}"; then
            log_warn "${cli} is not installed — not changing git's credential helper for this project yet (git would have no helper). Install it (wb tools install ${cli}), then run: git-sync-projects"
        else
            _git_write_credential_helper "${profile_path}" "${cli}" "${host}" "${context}"
            log_info "Credential helper: ${profile_path}"
        fi
    else
        log_warn "Profile not found — skipping credential helper: ${profile_path}"
    fi

    _git_write_envrc "${context}" "${provider}" "${cli}" "${host}"

    # Offer to carry over an already-authenticated store when the config dir
    # is still empty — reachable from every caller, not just the explicit
    # --adopt flag.
    [[ "${skip_adopt_probe}" == "true" ]] || _git_probe_adopt_candidate "${cli}" "${context}" "${cli_dir}"

    _git_cli_wiring_note "${cli}"
}

# Clear CLI wiring for a project: manifest fields, credential helper,
# generated .envrc. Only prompts to delete the CLI config directory (which
# holds live credentials) when asked to.
#
# Usage: _git_unwire_project_cli <context> <provider> [--prompt-delete-dir]
#
_git_unwire_project_cli() {
    local context="$1" provider="$2" prompt_delete=false
    [[ "${3:-}" == "--prompt-delete-dir" ]] && prompt_delete=true

    local cli; cli="$(_git_manifest_field "${context}" "${provider}" cli)"
    if [[ -z "${cli}" ]]; then
        log_warn "Project ${context}/${provider} has no CLI wiring — nothing to remove."
        return 0
    fi
    local host; host="$(_git_manifest_field "${context}" "${provider}" cli_host)"

    local profile_name; profile_name="$(_git_profile_name "${context}" "${provider}")"
    local profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"
    _git_remove_credential_helper "${profile_path}" "${cli}" "${host}"

    # The generated .envrc stays: _git_regenerate_envrc below rewrites it
    # without the git CLI line.
    _git_manifest_del_field "${context}" "${provider}" cli
    _git_manifest_del_field "${context}" "${provider}" cli_host

    _git_regenerate_envrc
    log_info "CLI wiring removed for ${context}/${provider}."

    if "${prompt_delete}"; then
        local cli_dir; cli_dir="$(_git_cli_config_dir "${cli}" "${context}")"
        echo ""
        log_warn "${cli_dir} holds live credentials."
        local confirm=""
        _read_prompt "Also delete it? [y/N]: " confirm
        if [[ "$(_str_lower "${confirm}")" == "y" ]]; then
            rm -rf "${cli_dir}"
            log_info "Removed: ${cli_dir}"
        fi
    fi
}

# Copy an existing CLI config directory (hosts.yml / config.yml, …) into a
# new per-context config dir. Never moves or deletes the source, never
# overwrites a non-empty target.
_git_adopt_cli_store() {
    local src="$1" dst="$2"
    if [[ ! -d "${src}" ]]; then
        log_error "Adopt source not found: ${src}"
        return 1
    fi
    if [[ -n "$(command ls -A "${dst}" 2>/dev/null)" ]]; then
        log_warn "Target already has content — not overwriting: ${dst}"
        return 1
    fi
    mkdir -p "${dst}"
    command cp -R "${src}/." "${dst}/"
    log_info "Adopted ${src} -> ${dst}"
}

# Echo the first plausible pre-existing CLI config store for this context
# (the ad-hoc `~/.config/gh-<slug>` convention, then the CLI's own default),
# or nothing if none is found. Detection only — no prompting, no side
# effects. Shared by _git_probe_adopt_candidate and git-sync-projects --status.
_git_find_adopt_candidate() {
    local cli="$1" context="$2"
    local slug; slug="$(_git_context_slug "${context}")"
    local c
    while IFS= read -r c; do
        [[ -n "${c}" && -n "$(command ls -A "${c}" 2>/dev/null)" ]] && { echo "${c}"; return 0; }
    done <<EOF
$(_git_cli_adopt_candidates "${cli}" "${slug}")
EOF
    return 0
}

# Probe likely locations for an already-authenticated CLI store and offer to
# adopt one into the new per-context config dir. No-op unless the target dir
# is empty and stdin is a TTY.
_git_probe_adopt_candidate() {
    local cli="$1" context="$2" cli_dir="$3"
    local store_dir; store_dir="$(_git_cli_store_dir "${cli}" "${cli_dir}")"
    [[ -n "$(command ls -A "${store_dir}" 2>/dev/null)" ]] && return 0
    [[ -t 0 ]] || return 0

    local active_dir; active_dir="$(_git_cli_active_dir "${cli}")"
    [[ "${active_dir}" == "${HOME}/.config/git/${cli}/"* ]] && return 0

    local candidate; candidate="$(_git_find_adopt_candidate "${cli}" "${context}")"
    if [[ -n "${candidate}" ]]; then
        local ans=""
        _read_prompt "Found an existing ${cli} config at ${candidate} — copy it into ${store_dir}? [y/N]: " ans
        [[ "$(_str_lower "${ans}")" == "y" ]] && _git_adopt_cli_store "${candidate}" "${store_dir}"
    fi
}

# Rebuild generated .envrc files from the manifest: one per project, with
# the git CLI line only where cli is set. A hand-written .envrc in a project
# without a CLI is left alone (_git_write_envrc). Also updates the
# direnv-absent-warning sentinel, which still follows CLI projects only.
# Mirrors _git_regenerate_includes — call it wherever that is called.
_git_regenerate_envrc() {
    local manifest; manifest="$(_git_manifest)"
    [[ ! -f "${manifest}" ]] && { log_error "Manifest not found: ${manifest}"; return 1; }

    local count; count=$(yq '.projects | length' "${manifest}")
    local i ctx prov cli host
    for (( i=0; i<count; i++ )); do
        ctx=$(yq  ".projects[${i}].context"          "${manifest}")
        prov=$(yq ".projects[${i}].provider"         "${manifest}")
        cli=$(yq  ".projects[${i}].cli // \"\""      "${manifest}")
        host=$(yq ".projects[${i}].cli_host // \"\"" "${manifest}")
        _git_write_envrc "${ctx}" "${prov}" "${cli}" "${host}"
    done

    _git_update_cli_sentinel
}

# ── functions: project command input ─────────────────────────────────────────
#
# Validation and questions shared by git-add-project, git-update-project and
# git-remove-project. Questions are asked only when _git_can_ask; with no
# terminal the commands fail with a message instead.

# _git_read_answer <prompt> <var> — reads one line from the terminal into
# <var>. Unlike _read_prompt, returns 1 at end of input (Ctrl-D, a closed
# terminal), so a question asked again can't loop forever.
_git_read_answer() {
    local _gra_value=""
    printf '%s' "$1" >/dev/tty
    if ! IFS= read -r _gra_value </dev/tty; then
        printf '\n' >/dev/tty
        return 1
    fi
    eval "$2=\${_gra_value}"
}

# _git_ask <var> <prompt> <default> <check> [optional]
# Asks until <check> accepts the answer, then sets <var>. Enter takes
# <default>, shown in brackets. With "optional" and no default, Enter sets
# <var> to "" and returns 0. "q" or end of input gives up: returns 1 and
# leaves <var> alone. <check> is called with the answer; its messages go to
# stderr, so this works inside $(…).
_git_ask() {
    local _ga_var="$1" _ga_prompt="$2" _ga_default="$3" _ga_check="$4" _ga_optional="${5:-}"
    local _ga_answer=""
    while :; do
        _ga_answer=""
        _git_read_answer "${_ga_prompt}${_ga_default:+ [${_ga_default}]}: " _ga_answer || return 1
        [[ -z "${_ga_answer}" ]] && _ga_answer="${_ga_default}"
        case "${_ga_answer}" in
            q|Q) return 1 ;;
            '')
                if [[ "${_ga_optional}" == "optional" ]]; then
                    eval "${_ga_var}=''"
                    return 0
                fi
                log_warn "An answer is needed here (q gives up)." >&2
                continue ;;
        esac
        if "${_ga_check}" "${_ga_answer}" >&2; then
            eval "${_ga_var}=\${_ga_answer}"
            return 0
        fi
    done
}

# _git_looks_like_gpg_key <value> — 8, 16 or 40 hex digits, with or without
# 0x: a key ID or fingerprint typed where something else was expected.
_git_looks_like_gpg_key() {
    local v="${1#0x}"
    v="${v#0X}"
    case "${v}" in
        ''|*[!0123456789abcdefABCDEF]*) return 1 ;;
    esac
    case "${#v}" in
        8|16|40) return 0 ;;
    esac
    return 1
}

# _git_email_ok <email> — one @, text on both sides, a dot inside the
# domain, no spaces or control characters. Logs why when it refuses. A value
# that looks like a GPG key gets its own message: the usual cause is an
# email left out, which moves the key into the email's place.
_git_email_ok() {
    local value="$1" local_part domain
    if [[ -z "${value}" ]]; then
        log_error "email must not be empty"
        return 1
    fi
    if _git_looks_like_gpg_key "${value}"; then
        log_error "$(printf '%q' "${value}") looks like a GPG key ID, not an email. Did you leave the email out? The order is <context> <provider> <email> [signing-key] [name]."
        return 1
    fi
    case "${value}" in
        *[[:space:]]*|*[[:cntrl:]]*)
            log_error "email $(printf '%q' "${value}") must not contain spaces or control characters"
            return 1 ;;
        *@*@*)
            log_error "email $(printf '%q' "${value}") has more than one @"
            return 1 ;;
        *@*) ;;
        *)
            log_error "email $(printf '%q' "${value}") has no @"
            return 1 ;;
    esac
    local_part="${value%@*}"
    domain="${value#*@}"
    if [[ -z "${local_part}" || -z "${domain}" ]]; then
        log_error "email $(printf '%q' "${value}") needs text before and after the @"
        return 1
    fi
    case "${domain}" in
        .*|*.|*..*)
            log_error "email $(printf '%q' "${value}"): the part after the @ is not a domain"
            return 1 ;;
        *.*) ;;
        *)
            log_error "email $(printf '%q' "${value}"): the part after the @ needs a dot, as in you@example.com"
            return 1 ;;
    esac
    return 0
}

# _git_person_name_ok <name> — a user.name value: one line, no control
# characters. Callers decide whether empty is allowed.
_git_person_name_ok() {
    case "$1" in
        *[[:cntrl:]]*)
            log_error "the name must be one line, with no control characters"
            return 1 ;;
    esac
    return 0
}

_git_check_context()  { _git_name_ok context "$1"; }
_git_check_provider() { _git_name_ok provider "$1"; }

# _git_key_text_ok <key> — a typed or pasted signing key is one line.
_git_key_text_ok() {
    case "$1" in
        *[[:cntrl:]]*)
            log_error "a key is one line, with no control characters"
            return 1 ;;
    esac
    return 0
}

_git_ssh_key_ok()         { _git_ssh_key_check "$(_git_ssh_key_expand "$1")"; }
_git_ssh_key_or_none_ok() { [[ "$1" == "none" ]] || _git_ssh_key_ok "$1"; }

# _git_global_name / _git_global_email — what git uses outside every
# project: all config levels, includes followed, run from / so that no
# includeIf gitdir: matches. Empty when unset.
_git_global_name()  { git -C / config --includes --get user.name 2>/dev/null; }
_git_global_email() { git -C / config --includes --get user.email 2>/dev/null; }

# _git_account_name — the full name on this login account, offered only as
# a default: getent's GECOS field on Linux, id -F on macOS.
_git_account_name() {
    local n=""
    if command -v getent &>/dev/null; then
        n="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f5 | cut -d, -f1)"
    elif [[ "$(uname -s)" == "Darwin" ]]; then
        n="$(id -F 2>/dev/null)"
    fi
    printf '%s\n' "${n}"
}

# _git_context_field <context> <field> — <field> of the first project in
# <context> (case ignored) that sets it; "" when none does.
_git_context_field() {
    local manifest; manifest="$(_git_manifest)"
    [[ -f "${manifest}" ]] || return 0
    CTX="$(_str_lower "$1")" FIELD="$2" \
        yq '[.projects[] | select((.context | downcase) == env(CTX)) | .[env(FIELD)] | select(. != null and . != "")] | .[0] // ""' \
        "${manifest}" 2>/dev/null
}

# Defaults offered when asking. The same Context usually means the same
# email and name.
_git_suggest_email() {
    local v; v="$(_git_context_field "$1" email)"
    [[ -z "${v}" ]] && v="$(_git_global_email)"
    printf '%s\n' "${v}"
}
_git_suggest_name() {
    local v; v="$(_git_context_field "$1" name)"
    [[ -z "${v}" ]] && v="$(_git_account_name)"
    printf '%s\n' "${v}"
}

# _git_existing_contexts — "Acme, personal": the Contexts in projects.yml.
_git_existing_contexts() {
    local manifest; manifest="$(_git_manifest)"
    [[ -f "${manifest}" ]] || return 0
    yq '[.projects[].context] | unique | join(", ")' "${manifest}" 2>/dev/null
}

# _git_profile_clash <context> <provider> — prints "<context>/<provider>"
# of a project in projects.yml whose profile file name would be the same
# (names that differ only in case, or in a space against a '-'). Prints
# nothing when there is none. Call it after _git_manifest_project_exists:
# it also matches the project itself.
_git_profile_clash() {
    local manifest want rows="" ctx prov
    manifest="$(_git_manifest)"
    [[ -f "${manifest}" ]] || return 0
    want="$(_git_profile_name "$1" "$2")"
    rows="$(yq '.projects[] | [.context, .provider] | @tsv' "${manifest}" 2>/dev/null)"
    while IFS=$'\t' read -r ctx prov; do
        [[ -z "${ctx}" ]] && continue
        if [[ "$(_git_profile_name "${ctx}" "${prov}")" == "${want}" ]]; then
            printf '%s/%s\n' "${ctx}" "${prov}"
            return 0
        fi
    done <<< "${rows}"
    return 0
}

# _git_key_keyword <key> — "ssh" and "gpg" in the signing-key position open
# a picker and print the chosen key; anything else is printed as given.
_git_key_keyword() {
    case "${1:-}" in
        ssh)
            _git_pick_ssh_key ;;
        gpg)
            if ! command -v gpg &>/dev/null || ! declare -f gpg-pick-signing-key &>/dev/null; then
                log_error "'gpg' as the signing key picks from your GPG keys, which needs gpg and an up-to-date workbench-gpg (wb add gpg, or wb update gpg). Pass the key ID instead." >&2
                return 1
            fi
            if ! _git_can_ask; then
                log_error "'gpg' as the signing key picks from a list, which needs a terminal. Pass the key ID instead; gpg-list-signing-keys lists them." >&2
                return 1
            fi
            gpg-pick-signing-key ;;
        *)
            printf '%s\n' "${1:-}" ;;
    esac
}

# _git_ask_signing_key [with-none] — the signing question for the guided
# modes, as a list. Prints the key as entered or picked (not yet resolved to
# a subkey), or nothing for "No signing". Returns 1 when the user gives up.
# "with-none" offers "No signing" as the first row, and the default.
_git_ask_signing_key() {
    local offer="${1:-}" default_row="" choice="" key=""
    [[ "${offer}" == "with-none" ]] && default_row=1
    choice="$({
        printf 'SIGNING\tCHOICE\n'
        [[ "${offer}" == "with-none" ]] && printf 'No signing\tnone\n'
        if command -v gpg &>/dev/null && declare -f gpg-pick-signing-key &>/dev/null; then
            printf 'A GPG key from your keyring\tgpg\n'
        fi
        printf 'An SSH key: password manager agents, SSH_AUTH_SOCK, ~/.ssh\tssh\n'
        printf 'Type or paste a key\ttype\n'
    } | workbench_pick --prompt "Signing" --value-column 2 --hide-value \
            ${default_row:+--default} ${default_row:+"${default_row}"})" || return 1
    case "${choice}" in
        none)
            return 0 ;;
        gpg|ssh)
            _git_key_keyword "${choice}" ;;
        type)
            _git_ask key "Signing key: a GPG key ID or fingerprint, or an SSH public key" "" _git_key_text_ok || return 1
            printf '%s\n' "${key}" ;;
    esac
}

# _git_check_key_email <key> <email> — for a GPG key: when none of its user
# IDs has <email>, warn (GitHub and GitLab show its commits as Unverified)
# and, in a terminal, ask whether to use it anyway. Returns 1 when the
# answer is no. Silent for SSH keys, and when gpg can't list the key.
_git_check_key_email() {
    local key="$1" email uids="" ans=""
    email="$(_str_lower "$2")"
    [[ "$(_git_signing_format "${key}")" == "openpgp" ]] || return 0
    command -v gpg &>/dev/null || return 0
    uids="$(gpg --list-keys --with-colons -- "${key}" 2>/dev/null | awk -F: '$1 == "uid" { print tolower($10) }')"
    [[ -z "${uids}" ]] && return 0
    if grep -qF -- "<${email}>" <<< "${uids}" || grep -qxF -- "${email}" <<< "${uids}"; then
        return 0
    fi
    log_warn "No user ID on GPG key ${key} has ${email}, so GitHub and GitLab will show commits signed with it as Unverified. Add the email to the key (gpg --edit-key ${key}, then adduid), or use another key." >&2
    _git_can_ask || return 0
    _git_read_answer "Use this key anyway? [y/N]: " ans || return 1
    case "$(_str_lower "${ans}")" in
        y|yes) return 0 ;;
    esac
    return 1
}

# _git_key_short <key> — a signing key for one table cell: "none", a GPG
# key ID as it is, an SSH key as "type comment".
_git_key_short() {
    case "${1:-}" in
        '') echo "none" ;;
        ssh-*|sk-ssh-*|sk-ecdsa-*|ecdsa-sha2-*) _git_ssh_key_summary "$1" ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# _git_pick_project <prompt> — asks which project, and prints
# "<context>/<provider>" (neither may contain '/'). Returns 1 when there are
# no projects or the user gives up, 3 with no terminal (workbench_pick's
# codes).
_git_pick_project() {
    local manifest rows="" chosen="" rc=0
    manifest="$(_git_manifest)"
    if [[ -f "${manifest}" ]]; then
        rows="$(yq '.projects[] | [.context, .provider, .email, (.name // "-"), .context + "/" + .provider] | @tsv' "${manifest}" 2>/dev/null)"
    fi
    if [[ -z "${rows}" ]]; then
        log_error "No projects yet — add one with git-add-project" >&2
        return 1
    fi
    chosen="$({ printf 'CONTEXT\tPROVIDER\tEMAIL\tNAME\tID\n'; printf '%s\n' "${rows}"; } \
        | workbench_pick --prompt "${1:-Project}" --value-column 5 --hide-value --title-columns 2)" || rc=$?
    [[ ${rc} -eq 0 ]] || return "${rc}"
    printf '%s\n' "${chosen}"
}

# ── functions: public project management ─────────────────────────────────────

# Print the resolved projects base directory.
git-projects-base() {
    local manifest; manifest="$(_git_manifest)"
    if [[ -f "${manifest}" ]]; then
        # Without a working yq, fail rather than print an empty path.
        _git_require_yq || return 1
        local base; base=$(yq '.projects_base' "${manifest}" 2>/dev/null)
        echo "${base/\~/$HOME}"
    else
        echo "${HOME}/Projects"
    fi
}

# Tabular list of all configured projects.
git-list-projects() {
    _git_require_yq || return 1
    local manifest; manifest="$(_git_manifest)"
    if [[ ! -f "${manifest}" ]]; then
        log_info "No projects yet — add one with git-add-project"
        return 0
    fi

    local count; count=$(yq '.projects | length' "${manifest}")
    local base;  base=$(yq '.projects_base' "${manifest}")

    if [[ "${count}" -eq 0 ]]; then
        echo "No projects configured."
        return 0
    fi

    # Column widths follow the data: noreply addresses (GitHub's
    # <id>+<user>@users.noreply.github.com, GitLab's) run past any fixed
    # width. Too wide for the terminal, each project prints as a block
    # titled <context>/<provider> (workbench-core D158).
    echo ""
    local rows; rows="$(_git_list_projects_rows "${manifest}" "${count}")"
    if command -v workbench_table >/dev/null 2>&1; then
        printf '%s\n' "${rows}" | workbench_table --title-columns 2
    else
        printf '%s\n' "${rows}" | column -t -s "$(printf '\t')"
    fi
    case "${rows}" in
        *" (*)"*) printf '\n(*) your settings file for the project sets something else: git-sync-projects --status\n' ;;
    esac
    printf '\nProjects base: %s\n\n' "${base}"
}

# _git_list_projects_rows <manifest> <count>
# git-list-projects' rows, TAB-separated, header first. Every cell has a
# value ("-" or "(none)" when unset), so the column -t fallback, which
# merges empty fields on some platforms, keeps the columns in line.
# NAME is the project's own user.name; "(global)" when it has none and a
# global name exists; "✗ none" when git would refuse to commit there. A
# profile that exists is read, since that is what git uses; otherwise
# projects.yml. " (*)" marks a value the project's settings file overrides.
_git_list_projects_rows() {
    local manifest="$1" count="$2"
    local overrides name_mark email_mark key_mark ssh_mark
    local i cli host cli_col ctx prov name name_col profile_path global_name
    global_name="$(_git_global_name)"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "CONTEXT" "PROVIDER" "NAME" "EMAIL" "SIGNING KEY" "CLI" "SSH KEY"
    for (( i=0; i<count; i++ )); do
        ctx=$(yq  ".projects[${i}].context"          "${manifest}")
        prov=$(yq ".projects[${i}].provider"         "${manifest}")
        cli=$(yq  ".projects[${i}].cli // \"\""      "${manifest}")
        host=$(yq ".projects[${i}].cli_host // \"\"" "${manifest}")
        if [[ -n "${cli}" && -n "${host}" ]]; then
            cli_col="${cli}@${host}"
        elif [[ -n "${cli}" ]]; then
            cli_col="${cli}"
        else
            cli_col="-"
        fi
        profile_path="${HOME}/.config/git/profiles/$(_git_profile_name "${ctx}" "${prov}").inc"
        if [[ -f "${profile_path}" ]]; then
            name="$(git config --file "${profile_path}" --get user.name 2>/dev/null)"
        else
            name="$(yq ".projects[${i}].name // \"\"" "${manifest}")"
        fi
        if [[ -n "${name}" ]]; then
            name_col="${name}"
        elif [[ -n "${global_name}" ]]; then
            name_col="(global)"
        else
            name_col="✗ none"
        fi
        name_mark="" email_mark="" key_mark="" ssh_mark=""
        overrides=" $(_git_project_overrides "${ctx}" "${prov}" | tr '\n' ' ') "
        case "${overrides}" in *" user.name "*)       name_mark=" (*)" ;; esac
        case "${overrides}" in *" user.email "*)      email_mark=" (*)" ;; esac
        case "${overrides}" in *" user.signingkey "*|*" commit.gpgsign "*) key_mark=" (*)" ;; esac
        case "${overrides}" in *" core.sshcommand "*) ssh_mark=" (*)" ;; esac
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "${ctx}" \
            "${prov}" \
            "${name_col}${name_mark}" \
            "$(yq ".projects[${i}].email"                "${manifest}")${email_mark}" \
            "$(yq ".projects[${i}].signing_key // \"\""  "${manifest}" | sed 's/^$/\(none\)/')${key_mark}" \
            "${cli_col}" \
            "$(yq ".projects[${i}].ssh_key // \"-\""    "${manifest}")${ssh_mark}"
    done
}

# Add a new context/provider project.
#
# Usage: git-add-project [<context> <provider> <email> [signing-key|ssh|gpg] [name]]
#                        [--email <e>] [--name <n>] [--signing-key <k|ssh|gpg>]
#                        [--ssh-key <path>] [--signing-agent <a>] [--no-cli]
#
# Bare, in a terminal: asks for every field, shows a summary and asks to
# confirm. Some fields given, in a terminal: asks only for the ones missing
# or invalid, and for a name when no name would apply. No terminal: never
# asks; a missing or invalid field is an error. Creates the directory,
# profile .inc, manifest entry and project-includes line. --ssh-key makes
# git over SSH inside the project use that private key.
#
# When stdin is a TTY and --no-cli was not given, also offers to wire a
# forge CLI for the new project (see _git_wire_project_cli).
git-add-project() {
    local no_cli=false ssh_key="" signing_agent="auto"
    local opt_email="" opt_name="" opt_key="" set_email=false set_name=false set_key=false
    local -a positional=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) _git_add_project_usage; return 0 ;;
            --no-cli) no_cli=true; shift ;;
            --signing-agent)
                [[ -z "${2:-}" ]] && { log_error "--signing-agent requires a value (auto, 1password, bitwarden, default, or a socket path)"; return 1; }
                signing_agent="$2"; shift 2 ;;
            --ssh-key)
                [[ -z "${2:-}" ]] && { log_error "--ssh-key requires a path"; return 1; }
                ssh_key="$2"; shift 2 ;;
            --email)
                [[ -z "${2:-}" ]] && { log_error "--email requires a value"; return 1; }
                opt_email="$2"; set_email=true; shift 2 ;;
            --name)
                [[ -z "${2:-}" ]] && { log_error "--name requires a value"; return 1; }
                opt_name="$2"; set_name=true; shift 2 ;;
            --signing-key)
                [[ -z "${2:-}" ]] && { log_error "--signing-key requires a value (a key, ssh or gpg)"; return 1; }
                opt_key="$2"; set_key=true; shift 2 ;;
            -*)
                log_error "Unknown option: $1 (git-add-project --help lists the options)"
                return 1 ;;
            *) positional+=("$1"); shift ;;
        esac
    done
    if [[ ${#positional[@]} -gt 5 ]]; then
        log_error "Too many arguments: ${#positional[@]}, and at most 5 are used. Put quotes around a name with spaces: \"Your Name\"."
        log_error "Usage: $(_git_add_project_usage_line)"
        return 1
    fi
    set -- "${positional[@]}"

    local context="${1:-}" provider="${2:-}" email="${3:-}"
    local signing_key="${4:-}" name="${5:-}"

    # A field given both ways is a mistake, not a choice.
    if "${set_email}"; then
        [[ -n "${email}" ]] && { log_error "Email given twice: '${email}' and --email '${opt_email}'"; return 1; }
        email="${opt_email}"
    fi
    if "${set_key}"; then
        [[ -n "${signing_key}" ]] && { log_error "Signing key given twice: '${signing_key}' and --signing-key '${opt_key}'"; return 1; }
        signing_key="${opt_key}"
    fi
    if "${set_name}"; then
        [[ -n "${name}" ]] && { log_error "Name given twice: '${name}' and --name '${opt_name}'"; return 1; }
        name="${opt_name}"
    fi

    _git_require_yq || return 1

    # Checked first, before any question and before anything is created: it
    # is in every includeIf pattern.
    local base; base="$(git-projects-base)"
    _git_projects_base_ok "${base}" || return 1

    local ask=false guided=false
    _git_can_ask && ask=true
    [[ -z "${context}${provider}${email}" ]] && guided=true

    # No terminal: everything has to be right as given.
    if ! "${ask}"; then
        _git_add_project_check_args "${context}" "${provider}" "${email}" "${name}" || return 1
    fi

    if "${guided}"; then
        printf '\nAdd a git project: who you are in the repositories under one Context and Provider. q gives up.\n\n'
    fi

    # ── Context and Provider ─────────────────────────────────────────────────
    local hint=""
    if "${ask}" && { [[ -z "${context}" ]] || ! _git_name_ok context "${context}"; }; then
        hint="$(_git_existing_contexts)"
        _git_ask context "Context, who the work is for${hint:+ (you have: ${hint})}" "" _git_check_context \
            || { log_info "Nothing changed."; return 1; }
    fi
    if "${ask}" && { [[ -z "${provider}" ]] || ! _git_name_ok provider "${provider}"; }; then
        _git_ask provider "Provider, where the code is hosted (GitHub, GitLab, Gitea, Forgejo, Codeberg, AzureDevOps, ...)" "" _git_check_provider \
            || { log_info "Nothing changed."; return 1; }
    fi

    # Checked now, before any more questions.
    if _git_manifest_project_exists "${context}" "${provider}"; then
        log_warn "Project ${context}/${provider} is already configured."
        log_warn "Use git-update-project to modify it."
        return 0
    fi
    local clash; clash="$(_git_profile_clash "${context}" "${provider}")"
    if [[ -n "${clash}" ]]; then
        log_error "${context}/${provider} would share a profile file with ${clash}: names that differ only in case, or in a space against a '-', use the same file. Use ${clash}, or choose another name."
        return 1
    fi

    # ── Email ───────────────────────────────────────────────────────────────
    if "${ask}" && { [[ -z "${email}" ]] || ! _git_email_ok "${email}"; }; then
        _git_ask email "Email for commits in ${context}/${provider}" "$(_git_suggest_email "${context}")" _git_email_ok \
            || { log_info "Nothing changed."; return 1; }
    fi

    # ── Name ────────────────────────────────────────────────────────────────
    # Without a name of its own, a project uses the global one. With neither,
    # git refuses to commit.
    local global_name; global_name="$(_git_global_name)"
    local name_bad=false
    if [[ -n "${name}" ]] && ! _git_person_name_ok "${name}"; then
        name_bad=true
        name=""
    fi
    if "${ask}" && [[ -z "${name}" ]]; then
        if [[ -z "${global_name}" ]]; then
            log_warn "You have no global user.name, so git would refuse to commit in ${context}/${provider} without a name here."
            _git_ask name "Name for commits in ${context}/${provider}" "$(_git_suggest_name "${context}")" _git_person_name_ok \
                || { log_info "Nothing changed."; return 1; }
        elif "${guided}" || "${name_bad}"; then
            _git_ask name "Name for commits in ${context}/${provider} (Enter keeps your global name, ${global_name})" "" _git_person_name_ok optional \
                || { log_info "Nothing changed."; return 1; }
        fi
    fi

    # ── Signing key ─────────────────────────────────────────────────────────
    # "ssh" and "gpg" pick from a list. A GPG master key resolves to its [S]
    # signing subkey when workbench-gpg is loaded (_git_resolve_signing_key).
    # In the walkthrough, giving up on the signing question means no key.
    if [[ -n "${signing_key}" ]]; then
        signing_key="$(_git_key_keyword "${signing_key}")" || return 1
    elif "${guided}"; then
        signing_key="$(_git_ask_signing_key with-none)" || signing_key=""
    fi
    if [[ -n "${signing_key}" ]]; then
        signing_key="$(_git_resolve_signing_key "${signing_key}")" || return 1
        if ! _git_check_key_email "${signing_key}" "${email}"; then
            if "${guided}"; then
                log_info "No signing key set. Add one later: git-update-project ${context} ${provider} --signing-key <key>"
                signing_key=""
            else
                log_info "Nothing changed."
                return 1
            fi
        fi
    fi
    # For an SSH key, which agent signs: resolved once, here, and stored.
    local resolved_agent=""
    if [[ -n "${signing_key}" && "$(_git_signing_format "${signing_key}")" == "ssh" ]]; then
        resolved_agent="$(_git_ssh_signer_resolve "${signing_key}" "${signing_agent}")" || return 1
    fi

    # ── SSH key for git over SSH ────────────────────────────────────────────
    if [[ -n "${ssh_key}" ]]; then
        _git_ssh_key_check "$(_git_ssh_key_expand "${ssh_key}")" || return 1
    elif "${guided}"; then
        _git_ask ssh_key "Private key for git over SSH in this project, such as ~/.ssh/id_acme (Enter for none)" "" _git_ssh_key_ok optional \
            || { log_info "Nothing changed."; return 1; }
    fi

    local confirm=""
    if "${guided}"; then
        _git_add_project_summary "${context}" "${provider}" "${base}" "${email}" "${name}" \
            "${global_name}" "${signing_key}" "${resolved_agent}" "${ssh_key}"
        _git_read_answer "Create this project? [Y/n]: " confirm || confirm="n"
        case "$(_str_lower "${confirm}")" in
            n|no) log_info "Nothing changed."; return 1 ;;
        esac
    fi

    # ── Create ──────────────────────────────────────────────────────────────
    _git_manifest_ensure || return 1

    local profile_name; profile_name="$(_git_profile_name "${context}" "${provider}")"
    local profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"
    local project_dir="${base}/${context}/${provider}"

    mkdir -p "${project_dir}"
    log_info "Directory: ${project_dir}"

    if [[ ! -f "${profile_path}" ]]; then
        _git_write_profile "${profile_path}" "${email}" "${signing_key}" "${name}" "${ssh_key}" "${resolved_agent}"
        log_info "Profile:   ${profile_path}"
    else
        log_warn "Profile already exists (not overwritten): ${profile_path}"
        _git_profile_differences "${profile_path}" "${context}" "${provider}" "${email}" "${name}" "${signing_key}"
    fi

    _git_manifest_add "${context}" "${provider}" "${email}" "${signing_key}" "${name}" "${ssh_key}"
    [[ -n "${resolved_agent}" ]] && _git_manifest_update_field "${context}" "${provider}" signing_agent "${resolved_agent}"
    log_info "Manifest:  updated"

    _git_regenerate_includes
    _git_regenerate_envrc
    _git_settle_layers

    _git_add_project_done "${context}" "${provider}" "${email}" "${name}" "${global_name}" "${profile_path}"

    # ── CLI wiring (interactive only) ────────────────────────────────────────
    if [[ "${no_cli}" != true && -t 0 ]]; then
        local inferred_cli; inferred_cli="$(_git_infer_cli "${provider}")"
        local chosen_cli="" chosen_host="" ans=""

        if [[ -n "${inferred_cli}" ]]; then
            _read_prompt "Configure the ${inferred_cli} CLI for ${context}/${provider}? [Y/n]: " ans
            case "$(_str_lower "${ans}")" in
                n|no) chosen_cli="" ;;
                *)    chosen_cli="${inferred_cli}" ;;
            esac
        else
            _read_prompt "Configure a CLI for ${context}/${provider}? [$(_git_cli_choices /)/none] (none): " ans
            ans="$(_str_lower "${ans}")"
            if _git_cli_known "${ans}"; then chosen_cli="${ans}"; else chosen_cli=""; fi
        fi

        if [[ -n "${chosen_cli}" ]]; then
            _read_prompt "Host for ${chosen_cli} (Enter for $(_git_cli_default_host "${chosen_cli}")): " chosen_host

            _git_manifest_update_field "${context}" "${provider}" cli "${chosen_cli}"
            [[ -n "${chosen_host}" ]] && _git_manifest_update_field "${context}" "${provider}" cli_host "${chosen_host}"

            _git_wire_project_cli "${context}" "${provider}" "${chosen_cli}" "${chosen_host}"
            _git_regenerate_envrc

            local cd_hint; cd_hint="cd $(_git_project_dir "${context}" "${provider}")"
            local login_hint; login_hint="$(_git_cli_login_hint "${chosen_cli}" "${chosen_host}")"
            local verify_hint; verify_hint="$(_git_cli_verify_hint "${chosen_cli}")"
            command cat <<CLIEOF

  CLI wiring complete for ${context}/${provider}.

  Authenticate from inside the project tree so the credentials land in the
  right store:

    ${cd_hint}
    ${login_hint}

  Verify with:  ${verify_hint}

CLIEOF
        fi
    fi
}

# _git_add_project_usage_line — the one-line usage, for error messages.
_git_add_project_usage_line() {
    printf '%s\n' "git-add-project [<context> <provider> <email> [<signing-key>|ssh|gpg] [<name>]] [--email <e>] [--name <n>] [--signing-key <k>] [--ssh-key <path>] [--signing-agent <a>] [--no-cli]"
}

_git_add_project_usage() {
    command cat <<'EOF'
Usage: git-add-project [<context> <provider> <email> [<signing-key>|ssh|gpg] [<name>]] [options]

Adds a project: who you are (email, name, signing key) in the repositories
under <projects base>/<context>/<provider>/.

Run it with no arguments to be asked for each field. Give some of them and
it asks only for what is missing. Without a terminal it never asks.

Options:
  --email <email>          the project's email (the same as the third argument)
  --name <name>            user.name in this project; leave it out to use your
                           global name
  --signing-key <key>      a GPG key ID or fingerprint, an SSH public key in
                           quotes, ssh to pick an SSH key, or gpg to pick a GPG key
  --signing-agent <agent>  which agent signs with an SSH key: auto (default),
                           1password, bitwarden, default, or a socket path
  --ssh-key <path>         the private key git over SSH uses in this project
  --no-cli                 don't offer to set up a forge CLI for the project
  -h, --help               show this help

Examples:
  git-add-project
  git-add-project Acme GitHub
  git-add-project Personal GitHub me@example.com gpg "Your Name"
  git-add-project Acme AzureDevOps --email me@acme.example --signing-key 0xABCD1234EF567890 --no-cli
EOF
}

# _git_add_project_check_args <context> <provider> <email> <name>
# With no terminal: reports every missing or invalid field, then the usage.
_git_add_project_check_args() {
    local context="$1" provider="$2" email="$3" name="$4" bad=false
    if [[ -z "${context}" ]]; then
        log_error "Missing: the context"
        bad=true
    elif ! _git_name_ok context "${context}"; then
        bad=true
    fi
    if [[ -z "${provider}" ]]; then
        log_error "Missing: the provider"
        bad=true
    elif ! _git_name_ok provider "${provider}"; then
        bad=true
    fi
    if [[ -z "${email}" ]]; then
        log_error "Missing: the email"
        bad=true
    elif ! _git_email_ok "${email}"; then
        bad=true
    fi
    if [[ -n "${name}" ]] && ! _git_person_name_ok "${name}"; then
        bad=true
    fi
    "${bad}" || return 0
    log_error "Usage: $(_git_add_project_usage_line)"
    log_error "In a terminal, git-add-project asks for what is missing. git-add-project --help explains each option."
    return 1
}

# _git_add_project_summary <context> <provider> <base> <email> <name>
#                          <global-name> <key> <agent> <ssh-key>
# What the walkthrough is about to create, before it asks to confirm.
_git_add_project_summary() {
    local context="$1" provider="$2" base="$3" email="$4" name="$5" global_name="$6"
    local key="$7" agent="$8" ssh_key="$9" name_line key_line
    if [[ -n "${name}" ]]; then
        name_line="${name}"
    elif [[ -n "${global_name}" ]]; then
        name_line="${global_name} (your global name)"
    else
        name_line="none: git will refuse to commit"
    fi
    if [[ -z "${key}" ]]; then
        key_line="none (commits are not signed)"
    elif [[ "$(_git_signing_format "${key}")" == "ssh" ]]; then
        key_line="SSH $(_git_key_short "${key}"), signed through $(_git_ssh_agent_label "${agent}")"
    else
        key_line="GPG ${key}"
    fi
    printf '\n  Project:  %s/%s\n'   "${context}" "${provider}"
    printf '  Folder:   %s/%s/%s\n'  "${base}" "${context}" "${provider}"
    printf '  Email:    %s\n'        "${email}"
    printf '  Name:     %s\n'        "${name_line}"
    printf '  Signing:  %s\n'        "${key_line}"
    printf '  SSH key:  %s\n\n'      "${ssh_key:-none}"
}

# _git_profile_differences <profile> <context> <provider> <email> <name> <key>
# git-add-project keeps a profile that is already there, while projects.yml
# records the new values. Say which values in the profile differ.
_git_profile_differences() {
    local profile_path="$1" context="$2" provider="$3" email="$4" name="$5" key="$6"
    local have="" differs=false
    have="$(git config --file "${profile_path}" --get user.email 2>/dev/null)"
    if [[ "${have}" != "${email}" ]]; then
        log_warn "  Its email is ${have:-not set}, not ${email}."
        differs=true
    fi
    have="$(git config --file "${profile_path}" --get user.name 2>/dev/null)"
    if [[ -n "${name}" && "${have}" != "${name}" ]]; then
        log_warn "  Its name is ${have:-not set}, not ${name}."
        differs=true
    fi
    have="$(git config --file "${profile_path}" --get user.signingkey 2>/dev/null)"
    if [[ -n "${key}" && "${have}" != "${key}" ]]; then
        log_warn "  Its signing key is ${have:-not set}, not the one given."
        differs=true
    fi
    if "${differs}"; then
        log_warn "  git uses the profile. To change it: git-update-project ${context} ${provider} --email/--name/--signing-key"
    fi
    return 0
}

# _git_add_project_done <context> <provider> <email> <name> <global-name> <profile>
# git-add-project's last line: whose name and email commits will carry.
_git_add_project_done() {
    local context="$1" provider="$2" email="$3" name="$4" global_name="$5" profile_path="$6"
    # A profile kept from before may set a name of its own.
    [[ -z "${name}" ]] && name="$(git config --file "${profile_path}" --get user.name 2>/dev/null)"
    if [[ -n "${name}" ]]; then
        log_info "Done: ${context}/${provider} → ${name} <${email}>"
    elif [[ -n "${global_name}" ]]; then
        log_info "Done: ${context}/${provider} → ${global_name} <${email}> (your global name)"
    else
        log_info "Done: ${context}/${provider} → <${email}>"
        log_warn "No name applies in ${context}/${provider}, so git will refuse to commit there. Set one for the project: git-update-project ${context} ${provider} --name \"Your Name\". Or set your global name: git-setup-identity."
    fi
}

# Add CLI wiring to an existing project.
#
# Usage: git-add-project-cli <context> <provider> [--cli gh|glab|gt|fj] [--host <hostname>] [--adopt <path>]
#
git-add-project-cli() {
    local context="${1:-}" provider="${2:-}"
    shift 2 2>/dev/null || true

    local cli="" host="" adopt_path=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --cli)
                [[ -z "${2:-}" ]] && { log_error "--cli requires a value"; return 1; }
                cli="$2"; shift 2 ;;
            --host)
                [[ -z "${2:-}" ]] && { log_error "--host requires a value"; return 1; }
                host="$2"; shift 2 ;;
            --adopt)
                [[ -z "${2:-}" ]] && { log_error "--adopt requires a path"; return 1; }
                adopt_path="$2"; shift 2 ;;
            *) log_error "Unknown option: $1  (valid: --cli, --host, --adopt)"; return 1 ;;
        esac
    done

    if [[ -z "${context}" || -z "${provider}" ]]; then
        log_error "Usage: git-add-project-cli <context> <provider> [--cli $(_git_cli_choices '|')] [--host <hostname>] [--adopt <path>]"
        return 1
    fi

    _git_require_yq || return 1

    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_error "Project ${context}/${provider} not found. Use git-add-project first."
        return 1
    fi

    local existing_cli; existing_cli="$(_git_manifest_field "${context}" "${provider}" cli)"
    if [[ -n "${existing_cli}" ]]; then
        log_warn "Project ${context}/${provider} already has cli=${existing_cli} configured."
        log_warn "Use: git-update-project ${context} ${provider} --cli <$(_git_cli_choices '|')>"
        return 0
    fi

    if [[ -z "${cli}" ]]; then
        local inferred; inferred="$(_git_infer_cli "${provider}")"
        local ans=""
        if [[ -n "${inferred}" ]]; then
            _read_prompt "Configure the ${inferred} CLI for ${context}/${provider}? [Y/n]: " ans
            case "$(_str_lower "${ans}")" in
                n|no) log_info "Skipped."; return 0 ;;
                *)    cli="${inferred}" ;;
            esac
        else
            _read_prompt "Configure a CLI for ${context}/${provider}? [$(_git_cli_choices /)/none] (none): " ans
            ans="$(_str_lower "${ans}")"
            if _git_cli_known "${ans}"; then cli="${ans}"; else log_info "Skipped."; return 0; fi
        fi
    fi

    if ! _git_cli_known "${cli}"; then
        log_error "Invalid --cli value '${cli}' (must be $(_git_cli_or_list))"
        return 1
    fi

    if [[ -z "${host}" && -t 0 ]]; then
        _read_prompt "Host for ${cli} (Enter for $(_git_cli_default_host "${cli}")): " host
    fi

    _git_manifest_update_field "${context}" "${provider}" cli "${cli}"
    [[ -n "${host}" ]] && _git_manifest_update_field "${context}" "${provider}" cli_host "${host}"

    if [[ -n "${adopt_path}" ]]; then
        _git_wire_project_cli "${context}" "${provider}" "${cli}" "${host}" true
        _git_regenerate_envrc
        local cli_dir; cli_dir="$(_git_cli_config_dir "${cli}" "${context}")"
        _git_adopt_cli_store "${adopt_path}" "$(_git_cli_store_dir "${cli}" "${cli_dir}")"
    else
        _git_wire_project_cli "${context}" "${provider}" "${cli}" "${host}"
        _git_regenerate_envrc
    fi

    local cd_hint; cd_hint="cd $(_git_project_dir "${context}" "${provider}")"
    local login_hint; login_hint="$(_git_cli_login_hint "${cli}" "${host}")"
    local verify_hint; verify_hint="$(_git_cli_verify_hint "${cli}")"
    command cat <<CLIEOF

  CLI wiring complete for ${context}/${provider}.

  Authenticate from inside the project tree so the credentials land in the
  right store:

    ${cd_hint}
    ${login_hint}

  Verify with:  ${verify_hint}

CLIEOF
}

# Remove CLI wiring from a project. Does NOT delete the project directory,
# profile, or repos — only the CLI wiring. Prompts separately before
# deleting the CLI config directory, defaulting to no.
#
# Usage: git-remove-project-cli <context> <provider>
#
git-remove-project-cli() {
    local context="${1:-}" provider="${2:-}"

    if [[ -z "${context}" || -z "${provider}" ]]; then
        log_error "Usage: git-remove-project-cli <context> <provider>"
        return 1
    fi

    _git_require_yq || return 1

    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_warn "Project ${context}/${provider} not in manifest — nothing to remove."
        return 0
    fi

    _git_unwire_project_cli "${context}" "${provider}" --prompt-delete-dir
}

# Update fields on an existing project.
#
# Usage: git-update-project <context> <provider> [--email <e>] [--signing-key <k|ssh>]
#                            [--signing-agent <auto|1password|bitwarden|default|socket>]
#                            [--name <n>] [--ssh-key <path|none>]
#                            [--cli <gh|glab|gt|fj|none>] [--cli-host <hostname>]
#
git-update-project() {
    case "${1:-}" in
        -h|--help) _git_update_project_usage; return 0 ;;
    esac
    local context="${1:-}" provider="${2:-}"
    shift 2 2>/dev/null || true

    # Bare, in a terminal: pick the project from a list.
    local picked=""
    if [[ -z "${context}" ]] && _git_can_ask; then
        _git_require_yq || return 1
        picked="$(_git_pick_project "Project to change")" || return 1
        context="${picked%%/*}"
        provider="${picked#*/}"
    fi

    if [[ -z "${context}" || -z "${provider}" ]]; then
        log_error "Usage: git-update-project <context> <provider> [--email <e>] [--signing-key <k|ssh>] [--signing-agent <auto|1password|bitwarden|default|socket>] [--name <n>] [--ssh-key <path|none>] [--cli <$(_git_cli_choices '|')|none>] [--cli-host <hostname>]"
        return 1
    fi

    _git_require_yq || return 1

    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_error "Project ${context}/${provider} not found. Use git-list-projects to review."
        return 1
    fi

    # No options, in a terminal: choose what to change from a menu. It runs
    # this function again with the options chosen.
    if [[ $# -eq 0 ]] && _git_can_ask; then
        _git_update_project_guided "${context}" "${provider}"
        return $?
    fi

    local profile_name; profile_name="$(_git_profile_name "${context}" "${provider}")"
    local profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"

    if [[ ! -f "${profile_path}" ]]; then
        log_warn "Profile missing — recreating from manifest."
        local cur_email cur_key cur_ssh_key cur_agent cur_name
        cur_email="$(_git_manifest_field "${context}" "${provider}" email)"
        cur_key="$(_git_manifest_field "${context}" "${provider}" signing_key)"
        cur_ssh_key="$(_git_manifest_field "${context}" "${provider}" ssh_key)"
        cur_agent="$(_git_manifest_field "${context}" "${provider}" signing_agent)"
        cur_name="$(_git_manifest_field "${context}" "${provider}" name)"
        _git_write_profile "${profile_path}" "${cur_email}" "${cur_key}" "${cur_name}" "${cur_ssh_key}" "${cur_agent}"
    fi

    local updated=false
    # Declared once, here, not in the case arms below: zsh prints
    # "name=value" when an already-local name is re-declared without a
    # value, which happens when two options share a variable (D157).
    local prev_cli prev_host prev_cli_dir cur_host cur_cli
    local new_key="" new_agent="" signing_changed=false

    # What these options write, for _git_warn_overridden at the end.
    local wrote='^$'
    case " $* " in *" --email "*)    wrote="${wrote}"'|^user\.email$' ;; esac
    case " $* " in *" --name "*)     wrote="${wrote}"'|^user\.name$' ;; esac
    case " $* " in *" --signing-"*)  wrote="${wrote}"'|^user\.signingkey$|^gpg\.|gpgsign$' ;; esac
    case " $* " in *" --ssh-key "*)  wrote="${wrote}"'|^core\.sshcommand$' ;; esac
    case " $* " in *" --cli"*)       wrote="${wrote}"'|^credential\.' ;; esac

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)
                _git_update_project_usage; return 0 ;;
            --email)
                [[ -z "${2:-}" ]] && { log_error "--email requires a value"; return 1; }
                _git_email_ok "${2}" || return 1
                git config --file "${profile_path}" user.email "${2}"
                _git_manifest_update_field "${context}" "${provider}" email "${2}"
                log_info "Updated email → ${2}"
                updated=true; shift 2 ;;
            --signing-key)
                # Applied after the loop, together with --signing-agent.
                [[ -z "${2:-}" ]] && { log_error "--signing-key requires a value"; return 1; }
                new_key="${2}"
                signing_changed=true; updated=true; shift 2 ;;
            --signing-agent)
                [[ -z "${2:-}" ]] && { log_error "--signing-agent requires a value (auto, 1password, bitwarden, default, or a socket path)"; return 1; }
                new_agent="${2}"
                signing_changed=true; updated=true; shift 2 ;;
            --name)
                [[ -z "${2:-}" ]] && { log_error "--name requires a value"; return 1; }
                _git_person_name_ok "${2}" || return 1
                git config --file "${profile_path}" user.name "${2}"
                _git_manifest_update_field "${context}" "${provider}" name "${2}"
                log_info "Updated name → ${2}"
                updated=true; shift 2 ;;
            --ssh-key)
                [[ -z "${2:-}" ]] && { log_error "--ssh-key requires a path (or none)"; return 1; }
                if [[ "${2}" == "none" ]]; then
                    if [[ -z "$(_git_manifest_field "${context}" "${provider}" ssh_key)" ]]; then
                        log_warn "No SSH key set for ${context}/${provider} — nothing to remove."
                    else
                        git config --file "${profile_path}" --unset core.sshCommand 2>/dev/null || true
                        _git_manifest_del_field "${context}" "${provider}" ssh_key
                        log_info "Removed SSH key"
                    fi
                else
                    _git_ssh_key_check "$(_git_ssh_key_expand "${2}")" || return 1
                    _git_write_ssh_command "${profile_path}" "${2}" || return 1
                    _git_manifest_update_field "${context}" "${provider}" ssh_key "${2}"
                    log_info "Updated SSH key → ${2}"
                fi
                updated=true; shift 2 ;;
            --cli)
                [[ -z "${2:-}" ]] && { log_error "--cli requires a value ($(_git_cli_choices '|')|none)"; return 1; }
                if _git_cli_known "${2}"; then
                    prev_cli="$(_git_manifest_field "${context}" "${provider}" cli)"
                    prev_host="$(_git_manifest_field "${context}" "${provider}" cli_host)"
                    if [[ -n "${prev_cli}" && "${prev_cli}" != "${2}" ]]; then
                        _git_remove_credential_helper "${profile_path}" "${prev_cli}" "${prev_host}"
                        prev_cli_dir="$(_git_cli_config_dir "${prev_cli}" "${context}")"
                        log_warn "Previous ${prev_cli} config dir left in place (holds credentials, not auto-removed): ${prev_cli_dir}"
                    fi

                    _git_manifest_update_field "${context}" "${provider}" cli "${2}"
                    cur_host="$(_git_manifest_field "${context}" "${provider}" cli_host)"
                    _git_wire_project_cli "${context}" "${provider}" "${2}" "${cur_host}"
                    _git_regenerate_envrc
                    log_info "Updated cli → ${2}"
                elif [[ "${2}" == "none" ]]; then
                    _git_unwire_project_cli "${context}" "${provider}"
                else
                    log_error "--cli must be one of $(_git_cli_list), or none"; return 1
                fi
                updated=true; shift 2 ;;
            --cli-host)
                [[ -z "${2:-}" ]] && { log_error "--cli-host requires a value"; return 1; }
                prev_cli="$(_git_manifest_field "${context}" "${provider}" cli)"
                prev_host="$(_git_manifest_field "${context}" "${provider}" cli_host)"
                if [[ -n "${prev_cli}" && "${prev_host}" != "${2}" ]]; then
                    _git_remove_credential_helper "${profile_path}" "${prev_cli}" "${prev_host}"
                fi

                _git_manifest_update_field "${context}" "${provider}" cli_host "${2}"
                cur_cli="$(_git_manifest_field "${context}" "${provider}" cli)"
                if [[ -n "${cur_cli}" ]]; then
                    _git_wire_project_cli "${context}" "${provider}" "${cur_cli}" "${2}"
                    _git_regenerate_envrc
                    log_info "Updated cli_host → ${2}"
                else
                    log_warn "cli_host set, but no cli configured for ${context}/${provider} — set --cli too."
                fi
                updated=true; shift 2 ;;
            *)
                log_error "Unknown option: $1  (valid: --email, --signing-key, --signing-agent, --name, --ssh-key, --cli, --cli-host; git-update-project --help explains them)"
                return 1 ;;
        esac
    done

    if "${signing_changed}"; then
        _git_update_project_signing "${context}" "${provider}" "${profile_path}" "${new_key}" "${new_agent}" || return 1
    fi

    if "${updated}"; then
        _git_settle_layers
        _git_warn_overridden "${context}" "${provider}" "${wrote}"
    else
        log_warn "No fields specified — nothing changed."
    fi
}

# _git_update_project_signing <context> <provider> <profile> <new-key> <new-agent>
# git-update-project's --signing-key and --signing-agent. A new key without
# --signing-agent resolves its signer with auto. --signing-agent alone
# re-resolves the signer for the key the project already has.
_git_update_project_signing() {
    local context="$1" provider="$2" profile_path="$3" new_key="$4" new_agent="$5"
    local key agent=""
    if [[ -n "${new_key}" ]]; then
        new_key="$(_git_key_keyword "${new_key}")" || return 1
        key="$(_git_resolve_signing_key "${new_key}")" || return 1
        if ! _git_check_key_email "${key}" "$(_git_manifest_field "${context}" "${provider}" email)"; then
            log_info "Signing key not changed."
            return 1
        fi
    else
        key="$(_git_manifest_field "${context}" "${provider}" signing_key)"
        if [[ -z "${key}" || "$(_git_signing_format "${key}")" != "ssh" ]]; then
            log_error "--signing-agent applies to an SSH signing key; ${context}/${provider} has ${key:-none}."
            return 1
        fi
    fi

    if [[ "$(_git_signing_format "${key}")" == "ssh" ]]; then
        agent="$(_git_ssh_signer_resolve "${key}" "${new_agent:-auto}")" || return 1
    elif [[ -n "${new_agent}" ]]; then
        log_warn "--signing-agent ignored: ${key} is a GPG key."
    fi

    _git_write_signing --file "${profile_path}" -- "${key}" "${agent}"
    _git_manifest_update_field "${context}" "${provider}" signing_key "${key}"
    if [[ -n "${agent}" ]]; then
        _git_manifest_update_field "${context}" "${provider}" signing_agent "${agent}"
        log_info "Signing key → $(_git_ssh_key_summary "$(_git_ssh_key_line "${key}" 2>/dev/null || printf '%s' "${key}")"), signer: $(_git_ssh_agent_label "${agent}")"
    else
        [[ -n "$(_git_manifest_field "${context}" "${provider}" signing_agent)" ]] \
            && _git_manifest_del_field "${context}" "${provider}" signing_agent
        log_info "Updated signing key → ${key}"
    fi
    _git_regenerate_allowed_signers
}

# _git_update_project_guided <context> <provider>
# git-update-project with no options, in a terminal: a menu of the fields,
# each asked with its current value. Apply runs git-update-project with the
# options chosen, so every change goes through the same code as the options.
# q at the menu gives up and changes nothing.
_git_update_project_guided() {
    local context="$1" provider="$2"
    local -a args=()
    local email name key ssh_key cli choice="" value="" pending=""
    email="$(_git_manifest_field "${context}" "${provider}" email)"
    name="$(_git_manifest_field "${context}" "${provider}" name)"
    key="$(_git_manifest_field "${context}" "${provider}" signing_key)"
    ssh_key="$(_git_manifest_field "${context}" "${provider}" ssh_key)"
    cli="$(_git_manifest_field "${context}" "${provider}" cli)"

    while :; do
        choice="$({
            printf 'FIELD\tNOW\tKEY\n'
            printf 'Email\t%s\temail\n'       "${email}"
            printf 'Name\t%s\tname\n'         "${name:-(global)}"
            printf 'Signing key\t%s\tkey\n'   "$(_git_key_short "${key}")"
            printf 'SSH key\t%s\tssh\n'       "${ssh_key:-none}"
            printf 'Forge CLI\t%s\tcli\n'     "${cli:-none}"
            printf 'Apply\t%s\tapply\n'       "${pending:-nothing chosen}"
        } | workbench_pick --prompt "Change ${context}/${provider}" --value-column 3 --hide-value --default 6)" || {
            log_info "Nothing changed."
            return 1
        }
        value=""
        case "${choice}" in
            email)
                _git_ask value "Email" "${email}" _git_email_ok || continue
                args+=(--email "${value}")
                email="${value}" ;;
            name)
                _git_ask value "Name" "${name}" _git_person_name_ok || continue
                args+=(--name "${value}")
                name="${value}" ;;
            key)
                value="$(_git_ask_signing_key)" || continue
                [[ -z "${value}" ]] && continue
                args+=(--signing-key "${value}")
                key="${value}" ;;
            ssh)
                _git_ask value "Private key for git over SSH, or none" "${ssh_key}" _git_ssh_key_or_none_ok || continue
                args+=(--ssh-key "${value}")
                [[ "${value}" == "none" ]] && value=""
                ssh_key="${value}" ;;
            cli)
                value="$({ printf 'CLI\n'; _git_cli_list | tr ' ' '\n'; printf 'none\n'; } \
                    | workbench_pick --prompt "Forge CLI")" || continue
                args+=(--cli "${value}")
                [[ "${value}" == "none" ]] && value=""
                cli="${value}" ;;
            apply)
                break ;;
        esac
        case ", ${pending}, " in
            *", ${choice}, "*) ;;
            *) pending="${pending:+${pending}, }${choice}" ;;
        esac
    done

    if [[ ${#args[@]} -eq 0 ]]; then
        log_info "Nothing changed."
        return 0
    fi
    git-update-project "${context}" "${provider}" "${args[@]}"
}

_git_update_project_usage() {
    command cat <<EOF
Usage: git-update-project [<context> <provider>] [options]

Changes a project. Run it with no arguments to pick the project from a
list, or with only <context> <provider> to choose what to change from a
menu. Both need a terminal.

Options:
  --email <email>            the project's email
  --name <name>              user.name in this project
  --signing-key <key>        a GPG key ID or fingerprint, an SSH public key in
                             quotes, ssh to pick an SSH key, or gpg to pick a GPG key
  --signing-agent <agent>    which agent signs with the SSH key: auto,
                             1password, bitwarden, default, or a socket path
  --ssh-key <path|none>      the private key git over SSH uses here, or none
  --cli <$(_git_cli_choices '|')|none>    the forge CLI wired to this project
  --cli-host <hostname>      that CLI's host, when it isn't the default
  -h, --help                 show this help
EOF
}

# ── git-edit-project ──────────────────────────────────────────────────────────
#
# A settings file per project that belongs to the user. project-includes lists
# it straight after the generated profile, so its values win inside the
# project. workbench-git creates it on the first edit, from a template of
# comments, and never writes to it again.

_git_project_settings_path() {
    printf '%s\n' "${HOME}/.config/git/project-settings/$(_git_profile_name "$1" "$2").inc"
}

# _git_project_here — "<context>/<provider>" of the project the current
# directory is in, or nothing and exit 1.
_git_project_here() {
    local manifest base here ctx prov rows
    manifest="$(_git_manifest)"
    [[ -f "${manifest}" ]] || return 1
    base="$(git-projects-base)"
    here="$(pwd -P)"
    base="$(builtin cd -- "${base}" >/dev/null 2>&1 && pwd -P)" || return 1
    rows="$(yq '.projects[] | [.context, .provider] | @tsv' "${manifest}" 2>/dev/null)"
    while IFS=$'\t' read -r ctx prov; do
        [[ -n "${ctx}" && -n "${prov}" ]] || continue
        case "${here}/" in
            "${base}/${ctx}/${prov}/"*) printf '%s/%s\n' "${ctx}" "${prov}"; return 0 ;;
        esac
    done <<< "${rows}"
    return 1
}

# _git_editor — VISUAL, then EDITOR, then the first of nano, vim and vi: the
# order 'wb settings edit' uses.
_git_editor() {
    local e
    if [[ -n "${VISUAL:-}" ]]; then printf '%s\n' "${VISUAL}"; return 0; fi
    if [[ -n "${EDITOR:-}" ]]; then printf '%s\n' "${EDITOR}"; return 0; fi
    for e in nano vim vi; do
        command -v "${e}" &>/dev/null && { printf '%s\n' "${e}"; return 0; }
    done
    return 1
}

_git_project_settings_template() {
    command cat <<EOF
# Your git settings for $1/$2. They apply only inside this project, and win
# over your global settings and the project's profile.
# Edit with: git-edit-project $(printf '%q %q' "$1" "$2")
#
# Your email, name, signing key and login belong to git-update-project.
#
# Examples (remove the leading '# '):
#
# [pull]
# 	rebase = true
# [commit]
# 	template = ~/.config/git/acme-commit-template
# [core]
# 	hooksPath = ~/.config/git/acme-hooks
EOF
}

# _git_project_settings_identity <file> — keys set there, or in a file it
# includes, that the project commands manage, one per line.
_git_project_settings_identity() {
    git config --file "$1" --includes --name-only --list 2>/dev/null \
        | grep -E '^(user\.(email|name|signingkey)|gpg\.format|gpg\.ssh\..*|(commit|tag)\.gpgsign|core\.sshcommand|credential\..*)$' \
        | sort -u
}

# _git_project_overrides <context> <provider> — the keys above whose value in
# the project's settings file differs from its profile's, one per line.
_git_project_overrides() {
    local settings_file profile_file key
    settings_file="$(_git_project_settings_path "$1" "$2")"
    profile_file="${HOME}/.config/git/profiles/$(_git_profile_name "$1" "$2").inc"
    [[ -f "${settings_file}" ]] || return 0
    while IFS= read -r key; do
        [[ -n "${key}" ]] || continue
        [[ "$(git config --file "${settings_file}" --includes --get-all "${key}" 2>/dev/null)" \
            == "$(git config --file "${profile_file}" --get-all "${key}" 2>/dev/null)" ]] && continue
        printf '%s\n' "${key}"
    done <<< "$(_git_project_settings_identity "${settings_file}")"
    return 0
}

# _git_warn_overridden <context> <provider> <keys-regex> — after a change to
# the profile: says so when the project's settings file still wins.
_git_warn_overridden() {
    local keys
    keys="$(_git_project_overrides "$1" "$2" | grep -E "$3" | awk '{ printf "%s%s", (n++ ? ", " : ""), $0 }')"
    [[ -n "${keys}" ]] || return 0
    log_warn "Not in effect: your settings file for $1/$2 sets ${keys}, and it wins. To change it: git-edit-project $(printf '%q %q' "$1" "$2")"
}

# git-edit-project [<context> <provider>]
# Opens the project's own settings file in your editor, then checks it: git
# refuses to run at all inside the project while the file has a syntax error.
git-edit-project() {
    case "${1:-}" in
        -h|--help)
            printf '%s\n' "Usage: git-edit-project [<context> <provider>]" \
                "Opens your git settings for one project in your editor (VISUAL, EDITOR, or" \
                "nano, vim or vi). With no arguments: the project you are in, or a list to" \
                "pick from. For email, name, keys and logins use git-update-project."
            return 0 ;;
        -*) log_error "Unknown option: $1  (git-edit-project --help)"; return 1 ;;
    esac
    local context="${1:-}" provider="${2:-}" picked=""
    if [[ $# -gt 2 || ( -n "${context}" && -z "${provider}" ) ]]; then
        log_error "Usage: git-edit-project [<context> <provider>]"
        return 1
    fi
    if ! _git_can_ask; then
        log_error "git-edit-project opens an editor, which needs a terminal. The files are in ~/.config/git/project-settings/"
        return 1
    fi
    _git_require_yq || return 1
    if [[ -z "${context}" ]]; then
        picked="$(_git_project_here)" || picked="$(_git_pick_project "Project to edit")" || return 1
        context="${picked%%/*}"
        provider="${picked#*/}"
    fi
    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_error "Project ${context}/${provider} not found. Use git-list-projects to review."
        return 1
    fi

    local editor file previous before errors answer identity key
    editor="$(_git_editor)" || { log_error "No editor found. Set EDITOR, for example: export EDITOR=nano"; return 1; }
    file="$(_git_project_settings_path "${context}" "${provider}")"
    mkdir -p "$(dirname "${file}")" || return 1
    if [[ ! -e "${file}" ]]; then
        _git_project_settings_template "${context}" "${provider}" > "${file}" || return 1
    fi
    # A project-includes written before this command existed doesn't list the
    # file yet.
    grep -qF "/project-settings/$(basename "${file}")" "$(_git_includes_file)" 2>/dev/null \
        || _git_regenerate_includes || return 1

    previous="$(mktemp)" || return 1
    command cp "${file}" "${previous}"
    before="$(cksum < "${file}")"
    log_info "Editing ${context}/${provider}: ${file}"
    while :; do
        # The setting is split into words by sh, so EDITOR="code --wait" works.
        # shellcheck disable=SC2016  # $1 is for the inner sh
        command sh -c "${editor}"' "$1"' sh "${file}"
        errors="$(git config --file "${file}" --includes --list 2>&1 >/dev/null)" && break
        log_error "${file} has a mistake in it, and git won't run in this project until it's fixed:"
        printf '%s\n' "${errors}" >&2
        answer=""
        _read_prompt "Edit again, or go back to the previous version? [E/p]: " answer || answer=p
        case "${answer}" in
            p|P)
                command cat "${previous}" > "${file}"
                command rm -f "${previous}"
                log_info "Previous version restored"
                return 1 ;;
        esac
    done
    command rm -f "${previous}"

    if [[ "$(cksum < "${file}")" == "${before}" ]]; then
        log_info "No changes. If your editor opened in another window, set EDITOR so it waits, for example: export EDITOR=\"code --wait\""
        return 0
    fi
    identity="$(_git_project_settings_identity "${file}")"
    if [[ -n "${identity}" ]]; then
        log_warn "These settings override what the project commands manage, which will no longer have an effect here:"
        while IFS= read -r key; do printf '  %s\n' "${key}" >&2; done <<< "${identity}"
        log_warn "Usually you want: git-update-project $(printf '%q %q' "${context}" "${provider}")"
    fi
    log_info "Saved. In effect in $(git-projects-base)/${context}/${provider}"
}

# Remove a project from config. Does NOT delete the directory or repos.
#
# Usage: git-remove-project [<context> <provider>]
#
git-remove-project() {
    case "${1:-}" in
        -h|--help)
            printf '%s\n' "Usage: git-remove-project [<context> <provider>]" \
                "Stops using a project; its folder and repositories are kept. Run it with no" \
                "arguments to pick the project from a list (needs a terminal). Asks to confirm."
            return 0 ;;
    esac
    local context="${1:-}" provider="${2:-}"

    # Bare, in a terminal: pick the project from a list.
    local picked=""
    if [[ -z "${context}" ]] && _git_can_ask; then
        _git_require_yq || return 1
        picked="$(_git_pick_project "Project to remove")" || return 1
        context="${picked%%/*}"
        provider="${picked#*/}"
    fi

    if [[ -z "${context}" || -z "${provider}" ]]; then
        log_error "Usage: git-remove-project [<context> <provider>]"
        return 1
    fi

    _git_require_yq || return 1

    if ! _git_manifest_project_exists "${context}" "${provider}"; then
        log_warn "Project ${context}/${provider} not in manifest — nothing to remove."
        return 0
    fi

    local project_dir; project_dir="$(git-projects-base)/${context}/${provider}"
    echo ""
    log_warn "This removes ${context}/${provider} from git config."
    log_warn "Directory ${project_dir} and its repos will NOT be deleted."
    echo ""
    local confirm=""
    _read_prompt "Confirm removal of ${context}/${provider}? [y/N]: " confirm
    [[ "$(_str_lower "${confirm}")" != "y" ]] && { echo "Aborted."; return 0; }

    local profile_name; profile_name="$(_git_profile_name "${context}" "${provider}")"
    local profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"

    local existing_cli; existing_cli="$(_git_manifest_field "${context}" "${provider}" cli)"
    [[ -n "${existing_cli}" ]] && _git_unwire_project_cli "${context}" "${provider}" --prompt-delete-dir

    [[ -f "${profile_path}" ]] && { command rm "${profile_path}"; log_info "Removed profile: ${profile_path}"; }
    local envrc_path; envrc_path="$(_git_envrc_path "${context}" "${provider}")"
    if _git_envrc_is_generated "${envrc_path}"; then
        command rm -f "${envrc_path}"
        log_info "Removed generated .envrc: ${envrc_path}"
    fi
    _git_manifest_remove "${context}" "${provider}"
    _git_regenerate_includes
    _git_regenerate_envrc

    local settings_path; settings_path="$(_git_project_settings_path "${context}" "${provider}")"
    [[ -f "${settings_path}" ]] && log_info "Kept your settings file: ${settings_path}. It applies again if you add this project again; delete it if you don't want it."

    log_info "Done: ${context}/${provider} removed. Repos in ${project_dir} are untouched."
}

# Reconcile the manifest with the filesystem.
#
# Usage: git-sync-projects [--status]
#
#   (no flags)   Ensure all manifest entries have directory and profile.
#   --status     Show what's missing without making changes.
#
git-sync-projects() {
    local mode="sync"
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --status) mode="status"; shift ;;
            *) log_error "Unknown option: $1"; return 1 ;;
        esac
    done

    _git_require_yq || return 1
    local manifest; manifest="$(_git_manifest)"

    if [[ ! -f "${manifest}" ]]; then
        log_info "No projects yet — add one with git-add-project"
        return 0
    fi

    local count; count=$(yq '.projects | length' "${manifest}")
    local projects_base; projects_base="$(git-projects-base)"

    if [[ "${mode}" == "status" ]]; then
        echo ""
        echo "Git project status (${count} in manifest):"
        echo ""
        # Declared once, outside the loop (D157).
        local i
        local ctx prov profile_name project_dir profile_path dir_s prof_s
        local cli host cli_dir envrc_path cli_dir_s envrc_s auth_s ssh_key ssh_key_s signing_s
        local adopt_hint candidate global_name overrides_s
        global_name="$(_git_global_name)"
        for (( i=0; i<count; i++ )); do
            ctx=$(yq   ".projects[${i}].context"  "${manifest}")
            prov=$(yq  ".projects[${i}].provider" "${manifest}")
            cli=$(yq   ".projects[${i}].cli // \"\""      "${manifest}")
            host=$(yq  ".projects[${i}].cli_host // \"\"" "${manifest}")
            ssh_key=$(yq ".projects[${i}].ssh_key // \"\"" "${manifest}")
            profile_name=$(_git_profile_name "${ctx}" "${prov}")
            project_dir="${projects_base}/${ctx}/${prov}"
            profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"
            [[ -d "${project_dir}"  ]] && dir_s="✓" || dir_s="✗ missing"
            [[ -f "${profile_path}" ]] && prof_s="✓" || prof_s="✗ missing"
            printf '  %-20s %-20s  dir: %-12s  profile: %s\n' \
                "${ctx}" "${prov}" "${dir_s}" "${prof_s}"

            if [[ -f "${profile_path}" && -z "${global_name}" \
                && -z "$(git config --file "${profile_path}" --get user.name 2>/dev/null)" ]]; then
                printf '  %-20s %-20s  name: %s\n' "" "" \
                    "✗ none, so git refuses to commit here: git-update-project ${ctx} ${prov} --name \"Your Name\", or git-setup-identity"
            fi

            if [[ -n "${ssh_key}" ]]; then
                [[ -f "$(_git_ssh_key_expand "${ssh_key}")" ]] && ssh_key_s="✓" || ssh_key_s="✗ missing"
                printf '  %-20s %-20s  ssh key: %-9s %s\n' "" "" "${ssh_key_s}" "${ssh_key}"
            fi

            signing_s=""
            [[ -f "${profile_path}" ]] && signing_s="$(_git_signing_status "${profile_path}" "${ctx}" "${prov}")"
            [[ -n "${signing_s}" ]] && printf '  %-20s %-20s  signing: %s\n' "" "" "${signing_s}"

            overrides_s="$(_git_project_overrides "${ctx}" "${prov}" | awk '{ printf "%s%s", (n++ ? ", " : ""), $0 }')"
            [[ -n "${overrides_s}" ]] && printf '  %-20s %-20s  overridden: %s (your settings: git-edit-project %s)\n' "" "" \
                "${overrides_s}" "$(printf '%q %q' "${ctx}" "${prov}")"

            if [[ -n "${cli}" ]]; then
                cli_dir="$(_git_cli_config_dir "${cli}" "${ctx}")"
                envrc_path="${project_dir}/.envrc"
                [[ -d "${cli_dir}"   ]] && cli_dir_s="✓" || cli_dir_s="✗ missing"
                [[ -f "${envrc_path}" ]] && envrc_s="✓" || envrc_s="✗ missing"

                auth_s="$(_git_cli_auth_state "${cli}" "${cli_dir}" "${host}")"

                adopt_hint=""
                if [[ "${auth_s}" == "none" && -z "$(command ls -A "$(_git_cli_store_dir "${cli}" "${cli_dir}")" 2>/dev/null)" ]]; then
                    candidate="$(_git_find_adopt_candidate "${cli}" "${ctx}")"
                    [[ -n "${candidate}" ]] && adopt_hint=" (candidate store found at ${candidate} — see git-add-project-cli --adopt)"
                fi

                printf '  %-20s %-20s  cli: %-10s config: %-12s envrc: %-12s auth: %s%s\n' \
                    "" "" "${cli}${host:+@${host}}" "${cli_dir_s}" "${envrc_s}" "${auth_s}" "${adopt_hint}"
            fi
        done
        echo ""
        return 0
    fi

    _git_projects_base_ok "${projects_base}" || return 1

    log_info "Syncing ${count} projects from manifest ..."
    # Declared once, outside the loop (D157).
    local i
    local ctx prov email key name ssh_key cli host profile_name project_dir profile_path agent
    for (( i=0; i<count; i++ )); do
        ctx=$(yq      ".projects[${i}].context"              "${manifest}")
        prov=$(yq     ".projects[${i}].provider"             "${manifest}")
        email=$(yq    ".projects[${i}].email"                "${manifest}")
        key=$(yq      ".projects[${i}].signing_key // \"\""  "${manifest}")
        name=$(yq     ".projects[${i}].name // \"\""         "${manifest}")
        ssh_key=$(yq  ".projects[${i}].ssh_key // \"\""      "${manifest}")
        cli=$(yq      ".projects[${i}].cli // \"\""          "${manifest}")
        host=$(yq     ".projects[${i}].cli_host // \"\""     "${manifest}")
        agent=$(yq    ".projects[${i}].signing_agent // \"\"" "${manifest}")

        # A hand-edited entry must not create directories or profiles outside
        # where they belong, nor reach project-includes.
        if ! _git_name_ok context "${ctx}" || ! _git_name_ok provider "${prov}"; then
            log_warn "Skipping projects[${i}]; fix it in ${manifest}"
            continue
        fi

        profile_name=$(_git_profile_name "${ctx}" "${prov}")
        project_dir="${projects_base}/${ctx}/${prov}"
        profile_path="${HOME}/.config/git/profiles/${profile_name}.inc"

        [[ ! -d "${project_dir}" ]] && { mkdir -p "${project_dir}"; log_info "Created: ${project_dir}"; }
        if [[ ! -f "${profile_path}" ]]; then
            _git_write_profile "${profile_path}" "${email}" "${key}" "${name}" "${ssh_key}" "${agent}"
            log_info "Created: ${profile_path}"
        else
            _git_backfill_signing_format "${profile_path}"
            _git_sync_ssh_signer "${profile_path}" "${ctx}" "${prov}"
        fi

        [[ -n "${cli}" ]] && _git_wire_project_cli "${ctx}" "${prov}" "${cli}" "${host}"
    done

    _git_regenerate_includes
    _git_regenerate_envrc
    _git_settle_layers
    log_info "Sync complete."
}

# _git_backfill_signing_format <profile>
# A profile written before D160 has user.signingkey and no gpg.format, so it
# takes the format from ~/.gitconfig. Add the one its key needs. Only adds:
# a gpg.format already in the profile is yours and is never changed.
_git_backfill_signing_format() {
    local profile_path="$1" key format
    key="$(git config --file "${profile_path}" --get user.signingkey 2>/dev/null)"
    [[ -z "${key}" ]] && return 0
    [[ -n "$(git config --file "${profile_path}" --get gpg.format 2>/dev/null)" ]] && return 0
    format="$(_git_signing_format "${key}")"
    git config --file "${profile_path}" gpg.format "${format}"
    log_info "Set gpg.format ${format} in ${profile_path}"
}

# _git_signing_status <profile> [context] [provider] — the signing part of
# git-sync-projects --status: "<state> <detail>", nothing when the profile
# has no key. For an SSH key it names the signer and checks that its program
# or socket exists; it never asks an agent anything.
_git_signing_status() {
    local profile_path="$1" context="${2:-}" provider="${3:-}" key format want
    key="$(git config --file "${profile_path}" --get user.signingkey 2>/dev/null)"
    [[ -z "${key}" ]] && return 0
    format="$(git config --file "${profile_path}" --get gpg.format 2>/dev/null)"
    want="$(_git_signing_format "${key}")"
    if [[ -z "${format}" ]]; then
        printf '%s\n' "✗ no gpg.format (inherits ~/.gitconfig; run git-sync-projects)"
    elif [[ "${format}" != "${want}" ]]; then
        printf '%s\n' "✗ gpg.format ${format}, but the key looks like ${want}"
    elif [[ "${format}" == "ssh" ]]; then
        _git_ssh_signer_status "${profile_path}" "${context}" "${provider}"
    else
        printf '%s\n' "✓ ${format}"
    fi
}

# _git_ssh_signer_status <profile> <context> <provider> — one status line.
_git_ssh_signer_status() {
    local profile_path="$1" context="$2" provider="$3" agent program sock
    agent=""
    [[ -n "${context}" ]] && agent="$(_git_manifest_field "${context}" "${provider}" signing_agent)"
    program="$(git config --file "${profile_path}" --get gpg.ssh.program 2>/dev/null)"
    sock="$(git config --file "${profile_path}" --get workbench.sshSigningAgent 2>/dev/null)"
    if [[ -z "${agent}" ]]; then
        printf '%s\n' "⚠ ssh, signer not chosen (uses ~/.gitconfig's): git-update-project ${context} ${provider} --signing-agent auto"
    elif [[ -n "${sock}" ]]; then
        if [[ -S "${sock}" ]]; then
            printf '%s\n' "✓ ssh, $(_git_ssh_agent_label "${agent}") agent (${sock})"
        else
            printf '%s\n' "✗ ssh, $(_git_ssh_agent_label "${agent}") agent not running (${sock})"
        fi
    elif [[ -n "${program}" ]]; then
        if [[ -x "${program}" ]]; then
            printf '%s\n' "✓ ssh, $(_git_ssh_agent_label "${agent}") (${program})"
        else
            printf '%s\n' "✗ ssh, $(_git_ssh_agent_label "${agent}"): ${program} not found"
        fi
    else
        printf '%s\n' "✓ ssh, ssh-keygen with SSH_AUTH_SOCK"
    fi
}

# ── direnv hook for CLI contexts ──────────────────────────────────────────────
# CLI contexts rely entirely on direnv to activate per-project
# — there is no chpwd/PROMPT_COMMAND fallback. If you have contexts
# configured and nothing has hooked direnv into this shell yet — your own
# rc file, workbench-shell, or another setup — hook it here, so this module
# works on its own (workbench-core docs/decisions-log.md D83). Gated on the
# sentinel file rather than a yq read, to keep this eager path cheap.
if [[ -f "$(_git_cli_sentinel_file)" ]]; then
    if ! command -v direnv &>/dev/null; then
        log_warn "git: CLI contexts are configured but direnv is not installed — CLI-context credentials will not follow the working directory. Install direnv with your package manager (or 'wb tools install direnv' with workbench-shell registered)."
    elif ! _wb_prompt_hook_registered _direnv_hook; then
        case "${WORKBENCH_SHELL:-}" in
            bash|zsh) eval "$(direnv hook "${WORKBENCH_SHELL}")" ;;
        esac
    fi
fi

# ── GitHub CLI token export (opt-in) ──────────────────────────────────────────
# Off by default (security review M7). An exported token is readable by every
# process this shell starts — build tools, test runners, npm lifecycle
# scripts, AI agents — and a gh token typically carries repo and workflow
# scope. Opt in with
#   export WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN=true
# in ~/.config/workbench/local/settings.sh. Prefer passing the token to the one
# tool that needs it at launch instead, e.g.
#   GITHUB_PERSONAL_ACCESS_TOKEN="$(gh auth token)" <tool>
#
# When enabled, two tiers:
#   1. This block runs once, eagerly, at shell start — it sets
#      GITHUB_PERSONAL_ACCESS_TOKEN from the default (unscoped) gh credential
#      store, as an out-of-tree fallback for shells that never cd into a
#      project directory.
#   2. use_git_context (files/workbench-git-context.sh, the direnv stdlib
#      function this module deploys) overrides it inside a project tree with
#      the token from that context's GH_CONFIG_DIR. direnv's hook runs at
#      first prompt, after this file is sourced, so its export wins there —
#      and restores this outer value on leaving the tree.
# Uses gh auth token directly (local keyring read) — no network call.
if [[ "${WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN:-false}" == "true" ]] && command -v gh &>/dev/null; then
    _gh_token="$(gh auth token 2>/dev/null)"
    if [[ -n "${_gh_token}" ]]; then
        export GITHUB_PERSONAL_ACCESS_TOKEN="${_gh_token}"
        log_debug "git: GITHUB_PERSONAL_ACCESS_TOKEN set from gh auth token"
    else
        log_debug "git: gh present but no token found — skipping GITHUB_PERSONAL_ACCESS_TOKEN"
    fi
    unset _gh_token
fi
