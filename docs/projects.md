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
- The profile file name is the Context and Provider in lower case, joined with `-`, with spaces turned into `-`. Two Contexts that differ only by case share one profile file. Avoid that.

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

Each command creates the folder, writes the profile, records the project in `projects.yml` and rebuilds `project-includes`. In a terminal, `git-add-project` then offers to set up a forge CLI (`gh`, `glab`, `gt` or `fj`) for the project. [CLI contexts](cli-contexts.md) covers that. Answer `n` for now.

Check that both exist:

```sh
git-list-projects
```

```text
CONTEXT   PROVIDER     EMAIL             SIGNING KEY  CLI  SSH KEY
-------   --------     -----             -----------  ---  -------
Personal  GitHub       you@example.com   (none)       -    -
Acme      AzureDevOps  you@acme.example  (none)       -    -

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
git-add-project <context> <provider> <email> [signing-key|ssh] [name] [--no-cli] [--ssh-key <path>]
                [--signing-agent <auto|1password|bitwarden|default|socket>]
```

Adds a project. It creates `<projects base>/<context>/<provider>/`, the profile, the `projects.yml` entry and the `project-includes` line.

- `signing-key` is a GPG key ID or fingerprint, or an SSH public key in quotes. The profile gets the `gpg.format` that matches it. `ssh` instead of a key lists the SSH keys you have (in 1Password, Bitwarden, your SSH agent and `~/.ssh`) and asks which to use; it needs a terminal. [Commit signing](signing.md) explains what happens to the key.
- `--signing-agent` chooses which SSH agent signs with an SSH key. The default, `auto`, finds the agent that holds it. [SSH signing](signing.md#ssh-signing) lists the values.
- `name` sets `user.name` for the project. Leave it out to keep your global name. To give a name without a key, pass an empty key: `git-add-project Acme GitHub you@acme.example "" "Your Name"`.
- `--ssh-key <path>` makes git use one SSH key in this project. See [The per-project SSH key](#the-per-project-ssh-key).
- `--no-cli` skips the question about the forge CLI. The question is only asked when you run the command in a terminal, so scripts never see it.

If the project already exists, nothing changes and the command tells you to use `git-update-project`. If its profile file already exists, the profile is kept as it is and the command warns you, so use `git-update-project` to change a project that is already set up.

```sh
git-add-project Acme GitHub you@acme.example 0xAAAA1111BBBB2222
git-add-project Acme GitHub you@acme.example 0xAAAA1111BBBB2222 "Your Name" --no-cli
git-add-project Acme GitHub you@acme.example --ssh-key "~/.ssh/id_ed25519_acme"
git-add-project Acme GitHub you@acme.example ssh                 # pick an SSH signing key
```

### git-update-project

```sh
git-update-project <context> <provider> [--email <e>] [--signing-key <k|ssh>] [--signing-agent <a>]
                   [--name <n>] [--ssh-key <path|none>] [--cli <gh|glab|gt|fj|none>] [--cli-host <hostname>]
```

Changes one or more fields of an existing project. It updates the profile and `projects.yml` together. If the profile file has gone missing, it is recreated from `projects.yml` first.

```sh
git-update-project Acme GitHub --email you@acme.example --name "Your Name"
git-update-project Acme GitHub --signing-key 0xAAAA1111BBBB2222
git-update-project Acme GitHub --signing-agent auto              # find the SSH key's agent again
git-update-project Acme GitHub --ssh-key none
```

`--signing-agent` on its own changes only which agent signs with the project's SSH key. With `--signing-key` and an SSH key, it applies to the new key; without it, the new key's agent is found with `auto`.

`--cli` and `--cli-host` are explained in [CLI contexts](cli-contexts.md).

### git-remove-project

```sh
git-remove-project <context> <provider>
```

Stops using a project. It asks you to confirm, and the default is no. It then removes the project's profile file, its entry in `projects.yml`, its line in `project-includes`, and its generated `.envrc` and CLI wiring if it has any. It asks separately before deleting the `gh` or `glab` login store, because that holds live credentials.

It never deletes the project folder or the repositories inside it.

The profile file is deleted, so anything you added to it by hand goes too. Copy it first if you want to keep it.

### git-list-projects

```sh
git-list-projects
```

Shows every project, with its email, signing key, CLI wiring and SSH key, and then the projects base.

Columns are as wide as their longest value. When the table is wider than your terminal, each project is printed as a block instead, so long values such as noreply addresses don't wrap into the next column:

```text
personal/github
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

`--status` changes nothing. It shows, for each project, whether its folder, profile and SSH key file exist, the signing format and whether it matches the key, for an SSH key which agent signs and whether it is running, and for CLI contexts whether the config directory, `.envrc` and a stored login exist.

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
