# Tools: gh, glab, gt, fj, yq, lazygit and hunk

This page covers the seven tools workbench-git can install, how each install is checked, and how lazygit and hunk fit into your day-to-day git use.

## The problem

The other pages of this module need tools that distributions package badly or not at all. The project commands need the mikefarah `yq`, version 4, which Ubuntu and Arch name differently or ship a different tool under. CLI contexts need the CLI of your forge: `gh`, `glab`, `gt` or `fj`. You may also want a terminal UI for git and a better diff viewer.

`wb tools install <name>` installs each one in a way that fits your system, and says how the download was checked.

## What each tool is for

| Tool | What it is | Used by |
|---|---|---|
| `yq` | A command-line YAML editor (mikefarah/yq, version 4). | Every project command, and `git-sync-projects`. |
| `gh` | GitHub's CLI. | [CLI contexts](cli-contexts.md) for GitHub. |
| `glab` | GitLab's CLI. | [CLI contexts](cli-contexts.md) for GitLab. |
| `gt` | Gitea's CLI. | [CLI contexts](cli-contexts.md) for Gitea. |
| `fj` | Forgejo's CLI, for Codeberg and other Forgejo hosts. | [CLI contexts](cli-contexts.md) for Forgejo. |
| `lazygit` | A terminal UI for git: stage, commit, branch, rebase and resolve conflicts with the keyboard. | `lg` |
| `hunk` | A terminal diff viewer. | `git difftool`, if you choose it. |

## Installing

```sh
wb tools install yq
wb tools install gh
wb tools install glab
wb tools install gt
wb tools install fj
wb tools install lazygit
wb tools install hunk
wb tools list                 # which tools are installed
```

One tool per call. `wb tools install all` asks before it installs everything. Running an installer again upgrades the tool. [Commands](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/commands.md) explains `wb tools` itself.

Two rules apply to every install:

- A `lazygit` or `hunk` that is already first on your `PATH`, and that workbench didn't put there (a distro package, Homebrew, mise, an npm global), is left alone. The installer says so and stops. `hunk update` updates a copy like that. workbench-git doesn't check this for `gh`, `glab` or `yq`, so installing one of those adds or upgrades the copy this installer manages.
- Your shell startup files are never edited. If `~/.local/bin` is not on your `PATH`, the installer tells you.

## How each install is checked

A **checksum** is a fingerprint of a file. If the file you downloaded matches the checksum the project published, you got the file the project released, not a corrupted or swapped copy. It does not prove the project's own release is trustworthy: if a project's release were tampered with at the source, its checksum would match too. A signing key pinned in advance is a stronger check, and is used where the vendor has one.

| Tool | Where it comes from | How it is checked |
|---|---|---|
| `yq` | Fedora and RHEL: the distribution package. If your enabled repositories don't have it, the installer installs `epel-release`, as root, which enables the EPEL repository, and tries again. Arch: `go-yq` from the official repositories. macOS: Homebrew. Debian, Ubuntu and openSUSE: the upstream binary, into `~/.local/bin/yq`. | A package is checked by your package manager. The upstream binary is installed only if its SHA-256 matches the one GitHub publishes for it. If GitHub publishes none, the install refuses. |
| `gh` | Fedora: the Fedora repositories first. Other RPM systems, and Fedora if `gh` isn't there: GitHub's own package repository, limited to `gh`. Debian and Ubuntu: GitHub's apt repository. openSUSE: GitHub's zypper repository. Arch: `github-cli` from the official repositories. macOS: Homebrew. Any other system: the upstream release into `~/.local/bin/gh`. | For GitHub's repositories, only the one signing key pinned inside workbench-git is trusted. A different key served by GitHub is refused. The upstream binary must match the SHA-256 GitHub publishes for it, or failing that the release's own checksums file. |
| `glab` | Fedora and RHEL: the distribution package. Arch: the official `glab` package. macOS: Homebrew. Debian and openSUSE: the `.deb` or `.rpm` attached to GitLab's release. Any other system, or if the above failed: Homebrew, if present, then the upstream release into `~/.local/bin/glab`. | The `.deb`, `.rpm` and upstream archive must match the SHA-256 in the release's checksums file. A package from your distribution is checked by your package manager. |
| `gt` | Fedora and RHEL: the `.rpm` attached to Gitea's release. Debian and Ubuntu: the `.deb` attached to it. Arch: the `gitea-cli` package. macOS: Homebrew (`gitea-cli`). Any other system, openSUSE included, or if the above failed: Homebrew, if present, then the release binary into `~/.local/bin/gt`. | Everything downloaded must match the SHA-256 in the release's checksums file. If a release has no checksums file, the install refuses. The release's `.rpm` is not signed, so the checksum is its only check. openSUSE refuses an unsigned package unless its signature check is switched off, which the installer never does, so openSUSE gets the release binary. A package from your distribution is checked by your package manager. |
| `fj` | macOS: Homebrew. Debian, Ubuntu and Arch: the distribution's `forgejo-cli` package, when your repositories have one. Everywhere else, Fedora included, or when there is no package: Homebrew, if present, then the release binary into `~/.local/bin/fj`. | A package is checked by your package manager. The Forgejo CLI publishes **no checksums** for its releases, so the release binary can't be verified. The installer says so and asks before it downloads one, and does nothing without a terminal to ask on. The download comes over HTTPS from codeberg.org and nothing more is checked. The release binary needs glibc 2.38 or newer and exists for x86-64 and arm64 Linux. |
| `lazygit` | macOS: Homebrew. Arch: `lazygit` from the official repositories, when it has one, otherwise the upstream release. Everywhere else, including Fedora, Debian and openSUSE: the upstream release into `~/.local/bin/lazygit`. | An upstream archive is installed only if it matches the SHA-256 GitHub publishes for it. If GitHub publishes none, the install stops. |
| `hunk` | Linux and macOS (the Linux x86-64 build needs a CPU with SSE4.2): the upstream release archive, laid out as hunk's own installer does it: `~/.hunk/bin/hunk`, its bundled skills in `~/.hunk/skills`, and `~/.local/bin/hunk` linked to it. | The archive must match the SHA-256 GitHub publishes for it. If that can't be verified, the install turns to upstream's `hunk.dev/install.sh`, which checks the release's own `SHA256SUMS`, with its edits to your `PATH` switched off. |

Further points:

- `lazygit` is installed from the upstream release, even on Fedora, Debian and SUSE where a package may exist, so every host gets one current version without adding a third-party repository.
- `hunk` is never installed through npm or Homebrew. npm would need Node, and Homebrew would be a second owner of the same command.
- `~/.local/bin/hunk` must be absent or already a link into `~/.hunk`. If it is something else, the installer stops before it downloads anything.
- `gt` and `fj` are names other tools use too. Graphite's command-line tool is also called `gt`. If a different `gt` or `fj` is already on your `PATH`, the installer stops without installing and says which one it found, and CLI contexts do not treat it as Gitea's or Forgejo's. The check runs the tool's version command: `gt --version` has to mention Gitea, and `fj version --verbose` has to mention `forgejo-cli`.
- `fj` has no `--version` flag, which is why the check uses `fj version --verbose`.
- `glab` is not installed as a snap, because a snap cannot write the hidden directory `~/.config/glab-cli` that `glab` needs.
- On Arch, `yq` means `go-yq`. Arch's package called `yq` is a different tool. The AUR is never used.
- On macOS, the installers for `gh`, `glab`, `gt`, `fj`, `yq` and `lazygit` use Homebrew. If it is missing, they say how to get it. [Homebrew](https://github.com/GingerGraham/workbench-distro/blob/main/docs/homebrew.md) in workbench-distro installs it.

## Using lazygit and hunk

### lazygit

Once `lazygit` is installed, `lg` opens it. The alias is defined only when `lazygit` is installed, so the name stays free for anything else until then.

### hunk as `git difftool`

`git difftool` opens a diff in an external viewer. workbench-git defines hunk as a viewer, called `hunk`, and chooses nothing. Until `diff.tool` is `hunk`, `git difftool` behaves as before. Your own `diff.tool` in `~/.gitconfig` always wins over what workbench-git ships.

```sh
git-use-hunk              # this repo: set diff.tool=hunk in .git/config
git-use-hunk --off        # this repo: remove its diff.tool (the global one applies again)
git-use-hunk --global     # every repo: set diff.tool=hunk in ~/.gitconfig
git-use-hunk --global --off
                          # every repo: put back the diff.tool you had before
git-use-hunk --status     # the diff.tool in effect here, and which file sets it
```

- `--global` remembers the tool it replaces, in `workbench.previousDiffTool` in `~/.gitconfig`. `--global --off` puts it back, or removes `diff.tool` if there was none.
- `--off` only removes a `diff.tool` that is `hunk`. One you have since set to something else is left alone.
- Without `--global`, you must be inside a repository, and `hunk` must be installed to turn it on.
- If you have skipped the gitconfig block (`wb files policy git gitconfig skip`), `git-use-hunk` writes the `difftool.hunk` definition itself, in the same place as `diff.tool`.
- `wb tools install hunk` offers to run `git-use-hunk --global` for you when `diff.tool` isn't `hunk` yet, or tells you the commands.

`git difftool` starts hunk once per changed file, and asks before each one. `git config --global difftool.prompt false` stops the questions for every difftool, so workbench-git doesn't set it. To see every change at once, run `hunk diff`.

workbench-git does not set `core.pager`. If you want `git diff` and `git show` to open in hunk, `git config --global core.pager "hunk pager"` does it, and the choice is yours.

## Files and undoing it

| Path | Notes |
|---|---|
| `~/.local/bin/{yq,gh,glab,gt,fj,lazygit}` | Only when installed from an upstream release. `rm` them to remove. |
| `~/.hunk/` and `~/.local/bin/hunk` | `hunk`'s own folder and the link to it. Remove both to uninstall. |
| Packages | Installed by your package manager. Remove them with it. |
| `/etc/apt/keyrings/githubcli-archive-keyring.gpg` and `/etc/apt/sources.list.d/github-cli.list`, or the GitHub CLI repository file | Written as root for `gh` on systems that use GitHub's repository. |

Package installs and the repository files above run as root, through the elevation command workbench finds on your machine, such as `sudo`.

## Related

- [CLI contexts](cli-contexts.md): what `gh`, `glab`, `gt` and `fj` are for here.
- [Projects](projects.md): what `yq` is for here.
- [Reference](reference.md#installers): the installer list in one place.
- workbench-shell, [Tools](https://github.com/GingerGraham/workbench-shell/blob/main/docs/tools.md): other common command-line tools.
