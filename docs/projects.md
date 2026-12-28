# Projects: one identity per Context and Provider

This page explains how workbench-git picks your name, email, signing key and SSH key from the folder you are working in, and every command that manages that.

## The problem

You work for two clients and for yourself from one laptop. All three use GitHub, or one uses Azure DevOps. Git has one global `user.email`, so a commit made in the wrong repository goes out under the wrong address, and it may be signed with the wrong key.

The usual fix is to set `user.email` in each repository. That is easy to forget, and the first mistake is already in the history.

workbench-git takes the decision out of the repository. Where a repository lives on disk decides who you are in it.

## How it works

Four terms:

- **Projects base**: the folder that holds all your work. The default is `~/Projects`.
- **Context**: who the work is for. For example `Personal` or `Acme`.
- **Provider**: where the code is hosted. For example `GitHub` or `AzureDevOps`.
- **Project**: one Context and Provider pair, plus the identity that goes with it: an email, and optionally a name, a signing key and an SSH key.

Every project has a folder, and your repositories go inside it:

```text
~/Projects/
├── Personal/
│   └── GitHub/
│       └── my-notes/
└── Acme/
    ├── GitHub/
    │   └── billing-service/
    └── AzureDevOps/
        └── infrastructure/
```

When you add a project, workbench-git writes a **profile**. That is a small git config file with the identity for that folder. It lives in `~/.config/git/profiles/` and is named after the project, for example `acme-github.inc`:

```ini
[user]
	email = you@acme.example
	signingkey = 0xAAAA1111BBBB2222
[gpg]
	format = openpgp
[commit]
	gpgsign = true
[tag]
	gpgsign = true
```

It also writes a line for the project into `~/.config/git/project-includes`. That line uses git's `includeIf`. This is a git feature that reads an extra config file only when a condition is true. Here the condition is `gitdir:`, which is true when the repository is inside a given folder:

```ini
[includeIf "gitdir:/home/you/Projects/Acme/GitHub/"]
    path = ~/.config/git/profiles/acme-github.inc
```

Your `~/.gitconfig` includes `project-includes` at the end, so a profile is read after your global settings and wins over them. Inside `~/Projects/Acme/GitHub/`, git uses `you@acme.example`. Anywhere else, it uses your global identity.

The result is that a repository only needs to be in the right folder. There is nothing to configure in it, and no way to commit with the wrong email by forgetting a step.

Two things to know:

- Only repositories **inside** a project folder are affected. A repository you clone somewhere else uses your global identity.
- The profile file name is the Context and Provider in lower case, joined with `-`, with spaces turned into `-`. Two projects whose names differ only by case, or by a space against a `-`, would share one profile file, so `git-add-project` refuses the second.

## Walkthrough

You need `yq` version 4 (the mikefarah one) for the project commands. If you don't have it:

```sh
wb tools install yq
```

Set a global identity first if you haven't. It is used everywhere outside your projects:

```sh
git-setup-identity
```

Add two projects:

```sh
git-add-project Personal GitHub you@example.com
git-add-project Acme AzureDevOps you@acme.example
```

Or run `git-add-project` with no arguments and answer the questions.

Each command creates the folder, writes the profile, records the project in `projects.yml` and rebuilds `project-includes`. It also writes the project's `.envrc`, which tells other modules which Context you are in; see [the `.envrc` in CLI contexts](cli-contexts.md#use-workbench-context). In a terminal, `git-add-project` then offers to set up a forge CLI (`gh`, `glab`, `gt` or `fj`) for the project. [CLI contexts](cli-contexts.md) covers that. Answer `n` for now.

Check that both exist:

```sh
git-list-projects
```

```text
CONTEXT   PROVIDER     NAME      EMAIL             SIGNING KEY  CLI  SSH KEY
-------   --------     ----      -----             -----------  ---  -------
Personal  GitHub       (global)  you@example.com   (none)       -    -
Acme      AzureDevOps  (global)  you@acme.example  (none)       -    -

Projects base: ~/Projects
```

Now prove it. Create a repository inside the Acme folder and another outside any project:

```sh
cd ~/Projects/Acme/AzureDevOps
git init infrastructure && cd infrastructure
git config user.email          # you@acme.example
git config --show-origin user.email
# file:/home/you/.config/git/profiles/acme-azuredevops.inc	you@acme.example

cd /tmp && git init scratch && cd scratch
git config user.email          # your global email
```

The `--show-origin` line shows which file supplied the value. It is the quickest way to find out why git is using an identity.

In practice you clone straight into the folder:

```sh
cd ~/Projects/Acme/AzureDevOps
git clone <url>
```

## Commands

All of these need `yq` version 4, except `git-projects-base` when no project has been added yet. Without it, each one stops with a message that says what is missing. `wb functions` lists them as available once `yq` is installed.

### Names

A Context and a Provider become part of a folder name, a profile file name and a pattern in `project-includes`. They may use only letters, digits, spaces, `.`, `_` and `-`, and must not start with `-` or `.`. `git-add-project` refuses anything else before it creates anything.

The projects base may contain spaces. It may not contain control characters, quotes, backslashes, or any of `*`, `?`, `[` and `]`, because git would read those in a `gitdir:` pattern as wildcards.

### git-add-project

```sh
git-add-project [<context> <provider> <email> [<signing-key>|ssh|gpg] [<name>]]
                [--email <e>] [--name <n>] [--signing-key <k|ssh|gpg>]
                [--ssh-key <path>] [--signing-agent <auto|1password|bitwarden|default|socket>] [--no-cli]
```

Adds a project. It creates `<projects base>/<context>/<provider>/`, the profile, the `projects.yml` entry and the `project-includes` line.

The simplest way is to run it with no arguments. It asks for each field in turn, suggests values where it can (the email and name another project in the same Context uses, your global email), shows what it will create, and asks you to confirm. `q` at any question gives up without changing anything.

If you give some of the fields, it asks only for the ones that are missing or wrong. If no name would apply in the project, because you didn't give one and have no global `user.name`, it asks for one: git can't commit without a name.

With no terminal, as in a script, it never asks. A missing or invalid field stops it, with a message for each problem. A missing name is only a warning, because you may set a global one later.

- `email` must look like an email. A GPG key ID in its place, usually because the email was left out, is refused with a message saying so.
- `signing-key` is a GPG key ID or fingerprint, or an SSH public key in quotes. The profile gets the `gpg.format` that matches it. `ssh` instead of a key lists the SSH keys you have (in 1Password, Bitwarden, your SSH agent and `~/.ssh`) and asks which to use. `gpg` lists the GPG signing keys in your keyring; it needs workbench-gpg. Both need a terminal. If a GPG key has no user ID with the project's email, you are warned, because GitHub and GitLab would show its commits as Unverified. [Commit signing](signing.md) explains what happens to the key.
- `--signing-agent` chooses which SSH agent signs with an SSH key. The default, `auto`, finds the agent that holds it. [SSH signing](signing.md#ssh-signing) lists the values.
- `name` sets `user.name` for the project. Leave it out to use your global name.
- `--email`, `--name` and `--signing-key` are the same as the positional arguments, and save you counting positions: `git-add-project Acme GitHub --email you@acme.example --name "Your Name"`. Give each field one way only.
- `--ssh-key <path>` makes git use one SSH key in this project. See [The per-project SSH key](#the-per-project-ssh-key).
- `--no-cli` skips the question about the forge CLI. The question is only asked when you run the command in a terminal, so scripts never see it.
- `-h` or `--help` shows the usage.

If the project already exists, nothing changes and the command tells you to use `git-update-project`. Two projects whose names differ only in case, or in a space against a `-`, would share a profile file, so the second is refused. If a profile file for the project is already there, it is kept, and the command tells you which of its values differ from what you gave.

```sh
git-add-project                                                  # asks for everything
git-add-project Acme GitHub                                      # asks for the email
git-add-project Acme GitHub you@acme.example gpg                 # pick a GPG signing key
git-add-project Acme GitHub you@acme.example ssh                 # pick an SSH signing key
git-add-project Acme GitHub --email you@acme.example --name "Your Name" --no-cli
git-add-project Acme GitHub you@acme.example --ssh-key "~/.ssh/id_ed25519_acme"
```

### git-update-project

```sh
git-update-project [<context> <provider>] [--email <e>] [--signing-key <k|ssh|gpg>] [--signing-agent <a>]
                   [--name <n>] [--ssh-key <path|none>] [--cli <gh|glab|gt|fj|none>] [--cli-host <hostname>] [-h]
```

Changes one or more fields of an existing project. It updates the profile and `projects.yml` together. If the profile file has gone missing, it is recreated from `projects.yml` first, with its name.

Run it with no arguments to pick the project from a list, or with only the Context and Provider to choose what to change from a menu; both need a terminal. `--email` and `--name` are checked the same way as in `git-add-project`. A new GPG key is checked against the project's email.

```sh
git-update-project Acme GitHub --email you@acme.example --name "Your Name"
git-update-project Acme GitHub --signing-key 0xAAAA1111BBBB2222
git-update-project Acme GitHub --signing-agent auto              # find the SSH key's agent again
git-update-project Acme GitHub --ssh-key none
```

`--signing-agent` on its own changes only which agent signs with the project's SSH key. With `--signing-key` and an SSH key, it applies to the new key; without it, the new key's agent is found with `auto`.

`--cli` and `--cli-host` are explained in [CLI contexts](cli-contexts.md).

### git-edit-project

```sh
git-edit-project [<context> <provider>]
```

Opens your own git settings for one project, for how git should behave there, such as `pull.rebase`, a commit template or a hooks path. They apply only inside the project, and win over your global settings and the project's profile.

| Command | Changes | Stored in |
|---|---|---|
| `git-update-project` | Who you are: email, name, keys, login | `projects.yml` and the project's profile |
| `git-edit-project` | How git behaves | `~/.config/git/project-settings/<context>-<provider>.inc`, yours |

```sh
git-edit-project                    # the project you're in, otherwise a list to pick from
git-edit-project Personal GitHub    # a named project
```

- The file is created the first time, with commented examples. workbench-git doesn't write to it again, except to put back your previous version when you ask.
- It opens in `VISUAL`, then `EDITOR`, then `nano`, `vim` or `vi`. An editor that opens in its own window must be told to wait, for example `export EDITOR="code --wait"`. Quote a program path that has spaces inside the value: `export EDITOR='"/path/with spaces/editor" --wait'`.
- A syntax error in the file stops every git command in the project, so the file is checked when the editor closes. You can edit it again or go back to the previous version.
- Setting an email, name, key or login there gets a warning. Those values win over the project's own: `git-sync-projects --status` lists them as `overridden`, `git-list-projects` marks them with `(*)`, and `git-update-project` tells you when a change has no effect because of one.
- It needs a terminal.

### git-remove-project

```sh
git-remove-project [<context> <provider>]
```

Stops using a project. With no arguments, in a terminal, it lists your projects to pick from. It asks you to confirm, and the default is no. It then removes the project's profile file, its entry in `projects.yml`, its line in `project-includes`, and its generated `.envrc` and CLI wiring if it has any. It asks separately before deleting the `gh` or `glab` login store, because that holds live credentials.

It never deletes the project folder or the repositories inside it.

The profile file is deleted, so anything you added to it by hand goes too. Keep your own settings with [git-edit-project](#git-edit-project) instead: that file stays, and applies again if you add the project again.

### git-list-projects

```sh
git-list-projects
```

Shows every project, with its name, email, signing key, CLI wiring and SSH key, and then the projects base. The name is the project's own `user.name`, `(global)` when the project uses your global name, or `✗ none` when no name applies and git would refuse to commit.

Columns are as wide as their longest value. When the table is wider than your terminal, each project is printed as a block instead, so long values such as noreply addresses don't wrap into the next column:

```text
personal/github
  name         (global)
  email        12345678+you@users.noreply.github.com
  signing key  0123456789ABCDEF
  cli          gh
  ssh key      -
```

Piped or redirected output (`git-list-projects | grep acme`) is always the table, one project per line. If your workbench core is out of date, the table is still aligned, but it never switches to blocks. `wb update` brings it up to date.

### git-sync-projects

```sh
git-sync-projects [--status]
```

Makes the disk match `projects.yml`. Use it after you edit `projects.yml` by hand, move to a new machine with the same file, or fix a project that was left out because of a bad name.

Without options, it creates any project folder and profile that is missing, rewires CLI contexts (including each credential helper), and rebuilds `project-includes` and the generated `.envrc` files. It does not rewrite the identity in a profile that already exists, and it never moves your repositories. It changes two things in an existing profile: it adds a `gpg.format` matching its signing key, when the profile has a key and no format; and for an SSH key with a recorded `signing_agent`, it rewrites the signer lines from that record, without asking any agent. Last, it puts the project block back at the end of `~/.gitconfig` if anything was appended after it.

`--status` changes nothing. It shows, for each project, whether its folder, profile and SSH key file exist, the signing format and whether it matches the key, for an SSH key which agent signs and whether it is running, and for CLI contexts whether the config directory, `.envrc` and a stored login exist. It flags a project where no name applies, because git refuses to commit there.

### git-projects-base

```sh
git-projects-base
```

Prints the projects base as a full path. Before your first project exists, it prints `~/Projects` in full.

## Editing projects.yml by hand

`~/.config/git/projects.yml` is the record of your projects. It is created by the first `git-add-project` and never overwritten after that. The commands above keep it and the profiles in step. You can also edit it yourself:

```yaml
projects_base: ~/Projects
projects:
  - context: Personal
    provider: GitHub
    email: you@example.com
  - context: Acme
    provider: GitHub
    email: you@acme.example
    name: Your Name
    signing_key: 0xAAAA1111BBBB2222
    ssh_key: ~/.ssh/id_ed25519_acme
  - context: Corp
    provider: GitLab
    email: you@corp.example
    signing_key: ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... Corp signing
    signing_agent: bitwarden
    cli: gh
    cli_host: github.acme.example
```

`signing_agent` records which SSH agent signs with an SSH `signing_key`: `1password`, `bitwarden`, `default`, or a socket path. The commands fill it in. If you add an SSH key by hand, leave it out and run `git-update-project <context> <provider> --signing-agent auto` after the sync.

After an edit, run `git-sync-projects` to apply it. A change to an email, name or key in `projects.yml` does not rewrite a profile that exists, so use `git-update-project` for those. Edit `projects.yml` to add projects, to change `projects_base`, or to record a project you made on another machine.

If you break the name rules in the file:

- A project with a bad `context` or `provider` is left out of `project-includes` with a warning, and `git-sync-projects` creates no folder or profile for it. Every other project is unaffected.
- A bad `projects_base` stops `git-sync-projects` and leaves `project-includes` as it was, because the projects base is part of every pattern.

Fix the value and run `git-sync-projects` again.

If you change `projects_base`, your existing folders and repositories stay where they are. Move them yourself, and then run `git-sync-projects`.

## Settings for this machine only

`~/.config/git/profiles/local.inc` is a file for settings that belong to this machine, such as a credential helper or a setting you are trying out. workbench-git never creates or changes it. Git ignores it until you create it.

It is read after your `~/.gitconfig`, so it overrides your global settings. It is read just before the project profiles. A setting that a project profile also sets, such as `user.email`, still comes from the profile inside that project.

For settings that belong to one project, use [git-edit-project](#git-edit-project).

## The per-project SSH key

If your remotes use SSH, a project can name its own private key, so that git uses the right key for each Context:

```sh
git-add-project Acme GitHub you@acme.example --ssh-key "~/.ssh/id_ed25519_acme"
git-update-project Acme GitHub --ssh-key "~/.ssh/id_ed25519_acme"
git-update-project Acme GitHub --ssh-key none      # remove it
```

The path is written to the profile as:

```ini
[core]
	sshCommand = ssh -i '/home/you/.ssh/id_ed25519_acme' -o IdentitiesOnly=yes
```

- **`IdentitiesOnly=yes`** tells ssh to offer only that key. Without it, ssh also offers every key in your running SSH agent first, and a forge can accept one of those and sign you in as the wrong account.
- The path must be absolute or start with `~/`, and the file must be readable when you set it. Quote a leading `~/`, as above, so your shell does not expand it first. The path is stored as you typed it.
- A path containing a quote, backtick, `$`, backslash or control character is refused, because git runs the command through a shell.
- A `.pub` file is accepted with a warning. ssh can use a public key file only to pick a key that is already loaded in an SSH agent.
- It applies to `git` only. A plain `ssh` command in the same folder is not affected, and neither is the `gh`, `glab`, `gt` or `fj` login.
- `git-list-projects` shows the key in its `SSH KEY` column. `git-sync-projects --status` marks a key file that has gone missing, and `git-sync-projects` writes the key into a profile it has to recreate.

workbench does not create SSH keys. Use `ssh-keygen -t ed25519`, or `-t ed25519-sk` for a FIDO2 security key, and add the public half to the provider yourself. [Setting up a new employer or client](new-identity.md) shows the order.

A per-project key is one way to keep identities apart. The other is to send hosts to different SSH agents, which suits keys held in a password manager. [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md) explains both and when to use which.

## Files and undoing it

| File | Who owns it | Notes |
|---|---|---|
| `~/.config/git/projects.yml` | You, and the commands above | Created by the first `git-add-project`. Never overwritten. |
| `~/.config/git/project-includes` | workbench-git | Rebuilt on every change. Don't edit it. Missing until the first project. |
| `~/.config/git/profiles/<context>-<provider>.inc` | workbench-git creates it, you may edit it | Not overwritten by `git-add-project` or `git-sync-projects`. `git-sync-projects` adds a missing `gpg.format` and rewrites an SSH key's signer lines. Deleted by `git-remove-project`. |
| `~/.config/git/profiles/local.inc` | You | Optional. Never touched. |
| `~/.config/git/project-settings/<context>-<provider>.inc` | You | Optional. Created by `git-edit-project`. Kept by `git-remove-project`. |
| `~/.config/git/allowed_signers` | workbench-git | The SSH signing keys of your projects, for `git log --show-signature`. Rebuilt on every change; edits are lost. Removed when no project signs with an SSH key. A file you already had there is left alone, with a warning. |
| `<projects base>/<context>/<provider>/` | You | Created empty. Never deleted. |

To stop using one project, run `git-remove-project`. To stop using workbench-git's project identities altogether, remove the module with `wb remove git`. Your `~/.gitconfig` stays yours: workbench-git adds two marked blocks to it, and [Your config files](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/config-files.md) explains how to put it back as it was.

## Related

- [Commit signing](signing.md): the signing key a project can carry.
- [CLI contexts](cli-contexts.md): `gh`, `glab`, `gt` and `fj` logins that follow the folder.
- [Getting started with git projects](getting-started.md): from a machine with nothing installed to your first signed commit.
- [Setting up a new employer or client](new-identity.md): a new project from start to finish, across modules.
- [Reference](reference.md): every function, alias and file.
- workbench-gpg, [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md): a dedicated signing key for a Context, or one key with an extra email address.
- workbench-ssh, [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md): per-project key or routing a host to a password-manager agent.
- workbench-devtools, [Workspaces](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/workspaces.md): `open-workspace` searches this same `<Context>/<Provider>` tree.
