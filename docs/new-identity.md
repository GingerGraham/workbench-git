# Setting up a new employer or client

This page walks through everything you need to do on a machine when you start work for a new employer or client: where the code lives, who you commit as, which key signs, which SSH key you use, and which `gh` or `glab` account is active.

It assumes workbench, `yq`, `gh`, direnv and your password-manager CLI are already installed, and that you have a global identity. Starting from a machine with nothing on it? Read [Getting started with git projects](getting-started.md) first. It covers those steps, then your first project.

## The problem

You have a new client, Acme. Their code is on GitHub, and their Azure DevOps holds the infrastructure. You want:

- every commit under `~/Projects/Acme/` to carry `you@acme.example`, and to be **Verified**;
- Acme's SSH key used for Acme's repositories, and no other key offered to their servers;
- `gh` acting as your Acme account in that folder, and as your personal account everywhere else;
- none of it able to leak into your personal work.

No single workbench command does all of that, because it touches four modules. This page is the route through them. It also says plainly which steps workbench does for you and which you do yourself.

## The pieces

| Piece | Who does it | Where it is explained |
|---|---|---|
| A folder per Context and Provider, with an identity | workbench-git | [Projects](projects.md) |
| A signing key | workbench-gpg, or an existing key | [Commit signing](signing.md) |
| An SSH key, and the choice of agent | **You.** workbench does not generate SSH keys | [Projects](projects.md#the-per-project-ssh-key), [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md) |
| A `gh`, `glab`, `gt` or `fj` login per folder | workbench-git wires it. You log in | [CLI contexts](cli-contexts.md) |
| A password-manager CLI, to back up or restore the key | workbench-security installs it | [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md) |

Needs workbench-git, workbench-gpg and workbench-ssh for the full route. workbench-git works alone with any key you already have.

## Walkthrough

### 1. Choose the names

Pick a **Context** for the client and a **Provider** for each place their code lives. These become folder names, so keep them short and stable. This page uses `Acme`, with providers `GitHub` and `AzureDevOps`.

The folders will be:

```text
~/Projects/Acme/GitHub/
~/Projects/Acme/AzureDevOps/
```

Names may use letters, digits, spaces, `.`, `_` and `-`. See [Names](projects.md#names).

### 2. Get a signing key

You have four choices: three GPG routes and an SSH key. Pick one. [GPG or SSH?](signing.md#gpg-or-ssh) compares the two kinds, and [One key or a key per Context](signing.md#one-key-or-a-key-per-context) explains the trade-off between one key and several.

**A dedicated key for Acme.** Best when Acme controls the identity, or you expect to leave cleanly.

```sh
gpg-create-key                     # name, you@acme.example, expiry; makes [C], [S] and [E]
gpg-revoke <fingerprint>           # make the revocation certificate now, and keep it safe
gpg-export-bitwarden <fingerprint> # back up to Bitwarden (or gpg-export-1password)
gpg-remove-master <fingerprint>    # take the master key off this machine
```

`gpg-create-key` prints these steps, with your key's fingerprint filled in, when it finishes. Removing the master key leaves the signing subkey in place for day-to-day use. [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) explains each one.

**Restore a key you already keep in a password manager.** Use this on a new machine, or when the key already exists.

```sh
gpg-import-bitwarden               # or gpg-import-1password; pick the "GPG Subkeys Only" note
```

Choose the note named `GPG Subkeys Only — …`. It brings back the subkeys only, and the master key stays in the vault. [Password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md) covers installing the CLI, logging in and what is restored.

**Add an Acme address to your existing key.** Best when the key is yours and the address is an alias.

```sh
gpg-import-bitwarden               # pick the "GPG Secret Key" note: it holds the master key
gpg-add-uid <fingerprint>          # add you@acme.example
gpg-export-bitwarden <fingerprint> # back up again
gpg-remove-master <fingerprint>
```

[Adding an email address to a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/lifecycle.md) has the details.

Find the signing subkey for the next step:

```sh
gpg-list-signing-keys you@acme.example
```

**An SSH key in your password manager.** Best when 1Password or Bitwarden already holds your SSH keys. Turn on the app's SSH agent, add or create the key in the app, then:

```sh
git-signing-keys                   # what workbench-git can see, and where
```

In step 4, put `ssh` where the signing key goes and pick the key from the list. [SSH signing](signing.md#ssh-signing) explains how the right agent is found.

### 3. Get an SSH key

Skip this if Acme uses HTTPS remotes only.

Workbench does not generate SSH keys. Make one yourself:

```sh
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_acme -C "you@acme.example"
# or, for a key on a FIDO2 security key:
ssh-keygen -t ed25519-sk -f ~/.ssh/id_ed25519_acme -C "you@acme.example"
```

Then add `~/.ssh/id_ed25519_acme.pub` to your account on each provider: your Acme GitHub account, and Azure DevOps under your user settings.

If you keep your SSH keys in a password manager instead, there is no file to name. Route Acme's hosts to the manager's SSH agent with `ssh-agent-scaffold`, as described in [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md), and leave out `--ssh-key` in the next step.

### 4. Add the projects

```sh
git-add-project Acme GitHub you@acme.example 0xABCD1234EF567890 --ssh-key "~/.ssh/id_ed25519_acme"
git-add-project Acme AzureDevOps you@acme.example 0xABCD1234EF567890 --ssh-key "~/.ssh/id_ed25519_acme"
```

In a terminal, each command asks about a CLI. For GitHub, press Enter to accept `gh`. For Azure DevOps, press Enter to choose none, because there is no forge CLI to wire. The folders are created, and the identity applies inside them straight away.

Check:

```sh
git-list-projects
git-sync-projects --status
```

### 5. Wire the CLI, and log in

```sh
git-add-project-cli Acme GitHub          # only if you declined the question in step 4
cd ~/Projects/Acme/GitHub
gh auth login                            # log in as your Acme account
gh auth status
```

This needs direnv. [CLI contexts](cli-contexts.md) explains what it sets up. You run `gh auth login` yourself, because workbench does not handle your credentials.

### 6. Publish the signing key

Tell GitHub which public key to trust for your Acme commits. First give your Acme `gh` login the permission, from inside the Acme folder:

```sh
cd ~/Projects/Acme/GitHub
gh auth refresh -s write:gpg_key         # a GPG key
gh auth refresh -s admin:ssh_signing_key # an SSH key
```

Then publish the project's key, whichever kind it is:

```sh
git-push-signing-key Acme GitHub
```

It uses the project's `gh` login. A GPG key goes through workbench-gpg's `gpg-push-github`; an SSH key is added as a signing key. With GitLab it uses `glab`. For another provider it prints the key and where to add it. [Publishing the key](signing.md#publishing-the-key) has the details, and [Publishing keys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/publishing.md) covers keyservers for GPG keys.

### 7. Check it end to end

```sh
cd ~/Projects/Acme/GitHub
gh repo clone acme/billing-service
cd billing-service
git config user.email                    # you@acme.example
git config --show-origin user.signingkey # from profiles/acme-github.inc
git commit --allow-empty -m "Check setup"
git log --show-signature -1              # Good signature from "...you@acme.example"
git push
```

The commit on GitHub should show **Verified**. If your remote uses SSH, the push also proves the per-project key works, because git runs the SSH command from the project's profile.

## What workbench did and what you did

Workbench did: the folders, the profiles, the identity and signing settings, the SSH command for git, the `gh` config directory, the `.envrc` and credential helper.

You did: choose the names, create or restore the key, create the SSH key and add it to the provider, run `gh auth login`, and publish the public key.

## Related

- [Getting started with git projects](getting-started.md): the same route from a machine with nothing installed, including the tools.
- [Projects](projects.md), [Commit signing](signing.md), [CLI contexts](cli-contexts.md).
- workbench-gpg, [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) and [Backing up and restoring](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md).
- workbench-ssh, [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md).
- workbench-security, [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md): installing the Bitwarden or 1Password CLI.
