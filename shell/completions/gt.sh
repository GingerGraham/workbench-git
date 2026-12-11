#!/usr/bin/env bash
# Gitea CLI (gt) completions — version-stamped cache.

_gt_cache_dir="${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/completions"
# command -v first: running a missing tool hands control to the distro's
# command-not-found handler, which on Fedora asks to install it (D151).
# Then identity: Graphite's stacking CLI is also called gt, and gets no
# completion and no cache file here. gt's --version output names Gitea (in the
# release URL line); keep this in step with _git_cli_identity_ok in
# shell/git.sh (tests/check-cli-descriptors.sh checks it).
_gt_version=""
if command -v gt &>/dev/null; then
    _gt_version_out="$(gt --version 2>/dev/null)"
    if printf '%s\n' "${_gt_version_out}" | grep -qi "gitea"; then
        _gt_version="$(printf '%s\n' "${_gt_version_out}" | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+[^ ]*' | head -1)"
    fi
    unset _gt_version_out
fi

if [[ -n "${_gt_version}" ]]; then
    _gt_cache="${_gt_cache_dir}/gt.${WORKBENCH_SHELL}.${_gt_version}.sh"

    if [[ ! -f "${_gt_cache}" ]]; then
        mkdir -p "${_gt_cache_dir}"
        if [[ -n "${ZSH_VERSION}" ]]; then
            setopt nullglob
        else
            shopt -s nullglob
        fi
        for _stale in "${_gt_cache_dir}"/gt."${WORKBENCH_SHELL}".*.sh; do
            [[ "${_stale}" != "${_gt_cache}" ]] && rm -f "${_stale}"
        done
        if [[ -n "${ZSH_VERSION}" ]]; then
            unsetopt nullglob
        else
            shopt -u nullglob
        fi
        unset _stale
        gt completion "${WORKBENCH_SHELL}" 2>/dev/null > "${_gt_cache}" \
            || rm -f "${_gt_cache}"
    fi

    # The generated zsh script calls compdef, which needs zsh's completion
    # system initialised first. Same idempotent guard as workbench-core's
    # shell/completions/wb.sh: -C reuses the existing dump, so this is a
    # no-op once compinit has run (e.g. from workbench-shell's zsh.sh).
    if [[ -n "${ZSH_VERSION:-}" ]] && ! command -v compdef &>/dev/null; then
        autoload -Uz compinit
        compinit -C
    fi

    # shellcheck disable=SC1090
    [[ -f "${_gt_cache}" ]] && source "${_gt_cache}"
fi

unset _gt_cache_dir _gt_version _gt_cache
