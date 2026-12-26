# Getting started with git projects

This page takes you from a machine with nothing installed to a cloned repository where every commit carries the right email, is signed, uses the right SSH key, and where `gh` acts as the right account. It covers every step, including the tools and the optional extras that [Setting up a new employer or client](new-identity.md) assumes are already in place.

Do this once per machine. If workbench is already installed, start at the first step you have not done. For each further employer or client on the same machine, you only repeat [steps 7 to 12](#7-get-a-signing-key).

## What you end up with

```text
~/Projects/
└── Acme/
    └── GitHub/              ← commits here use you@acme.example, signed, Acme's SSH key, Acme's gh login
        └── billing-service/
```

Outside `~/Projects/Acme/GitHub/`, git uses your global identity and `gh` uses your default login. Nothing leaks between the two.

This page uses `Acme` as the client, `GitHub` as the provider and `you@acme.example` as the email. Use your own.

## Before you start

You need:

- Linux, macOS or WSL2, with bash or zsh. The commands below are the same everywhere; only the package names the installers pick differ.
- An account on the provider (GitHub here) for this Context.
- Your password manager login, if you will back up a new key or restore an existing one.

Decide three things now, because later steps depend on them:

| Decision | Choices | Where it matters |
|---|---|---|
| Context and Provider names | Short and stable. They become folder names. Letters, digits, spaces, `.`, `_` and `-` only. | Step 9 |
| Signing key | A **new** key, or **restore** one you already keep in Bitwarden or 1Password. | Step 7 |
| SSH key | A key **file** you create, or a key held in your password manager's **SSH agent**. Or neither, if you use HTTPS remotes only. | Step 8 |

## The modules involved

| Module | In the `workstation` bundle | What it gives you here |
|---|---|---|
| git | Yes | Projects, identities, CLI contexts; installers for `gh`, `glab`, `gt`, `fj`, `yq` |
| gpg | Yes | Key creation, backup, restore and publishing; the `pinentry` installer |
| ssh | Yes | SSH defaults and password-manager agent routing |
| shell | Yes | direnv and its installer |
| distro | Yes | OS update commands. Not used on this page. |
| devtools | No, optional | The `nvm` installer |
| security | No, optional | The Bitwarden and 1Password installers |
| desktop | No, optional | The `flatpak` installer, for the Bitwarden Flatpak |

## 1. Install workbench with the workstation bundle

```sh
curl -fsSL https://raw.githubusercontent.com/GingerGraham/workbench-core/main/bootstrap.sh | bash -s -- --bundle workstation
```

To read the installer before running it:

```sh
curl -fsSLO https://raw.githubusercontent.com/GingerGraham/workbench-core/main/bootstrap.sh
less bootstrap.sh
bash bootstrap.sh --bundle workstation
```

What to expect:

- **Missing base tools.** If `git`, `awk`, `column`, `ssh-keygen` or similar are missing, the installer lists them with the exact package command and asks `Install them now? [y/N]`. Answer `y`.
- **Existing config.** On a machine that already has a `~/.gitconfig`, `~/.ssh/config` or similar, it asks what to do. Press Enter to keep yours: workbench adds a small marked block, and your own settings still win. Answer `u` to use workbench's; yours are backed up first and your git identity and ssh hosts are carried over. On a fresh machine nothing is asked.
- **Shared office IP.** If the install fails on GitHub's API rate limit, export `WORKBENCH_GITHUB_TOKEN` with a read-only token and run it again. See [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md#behind-a-shared-ip-address).

When it finishes, open a new terminal, or run the `source` line it prints. Then check:

```sh
wb status
```

You should see `core`, `git`, `gpg`, `ssh`, `shell` and `distro`.

Already have workbench? Add the bundle with `wb install --bundle workstation`.

## 2. Add the optional modules

Skip this step if you need neither nvm nor a password manager.

```sh
wb add devtools        # for nvm
wb add security        # for the Bitwarden or 1Password apps and CLIs
wb add desktop         # only for the Bitwarden Flatpak, which needs flatpak
```

`wb add` takes several names at once: `wb add devtools security`.

## 3. Install the tools

Workbench installs tools only when you ask. See what your modules can install, and what is already there:

```sh
wb tools list --status
```

Install the ones this flow needs:

```sh
wb tools install yq direnv gh
```

| Tool | Module | Needed for | Required? |
|---|---|---|---|
| `yq` (mikefarah, v4) | git | Every `git-*-project` command | **Yes.** The project commands stop without it. |
| `direnv` | shell | Switching the `gh` login by folder | **Yes**, if you want a CLI login per Context (step 10). |
| `gh` | git | GitHub CLI login, HTTPS credential helper, publishing your key | Yes for GitHub. Use `glab` for GitLab, `gt` for Gitea, `fj` for Forgejo and Codeberg. |
| `pinentry` | gpg | The passphrase prompt for GPG | Only if missing. `gpg-create-key` notices and offers to install it. Common on WSL and minimal images. |
| `lazygit`, `hunk` | git | A terminal git UI, and a diff viewer | Optional. |

`git` itself was installed or checked in step 1. `gpg` comes with Fedora and most desktop distros; on a minimal image install `gnupg2` (or `gnupg`) with your package manager.

**Open a new terminal after installing direnv.** The direnv hook is added when a shell starts.

Check:

```sh
yq --version              # yq (https://github.com/mikefarah/yq/) version v4.x
direnv version
gh --version
```

## 4. Optional: install nvm

Do this **before** installing the Bitwarden CLI on Linux. `bw-cli` installs through npm, and with nvm in place it uses nvm's Node rather than pulling in a system Node.

```sh
wb tools install nvm
```

This installs nvm and, if you have no nvm-managed Node yet, the current LTS release as your default. Two things to know:

- nvm's own install script is not checked against a published digest. That is nvm's distribution method, not a workbench one.
- nvm's installer adds lines to your shell profile.

If Node fails to start on a minimal image (for example Fedora on WSL, missing `libatomic`), the installer detects it and installs the missing library package. Run `wb tools upgrade nvm` to repair a host where this already happened.

workbench-devtools loads nvm lazily, and puts your default Node's `bin` folder on `PATH` at shell start, so global npm tools such as `bw` work in a new terminal without running `nvm` first. Open a new terminal after installing. [Languages](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/languages.md#node-and-nvm) has the details.

## 5. Optional: install your password manager

You need the **command-line tool** to back up or restore a GPG key. You need the **desktop app** only if it will be your SSH agent (step 8).

### Bitwarden

```sh
wb tools install bw-cli
bw login
export BW_SESSION="$(bw unlock --raw)"
```

`BW_SESSION` is not saved anywhere. Run the `export` line again in each new shell where you need it.

For the desktop app:

```sh
wb tools install bitwarden
```

On Linux a new install uses Flathub when `flatpak` and the Flathub remote are already set up, and Bitwarden's own checked package otherwise. To get the Flatpak, set up flatpak first with `wb tools install flatpak` (workbench-desktop). For the Flatpak, the installer also adds the polkit policy that biometric unlock needs, which asks for your password once. Then turn on **Settings → Security → Unlock with system authentication** in the app.

To force a source, set `WORKBENCH_BITWARDEN_SOURCE=native` or `flatpak` in `settings.sh` (`wb settings edit`).

### 1Password

```sh
wb tools install 1password op-cli
```

Open 1Password, then **Settings → Developer**, and turn on **Integrate with 1Password CLI**. To sign commits with an SSH key held in 1Password (step 7, route C), also turn on **Use the SSH agent** on the same page. Then:

```sh
op signin
op vault list
```

You don't need 1Password's own commit signing setup for workbench projects: route C in step 7 sets signing up per project. If you turn it on anyway (an SSH key's **Configure Commit Signing → Edit Automatically**), it appends signing settings to the end of `~/.gitconfig`. Your projects keep their own key, because each project's profile sets its key and `gpg.format`, but the profile block has to stay last in the file. Run this after 1Password edits `~/.gitconfig`:

```sh
wb files settle git
```

[If 1Password, or anything else, edits ~/.gitconfig](signing.md#if-1password-or-anything-else-edits-gitconfig) explains why.

### Check

```sh
wb tools list --status      # bw-cli / op-cli show as installed
```

[Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md) covers every install route and what each one verifies.

## 6. Set your global git identity

This is the identity git uses **outside** your projects.

```sh
git-setup-identity
```

It asks for your name, a default email, and optionally an editor, diff and merge tool, and a default signing key. Pressing Enter keeps the value shown in brackets. It is safe to run again.

If 1Password already signs your commits, the signing key in brackets is its SSH key. Press Enter to keep it: workbench-git sees it is an SSH key and leaves it as it is.

## 7. Get a signing key

A project signs with either a GPG key or an SSH key. Both get the **Verified** badge. Choose one route:

| Route | Key | Choose it when |
|---|---|---|
| A | A new GPG key | You want keys that expire and can be revoked per client, or a client asks for GPG |
| B | A GPG key you already keep in Bitwarden or 1Password | You have one |
| C | An SSH key held in 1Password or Bitwarden | Your password manager already holds your SSH keys, or you'd rather not manage GPG at all |

[GPG or SSH?](signing.md#gpg-or-ssh) compares them, and [One key or a key per Context](signing.md#one-key-or-a-key-per-context) covers how many keys to have. Teams on 1Password usually choose route C.

### Route A: a new key

Have your passphrase ready first, ideally generated in your password manager. The passphrase prompt cannot be cancelled cleanly once it opens.

```sh
gpg-create-key                         # name, you@acme.example, expiry; makes [C], [S] and [E]
```

It prints the next steps with your fingerprint filled in. Do them in this order, before you use the key anywhere:

```sh
gpg-add-uid <fingerprint>              # optional: add a GitHub noreply or alias address
gpg-revoke <fingerprint>               # the revocation certificate, while you hold the key
export BW_SESSION="$(bw unlock --raw)" # Bitwarden only
gpg-export-bitwarden <fingerprint>     # or: gpg-export-1password <fingerprint>
gpg-remove-master <fingerprint>        # take the master key off this machine
```

After `gpg-remove-master`, the key shows as `sec#` in `gpg --list-secret-keys`. The signing subkey stays, and it is all you need day to day. Without a password manager, use `gpg-export-master` and `gpg-export` to write files instead, and store them offline. [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) explains each step.

### Route B: restore an existing key

Import the **subkeys only** item. The master key stays in the vault.

```sh
export BW_SESSION="$(bw unlock --raw)"
gpg-import-bitwarden                   # pick the "GPG Subkeys Only — …" item
# or
gpg-import-1password                   # pick the "GPG Subkeys Only — …" item

gpg-trust <fingerprint>                # ultimate trust on your own key
```

[Password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md) in workbench-gpg covers the item names and a file-based route.

### Find the signing subkey

Routes A and B end here:

```sh
gpg-list-signing-keys you@acme.example
```

It prints the long ID of the `[S]` subkey, such as `ABCD1234EF567890`, and the `git-add-project` line to use it with. The examples on this page write it as `0xABCD1234EF567890`. git and gpg accept both forms.

If you pass the master fingerprint to `git-add-project` by mistake, it resolves it to the signing subkey for you. `gpg-push-github` in step 11 does not: it accepts only the subkey's long ID.

### macOS: let gpg ask for the passphrase outside a terminal

Routes A and B only. gpg asks for your passphrase through pinentry. Homebrew's default pinentry draws in the terminal, so a commit from an IDE, a GUI client or a script fails with `Inappropriate ioctl for device`. On macOS, use `pinentry-mac` instead:

```sh
wb tools install pinentry              # offers to set pinentry-mac for gpg-agent; answer Y
gpg-test-sign <signing-subkey-id>      # a macOS dialog asks for the passphrase
```

Tick **Save in Keychain** in the dialog and gpg won't ask again on this Mac. That also means any program running as you can sign without asking, so leave it unticked if you'd rather be asked each time the agent's cache runs out.

If you said no to the offer, run `gpg-agent-pinentry "$(command -v pinentry-mac)"` later. On a Linux desktop the same applies to signing from an IDE: see [Signing from an IDE or GUI client](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/troubleshooting.md#signing-from-an-ide-or-gui-client).

### Route C: an SSH key in your password manager

Turn on the app's SSH agent: in 1Password, **Settings → Developer → Use the SSH agent** (step 5); in Bitwarden's desktop app, **Settings → Enable SSH agent**. Create or import the key in the app if it isn't there yet. Then list what workbench-git can see:

```sh
git-signing-keys
```

Each key shows where it was found (1Password, Bitwarden, the agent `SSH_AUTH_SOCK` points at, or a file in `~/.ssh`) and its full text. You pick it in step 9. There is no passphrase to set up and no pinentry: the password manager asks instead.

## 8. Get an SSH key

Skip this if the provider is HTTPS only for you. With HTTPS, `gh`'s credential helper handles `git push` in step 10.

Workbench does not create SSH keys. Choose one route.

### Route A: a key file

```sh
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_acme -C "you@acme.example"
# or, on a FIDO2 security key:
ssh-keygen -t ed25519-sk -f ~/.ssh/id_ed25519_acme -C "you@acme.example"
```

Add `~/.ssh/id_ed25519_acme.pub` to your Acme account on the provider (GitHub: **Settings → SSH and GPG keys → New SSH key**). Check it:

```sh
ssh -i ~/.ssh/id_ed25519_acme -o IdentitiesOnly=yes -T git@github.com
# Hi acme-you! You've successfully authenticated...
```

The name after `Hi` must be your Acme account. If it is another account, the key is registered to the wrong one.

### Route B: a password-manager SSH agent

```sh
ssh-agent-scaffold                     # creates ~/.ssh/config.d/01-agent.conf, all comments
```

Edit that file to send the provider's host to your Bitwarden or 1Password agent, add the public key to the provider, and leave out `--ssh-key` in step 9. [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md) explains the file and when to use each route.

## 9. Add the project

```sh
git-add-project Acme GitHub you@acme.example 0xABCD1234EF567890 --ssh-key "~/.ssh/id_ed25519_acme"
```

- You can also run `git-add-project` with no arguments and answer the questions instead. It suggests your email and name, shows what it will create, and asks you to confirm.
- With route C, put `ssh` where the signing key goes: `git-add-project Acme GitHub you@acme.example ssh --ssh-key ...`. It shows the list from `git-signing-keys` and asks which key to use. It then finds which agent holds the key and prints it, for example `Signing through Bitwarden`.
- Quote `~/` in `--ssh-key` so your shell does not expand it.
- Add a display name after the key if it differs from your global one: `... 0xABCD1234EF567890 "Your Name" --ssh-key ...`.
- In a terminal it asks `Configure the gh CLI for Acme/GitHub? [Y/n]`. Press Enter, then Enter again for the default host, unless the provider is self-hosted (GitHub Enterprise, your own GitLab).

It creates `~/Projects/Acme/GitHub/`, the profile `~/.config/git/profiles/acme-github.inc`, the entry in `~/.config/git/projects.yml`, and, with `gh`, the `.envrc` and credential helper. The identity applies inside the folder straight away.

Check:

```sh
git-list-projects
git-sync-projects --status
```

`--status` shows whether the folder, profile, SSH key file, `gh` config directory and `.envrc` exist, and whether a login is stored yet. The login comes next.

## 10. Log in to the CLI inside the project

Log in **from inside the folder**, so the login is stored in Acme's config directory and not your default one:

```sh
cd ~/Projects/Acme/GitHub
echo "$GH_CONFIG_DIR"                  # /home/you/.config/git/gh/acme
gh auth login                          # log in as your Acme account
gh auth status
```

If `GH_CONFIG_DIR` is empty, direnv is not active in this shell. workbench-git hooks direnv when a shell starts and you already have a CLI context, so the terminal you ran `git-add-project` in doesn't have it yet. Open a new terminal and `cd` in again.

git over HTTPS doesn't depend on direnv: the project's credential helper names the Context's `gh` config directory itself, so a push from an IDE uses the Acme login too.

When `gh auth login` asks for a protocol, pick the one your remotes will use. It can also upload your SSH public key for you, which replaces the manual upload in step 8.

Check the separation:

```sh
cd ~ && gh auth status                 # your default login, or none
```

## 11. Publish the signing key

Commits show **Verified** only once the provider has your public key as a signing key. `gh`'s default login can't add one, so give it the permission first. Run this inside the project folder, so it changes your Acme login:

```sh
cd ~/Projects/Acme/GitHub
gh auth refresh -s write:gpg_key               # routes A and B
gh auth refresh -s admin:ssh_signing_key       # route C
```

Then, from anywhere:

```sh
git-push-signing-key Acme GitHub
```

It uses the project's `gh` login and the project's key, whichever kind it is. An SSH key is added as a **signing** key; GitHub keeps those apart from the keys you push with, so a key you push with is added again. A GPG key goes through workbench-gpg's `gpg-push-github`, which prints the account name and asks for a title. With GitLab it uses `glab` the same way. For other providers it prints the key and where to paste it. [Publishing the key](signing.md#publishing-the-key) has the details, and [Publishing keys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/publishing.md) covers keyservers for GPG keys.

## 12. Clone and prove it

```sh
cd ~/Projects/Acme/GitHub
gh repo clone acme/billing-service     # or: git clone <url>
cd billing-service

git config user.email                  # you@acme.example
git config --show-origin user.signingkey
# file:/home/you/.config/git/profiles/acme-github.inc   0xABCD1234EF567890

git-test-sign                          # signs a test message the way a commit here would
git commit --allow-empty -m "Check setup"
git log --show-signature -1            # GPG: Good signature from "... <you@acme.example>"
                                       # SSH: Good "git" signature for you@acme.example
git push
```

With route C the password manager's app asks to unlock, or to approve the signature, depending on its settings. Run `git-test-sign` once from your IDE's terminal or a commit from the IDE too, to see that it works there as well.

On GitHub the commit shows **Verified**. With an SSH remote, a successful push also proves the per-project key, because git uses the SSH command from the project's profile.

Always clone into the project folder. A repository cloned anywhere else uses your global identity.

## Adding the next employer or client

The machine is set up. For each new Context, repeat:

1. Step 7: a new key, an extra UID on an existing one, or an SSH key from your password manager.
2. Step 8: an SSH key or an agent route.
3. Step 9: `git-add-project`.
4. Steps 10 to 12: log in inside the folder, publish the key, clone and check.

[Setting up a new employer or client](new-identity.md) is that loop on its own, including a client with two providers.

## The whole flow in one block

For reference once you have read the steps above. Lines marked *optional* depend on your choices.

```sh
# 1. Install
curl -fsSL https://raw.githubusercontent.com/GingerGraham/workbench-core/main/bootstrap.sh | bash -s -- --bundle workstation
# open a new terminal
wb status

# 2. Optional modules
wb add devtools security                       # optional

# 3. Tools
wb tools install yq direnv gh
# open a new terminal

# 4. nvm                                       # optional, before bw-cli
wb tools install nvm

# 5. Password manager                          # optional
wb tools install bw-cli && bw login            # or: wb tools install 1password op-cli && op signin
export BW_SESSION="$(bw unlock --raw)"

# 6. Global identity
git-setup-identity

# 7. Signing key: new...
gpg-create-key
gpg-revoke <fingerprint>
gpg-export-bitwarden <fingerprint>             # or gpg-export-1password
gpg-remove-master <fingerprint>
# ...or restore
gpg-import-bitwarden                           # "GPG Subkeys Only" item; or gpg-import-1password
gpg-trust <fingerprint>
gpg-list-signing-keys you@acme.example
gpg-agent-pinentry "$(command -v pinentry-mac)"   # macOS only, if you didn't accept the offer
gpg-test-sign <signing-subkey-id>
# ...or an SSH key in your password manager (turn on the app's SSH agent first)
git-signing-keys

# 8. SSH key
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_acme -C "you@acme.example"
# add the .pub to the provider

# 9. Project
git-add-project Acme GitHub you@acme.example <signing-subkey-id> --ssh-key "~/.ssh/id_ed25519_acme"
# or, with an SSH signing key: ... you@acme.example ssh --ssh-key ...

# 10. CLI login
cd ~/Projects/Acme/GitHub && gh auth login

# 11. Publish the key
gh auth refresh -s write:gpg_key               # GPG key; for an SSH key: -s admin:ssh_signing_key
git-push-signing-key Acme GitHub

# 12. Prove it
gh repo clone acme/billing-service && cd billing-service
git-test-sign
git commit --allow-empty -m "Check setup" && git log --show-signature -1
```

## When something doesn't work

| Symptom | Cause and fix |
|---|---|
| `git-add-project`: "yq is required" or "Wrong yq detected" | Install mikefarah's yq: `wb tools install yq`. On Ubuntu, `python3-yq` can shadow it. |
| `gh` uses the wrong account inside the project | direnv isn't active. Open a new terminal, `cd` into the folder, check `echo "$GH_CONFIG_DIR"`. Run `git-sync-projects --status`. |
| `git push` from the IDE or a script says "Repository not found" or uses another account | The project was wired before its credential helper carried the Context's config directory. Run `git-sync-projects` once. A later `gh auth login` or `gh auth setup-git` can also add a helper that overrides the project's: `cd` into the project again, or run `wb files settle git`. For `gh` itself (not git) outside a terminal, use `direnv exec ~/Projects/Acme/GitHub gh …`. |
| `git push` from a macOS app says it can't find `gh` | The app's `PATH` has no `/opt/homebrew/bin`. Start the app from a terminal, or add Homebrew's `bin` to its `PATH` in its own settings. |
| Commits fail in a project with `fatal: failed to write commit object`, and `git config --show-origin gpg.format` shows `ssh` from `~/.gitconfig` | The project's profile has no `gpg.format`, so it took 1Password's global `ssh` and passed a GPG key to the SSH signer. Run `git-sync-projects`, which adds `openpgp` to the profile. |
| `git config --show-origin user.signingkey` inside a project shows `~/.gitconfig`, not the project's `.inc` | Something appended to `~/.gitconfig` after the project block, such as 1Password's **Edit Automatically**. Run `wb files settle git`. |
| `gpg: signing failed: Inappropriate ioctl for device` from an IDE, GUI client or script | pinentry can only ask in a terminal. On macOS run `gpg-agent-pinentry "$(command -v pinentry-mac)"`, then `gpg-test-sign`. See [macOS: let gpg ask for the passphrase outside a terminal](#macos-let-gpg-ask-for-the-passphrase-outside-a-terminal). |
| `gpg: signing failed: No pinentry` | `wb tools install pinentry`. |
| `gpg: signing failed: No secret key` on commit | The project has the master key ID and the master was removed. Run `gpg-list-signing-keys` and `git-update-project Acme GitHub --signing-key <subkey-id>`. |
| `gpg-push-github`: "not found among local signing keys" | You passed a master key ID or a fingerprint, or the key is not in your secret keyring. Run `gpg-list-signing-keys`, or run `gpg-push-github` with no argument and pick from the list. |
| Commit shows **Unverified** on GitHub | The key isn't published to the account that pushed (step 11), or the commit email isn't a UID on the key. Check `gpg --list-keys <fingerprint>`. For an SSH key, it must be added as a **signing** key, not only for logging in: run `git-push-signing-key Acme GitHub`. |
| SSH key: commits fail with `Couldn't get agent socket?` or `failed to write commit object` | The agent holding the key isn't reachable. `git-sync-projects --status` shows each project's signer and whether its agent is running. Start the password manager's app and unlock it. If the signer says "not chosen", run `git-update-project Acme GitHub --signing-agent auto`. `git-test-sign` checks it again. |
| SSH key: the password manager's window appears when you commit from the IDE | That's expected: the app asks before each signature, or after it locks, depending on its settings. In Bitwarden that is **Ask for authorization when using SSH agent**. |
| `git-add-project ... ssh` says the agent "lists no keys" | The password manager's app is running but hasn't loaded your keys. Unlock it, then `git-update-project Acme GitHub --signing-agent auto`. |
| `bw: command not found` after installing it | Open a new terminal. With nvm, `bw` lives in the default Node's `bin`, which is added at shell start. |
| `ssh -T` greets a different account | Another key in your agent was offered first. The `--ssh-key` profile sets `IdentitiesOnly=yes` for git; for a manual test, pass `-o IdentitiesOnly=yes` as in step 8. |
| A repo uses your global email | It is outside the project folder. Move it under `~/Projects/<Context>/<Provider>/`. |

## Related

- workbench-core: [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md), [Your config files](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/config-files.md).
- [Projects](projects.md), [Commit signing](signing.md), [CLI contexts](cli-contexts.md), [Setting up a new employer or client](new-identity.md), [Tools](tools.md).
- workbench-gpg: [Keys explained](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/keys.md), [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md), [Password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md), [Publishing keys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/publishing.md).
- workbench-ssh: [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md).
- workbench-shell: [direnv](https://github.com/GingerGraham/workbench-shell/blob/main/docs/direnv.md), including the optional `direnv.toml` whitelist for your projects base.
- workbench-security: [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md).
- workbench-devtools: [Languages](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/languages.md) (nvm), [Workspaces](https://github.com/GingerGraham/workbench-devtools/blob/main/docs/workspaces.md) (`open-workspace` searches the same `~/Projects` tree).
