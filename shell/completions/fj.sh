#!/usr/bin/env bash
# Forgejo CLI (fj) completions — version-stamped cache.

_fj_cache_dir="${XDG_CACHE_HOME:-${HOME}/.cache}/workbench/completions"
# command -v first: running a missing tool hands control to the distro's
# command-not-found handler, which on Fedora asks to install it (D151).
# Then identity: several unrelated tools ship an fj binary, and get no
# completion and no cache file here. fj has no --version flag; `fj version
# --verbose` prints a "forgejo-cli/<version>" user agent line. Keep this in
# step with _git_cli_identity_ok in shell/git.sh
# (tests/check-cli-descriptors.sh checks it).
_fj_version=""
if command -v fj &>/dev/null; then
    _fj_version_out="$(fj version --verbose 2>/dev/null)"
    if printf '%s\n' "${_fj_version_out}" | grep -qi "forgejo-cli"; then
        _fj_version="$(printf '%s\n' "${_fj_version_out}" | head -1 | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+[^ ]*' | head -1)"
    fi
    unset _fj_version_out
fi

if [[ -n "${_fj_version}" ]]; then
    _fj_cache="${_fj_cache_dir}/fj.${WORKBENCH_SHELL}.${_fj_version}.sh"

    if [[ ! -f "${_fj_cache}" ]]; then
        mkdir -p "${_fj_cache_dir}"
        if [[ -n "${ZSH_VERSION}" ]]; then
            setopt nullglob
        else
            shopt -s nullglob
        fi
        for _stale in "${_fj_cache_dir}"/fj."${WORKBENCH_SHELL}".*.sh; do
            [[ "${_stale}" != "${_fj_cache}" ]] && rm -f "${_stale}"
        done
        if [[ -n "${ZSH_VERSION}" ]]; then
            unsetopt nullglob
        else
            shopt -u nullglob
        fi
        unset _stale
        fj completion "${WORKBENCH_SHELL}" 2>/dev/null > "${_fj_cache}" \
            || rm -f "${_fj_cache}"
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
    [[ -f "${_fj_cache}" ]] && source "${_fj_cache}"
fi

unset _fj_cache_dir _fj_version _fj_cache
