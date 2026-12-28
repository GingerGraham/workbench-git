# Reference

Every function, alias, installer, setting and file in workbench-git, with a link to where each is explained.

## Functions

### Projects

Explained in [Projects](projects.md). All need `yq` version 4 except `git-projects-base` before your first project.

| Function | Usage |
|---|---|
| `git-add-project` | `git-add-project [<context> <provider> <email> [<signing-key>\|ssh\|gpg] [<name>]] [--email <e>] [--name <n>] [--signing-key <k\|ssh\|gpg>] [--ssh-key <path>] [--signing-agent <auto\|1password\|bitwarden\|default\|socket>] [--no-cli] [-h]` |
| `git-update-project` | `git-update-project [<context> <provider>] [--email <e>] [--signing-key <k\|ssh\|gpg>] [--signing-agent <a>] [--name <n>] [--ssh-key <path\|none>] [--cli <gh\|glab\|gt\|fj\|none>] [--cli-host <hostname>] [-h]` |
| `git-edit-project` | `git-edit-project [<context> <provider>]` |
| `git-remove-project` | `git-remove-project [<context> <provider>]` |
| `git-list-projects` | `git-list-projects` |
| `git-sync-projects` | `git-sync-projects [--status]` |
| `git-projects-base` | `git-projects-base` |

### CLI contexts

Explained in [CLI contexts](cli-contexts.md). `git-add-project-cli` needs `yq` and one of `gh`, `glab`, `gt` or `fj`.

| Function | Usage |
|---|---|
| `git-add-project-cli` | `git-add-project-cli <context> <provider> [--cli gh\|glab\|gt\|fj] [--host <hostname>] [--adopt <path>]` |
| `git-remove-project-cli` | `git-remove-project-cli <context> <provider>` |

`git-update-project --cli` and `--cli-host` change the wiring of an existing project.

### Identity and signing

Explained in [Commit signing](signing.md).

| Function | Usage |
|---|---|
| `git-setup-identity` | `git-setup-identity` (interactive) |
| `git-signing-keys` | `git-signing-keys [filter]`: the SSH keys you can sign with, and where each is |
| `git-test-sign` | `git-test-sign`: signs a test message as a commit where you are would |
| `git-push-signing-key` | `git-push-signing-key <context> <provider>`: registers the project's signing key with its provider |

### Diff tool

Explained in [Tools](tools.md#hunk-as-git-difftool).

| Function | Usage |
|---|---|
| `git-use-hunk` | `git-use-hunk [--global] [--off] \| --status` |

### Branches and worktrees

A **worktree** is a second working folder for the same repository, checked out on another branch, so you can switch tasks without stashing.

| Function | Usage | What it does |
|---|---|---|
| `gwt` | `gwt [--local] <branch>` or `gwt [--local] -b <new-branch> [base]` | Checks a branch out into its own worktree, or creates a new branch there. Worktrees go in `<repository root>/.worktrees/<branch>` whatever folder you run it in. `--local` puts one in `./<branch>` instead. A `/` in a branch name becomes `-` (`feat/x` becomes `feat-x`). An existing branch must exist locally or in `origin`. With no branch, it prints its usage. |
| `gwt-cd` | `gwt-cd <branch\|main>` | Changes directory to a branch's worktree. `main` or `master` goes to the main working folder of the repository, even from inside another worktree. |
| `git-cleanup` | `git-cleanup` | Fetches with `--prune`, then force-deletes every local branch whose remote branch has gone. A branch that is checked out in a worktree can't be deleted, and the command tells you to remove the worktree first. |

`git-cleanup` uses `git branch -D`, so it deletes a branch even if it was never merged. The only test is that its remote branch is gone.

### Installers and listing

| Function | What it does |
|---|---|
| `install-gh`, `install-glab`, `install-gt`, `install-fj`, `install-yq`, `install-lazygit`, `install-hunk` | Run by `wb tools install <name>`. See [Installers](#installers). |
| `get-git-functions` | Lists this module's functions. Project commands appear under "available once tooling is installed" when `yq` version 4 is missing. `WORKBENCH_FUNCTIONS_SHOW_ALL=true get-git-functions` shows everything as available. |

## Aliases

An alias is not defined when your shell already has an alias or a function of that name. Yours is kept, and `wb status` lists what was left alone.

| Alias | Runs | Defined when |
|---|---|---|
| `gitgraph` | `git log --oneline --graph --decorate --all` | Always |
| `gst` | `git status` | Always |
| `gstp` | `git status --porcelain` | Always |
| `gcl` | `git clone` | Always |
| `gcm` | `git commit -m` | Always |
| `gca` | `git commit --amend --no-edit` | Always |
| `gco` | `git checkout` | Always |
| `gcb` | `git checkout -b` | Always |
| `gpl` | `git pull` | Always |
| `gplr` | `git pull --rebase` | Always |
| `gps` | `git push` | Always |
| `gpsh` | `git push` | Always |
| `gpf` | `git push --force-with-lease` | Always |
| `gf` | `git fetch` | Always |
| `gfa` | `git fetch --all` | Always |
| `gfp` | `git fetch --prune` | Always |
| `grs` | `git restore` | Always |
| `grst` | `git restore` | Always |
| `gsw` | `git switch` | Always |
| `gswm` | `git switch main` | Always |
| `gswc` | `git switch -c` | Always |
| `gaa` | `git add --all` | Always |
| `gap` | `git add -p` | Always |
| `gd` | `git diff` | Always |
| `gds` | `git diff --staged` | Always |
| `glo` | `git log --oneline --graph --decorate` | Always |
| `grb` | `git rebase` | Always |
| `grbi` | `git rebase -i` | Always |
| `gstash` | `git stash` | Always |
| `gpop` | `git stash pop` | Always |
| `gbr` | `git branch` | Always |
| `gba` | `git branch -a` | Always |
| `gbdl` | `git branch -d` | Always |
| `gbd` | `git branch -D` | Always |
| `gitkeep` | `find . -type d -empty -exec touch {}/.gitkeep \;` (puts a `.gitkeep` file in every empty folder, so git tracks it) | Always |
| `gitcleanup` | `git-cleanup` | Always |
| `lg` | `lazygit` | `lazygit` is installed |
| `copilot` | `gh copilot` | `gh` is installed with the `gh-copilot` extension, and no `copilot` program is already on your `PATH` |
| `upgrade-copilot` | `gh extension upgrade gh-copilot` | `gh` is installed with the `gh-copilot` extension |

`gbd` deletes a branch even if it hasn't been merged. `gpf` uses `--force-with-lease`, which refuses to overwrite commits on the remote that you haven't fetched.

## Installers

Run with `wb tools install <name>`. Where each comes from and how each download is checked is in [Tools](tools.md#how-each-install-is-checked).

| Name | What it installs | How it is verified |
|---|---|---|
| `gh` | GitHub CLI | Packages by your package manager. GitHub's apt, dnf and zypper repositories only with the one pinned signing key. A fallback binary only if it matches the SHA-256 GitHub publishes, or the release's checksums file. |
| `glab` | GitLab CLI | Packages by your package manager. A `.deb`, `.rpm` or archive only if it matches the SHA-256 in the release's checksums file. |
| `gt` | Gitea CLI | Packages by your package manager. A `.deb`, `.rpm` or release binary only if it matches the SHA-256 in the release's checksums file, and the install refuses if there is none. Stops when a different `gt`, such as Graphite's, is on your `PATH`. |
| `fj` | Forgejo CLI | Packages by your package manager. The release binary has no checksum to check, because Forgejo CLI publishes none, so the installer says so and asks first, and needs a terminal. Stops when a different `fj` is on your `PATH`. |
| `yq` | mikefarah/yq version 4 | Packages by your package manager. An upstream binary only if it matches the SHA-256 GitHub publishes, and the install refuses if GitHub publishes none. |
| `lazygit` | lazygit | Homebrew or pacman packages by their manager. An upstream archive only if it matches the SHA-256 GitHub publishes, and the install stops if there is none. A copy workbench didn't install is left alone. |
| `hunk` | hunk | The upstream archive only if it matches the SHA-256 GitHub publishes. If that can't be checked, upstream's own install script, which checks the release's `SHA256SUMS`. A copy workbench didn't install is left alone. |

## Settings

| Name | Default | Effect | Where to set it |
|---|---|---|---|
| `WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN` | `false` | When `true`, exports `GITHUB_PERSONAL_ACCESS_TOKEN` from the active `gh` login. Off by default because every process your shell starts can read it. See [The token export opt-in](cli-contexts.md#the-token-export-opt-in). Must be `export`ed. | `settings.sh` |
| `WORKBENCH_GIT_OP_SSH_SIGN` | `/Applications/1Password.app/Contents/MacOS/op-ssh-sign` on macOS, `/opt/1Password/op-ssh-sign` on Linux | Where 1Password's `op-ssh-sign` is, for an install somewhere else. See [SSH signing](signing.md#ssh-signing). Must be `export`ed. | `settings.sh` |
| `XDG_CONFIG_HOME` | `~/.config` | Where direnv looks for its library. If you set it elsewhere, [CLI contexts](cli-contexts.md#limitations) shows how to link the file. | Your shell |
| `XDG_STATE_HOME` | `~/.local/state` | Where the marker file for CLI contexts goes. | Your shell |
| `XDG_CACHE_HOME` | `~/.cache` | Where the `gh`, `glab`, `gt` and `fj` completion scripts are cached. | Your shell |

This module has no overrides file. `settings.sh` is `~/.config/workbench/local/settings.sh`, and `wb settings edit` opens it.

## Files

"Updates" means `wb update` and the background updates.

| Path | Owner | Do updates touch it? |
|---|---|---|
| `~/.gitconfig`: your own `user.*`, `core.editor`, `diff.tool`, `merge.tool` | You, or `git-setup-identity` | Never. |
| `~/.gitconfig`, or `~/.config/git/config` when that holds settings of yours: a block at the top that includes workbench-git's defaults | workbench-git | The block is kept up to date. Your own settings, in either file, win over the defaults. |
| `~/.gitconfig`: a block at the end that includes your project identities | workbench-git | The block is kept at the end. Don't move it. `wb files status` lists both blocks. |
| `~/.local/share/workbench/modules/git/files/ignore` and `.../attributes` | workbench-git | Replaced on every update. Don't edit them. |
| `~/.local/share/workbench/modules/git/files/gitconfig-ignore` and `.../gitconfig-attributes` | workbench-git | Point git at the two files above. Each is left out when you have your own `~/.config/git/ignore` or `~/.config/git/attributes`. |
| `~/.config/git/projects.yml` | You, and the project commands | Never. Created by your first `git-add-project`. |
| `~/.config/git/project-includes` | workbench-git | Rebuilt by the project commands. Missing until your first project, and git ignores it when missing. |
| `~/.config/git/profiles/<context>-<provider>.inc` | workbench-git creates it. You may edit it | Not rewritten by updates. `git-sync-projects` adds a missing `gpg.format`, and rewrites an SSH key's signer lines (`gpg.ssh.program`, `gpg.ssh.allowedSignersFile`, `workbench.sshSigningAgent`) from `projects.yml`; nothing else. |
| `~/.config/git/allowed_signers` | workbench-git | Rebuilt by the project commands from `projects.yml`: the SSH signing keys of your projects, for `git log --show-signature`. Removed when no project signs with an SSH key. A file there that workbench-git didn't write is left alone. |
| `~/.config/git/profiles/local.inc` | You | Never. Optional. |
| `~/.config/git/project-settings/<context>-<provider>.inc` | You | Never. Created by `git-edit-project`. |
| `~/.config/direnv/lib/workbench-git-context.sh` | workbench-git | Replaced on every update. |
| `~/.config/git/<cli>/<context>/`, for `gh`, `glab`, `gt` and `fj` | The CLI owns the contents | Never. |
| `~/.local/share/workbench/modules/git/files/shims/fj` | workbench-git | Replaced on every update, and removed with the module. The `fj` command that CLI contexts put first on `PATH` inside an `fj` project. |
| `~/.local/share/workbench/modules/git/files/bin/wb-ssh-sign` | workbench-git | Replaced on every update, and removed with the module. The signing program for a project whose SSH key is in Bitwarden's or another named agent. |
| `<projects base>/<context>/<provider>/.envrc` | workbench-git | Rewritten by the project commands, for projects with a CLI. |
| `<projects base>/<context>/<provider>/.envrc.local` | You | Never. |
| `~/.local/state/workbench/git-cli-contexts` | workbench-git | Created and removed with the first and last CLI context. |
| `~/.cache/workbench/completions/gh.<shell>.<version>.sh`, and the same for `glab`, `gt` and `fj` | workbench-git | Rebuilt when the tool's version changes. Old versions are deleted. |
| `~/.hunk/` and `~/.local/bin/hunk` | `hunk` installer | Replaced by `wb tools install hunk`. |

### What the defaults set

The defaults block sets these, and anything you set yourself wins:

| Setting | Value | Why |
|---|---|---|
| `init.defaultBranch` | `main` | New repositories start on `main`. |
| `push.autoSetupRemote` | `true` | The first `git push` of a new branch sets its upstream. |
| `pull.rebase` | `false` | `git pull` merges. |
| `color.ui` | `true` | Colour in terminal output. |
| `core.excludesfile` | `ignore` file above | A global ignore list: editor and OS files, Python, Node, Go and Terraform build output, `.env` files, keys and certificates such as `*.pem` and `id_ed25519`, logs and temp folders. `*.tfvars` is ignored, except `*.tfvars.example`. |
| `core.attributesfile` | `attributes` file above | Line endings: text files are LF, `.bat`, `.cmd` and `.ps1` keep CRLF, and common image and archive types are binary. |
| `difftool.hunk` | defined only | Nothing uses it until `diff.tool` is `hunk`. See [Tools](tools.md#hunk-as-git-difftool). |

git uses one global ignore file and one global attributes file. If you have your own `~/.config/git/ignore` or `~/.config/git/attributes` when workbench-git installs or first gains this behaviour, yours is used and workbench's isn't.

To use workbench's list instead, run `wb files use git gitconfig-ignore` or `wb files use git gitconfig-attributes`. Yours is moved aside, and `wb files restore` puts it back.

If you create `~/.config/git/ignore` after installing, point git at it yourself:

```bash
git config --global core.excludesfile ~/.config/git/ignore
```

For attributes, set `core.attributesfile` the same way.

To stop using the defaults block, run `wb files policy git gitconfig skip`, or add the module with `wb add git --skip-layer gitconfig`. The block of project identities is separate (`gitconfig:over`), and stays.
