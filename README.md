# workbench-git

One machine, several identities. With workbench-git, your commits carry the right name, email and signature, and `gh`, `glab`, `gt` and `fj` act as the right account, depending only on which folder you are working in.

## Why use it

- You work for several clients, or for an employer and for yourself, and a commit in the wrong repository must never go out under the wrong email.
- You want every commit signed and **Verified**, with a different key for each client if you choose.
- You want your forge CLI (`gh`, `glab`, `gt` for Gitea, or `fj` for Forgejo and Codeberg) to use your work account in work folders and your personal account everywhere else, without logging in and out.
- You want a different SSH key for each client, and no chance that your agent offers the wrong one.
- You want the short git aliases, worktree helpers and a few good tools (lazygit, hunk) in one step, with each download checked.

## Install

Needs [workbench-core](https://github.com/GingerGraham/workbench-core) only. It is part of the `workstation` bundle.

```sh
wb add git
```

New to workbench? Start with [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md). New to git projects? [Getting started with git projects](docs/getting-started.md) goes from a bare machine to your first signed commit.

## Quick start

```sh
wb tools install yq                                   # the project commands need yq version 4
git-setup-identity                                    # your name, email and default signing key
git-add-project Personal GitHub you@example.com       # a folder and identity for personal work
git-add-project Acme GitHub you@acme.example          # and one for a client
git-add-project                                       # or run it bare and answer the questions
cd ~/Projects/Acme/GitHub && git clone <url>          # clone into the folder
git config user.email                                 # you@acme.example, inside the Acme folder
```

## What it does

### Identity follows the folder

Your work lives under `~/Projects/<Context>/<Provider>/`. A **Context** is who the work is for, such as `Personal` or `Acme`. A **Provider** is where the code is hosted, such as `GitHub` or `AzureDevOps`. Each pair gets an identity, and git applies it to every repository inside that folder. There is nothing to set per repository. [Projects](docs/projects.md) explains how and lists every command.

### Signed commits

A project can carry a signing key, and git signs commits and tags with it. If you give a master key, workbench-git finds its signing subkey for you when workbench-gpg is installed. [Commit signing](docs/signing.md) covers one key versus a key per client.

### Forge CLIs that follow the folder

A project can have its own `gh`, `glab`, `gt` or `fj` login. direnv switches to it when you enter the folder. Every project also gets a generated `.envrc` that names its Context for other modules, such as [Claude Contexts](https://github.com/GingerGraham/workbench-ai/blob/main/docs/claude-contexts.md). [CLI contexts](docs/cli-contexts.md) explains the setup, and the opt-in to export a token.

### A per-project SSH key

A project can name an SSH private key, and git over SSH in that folder uses only that key. This is covered in [Projects](docs/projects.md#the-per-project-ssh-key).

### Getting started, and setting up someone new

Two walkthroughs take you to a Verified commit, across git, gpg, ssh and your password manager. They say which steps workbench does and which are yours.

- [Getting started with git projects](docs/getting-started.md) starts from a machine with nothing installed. It installs the tools, sets your identity and key, and ends with your first signed commit in a project.
- [Setting up a new employer or client](docs/new-identity.md) is the shorter loop for a machine that is already set up.

### Aliases, worktrees and tools

About forty short aliases (`gst`, `gco`, `gcm` and so on), `gwt` and `gwt-cd` for worktrees, and `git-cleanup` for stale branches. `wb tools install` adds `gh`, `glab`, `gt`, `fj`, `yq`, `lazygit` and `hunk`, each checked as it downloads (`fj` asks first, because its releases have no checksums to check). `lg` opens lazygit, and `git-use-hunk` makes hunk your diff viewer. See [Tools](docs/tools.md) and the [Reference](docs/reference.md).

## Guides

| Page | Read it when | In the shell |
|---|---|---|
| [Projects](docs/projects.md) | You want to understand Contexts and Providers, or add, change or remove one. | `wb module docs git projects` |
| [Commit signing](docs/signing.md) | You want commits signed, or need to choose between one key and many. | `wb module docs git signing` |
| [CLI contexts](docs/cli-contexts.md) | `gh`, `glab`, `gt` or `fj` must use a different account in a different folder. | `wb module docs git cli-contexts` |
| [Getting started with git projects](docs/getting-started.md) | You are setting this up for the first time, or on a machine with nothing installed. | `wb module docs git getting-started` |
| [Setting up a new employer or client](docs/new-identity.md) | This machine is already set up and you are starting work for someone new. | `wb module docs git new-identity` |
| [Tools](docs/tools.md) | You want `gh`, `glab`, `gt`, `fj`, `yq`, lazygit or hunk, and how each is checked. | `wb module docs git tools` |
| [Reference](docs/reference.md) | You want every function, alias, installer, setting and file. | `wb module docs git reference` |
| [Upgrading](docs/upgrading.md) | You are moving from a version that used a post-deploy hook. | `wb module docs git upgrading` |

## Works with

- [workbench-gpg](https://github.com/GingerGraham/workbench-gpg): creates, backs up and restores the signing key. Without it, a key you pass is used as given. [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md).
- [workbench-ssh](https://github.com/GingerGraham/workbench-ssh): safer SSH defaults, and routing a host to a password-manager agent. [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md).
- [workbench-shell](https://github.com/GingerGraham/workbench-shell): installs direnv, which CLI contexts need. [direnv](https://github.com/GingerGraham/workbench-shell/blob/main/docs/direnv.md).
- [workbench-security](https://github.com/GingerGraham/workbench-security): installs the Bitwarden or 1Password CLI used to restore a key. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md).
- [workbench-devtools](https://github.com/GingerGraham/workbench-devtools): `open-workspace` searches the same `<Context>/<Provider>` tree. [Workspaces](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/workspaces.md).

## Requirements

- `git`.
- `yq` version 4 (mikefarah/yq), for the project commands. `wb tools install yq` installs it. Without it, `wb functions` lists those commands under "available once tooling is installed". They are still defined, and running one prints the specific error.
- `gpg`, to turn on commit signing. Without it, a key is saved and signing stays off, with a warning.
- `direnv`, and the forge CLI you wire (`gh`, `glab`, `gt` or `fj`), for CLI contexts only. `wb tools install direnv` and `wb tools install gh` (or `glab`, `gt`, `fj`) install them.
- `curl` and `tar` for the installers, and `unzip` on macOS for the `gh` fallback.

## Working on this module

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [SECURITY.md](SECURITY.md). Design notes are in [docs/dev/notes.md](docs/dev/notes.md).

