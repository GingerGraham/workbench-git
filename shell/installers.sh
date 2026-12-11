#!/usr/bin/env bash
# shell/installers.sh — workbench-git
# install-gh, install-glab, install-gt, install-fj, install-yq, install-lazygit,
# install-hunk and their per-distro helpers (lazygit and hunk: workbench-core
# D139; gt and fj: workbench-core D153).
# Ported from workbench-precursor's lazy/installers-dev.sh (the gh/glab/yq
# slice — that file split five ways across Wave C modules, per the module
# map's own §7 call-out). _download_file_robust, _node_version_at_least and
# _wb_gh_release_asset_url come from workbench-core's
# lib/core/installers-common.sh (Core API, tier: core; the last since Core
# API 1.8, workbench-core D90) — not duplicated here.
#
# WORKBENCH_OS/WORKBENCH_DISTRO are workbench-core Core API platform facts
# (contracts/core-api.md), replacing the precursor's DOTFILES_OS/DOTFILES_DISTRO.

# _git_brew_missing — the stop message for a macOS install
# that needs Homebrew. `wb tools install brew` comes from workbench-distro
# (workbench-core D134), so it is named only on a host that has it; anywhere
# else the message links Homebrew. workbench_tools_lookup is core's own tool
# registry lookup, and is absent when this file is sourced outside `wb tools`.
_git_brew_missing() {
    if command -v workbench_tools_lookup &>/dev/null && workbench_tools_lookup brew &>/dev/null; then
        log_error "brew is required on macOS. Install it with: wb tools install brew"
    else
        log_error "brew is required on macOS. Install Homebrew from https://brew.sh, then run this again."
    fi
}

# ── GitHub CLI install ────────────────────────────────────────────────────────

# GitHub CLI packaging keys — confirmed against cli/cli's docs/install_linux.md
# (https://github.com/cli/cli/blob/trunk/docs/install_linux.md) on 2026-09-24.
# Only the current key (...313325, created 2026-04-07) is pinned. The
# keyring GitHub serves still carries the old key (...716059), which expired
# 2026-09-05; _wb_key_extract_pinned drops it with a warning rather than
# trusting it. A GitHub key rotation makes installs fail until this pin is
# updated and a module release ships (workbench-core D79) — intended.
# Public OpenPGP fingerprints, not secrets — gitleaks' generic-api-key rule
# false-positives on the bare hex; gitleaks:allow is the standard per-line
# suppression for a verified false positive on a non-secret high-entropy
# string (see gitleaks docs, "Additional Configuration" — inline comments).
# An array, not a space-separated string: zsh does not word-split unquoted
# expansions, so a string list silently becomes one bogus fingerprint there.
_GH_CLI_KEY_FPRS=(7F38BBB59D064DBCB3D84D725612B36462313325) # gitleaks:allow

# _gh_repo_fields <repo-file-url>
# Prints three lines from GitHub's published .repo file: its [section] id,
# baseurl=, and gpgkey=. Read rather than hardcoded because GitHub controls
# key rotation (cli/cli#13118). Whatever the key URL serves is still only
# trusted if it matches _GH_CLI_KEY_FPRS.
_gh_repo_fields() {
    local content
    content="$(curl -fsS "$1")" || return 1
    [[ -z "${content}" ]] && return 1
    printf '%s\n' "${content}" | sed -n 's/^\[\(.*\)\]$/\1/p' | head -1
    printf '%s\n' "${content}" | sed -n 's/^baseurl=//p' | head -1
    printf '%s\n' "${content}" | sed -n 's/^gpgkey=//p' | head -1
}

_gh-install-rhel() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    [[ "${elevation_cmd}" == "run0" ]] && log_warn "run0 detected — multiple prompts expected"
    local repo_url="https://cli.github.com/packages/rpm/gh-cli.repo"

    # Fedora ships gh in its own signed repositories — prefer that over a
    # third-party repo (security review M4).
    if [[ -f /etc/fedora-release ]] && command -v dnf &>/dev/null; then
        if ${elevation_cmd} dnf install -y gh; then
            return 0
        fi
        log_warn "gh not available from Fedora repositories — falling back to the GitHub CLI repo"
    fi

    local repo_id baseurl gpgkey_url
    { read -r repo_id; read -r baseurl; read -r gpgkey_url; } < <(_gh_repo_fields "${repo_url}")
    [[ -z "${repo_id}" ]] && repo_id="gh-cli"
    if ! _wb_vendor_id_is_valid "${repo_id}"; then
        log_error "Repo id '${repo_id}' read from ${repo_url} is not a valid repo id"
        return 1
    fi
    if [[ -z "${baseurl}" || -z "${gpgkey_url}" ]]; then
        log_error "Could not read baseurl= and gpgkey= from ${repo_url}"
        return 1
    fi

    local -a fpr_args=()
    local fpr
    for fpr in "${_GH_CLI_KEY_FPRS[@]}"; do
        fpr_args+=(--fingerprint "${fpr}")
    done

    # Pinned key stored locally, repo limited to gh (workbench-core D79 —
    # review follow-up R1, R2). Rewritten on every run, so a repo file added
    # by an older version of this installer is replaced too.
    log_info "Configuring GitHub CLI repo..."
    _wb_dnf_vendor_repo \
        --id "${repo_id}" \
        --name "GitHub CLI" \
        --baseurl "${baseurl}" \
        --key-url "${gpgkey_url}" \
        "${fpr_args[@]}" \
        --include gh \
        || return 1

    if command -v dnf &>/dev/null; then
        ${elevation_cmd} dnf install -y gh
    elif command -v yum &>/dev/null; then
        ${elevation_cmd} yum install -y gh
    else
        log_error "Neither dnf nor yum found"; return 1
    fi
}

_gh-install-debian() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    # Only the pinned key(s) are written to the keyring — never the
    # downloaded file itself (workbench-core D79, review follow-up R1).
    local keyring="/etc/apt/keyrings/githubcli-archive-keyring.gpg"
    _wb_apt_keyring_pinned "https://cli.github.com/packages/githubcli-archive-keyring.gpg" \
        "${keyring}" "${_GH_CLI_KEY_FPRS[@]}" || return 1
    ${elevation_cmd} mkdir -p -m 755 /etc/apt/sources.list.d
    echo "deb [arch=$(dpkg --print-architecture) signed-by=${keyring}] https://cli.github.com/packages stable main" \
        | ${elevation_cmd} tee /etc/apt/sources.list.d/github-cli.list >/dev/null
    ${elevation_cmd} apt-get update
    ${elevation_cmd} apt-get install -y gh
}

_gh-install-suse() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    local repo_url="https://cli.github.com/packages/rpm/gh-cli.repo"

    local repo_id baseurl gpgkey_url
    { read -r repo_id; read -r baseurl; read -r gpgkey_url; } < <(_gh_repo_fields "${repo_url}")
    [[ -z "${repo_id}" ]] && repo_id="gh-cli"
    [[ -z "${gpgkey_url}" ]] && { log_error "Could not read gpgkey= from ${repo_url}"; return 1; }

    # Pinned key imported from a local, verified copy (D79). zypper has no
    # includepkgs; the --non-interactive refresh below rejects any other key.
    _wb_rpm_import_pinned_key "${gpgkey_url}" "${repo_id}" "${_GH_CLI_KEY_FPRS[@]}" >/dev/null || return 1

    if zypper lr 2>/dev/null | grep -qi "${repo_id}"; then
        log_info "GitHub CLI zypper repo already present"
    else
        ${elevation_cmd} zypper addrepo "${repo_url}"
    fi
    ${elevation_cmd} zypper --non-interactive refresh "${repo_id}"
    ${elevation_cmd} zypper install -y gh
}

_gh-install-arch() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} pacman -S --noconfirm github-cli
}

_gh-install-mac() {
    command -v brew &>/dev/null || { _git_brew_missing; return 1; }
    if command -v gh &>/dev/null; then brew upgrade gh; else brew install gh; fi
}

# Distro-independent fallback: latest release tarball → ~/.local/bin/gh
_gh-install-tarball() {
    log_info "Falling back to a distro-independent binary install from GitHub releases..."
    command -v tar &>/dev/null || { log_error "tar is required for the fallback install"; return 1; }

    local api_response ver ver_num
    api_response="$(curl -fsS https://api.github.com/repos/cli/cli/releases/latest)" \
        || { log_error "Could not query the latest gh release (network or GitHub API rate limit)"; return 1; }
    ver="$(printf '%s' "${api_response}" | grep '"tag_name":' \
        | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/' | head -1)"
    [[ -z "${ver}" ]] && { log_error "Could not determine latest gh version (GitHub API rate limit?)"; return 1; }
    ver_num="${ver#v}"

    # Go-style arch naming — see docs/guide/module-authoring.md's normalization
    # snippet in workbench-core; this is the amd64/arm64 variant.
    local arch ext
    case "${WORKBENCH_ARCH}" in
        x86_64)        arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) log_error "Unsupported architecture: ${WORKBENCH_ARCH}"; return 1 ;;
    esac
    local os
    case "${WORKBENCH_OS}" in
        Linux) os="linux"; ext="tar.gz" ;;
        Mac)   os="macOS"; ext="zip"    ;;
        *) log_error "Unsupported OS: ${WORKBENCH_OS}"; return 1 ;;
    esac

    local asset="gh_${ver_num}_${os}_${arch}.${ext}"
    local url="https://github.com/cli/cli/releases/download/${ver}/${asset}"
    local tmp_dir; tmp_dir="$(mktemp -d)"

    # Verified against the SHA-256 GitHub publishes for this asset, falling
    # back to the release's checksums file (security review M3).
    local expect
    expect="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    [[ -z "${expect}" ]] && expect="sums:https://github.com/cli/cli/releases/download/${ver}/gh_${ver_num}_checksums.txt"

    log_info "Downloading ${asset}..."
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" "${expect}" || { rm -rf "${tmp_dir}"; return 1; }

    if [[ "${ext}" == "zip" ]]; then
        command -v unzip &>/dev/null || { log_error "unzip is required"; rm -rf "${tmp_dir}"; return 1; }
        unzip -q "${tmp_dir}/${asset}" -d "${tmp_dir}"
    else
        tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}"
    fi

    local bin; bin="$(command find "${tmp_dir}" -type f -path '*/bin/gh' | head -1)"
    [[ -z "${bin}" ]] && bin="$(command find "${tmp_dir}" -type f -name gh -perm -u+x | head -1)"
    if [[ -z "${bin}" ]]; then
        log_error "gh binary not found in archive"; rm -rf "${tmp_dir}"; return 1
    fi
    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${bin}" "${HOME}/.local/bin/gh"
    rm -rf "${tmp_dir}"
    log_info "gh installed to ~/.local/bin/gh"
    [[ ":${PATH}:" != *":${HOME}/.local/bin:"* ]] \
        && log_warn "${HOME}/.local/bin is not on PATH — add it in ~/.config/workbench/local/settings.sh"
}

install-gh() {
    log_info "Installing or updating GitHub CLI (gh)..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }

    case "${WORKBENCH_OS}" in
        Mac)
            _gh-install-mac
            ;;
        Linux)
            local ok=1
            case "${WORKBENCH_DISTRO}" in
                rhel)   _gh-install-rhel   && ok=0 ;;
                debian) _gh-install-debian && ok=0 ;;
                suse)   _gh-install-suse   && ok=0 ;;
                arch)   _gh-install-arch   && ok=0 ;;
                *)      log_warn "Unknown distro (${WORKBENCH_DISTRO}) — using distro-independent install" ;;
            esac
            [[ "${ok}" -ne 0 ]] && { _gh-install-tarball || return 1; }
            ;;
        *)
            log_error "Unsupported OS for gh install"; return 1
            ;;
    esac

    if command -v gh &>/dev/null; then
        log_info "GitHub CLI installed: $(gh --version 2>/dev/null | head -1)"
        echo
        echo "  Authenticate with:"
        echo "    gh auth login"
    else
        log_warn "gh not found in PATH after install. Restart your shell or check ~/.local/bin."
    fi
}

# See workbench-core docs/guide/module-authoring.md "Reporting install status".
installed-gh() {
    command -v gh &>/dev/null
}

# ── GitLab CLI install ────────────────────────────────────────────────────────
# Fedora/RHEL: official dnf/yum repo package 'glab'.
# Arch: official 'extra/glab' via pacman.
# Debian/Ubuntu, openSUSE: no vendor apt/zypper repo exists, but GitLab attaches
#   native .deb/.rpm packages to every release — download + install directly.
# macOS: Homebrew.
# Fallback (native path failed, or distro unrecognised): Homebrew/Linuxbrew if
#   present, else the distro-independent release tarball.
#
# Snap is deliberately NOT used. glab ships as a strict-confinement snap, and
# strict snaps' only $HOME access (the "home" interface) cannot read or create
# hidden directories at all — confirmed as intentional snapd behaviour
# (https://bugs.launchpad.net/snapd/+bug/1979060). glab's config lives at
# ~/.config/glab-cli, a hidden directory, so the snap can never write it.

_glab-install-rhel() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    if command -v dnf &>/dev/null; then
        ${elevation_cmd} dnf install -y glab
    elif command -v yum &>/dev/null; then
        ${elevation_cmd} yum install -y glab
    else
        log_error "Neither dnf nor yum found"; return 1
    fi
}

_glab-install-arch() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    ${elevation_cmd} pacman -S --noconfirm glab
}

# Shared: latest glab tag and arch suffix, used by the debian/suse/tarball paths.
_glab-latest-tag() {
    local api_response
    # Captured separately, not piped straight into grep/sed: a pipeline's
    # exit status is its last command's, so a curl failure would otherwise
    # be masked by grep/sed succeeding on empty input.
    api_response="$(curl -fsS "https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/releases?order_by=released_at&sort=desc&per_page=1")" \
        || return 1
    printf '%s' "${api_response}" \
        | grep -o '"tag_name": *"[^"]*"' \
        | head -1 \
        | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/'
}

_glab-arch-suffix() {
    case "${WORKBENCH_ARCH}" in
        x86_64)        echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) log_error "Unsupported architecture: ${WORKBENCH_ARCH}"; return 1 ;;
    esac
}

# Direct .deb download from the GitLab release — no apt repo exists for glab.
_glab-install-debian() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    local ver ver_num arch asset url tmp_dir
    ver="$(_glab-latest-tag)"; [[ -z "${ver}" ]] && { log_error "Could not determine latest glab version"; return 1; }
    ver_num="${ver#v}"
    arch="$(_glab-arch-suffix)" || return 1

    asset="glab_${ver_num}_linux_${arch}.deb"
    url="https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/${asset}"
    tmp_dir="$(mktemp -d)"

    log_info "Downloading ${asset}..."
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" \
        "sums:https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/checksums.txt" \
        || { rm -rf "${tmp_dir}"; return 1; }
    ${elevation_cmd} dpkg -i "${tmp_dir}/${asset}" || ${elevation_cmd} apt-get install -f -y
    rm -rf "${tmp_dir}"
}

# Direct .rpm download from the GitLab release — no zypper repo exists for glab.
_glab-install-suse() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    local ver ver_num arch asset url tmp_dir
    ver="$(_glab-latest-tag)"; [[ -z "${ver}" ]] && { log_error "Could not determine latest glab version"; return 1; }
    ver_num="${ver#v}"
    arch="$(_glab-arch-suffix)" || return 1

    asset="glab_${ver_num}_linux_${arch}.rpm"
    url="https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/${asset}"
    tmp_dir="$(mktemp -d)"

    log_info "Downloading ${asset}..."
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" \
        "sums:https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/checksums.txt" \
        || { rm -rf "${tmp_dir}"; return 1; }
    ${elevation_cmd} zypper install -y "${tmp_dir}/${asset}"
    rm -rf "${tmp_dir}"
}

_glab-install-brew() {
    command -v brew &>/dev/null || { log_error "Homebrew not found"; return 1; }
    if command -v glab &>/dev/null; then brew upgrade glab; else brew install glab; fi
}

_glab-install-mac() {
    _glab-install-brew
}

# Distro-independent fallback: latest release tarball → ~/.local/bin/glab
_glab-install-tarball() {
    log_info "Falling back to distro-independent binary from GitLab releases..."
    command -v tar &>/dev/null || { log_error "tar is required for the fallback install"; return 1; }

    local ver ver_num arch asset url tmp_dir bin
    ver="$(_glab-latest-tag)"; [[ -z "${ver}" ]] && { log_error "Could not determine latest glab version (GitLab API unavailable?)"; return 1; }
    ver_num="${ver#v}"
    arch="$(_glab-arch-suffix)" || return 1

    # GitLab release assets use lowercase "linux" (glab_<ver>_linux_<arch>.tar.gz)
    # since the GitLab org took over the project — the old profclems/glab
    # releases used "Linux", which is what broke this before.
    asset="glab_${ver_num}_linux_${arch}.tar.gz"
    url="https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/${asset}"
    tmp_dir="$(mktemp -d)"

    log_info "Downloading ${asset}..."
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" \
        "sums:https://gitlab.com/gitlab-org/cli/-/releases/${ver}/downloads/checksums.txt" \
        || { rm -rf "${tmp_dir}"; return 1; }
    if ! tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}"; then
        log_error "Archive did not extract — asset naming may have changed upstream again"
        rm -rf "${tmp_dir}"; return 1
    fi

    bin="$(command find "${tmp_dir}" -type f -name glab -perm -u+x | head -1)"
    if [[ -z "${bin}" ]]; then
        log_error "glab binary not found in archive"; rm -rf "${tmp_dir}"; return 1
    fi
    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${bin}" "${HOME}/.local/bin/glab"
    rm -rf "${tmp_dir}"
    log_info "glab installed to ~/.local/bin/glab"
    [[ ":${PATH}:" != *":${HOME}/.local/bin:"* ]] \
        && log_warn "${HOME}/.local/bin is not on PATH — add it in ~/.config/workbench/local/settings.sh"
}

# Used if the matching native path above failed, or the distro is unrecognised:
# Homebrew/Linuxbrew if present, then the release tarball as the last resort.
_glab-install-fallback-chain() {
    if command -v brew &>/dev/null; then
        log_info "Homebrew detected — installing glab via brew..."
        _glab-install-brew && return 0
        log_warn "Homebrew install failed — trying the release tarball..."
    fi
    _glab-install-tarball
}

install-glab() {
    log_info "Installing or updating GitLab CLI (glab)..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }

    case "${WORKBENCH_OS}" in
        Mac)
            _glab-install-mac
            ;;
        Linux)
            local ok=1
            case "${WORKBENCH_DISTRO}" in
                rhel)   _glab-install-rhel   && ok=0 ;;
                arch)   _glab-install-arch   && ok=0 ;;
                debian) _glab-install-debian && ok=0 ;;
                suse)   _glab-install-suse   && ok=0 ;;
            esac
            if [[ "${ok}" -ne 0 ]]; then
                log_info "No working native package path for glab — trying brew/tarball..."
                _glab-install-fallback-chain || return 1
            fi
            ;;
        *)
            log_error "Unsupported OS for glab install"; return 1
            ;;
    esac

    if command -v glab &>/dev/null; then
        log_info "GitLab CLI installed: $(glab --version 2>/dev/null | head -1)"
        echo
        echo "  Authenticate with:"
        echo "    glab auth login"
    else
        log_warn "glab not found in PATH after install. Restart your shell or check ~/.local/bin."
    fi
}

installed-glab() {
    command -v glab &>/dev/null
}

# ── Gitea / Forgejo release helpers (workbench-core D153) ─────────────────────
# Gitea and Forgejo both serve GET /api/v1/repos/{owner}/{repo}/releases/latest
# with an "assets" list of {name, browser_download_url}. Parsed with
# grep/sed like _glab-latest-tag (no jq dependency).

# _git_forge_latest_json <api-repo-url>
_git_forge_latest_json() {
    local json
    json="$(curl -fsS "$1/releases/latest")" || return 1
    [[ -n "${json}" ]] || return 1
    printf '%s' "${json}"
}

# _git_forge_tag <json>
_git_forge_tag() {
    printf '%s' "$1" \
        | grep -o '"tag_name": *"[^"]*"' \
        | head -1 \
        | sed -E 's/.*"tag_name": *"([^"]+)".*/\1/'
}

# _git_forge_asset_url <json> <name-ERE> — the first asset whose file name
# matches the ERE (callers anchor it).
_git_forge_asset_url() {
    local json="$1" regex="$2" url
    printf '%s' "${json}" \
        | grep -o '"browser_download_url": *"[^"]*"' \
        | sed -E 's/.*"browser_download_url": *"([^"]+)".*/\1/' \
        | while IFS= read -r url; do
              if printf '%s\n' "${url##*/}" | grep -Eq "${regex}"; then
                  echo "${url}"
                  break
              fi
          done
}

# _git_forge_fetch <json> <asset-ERE> <sums-ERE> <dir>
# Downloads the matching asset into <dir>, checked against the release's
# own checksums asset, and sets _GIT_FORGE_FILE to its path. With no
# matching asset or no checksums asset, downloads nothing and fails.
_git_forge_fetch() {
    local json="$1" asset_re="$2" sums_re="$3" dir="$4" url sums
    _GIT_FORGE_FILE=""
    url="$(_git_forge_asset_url "${json}" "${asset_re}")"
    if [[ -z "${url}" ]]; then
        log_error "No release asset matches ${asset_re}; upstream naming may have changed"
        return 1
    fi
    sums="$(_git_forge_asset_url "${json}" "${sums_re}")"
    if [[ -z "${sums}" ]]; then
        log_error "The release publishes no checksums file; not installing an unverified download"
        return 1
    fi
    log_info "Downloading ${url##*/}..."
    _wb_fetch_verified "${url}" "${dir}/${url##*/}" "sums:${sums}" || return 1
    _GIT_FORGE_FILE="${dir}/${url##*/}"
}

# _git_forge_fetch_unverified <json> <asset-ERE> <dir>
# For a release that publishes no checksums (forgejo-cli): downloads the
# matching asset into <dir> over HTTPS only, and sets _GIT_FORGE_FILE. The
# caller has already asked the user (_fj-confirm-unverified).
_git_forge_fetch_unverified() {
    local json="$1" asset_re="$2" dir="$3" url
    _GIT_FORGE_FILE=""
    url="$(_git_forge_asset_url "${json}" "${asset_re}")"
    if [[ -z "${url}" ]]; then
        log_error "No release asset matches ${asset_re}; upstream naming may have changed"
        return 1
    fi
    log_info "Downloading ${url##*/} (no checksum to verify it against)..."
    _download_file_robust "${url}" "${dir}/${url##*/}" || return 1
    _GIT_FORGE_FILE="${dir}/${url##*/}"
}

# _git_forge_place_binary <file> <binary> — install <binary> from <file> (an
# archive or the bare binary) into ~/.local/bin.
_git_forge_place_binary() {
    local file="$1" binary="$2" tmp_dir bin
    tmp_dir="$(dirname "${file}")"
    case "${file}" in
        *.tar.gz|*.tgz) tar -xzf "${file}" -C "${tmp_dir}" || { log_error "Archive did not extract: ${file##*/}"; return 1; } ;;
        *.tar.xz)       tar -xJf "${file}" -C "${tmp_dir}" || { log_error "Archive did not extract: ${file##*/}"; return 1; } ;;
        *.zip)          unzip -q -o "${file}" -d "${tmp_dir}" || { log_error "Archive did not extract: ${file##*/}"; return 1; } ;;
        *)              chmod +x "${file}"; command mv "${file}" "${tmp_dir}/${binary}" ;;
    esac
    bin="$(command find "${tmp_dir}" -type f -name "${binary}" -perm -u+x | head -1)"
    [[ -n "${bin}" ]] || { log_error "${binary} binary not found in ${file##*/}"; return 1; }
    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${bin}" "${HOME}/.local/bin/${binary}"
    log_info "${binary} installed to ~/.local/bin/${binary}"
    [[ ":${PATH}:" != *":${HOME}/.local/bin:"* ]] \
        && log_warn "${HOME}/.local/bin is not on PATH. Add it in ~/.config/workbench/local/settings.sh"
    return 0
}

# _git_forge_version_output <command...> — what the command prints on stdout.
# Callers check `command -v` first.
_git_forge_version_output() { "$@" 2>/dev/null; }

# _git_forge_version_matches <probe> <version-command...> — 0 when the
# command's output contains <probe>, case-insensitively.
_git_forge_version_matches() {
    local probe="$1" out
    shift
    out="$(_git_forge_version_output "$@")"
    printf '%s\n' "${out}" | grep -qi "${probe}"
}

# _git_foreign_same_name <binary> <probe> <version-command...> — 0 when a
# <binary> is on PATH that printed a version and it doesn't contain <probe>:
# a different tool that the install would clash with. A <binary> that prints
# nothing (workbench's own fj shim, with no real fj behind it) is not
# foreign: there is nothing to say it is another tool.
_git_foreign_same_name() {
    local binary="$1" probe="$2" out
    shift 2
    command -v "${binary}" &>/dev/null || return 1
    out="$(_git_forge_version_output "$@")"
    [[ -n "${out}" ]] || return 1
    ! printf '%s\n' "${out}" | grep -qi "${probe}"
}

# ── Gitea CLI (gt) ────────────────────────────────────────────────────────────
# Fedora/RHEL: the .rpm from the release; Debian/Ubuntu: the .deb; Arch: the
# official package; macOS: Homebrew. Anything else (openSUSE included), or
# if those fail: Homebrew if present, then the release binary into
# ~/.local/bin/gt. Every download is checked against the release's
# checksums.txt. No install script (upstream's checks a checksum too, but
# curl-pipe is a last resort here and not needed).
#
# Release assets, as of v2.1.0 (workbench-core D153): gitea-cli-<ver>-1.<rpm
# arch>.rpm, gitea-cli_<ver>_<deb arch>.deb, gitea-cli-<ver>-linux-<arch>
# (a bare binary, not an archive) and checksums.txt. The .rpm carries no
# signature, so dnf's local-package check has nothing to verify and the
# SHA-256 above is the integrity check, as for glab's .rpm. zypper refuses an
# unsigned local .rpm unless its signature check is switched off, which this
# module's CI forbids, so openSUSE takes the checksummed binary instead.

_GT_API="https://gitea.com/api/v1/repos/gitea/cli"
_GT_BREW="gitea-cli"
_GT_ARCH_PKG="gitea-cli"
_GT_SUMS_RE='^checksums\.txt$'

# _gt_arch <rpm|deb|bin> — the architecture word that kind of asset uses.
_gt_arch() {
    case "${WORKBENCH_ARCH}:$1" in
        x86_64:rpm)                 echo "x86_64" ;;
        aarch64:rpm|arm64:rpm)      echo "aarch64" ;;
        x86_64:deb|x86_64:bin)      echo "amd64" ;;
        aarch64:deb|arm64:deb|aarch64:bin|arm64:bin) echo "arm64" ;;
        *) log_error "Unsupported architecture: ${WORKBENCH_ARCH}"; return 1 ;;
    esac
}

# _gt_asset_re <rpm|deb|bin> <arch> — the file name pattern for that asset.
_gt_asset_re() {
    case "$1" in
        deb) echo "^gitea-cli_[0-9][0-9.]*_${2}\\.deb$" ;;
        rpm) echo "^gitea-cli-[0-9][0-9.]*-[0-9]+\\.${2}\\.rpm$" ;;
        bin) echo "^gitea-cli-[0-9][0-9.]*-linux-${2}$" ;;
    esac
}

# gt's --version output names Gitea (in the release URL line); Graphite's gt
# does not. Keep this in step with _git_cli_identity_ok in shell/git.sh.
_gt_is_gitea() { command -v gt &>/dev/null && _git_forge_version_matches gitea gt --version; }

_gt-install-package() {
    local kind="$1" elevation_cmd json arch tmp_dir rc
    elevation_cmd="$(get-elevation-command)" || return 1
    json="$(_git_forge_latest_json "${_GT_API}")" || { log_error "Could not query the latest gt release"; return 1; }
    arch="$(_gt_arch "${kind}")" || return 1
    tmp_dir="$(mktemp -d)"
    _git_forge_fetch "${json}" "$(_gt_asset_re "${kind}" "${arch}")" "${_GT_SUMS_RE}" "${tmp_dir}" \
        || { rm -rf "${tmp_dir}"; return 1; }
    case "${kind}" in
        deb) ${elevation_cmd} apt-get install -y "${_GIT_FORGE_FILE}" ;;
        rpm)
            case "${PACKAGE_MANAGER:-}" in
                yum)    ${elevation_cmd} yum install -y "${_GIT_FORGE_FILE}" ;;
                *)      ${elevation_cmd} dnf install -y "${_GIT_FORGE_FILE}" ;;
            esac
            ;;
    esac
    rc=$?
    rm -rf "${tmp_dir}"
    return "${rc}"
}

_gt-install-binary() {
    local json arch tmp_dir rc
    json="$(_git_forge_latest_json "${_GT_API}")" || { log_error "Could not query the latest gt release"; return 1; }
    arch="$(_gt_arch bin)" || return 1
    tmp_dir="$(mktemp -d)"
    _git_forge_fetch "${json}" "$(_gt_asset_re bin "${arch}")" "${_GT_SUMS_RE}" "${tmp_dir}" \
        && _git_forge_place_binary "${_GIT_FORGE_FILE}" gt
    rc=$?
    rm -rf "${tmp_dir}"
    return "${rc}"
}

install-gt() {
    log_info "Installing or updating the Gitea CLI (gt)..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }
    if _git_foreign_same_name gt gitea gt --version; then
        log_error "$(command -v gt) is a different gt (Graphite's CLI uses this name too). Gitea's gt would clash with it, so nothing was installed."
        return 1
    fi
    [[ -z "${PACKAGE_MANAGER:-}" ]] && { detect-package-manager || return 1; }

    local ok=1
    case "${WORKBENCH_OS}" in
        Mac)
            _git_brew_install_or_upgrade "${_GT_BREW}" || return 1
            ok=0
            ;;
        Linux)
            case "${WORKBENCH_DISTRO}" in
                rhel)   _gt-install-package rpm && ok=0 ;;
                debian)    _gt-install-package deb && ok=0 ;;
                arch)
                    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
                    ${elevation_cmd} pacman -S --noconfirm "${_GT_ARCH_PKG}" && ok=0
                    ;;
            esac
            if [[ "${ok}" -ne 0 ]]; then
                log_info "No working native package path for gt — trying brew, then the release binary..."
                if command -v brew &>/dev/null && _git_brew_install_or_upgrade "${_GT_BREW}"; then
                    ok=0
                else
                    _gt-install-binary && ok=0
                fi
            fi
            ;;
        *)
            log_error "Unsupported OS for gt install"; return 1
            ;;
    esac
    [[ "${ok}" -eq 0 ]] || return 1

    if _gt_is_gitea; then
        log_info "Gitea CLI installed: $(gt --version 2>/dev/null | head -1)"
        echo ""
        echo "  For a project's own login, wire it first (git-add-project-cli <context> <provider> --cli gt),"
        echo "  then log in from inside the project folder."
    else
        log_warn "gt not found in PATH after install. Restart your shell or check ~/.local/bin."
    fi
}

installed-gt() {
    _gt_is_gitea
}

# ── Forgejo CLI (fj) ──────────────────────────────────────────────────────────
# macOS: Homebrew. Debian/Ubuntu and Arch: the distribution package when the
# enabled repositories have one. Everywhere else (Fedora included), or when
# there's no package: Homebrew if present, then the release binary into
# ~/.local/bin/fj. The unofficial Fedora COPR is not used (no third-party
# repositories, as for lazygit). Release binaries are x86_64/aarch64 GNU and
# need glibc >= 2.38.
#
# forgejo-cli publishes no checksums for any release (v0.1.1 to v0.7.0
# checked, workbench-core D153), so the release binary can't be verified the
# way every other download here is. It is only fetched after the user has
# been told so and agreed, over HTTPS from codeberg.org, and never without a
# terminal to ask on. Packages are checked by the package manager.

_FJ_API="https://codeberg.org/api/v1/repos/forgejo-contrib/forgejo-cli"
_FJ_PKG="forgejo-cli"

# _fj_asset_re <arch> — forgejo-cli-<arch>-linux.tar.gz (v0.5.0 and later)
_fj_asset_re() {
    case "$1" in
        x86_64)        echo "^forgejo-cli-x86_64-linux\\.tar\\.gz$" ;;
        aarch64|arm64) echo "^forgejo-cli-aarch64-linux\\.tar\\.gz$" ;;
        *) return 1 ;;
    esac
}

# fj has no --version flag; `fj version --verbose` prints a user agent line,
# "forgejo-cli/<version> (...)". Keep this in step with _git_cli_identity_ok
# in shell/git.sh.
_fj_is_forgejo_cli() { command -v fj &>/dev/null && _git_forge_version_matches forgejo-cli fj version --verbose; }

# _fj_glibc_ok — 0 when glibc is 2.38 or newer.
_fj_glibc_ok() {
    local v major minor
    v="$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}')"
    [[ -n "${v}" ]] || return 1
    major="${v%%.*}"; minor="${v#*.}"; minor="${minor%%.*}"
    [[ "${major}" -gt 2 ]] || { [[ "${major}" -eq 2 && "${minor}" -ge 38 ]]; }
}

# _git_have_terminal — 0 when there is a terminal to ask on.
_git_have_terminal() { [[ -t 0 ]]; }

# _fj-confirm-unverified <tag> — says the release binary can't be verified
# and asks. Anything but y/yes, or no terminal to ask on, is a no.
_fj-confirm-unverified() {
    local ans=""
    log_warn "forgejo-cli publishes no checksums for its releases, so ${1} can't be checked against one."
    log_warn "It would come over HTTPS from codeberg.org, and nothing more is verified."
    if ! _git_have_terminal; then
        log_error "Not installing an unverified download without a terminal to ask on. Use Homebrew (brew install ${_FJ_PKG}) or your distribution's package, or run this in a terminal."
        return 1
    fi
    _read_prompt "Install the unverified ${1} release binary anyway? [y/N]: " ans
    case "$(_str_lower "${ans}")" in
        y|yes) return 0 ;;
        *)     log_info "Not installed."; return 1 ;;
    esac
}

_fj-install-binary() {
    local json tag re tmp_dir rc
    if ! _fj_glibc_ok; then
        log_error "fj's release binaries need glibc 2.38 or newer. Use Homebrew (brew install ${_FJ_PKG}) or your distribution's package."
        return 1
    fi
    re="$(_fj_asset_re "${WORKBENCH_ARCH}")" || { log_error "No fj release binary for ${WORKBENCH_ARCH}"; return 1; }
    json="$(_git_forge_latest_json "${_FJ_API}")" || { log_error "Could not query the latest fj release"; return 1; }
    tag="$(_git_forge_tag "${json}")"
    _fj-confirm-unverified "fj ${tag}" || return 1
    tmp_dir="$(mktemp -d)"
    _git_forge_fetch_unverified "${json}" "${re}" "${tmp_dir}" \
        && _git_forge_place_binary "${_GIT_FORGE_FILE}" fj
    rc=$?
    rm -rf "${tmp_dir}"
    return "${rc}"
}

install-fj() {
    log_info "Installing or updating the Forgejo CLI (fj)..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }
    if _git_foreign_same_name fj forgejo-cli fj version --verbose; then
        log_error "$(command -v fj) is a different fj (several tools use this name). forgejo-cli's fj would clash with it, so nothing was installed."
        return 1
    fi
    [[ -z "${PACKAGE_MANAGER:-}" ]] && { detect-package-manager || return 1; }

    local ok=1 elevation_cmd policy
    case "${WORKBENCH_OS}" in
        Mac)
            _git_brew_install_or_upgrade "${_FJ_PKG}" || return 1
            ok=0
            ;;
        Linux)
            case "${WORKBENCH_DISTRO}" in
                debian)
                    policy="$(apt-cache policy "${_FJ_PKG}" 2>/dev/null)"
                    if printf '%s\n' "${policy}" | grep -q 'Candidate: [0-9]'; then
                        elevation_cmd="$(get-elevation-command)" || return 1
                        ${elevation_cmd} apt-get install -y "${_FJ_PKG}" && ok=0
                    fi
                    ;;
                arch)
                    if pacman -Si "${_FJ_PKG}" &>/dev/null; then
                        elevation_cmd="$(get-elevation-command)" || return 1
                        ${elevation_cmd} pacman -S --noconfirm "${_FJ_PKG}" && ok=0
                    fi
                    ;;
            esac
            if [[ "${ok}" -ne 0 ]]; then
                if command -v brew &>/dev/null && _git_brew_install_or_upgrade "${_FJ_PKG}"; then
                    ok=0
                else
                    _fj-install-binary && ok=0
                fi
            fi
            ;;
        *)
            log_error "Unsupported OS for fj install"; return 1
            ;;
    esac
    [[ "${ok}" -eq 0 ]] || return 1

    if _fj_is_forgejo_cli; then
        log_info "Forgejo CLI installed: $(fj version 2>/dev/null | head -1)"
    else
        log_warn "fj not found in PATH after install. Restart your shell or check ~/.local/bin."
    fi
}

installed-fj() {
    _fj_is_forgejo_cli
}

# ── yq (mikefarah/yq v4) install ──────────────────────────────────────────────
# Required by git.sh's manifest operations. Package availability varies:
#   - Fedora: yq is in base repos
#   - RHEL 9+: EPEL (attempt and fall through on failure)
#   - Ubuntu/Debian: apt ships yq 3.x (Python wrapper, wrong tool) — skip apt
#   - openSUSE: third-party OBS repo only — not worth adding a repo for
#   - Arch: `go-yq` in the official repos (pacman); Arch's `yq` is the
#     Python wrapper, so never that, and never the AUR
# Binary install is therefore the primary path for debian and suse.

_yq-install-rhel() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    if command -v dnf &>/dev/null; then
        if ! ${elevation_cmd} dnf install -y yq 2>/dev/null; then
            log_info "yq: not found in base repos, attempting via EPEL..."
            ${elevation_cmd} dnf install -y epel-release 2>/dev/null || true
            ${elevation_cmd} dnf install -y yq
        fi
    elif command -v yum &>/dev/null; then
        if ! ${elevation_cmd} yum install -y yq 2>/dev/null; then
            log_info "yq: not found in base repos, attempting via EPEL..."
            ${elevation_cmd} yum install -y epel-release 2>/dev/null || true
            ${elevation_cmd} yum install -y yq
        fi
    else
        log_error "yq: neither dnf nor yum found"; return 1
    fi
}

_yq-install-arch() {
    local elevation_cmd; elevation_cmd="$(get-elevation-command)" || return 1
    # Arch's `yq` package is the Python wrapper (kislyuk/yq); mikefarah's
    # v4, which workbench-git needs, is `go-yq` in the official repos. No
    # AUR, so no yay.
    ${elevation_cmd} pacman -S --needed --noconfirm go-yq
}

_yq-install-mac() {
    command -v brew &>/dev/null || { _git_brew_missing; return 1; }
    if command -v yq &>/dev/null; then brew upgrade yq; else brew install yq; fi
}

_yq-install-binary() {
    log_info "yq: installing binary from GitHub releases..."
    command -v curl &>/dev/null || { log_error "curl is required"; return 1; }

    local api_response ver arch url tmp_dir
    api_response="$(curl -fsS https://api.github.com/repos/mikefarah/yq/releases/latest)" \
        || { log_error "yq: could not query the latest release (network or GitHub API rate limit)"; return 1; }
    ver="$(printf '%s' "${api_response}" | grep '"tag_name":' \
        | sed -E 's/.*"tag_name": *"v?([^"]+)".*/\1/' | head -1)"
    [[ -z "${ver}" ]] && { log_error "yq: could not determine latest version"; return 1; }

    case "${WORKBENCH_ARCH}" in
        x86_64)        arch="amd64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) log_error "yq: unsupported architecture ${WORKBENCH_ARCH}"; return 1 ;;
    esac

    # yq releases a plain binary — no archive to extract. Its own `checksums`
    # file uses a multi-hash layout, so verify against the SHA-256 GitHub
    # publishes for the asset instead (security review M3). No asset URL from
    # the API means no digest — refuse rather than guess a URL.
    url="$(_wb_gh_release_asset_url "${api_response}" "yq_linux_${arch}$")"
    [[ -z "${url}" ]] && { log_error "yq: no yq_linux_${arch} asset in the latest release"; return 1; }
    local digest
    digest="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    [[ -z "${digest}" ]] && { log_error "yq: GitHub publishes no SHA-256 for ${url##*/} — refusing to install"; return 1; }

    tmp_dir="$(mktemp -d)"
    _wb_fetch_verified "${url}" "${tmp_dir}/yq" "${digest}" || { rm -rf "${tmp_dir}"; return 1; }
    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${tmp_dir}/yq" "${HOME}/.local/bin/yq"
    rm -rf "${tmp_dir}"
    log_info "yq ${ver} installed to ~/.local/bin/yq"
}

install-yq() {
    log_info "Installing or updating yq..."

    case "${WORKBENCH_OS}" in
        Mac) _yq-install-mac; return $? ;;
        Linux) ;;
        *) log_error "Unsupported OS for yq install"; return 1 ;;
    esac

    local ok=1
    case "${WORKBENCH_DISTRO}" in
        rhel)   _yq-install-rhel && ok=0 ;;
        arch)   _yq-install-arch && ok=0 ;;
        # debian: apt ships yq 3.x (wrong tool) — go straight to binary
        # suse: only in third-party OBS repo — not worth a repo add, use binary
        debian|suse|*) log_info "yq: no suitable distro package — using binary install" ;;
    esac
    [[ "${ok}" -ne 0 ]] && { _yq-install-binary || return 1; }

    # Verify it's the mikefarah variant, not the Python yq 3.x wrapper
    if command -v yq &>/dev/null; then
        local installed_ver
        installed_ver="$(yq --version 2>/dev/null | head -1)"
        if printf '%s' "${installed_ver}" | grep -qiE '(https://github.com/mikefarah|mikefarah)'; then
            log_info "yq installed: ${installed_ver}"
        else
            log_warn "yq on PATH appears to be a different implementation: ${installed_ver}"
            log_warn "The mikefarah binary was installed to ~/.local/bin/yq — check PATH ordering."
        fi
    else
        log_warn "yq not on PATH after install — check ~/.local/bin is in PATH"
    fi
}

# Mirrors install-yq's own disambiguation: a Python (kislyuk/yq) 'yq' can
# shadow the intended mikefarah/yq binary on PATH — a plain `command -v yq`
# would false-positive on the wrong tool entirely.
installed-yq() {
    command -v yq &>/dev/null || return 1
    yq --version 2>/dev/null | head -1 | grep -qiE '(https://github.com/mikefarah|mikefarah)'
}

# ── Common CLI tools: lazygit and hunk (workbench-core D139) ──────────────────
# lazygit is a terminal UI for git. hunk is a terminal diff viewer, useful
# with git on its own. Both are installed the same way `install-neovim` and
# `install-fzf` install theirs: the function that installs also upgrades, a
# copy on PATH that this installer did not put there is left alone (D110),
# and a binary is only installed when GitHub publishes a SHA-256 for it.

# _git_brew_install_or_upgrade <formula>
# `brew upgrade` can exit non-zero when the formula is already current, which
# would read as a failed install. So an installed formula is upgraded only
# when `brew outdated` lists it.
_git_brew_install_or_upgrade() {
    local formula="$1"
    command -v brew &>/dev/null || { _git_brew_missing; return 1; }
    if brew list --versions "${formula}" &>/dev/null; then
        if [[ -n "$(brew outdated --quiet "${formula}" 2>/dev/null)" ]]; then
            brew upgrade "${formula}"
        else
            log_info "${formula} is already up to date"
        fi
    else
        brew install "${formula}"
    fi
}

# _git_tool_is_foreign <binary> <route>
# True when the <binary> that would run (the first on PATH) is not one this
# installer put there (D110). <route> is how this installer installs it on
# this host: "binary" (~/.local/bin/<binary>), "pacman" (/usr/bin and the
# other system directories) or "brew" ($(brew --prefix)/bin). False, "not
# foreign", also when there is no <binary> on PATH at all.
_git_tool_is_foreign() {
    local bin="$1" route="$2" found brew_prefix
    found="$(command -v "${bin}" 2>/dev/null)" || return 1
    [[ -n "${found}" ]] || return 1
    case "${route}" in
        binary)
            [[ "${found}" == "${HOME}/.local/bin/${bin}" ]] && return 1
            ;;
        pacman)
            case "${found}" in
                /usr/bin/"${bin}"|/bin/"${bin}"|/usr/sbin/"${bin}"|/sbin/"${bin}") return 1 ;;
            esac
            ;;
        brew)
            brew_prefix="$(brew --prefix 2>/dev/null)"
            [[ -n "${brew_prefix}" && "${found}" == "${brew_prefix}/bin/${bin}" ]] && return 1
            ;;
    esac
    return 0
}

# _git_gh_binary_install <owner/repo> <asset-regex> <binary>
# Installs <binary> from the latest GitHub release of <owner/repo> into
# ~/.local/bin. <asset-regex> is matched by _wb_gh_release_asset_url and
# must already pin OS and architecture. The asset is checked against the
# SHA-256 GitHub publishes for it; with none published, nothing is
# installed. Handles .tar.gz and .zip; the binary may sit in a subfolder
# of the archive. A private copy per module (modules stand alone): see
# workbench-shell's _shell_gh_binary_install and workbench-containers'
# _containers_gh_binary_install.
_git_gh_binary_install() {
    local repo="$1" asset_re="$2" bin="$3"
    local api_response url digest tmp_dir asset found

    command -v curl &>/dev/null || { log_error "${bin}: curl is required"; return 1; }
    if ! api_response="$(curl -fsSL "https://api.github.com/repos/${repo}/releases/latest")"; then
        log_error "${bin}: GitHub API request failed (rate limit or network)"
        return 1
    fi
    url="$(_wb_gh_release_asset_url "${api_response}" "${asset_re}")"
    [[ -n "${url}" ]] || { log_error "${bin}: no release asset matching ${asset_re} in ${repo}"; return 1; }
    digest="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    if [[ -z "${digest}" ]]; then
        log_error "${bin}: no published SHA-256 for $(basename "${url}") — refusing to install"
        return 1
    fi

    asset="$(basename "${url}")"
    # Name a missing unpacker here, before downloading anything, rather than
    # report a generic "could not unpack" afterwards on a minimal host.
    case "${asset}" in
        *.tar.gz|*.tgz) command -v tar &>/dev/null || { log_error "${bin}: tar is required to unpack ${asset}"; return 1; } ;;
        *.zip)          command -v unzip &>/dev/null || { log_error "${bin}: unzip is required to unpack ${asset}"; return 1; } ;;
    esac
    tmp_dir="$(mktemp -d)" || { log_error "${bin}: mktemp failed"; return 1; }
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" "${digest}" || { rm -rf "${tmp_dir}"; return 1; }

    case "${asset}" in
        *.tar.gz|*.tgz) tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}" ;;
        *.zip)          command -v unzip &>/dev/null && unzip -q "${tmp_dir}/${asset}" -d "${tmp_dir}" ;;
        *)              false ;;
    esac || { log_error "${bin}: could not unpack ${asset}"; rm -rf "${tmp_dir}"; return 1; }

    found="$(command find "${tmp_dir}" -type f -name "${bin}" -perm -u+x 2>/dev/null | head -1)"
    [[ -n "${found}" ]] || { log_error "${bin}: ${asset} has no executable named ${bin}"; rm -rf "${tmp_dir}"; return 1; }

    mkdir -p "${HOME}/.local/bin"
    install -m 755 "${found}" "${HOME}/.local/bin/${bin}" || { rm -rf "${tmp_dir}"; return 1; }
    rm -rf "${tmp_dir}"
    log_info "${bin} installed to ~/.local/bin/${bin} from ${repo}"
}

# ── lazygit install ───────────────────────────────────────────────────────────
# macOS: Homebrew. Arch: the official package, when pacman has one (it tracks
# upstream closely). Everywhere else: the verified upstream release in
# ~/.local/bin — also on Fedora, Debian and SUSE, where a package may exist,
# so every one of those hosts gets the same current version with no
# third-party repo.

# _git_lazygit_route — "brew", "pacman" or "binary" for this host.
_git_lazygit_route() {
    case "${WORKBENCH_OS}" in
        Mac) echo brew ;;
        Linux)
            if [[ "${WORKBENCH_DISTRO}" == "arch" ]] && pacman -Si lazygit &>/dev/null; then
                echo pacman
            else
                echo binary
            fi
            ;;
        *) return 1 ;;
    esac
}

# _git_lazygit_asset_regex — the release asset for this host's CPU.
# The name comes from lazygit's .goreleaser.yml: lazygit_<version>_<os>_<arch>.tar.gz,
# arch x86_64 or arm64. The template does not capitalise the OS, so a current
# release says "linux"; older releases said "Linux", so both are accepted.
# Names read from the source; not yet checked against a live release.
_git_lazygit_asset_regex() {
    local arch
    case "${WORKBENCH_ARCH}" in
        x86_64)        arch="x86_64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) log_error "lazygit: unsupported architecture ${WORKBENCH_ARCH}"; return 1 ;;
    esac
    printf '%s\n' "/lazygit_[0-9.]+_[Ll]inux_${arch}\.tar\.gz\$"
}

install-lazygit() {
    log_info "Installing or updating lazygit..."
    local route elevation_cmd asset_re
    route="$(_git_lazygit_route)" || { log_error "Unsupported OS for lazygit install"; return 1; }

    if _git_tool_is_foreign lazygit "${route}"; then
        log_info "lazygit is already installed ($(command -v lazygit)) — leaving it; workbench installs only its own copy"
        return 0
    fi

    case "${route}" in
        brew)
            _git_brew_install_or_upgrade lazygit || return 1
            ;;
        pacman)
            elevation_cmd="$(get-elevation-command)" || return 1
            ${elevation_cmd} pacman -S --needed --noconfirm lazygit || return 1
            ;;
        binary)
            asset_re="$(_git_lazygit_asset_regex)" || return 1
            _git_gh_binary_install jesseduffield/lazygit "${asset_re}" lazygit || return 1
            ;;
    esac

    if ! command -v lazygit &>/dev/null; then
        log_warn "lazygit not on PATH after install — check ~/.local/bin is in PATH"
        return 1
    fi
    log_info "lazygit installed: $(lazygit --version 2>/dev/null | head -1)"
}

installed-lazygit() {
    command -v lazygit &>/dev/null
}

# ── hunk install ──────────────────────────────────────────────────────────────
# hunk (modem-dev/hunk) installs a folder, not one file: the upstream
# installer's layout is ~/.hunk/bin/hunk with the bundled agent skills at
# ~/.hunk/skills (`hunk skill path` looks there) and metadata.json beside
# them. The release archive holds one hunkdiff-<os>-<arch>/ folder with
# `hunk`, `skills/` and `metadata.json`. This installer lays the verified
# archive out the way upstream's does, then links ~/.local/bin/hunk to it,
# so `hunk update` still recognises the install. Fallback when the release
# can't be verified here: upstream's own install.sh, with PATH editing off.
# npm and brew are never used: npm needs Node (the module would no longer
# stand alone), and brew would be a second owner of the same command.

# _git_hunk_foreign_on_path
# True when the hunk that would run is not one this installer put there
# (D110). Ours: ~/.hunk/bin/hunk, and ~/.local/bin/hunk as a link to it.
_git_hunk_foreign_on_path() {
    local found
    found="$(command -v hunk 2>/dev/null)" || return 1
    [[ -n "${found}" ]] || return 1
    case "${found}" in
        "${HOME}/.hunk/bin/hunk") return 1 ;;
        "${HOME}/.local/bin/hunk")
            [[ -L "${found}" && "$(readlink "${found}")" == "${HOME}/.hunk/bin/hunk" ]] && return 1
            ;;
    esac
    return 0
}

# _git_hunk_link_free
# True when ~/.local/bin/hunk is absent or already our link, so creating the
# link replaces nothing of someone else's. Checked before anything is
# downloaded.
_git_hunk_link_free() {
    local link="${HOME}/.local/bin/hunk"
    [[ -e "${link}" || -L "${link}" ]] || return 0
    if [[ -L "${link}" && "$(readlink "${link}")" == "${HOME}/.hunk/bin/hunk" ]]; then
        return 0
    fi
    log_error "hunk: ${link} exists and is not a link into ~/.hunk — move it aside, then run this again"
    return 1
}

# _git_hunk_package_name — prints hunkdiff-<os>-<arch>, the release archive's
# name without its .tar.gz, for this host. Fails for an unsupported platform
# and, on Linux x86-64, for a CPU without SSE4.2 (hunk's x86-64 build needs
# it). _GIT_HUNK_CPUINFO replaces /proc/cpuinfo, for tests.
_git_hunk_package_name() {
    local os arch cpuinfo="${_GIT_HUNK_CPUINFO:-/proc/cpuinfo}"
    case "${WORKBENCH_OS}" in
        Linux) os="linux" ;;
        Mac)   os="darwin" ;;
        *) log_error "hunk: unsupported OS ${WORKBENCH_OS}"; return 1 ;;
    esac
    case "${WORKBENCH_ARCH}" in
        x86_64)        arch="x64" ;;
        aarch64|arm64) arch="arm64" ;;
        *) log_error "hunk: unsupported architecture ${WORKBENCH_ARCH}"; return 1 ;;
    esac
    # A shell running under Rosetta reports x86_64 on Apple silicon; the
    # native arm64 build is the right one (upstream's install.sh does this too).
    if [[ "${os}" == "darwin" && "${arch}" == "x64" ]] \
        && [[ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" == "1" ]]; then
        arch="arm64"
    fi
    if [[ "${os}" == "linux" && "${arch}" == "x64" && -r "${cpuinfo}" ]] \
        && ! grep -qw sse4_2 "${cpuinfo}"; then
        log_error "hunk: its Linux x86-64 build needs a CPU with SSE4.2, and ${cpuinfo} lists none — not installing"
        return 1
    fi
    printf 'hunkdiff-%s-%s\n' "${os}" "${arch}"
}

# _git_hunk_place_payload <extracted-dir>
# Moves the unpacked archive (hunk, skills/, metadata.json) into ~/.hunk the
# way upstream's installer does: the skills tree swaps in through renames,
# and the binary moves last, through a rename inside ~/.hunk/bin, so a hunk
# that is running right now is never left half-written. ~/.hunk itself is
# not emptied.
_git_hunk_place_payload() {
    local src="$1" payload="${HOME}/.hunk"
    mkdir -p "${payload}/bin" || return 1
    rm -rf "${payload}/skills.new" "${payload}/skills.old"
    command mv "${src}/skills" "${payload}/skills.new" || return 1
    if [[ -e "${payload}/skills" ]]; then
        command mv "${payload}/skills" "${payload}/skills.old" || return 1
    fi
    command mv "${payload}/skills.new" "${payload}/skills" || return 1
    rm -rf "${payload}/skills.old"
    if [[ -f "${src}/metadata.json" ]]; then
        command mv -f "${src}/metadata.json" "${payload}/metadata.json" || return 1
    fi
    chmod 0755 "${src}/hunk" || return 1
    command mv -f "${src}/hunk" "${payload}/bin/hunk.new" || return 1
    command mv -f "${payload}/bin/hunk.new" "${payload}/bin/hunk" || return 1
}

# _git_hunk_install_binary <hunkdiff-os-arch>
# The verified release route. Shares the fetch-and-verify steps with
# _git_gh_binary_install but installs a folder, not one binary. Needs the
# SHA-256 GitHub publishes for the archive; without one, or on any API
# failure, it returns non-zero and nothing is installed.
# UNVERIFIED against the live release (the build container could not reach
# api.github.com): the asset name hunkdiff-<linux|darwin>-<x64|arm64>.tar.gz
# and the folder inside it come from the upstream repository's release
# workflow and install.sh.
_git_hunk_install_binary() {
    local package="$1" api_response url digest tmp_dir asset
    command -v curl &>/dev/null || { log_error "hunk: curl is required"; return 1; }
    command -v tar  &>/dev/null || { log_error "hunk: tar is required";  return 1; }
    if ! api_response="$(curl -fsSL "https://api.github.com/repos/modem-dev/hunk/releases/latest")"; then
        log_error "hunk: GitHub API request failed (rate limit or network)"
        return 1
    fi
    url="$(_wb_gh_release_asset_url "${api_response}" "/${package}\.tar\.gz\$")"
    [[ -n "${url}" ]] || { log_error "hunk: no release asset ${package}.tar.gz in modem-dev/hunk"; return 1; }
    digest="$(_wb_gh_asset_digest "${api_response}" "${url}")"
    if [[ -z "${digest}" ]]; then
        log_error "hunk: no published SHA-256 for $(basename "${url}")"
        return 1
    fi

    tmp_dir="$(mktemp -d)" || { log_error "hunk: mktemp failed"; return 1; }
    asset="$(basename "${url}")"
    _wb_fetch_verified "${url}" "${tmp_dir}/${asset}" "${digest}" || { rm -rf "${tmp_dir}"; return 1; }

    mkdir -p "${tmp_dir}/extract"
    # One top-level hunkdiff-<os>-<arch>/ folder; stripped, as upstream's
    # install.sh does, so hunk, skills/ and metadata.json land at the root.
    if ! tar -xzf "${tmp_dir}/${asset}" -C "${tmp_dir}/extract" --strip-components=1; then
        log_error "hunk: could not unpack ${asset}"
        rm -rf "${tmp_dir}"
        return 1
    fi
    if [[ ! -f "${tmp_dir}/extract/hunk" || ! -d "${tmp_dir}/extract/skills" ]]; then
        log_error "hunk: ${asset} does not hold hunk and skills/ — the archive layout has changed upstream"
        rm -rf "${tmp_dir}"
        return 1
    fi
    _git_hunk_place_payload "${tmp_dir}/extract" || { rm -rf "${tmp_dir}"; return 1; }
    rm -rf "${tmp_dir}"
    log_info "hunk installed to ~/.hunk from the verified release archive (${asset})"
}

# _git_hunk_install_script
# The fallback, used only when the verified release route did not work:
# upstream's own install.sh, which checks the archive against the release's
# SHA256SUMS itself. PATH editing is switched off, so no shell startup file
# is touched. No --force: if the script finds a conflicting hunk, it
# refuses, and so does this. HUNK_INSTALL_DIR and
# HUNK_ALLOW_CONFLICTING_INSTALLS are cleared so an environment variable
# can't move the install out from under the link or force past a conflict.
_git_hunk_install_script() {
    command -v curl &>/dev/null || { log_error "hunk: curl is required for the fallback install"; return 1; }
    local tmp_script rc
    if ! tmp_script="$(mktemp)"; then
        log_error "hunk: mktemp failed — cannot create a temp file for the install script"
        return 1
    fi
    if ! _download_file_robust "https://hunk.dev/install.sh" "${tmp_script}" || [[ ! -s "${tmp_script}" ]]; then
        log_error "hunk: install script download failed or was empty"
        rm -f "${tmp_script}"
        return 1
    fi
    env -u HUNK_INSTALL_DIR -u HUNK_ALLOW_CONFLICTING_INSTALLS \
        HUNK_NO_MODIFY_PATH=1 sh "${tmp_script}"
    rc=$?
    rm -f "${tmp_script}"
    return "${rc}"
}

# ── hunk as git's difftool ────────────────────────────────────────────────────
# The gitconfig layer (files/gitconfig) defines difftool.hunk, and selects
# nothing. These two helpers set diff.tool for every repo. The same steps are
# in `git-use-hunk --global` (shell/git.sh), kept as a deliberate copy: that
# function may not be loaded in the `wb tools` process, and this file may not
# be loaded in a shell. Change them together.

# _git_hunk_difftool_command — the difftool.hunk.cmd value. hunk's own
# `difftool` command takes the pair git passes, and the file name for the
# title. (`hunk diff <a> <b>` would read the two as revisions.)
_git_hunk_difftool_command() {
    # shellcheck disable=SC2016  # $LOCAL etc. are for git to expand, not this shell
    printf '%s\n' 'hunk difftool "$LOCAL" "$REMOTE" "$MERGED"'
}

# _git_hunk_use_global
# Sets diff.tool=hunk in ~/.gitconfig, keeping the value it replaces in
# workbench.previousDiffTool for `git-use-hunk --global --off`. Writes
# difftool.hunk.cmd too when nothing defines it (the gitconfig layer skipped).
_git_hunk_use_global() {
    local previous
    previous="$(git config --global --get diff.tool 2>/dev/null)"
    if [[ -z "$(git config --global --includes --get difftool.hunk.cmd 2>/dev/null)" ]]; then
        git config --global difftool.hunk.cmd "$(_git_hunk_difftool_command)" || return 1
    fi
    if [[ -n "${previous}" && "${previous}" != "hunk" ]]; then
        git config --global workbench.previousDiffTool "${previous}" || return 1
    fi
    git config --global diff.tool hunk
}

# _git_hunk_offer_difftool
# After an install, or when a hunk of someone else's is found: offers to make
# hunk the difftool for every repo, or says how to.
_git_hunk_offer_difftool() {
    command -v git &>/dev/null || return 0
    local current answer
    current="$(git config --global --get diff.tool 2>/dev/null)"
    [[ "${current}" == "hunk" ]] && return 0

    if _wb_have_tty; then
        _read_prompt "Use hunk for 'git difftool' in every repo? (now: ${current:-not set}) [y/N] " answer
        case "$(_str_lower "${answer}")" in
            y|yes)
                if _git_hunk_use_global; then
                    log_info "git difftool now opens hunk (diff.tool=hunk in ~/.gitconfig). Undo with: git-use-hunk --global --off"
                    return 0
                fi
                log_warn "hunk: could not set diff.tool in ~/.gitconfig"
                ;;
        esac
    fi
    echo
    echo "  To use hunk for 'git difftool':"
    echo "    in one repo:   git-use-hunk          (run inside the repo)"
    echo "    everywhere:    git-use-hunk --global"
    echo "  To review all changes at once without difftool: hunk diff"
}

install-hunk() {
    log_info "Installing or updating hunk..."

    # D110: a hunk that is already first on PATH and that this function did
    # not install (mise, Homebrew, an npm global) is left alone; `hunk update`
    # is how it is updated.
    if _git_hunk_foreign_on_path; then
        log_info "hunk is already installed ($(command -v hunk)) — leaving it; 'hunk update' updates it, workbench installs only its own copy"
        _git_hunk_offer_difftool
        return 0
    fi

    local package route
    package="$(_git_hunk_package_name)" || return 1
    _git_hunk_link_free || return 1

    route="the verified release archive"
    if ! _git_hunk_install_binary "${package}"; then
        log_warn "hunk: the verified release install did not work — trying upstream's install script (it checks the release's SHA256SUMS itself)"
        _git_hunk_install_script || return 1
        route="upstream's install.sh"
    fi

    if [[ ! -x "${HOME}/.hunk/bin/hunk" ]]; then
        log_error "hunk: ${HOME}/.hunk/bin/hunk is missing after the install"
        return 1
    fi
    mkdir -p "${HOME}/.local/bin" || return 1
    ln -sf "${HOME}/.hunk/bin/hunk" "${HOME}/.local/bin/hunk" || return 1

    if [[ "${WORKBENCH_OS}" == "Mac" ]] && command -v xattr &>/dev/null \
        && ! "${HOME}/.hunk/bin/hunk" --version &>/dev/null; then
        # The binary did not start. On macOS that is usually Gatekeeper
        # refusing a download that is not notarized (install-neovim hits the
        # same); clearing the quarantine attribute lets it run.
        xattr -cr "${HOME}/.hunk"
    fi

    if ! command -v hunk &>/dev/null; then
        log_warn "hunk not on PATH after install — check ~/.local/bin is in PATH"
        return 1
    fi
    log_info "hunk installed via ${route}: $(hunk --version 2>/dev/null | head -1)"
    _git_hunk_offer_difftool
}

installed-hunk() {
    command -v hunk &>/dev/null
}
