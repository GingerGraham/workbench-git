# Commit signing

This page covers how workbench-git turns on signed commits, how to choose between a GPG key and an SSH key, how it finds the program that signs, and how to choose between one key for everything and a key per client.

## The problem

Anyone can set `user.email` to your address and make a commit. A **signed** commit carries a cryptographic signature that only your private key can produce. GitHub and GitLab check it and show a **Verified** badge. That is how your colleagues, and your own future self, know the commit is yours.

Signing needs three things to line up: a key, a git setting that names it, and the same key registered with your provider account. workbench-git handles the git setting, and can register the key. The key is either a GPG key, which [workbench-gpg](https://github.com/GingerGraham/workbench-gpg) can create and look after, or an SSH key, which can live in your password manager.

## GPG or SSH?

Both give a **Verified** badge on GitHub and GitLab. Choose by how you want to look after the key:

| | GPG key | SSH key in 1Password or Bitwarden |
|---|---|---|
| Where the private key lives | Your gpg keyring, backed up to a password manager or offline | The password manager's vault. Nothing to back up separately. |
| What asks before signing | A passphrase prompt (pinentry), cached for a while | The password manager's app: an unlock prompt, and an approval for each use if you set it to ask |
| Extra software | gpg and a pinentry | The password manager's desktop app, with its SSH agent turned on |
| Expiry and revocation | Built in. A key per client can be revoked on its own when the work ends. | None in the key. You remove it from the provider account. |
| Checking signatures outside the provider | Anyone with your public key, using gpg | Needs an allowed-signers list (workbench-git keeps one for your projects) |
| Moving to a new machine | Restore the subkeys from your backup | Sign in to the password manager |

Teams that already use 1Password or Bitwarden usually want SSH keys: there is nothing new to manage, and no passphrase prompt that fails in an IDE. Use GPG when a client asks for it, when you want keys that expire, or when people check your signatures outside GitHub and GitLab.

You can mix them. Each project has its own key, and its own format.

## How it works

Git signs a commit with the key named in `user.signingkey`, when `commit.gpgsign` is `true`. `tag.gpgsign` does the same for tags. `gpg.format` says which kind of key it is: `openpgp` for a GPG key, `ssh` for an SSH key. workbench-git sets all four, either:

- once, for every repository, with `git-setup-identity`. They go in `~/.gitconfig`.
- per [project](projects.md), with `git-add-project` or `git-update-project`. They go in that project's profile, so they apply only inside its folder.

### The format always comes with the key

workbench-git writes `gpg.format` every time it writes a key, and picks it from the key you gave:

- An SSH public key (`ssh-ed25519 AAAA…`, `key::…`) or a path to a key file gets `ssh`.
- Anything else, a GPG key ID or fingerprint, gets `openpgp`.

This matters when your global config signs a different way. 1Password's commit signing, for example, sets `gpg.format = ssh` in `~/.gitconfig`. A project profile without its own `gpg.format` would inherit that, and git would hand the project's GPG key ID to the SSH signer, so every commit there would fail.

Profiles made before workbench-git did this have a key and no format. `git-sync-projects` adds the format to them. It only adds one: a `gpg.format` already in a profile is left as it is. `git-sync-projects --status` shows each project's format, and flags a profile that has none or whose format doesn't match its key.

A key is made of a **master key** and **subkeys**. The master key proves who you are and is meant to stay offline. A subkey with the **signing** capability, shown as `[S]`, does the day-to-day signing. Git should be pointed at the `[S]` subkey, not the master key. [Keys and subkeys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/keys.md) explains the parts.

### The key you pass is resolved for you

Everyone points git at the master key at least once, because it is the key ID you see first. When workbench-gpg and `gpg` are installed, workbench-git corrects this. It looks the key up in your local keyring and:

- If you gave the `[S]` subkey already, it uses it as it is.
- If you gave a master key, or a subkey that cannot sign, and the master has exactly one `[S]` subkey, it warns you and switches to that subkey.
- If the master has several `[S]` subkeys, it lists them and asks which to use.
- If the master has no `[S]` subkey, the command stops with an error and tells you how to add one.
- If the key is not in your local keyring, it warns you and saves the key exactly as you gave it. This is what you want for a key held on a smartcard or kept on another machine.

Without workbench-gpg, the key you pass is saved as it is, and nothing checks it. An SSH key is never looked up in gpg. [SSH signing](#ssh-signing) covers what happens to it instead.

### Without a signer

If the program that signs for that format is missing, workbench-git saves the key and the format but leaves `commit.gpgsign` and `tag.gpgsign` off, so that commits keep working. It prints a warning. For a GPG key that program is `gpg`. For an SSH key held by 1Password it is 1Password's `op-ssh-sign`, and otherwise `ssh-keygen`. Install it and run the same command again to turn signing on.

## SSH signing

git signs with an SSH key by handing it to a signing program, `ssh-keygen` unless something else is named. `ssh-keygen` finds the private key in the SSH agent that the `SSH_AUTH_SOCK` variable points at. Password managers run their own agents, though. An IDE may have no `SSH_AUTH_SOCK` at all. And the `IdentityAgent` lines that [workbench-ssh](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md) uses to send each host to the right agent apply to SSH connections, not to signing.

So when you give a project an SSH key, workbench-git finds which agent holds it and writes the matching signer into the project's profile:

| The key is in | The profile signs with | Works from an IDE |
|---|---|---|
| 1Password | 1Password's `op-ssh-sign`, which asks 1Password directly | Yes |
| Bitwarden | `wb-ssh-sign`, a small script that points `ssh-keygen` at Bitwarden's agent | Yes |
| Another agent you name with `--signing-agent <socket>` | `wb-ssh-sign`, pointed at that socket | Yes |
| The agent `SSH_AUTH_SOCK` points at, or a key file | `ssh-keygen` | Only if the IDE has the same `SSH_AUTH_SOCK` |

It looks in that order: 1Password (only when `op-ssh-sign` is installed), then Bitwarden, then `SSH_AUTH_SOCK`. It asks each agent for its list of keys, which shows no prompt. It prints where it found the key, and saves the answer in `projects.yml` as `signing_agent`. `git-sync-projects` writes profiles from that saved answer and never asks an agent anything.

If an agent is running but lists no keys, workbench-git says so. Unlock the password manager's app and run the command again with `--signing-agent auto`.

To choose the signer yourself, pass `--signing-agent` with `1password`, `bitwarden`, `default` (`ssh-keygen` and `SSH_AUTH_SOCK`), or the full path of an agent's socket.

### Walkthrough with an SSH key

Turn on the SSH agent in the password manager's app first: in 1Password, **Settings → Developer → Use the SSH agent**; in Bitwarden, **Settings → Enable SSH agent**. Then:

```sh
git-signing-keys                       # the SSH keys you can sign with, and where each is
git-add-project Acme GitHub you@acme.example ssh
```

`ssh` in place of the key shows the list from `git-signing-keys` and asks which to use. Type its number, or part of its comment to narrow the list; `q` gives up. You can also pass the key text from that list, in quotes:

```sh
git-add-project Acme GitHub you@acme.example "ssh-ed25519 AAAAC3Nza... Acme signing"
```

`gpg` is the GPG counterpart: `git-add-project Acme GitHub you@acme.example gpg` lists the signing keys in your keyring and asks which to use. It needs [workbench-gpg](https://github.com/GingerGraham/workbench-gpg) and a terminal. If none of the key's user IDs has the project's email, you are warned, because GitHub and GitLab would show its commits as Unverified.

Then check it from inside a repository in the project, before you rely on it:

```sh
cd ~/Projects/Acme/GitHub/billing-service
git-test-sign                          # signs a test message the way a commit would
git commit --allow-empty -m "Check signing"
git log --show-signature -1            # Good "git" signature for you@acme.example
```

`git-test-sign` asks the password manager just as a commit does, so expect its window: an unlock prompt if the vault is locked, and an approval if the app is set to ask for each use. Do this once in a terminal, and once from your IDE.

### Checking signatures locally

`git log --show-signature` needs a list of which keys belong to which email address. workbench-git keeps one at `~/.config/git/allowed_signers`, with a line for each project that signs with an SSH key. It rebuilds the file whenever a project is added, changed or removed. Each such project's profile points git at it. Your global git settings are not changed.

If there is already a file at that path that workbench-git didn't write, it is never changed or removed. You get a warning, and your project keys aren't added to it, so local checks of your own commits may fail. To have workbench-git write the file, move yours somewhere else and run `git-sync-projects`.

### Publishing the key

The provider shows **Verified** only once it has the public key **as a signing key**. GitHub keeps login keys and signing keys apart, so a key you already use to push must be added a second time for signing. Run:

```sh
git-push-signing-key Acme GitHub
```

It uses the project's own CLI login, so you can run it from any folder:

- **GitHub (`gh`):** adds the key as a signing key. The first time, `gh` may lack the permission. If so, the command tells you to run `gh auth refresh -s admin:ssh_signing_key` inside the project folder.
- **GitLab (`glab`):** adds the key with the usage type **Signing**. If GitLab already has the key, it says so. A key whose usage type is **Authentication** only can't verify commits: change it to **Authentication & Signing** in GitLab's SSH key settings.
- **A project with no CLI, Gitea or Forgejo:** prints the key and asks you to add it in the provider's SSH key settings, as a signing key.

For a GPG key, `git-push-signing-key` hands over to workbench-gpg's `gpg-push-github` or `gpg-push-gitlab`, with the project's login. It is one command whichever kind of key the project has.

### The global key

`git-setup-identity` takes an SSH key too. If your `~/.gitconfig` already names a signing program, as 1Password's **Edit Automatically** writes, it is left alone. Otherwise the signer is found as above and written to `~/.gitconfig`.

## If 1Password, or anything else, edits ~/.gitconfig

Your project identities live in a block at the end of `~/.gitconfig`, because git keeps the last value it reads. A tool that appends to the file puts its lines after that block, and they then win inside every project.

1Password does this. **Configure Commit Signing → Edit Automatically** appends `user.signingkey`, `gpg.format`, `gpg.ssh.program` and `commit.gpgsign` to the end of `~/.gitconfig`. After that, every project signs with the 1Password key, not its own.

Put the block back last:

```sh
wb files settle git
```

`git-add-project`, `git-update-project` and `git-sync-projects` do this for you each time they run, and so does `wb update`. Run it yourself straight after any tool edits `~/.gitconfig`.

Check which value wins, from inside a repository in the project:

```sh
git config --show-origin gpg.format        # the project's .inc file
git config --show-origin user.signingkey   # the project's .inc file
```

## Walkthrough with a GPG key

Add a project with a signing key, then make a signed commit inside it.

```sh
git-add-project Acme GitHub you@acme.example 0xABCD1234EF567890
cd ~/Projects/Acme/GitHub
git init billing-service && cd billing-service
git config user.signingkey        # the [S] subkey, resolved from what you passed
git config gpg.format             # openpgp
git config commit.gpgsign         # true
git commit --allow-empty -m "Check signing"
git log --show-signature -1
```

The last command should print `Good signature from "Your Name <you@acme.example>"`. Push the repository, and the provider shows **Verified** on the commit once your public key is registered there. The workbench-gpg page on [publishing keys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/publishing.md) does that step.

If the signature check fails or `gpg` asks for a passphrase and cannot, see [GPG troubleshooting](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/troubleshooting.md). Signing from an IDE or a GUI client, where there is no terminal to ask in, needs a graphical pinentry: [gpg-agent-pinentry](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/troubleshooting.md#signing-from-an-ide-or-gui-client) sets one.

## One key or a key per Context

You can sign everything with one key, or give each Context its own.

**One key, several email addresses.** Add the Acme address to your existing key as an extra **UID** (an identity: a name and an email stored on the key). Every project then names the same key. It is the least to manage: one key to back up and one to register. The cost is that the key is yours, not the client's. If you leave, the client's address stays on your key, and revoking the key affects every Context.

**A dedicated key for a Context.** Create a separate key for Acme, with Acme's address. It can be revoked on its own when the engagement ends, and Acme can ask you to prove which key they trust without seeing your personal one. The cost is more keys to back up and keep alive.

Use one key with extra UIDs for your own accounts. Use a dedicated key when an employer or client controls the identity, wants its own revocation, or you expect to leave cleanly. [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) covers both, and [Adding an email address to a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/lifecycle.md) covers the UID route.

The same choice applies to SSH keys: one key in your vault for every project, or a key per client, perhaps in a vault the client manages.

Either way, the project takes the key you give it:

```sh
git-add-project Acme GitHub you@acme.example 0xABCD1234EF567890
```

## Restoring a key on a new machine

A new machine has no private key yet, so there is nothing to sign with. Restore the key from your password manager before you add the project. Restore only the subkeys unless you need the master key: [Backing up to and restoring from a password manager](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md) shows how.

Then add the project as above. If `git-add-project` runs before the key is restored, it warns that the key is not in the local keyring and saves the ID you gave it. Signing then works as soon as the key arrives.

## Changing a project's key

After a subkey rotation or a new key, point the project at it:

```sh
git-update-project Acme GitHub --signing-key 0xABCD1234EF567890
```

This rewrites the key and `gpg.format` in the profile, and the key in `projects.yml`. For an SSH key it finds the signer again, as when the project was added. Pass `ssh` or `gpg` instead of a key to pick from a list. For your global identity, run `git-setup-identity` again and give the new key.

To change only which agent signs, for example after moving from Bitwarden's Flatpak to its native app:

```sh
git-update-project Acme GitHub --signing-agent auto
```

Moving a project from an SSH key to a GPG key removes its SSH signer settings.

Commits you have already made keep the signature they have. The old public key stays valid for checking them, so keep it registered with your provider.

## Commands

### git-setup-identity

```sh
git-setup-identity
```

Asks for your global identity, interactively, and writes it to `~/.gitconfig`. It is safe to run again. Pressing Enter keeps the value in brackets.

It asks for:

- a display name and a default email. Both are required.
- an editor. With no current value, it saves `vim`.
- a diff tool and a merge tool. With no current value, it saves `vimdiff` for each.
- a default signing key: a GPG key ID or an SSH public key. Press Enter to skip. A GPG key you give is resolved as described above. `gpg.format` is set to match the key, and `commit.gpgsign` and `tag.gpgsign` are set when its signer is installed. If 1Password already set up commit signing, the bracketed value is its SSH key, and Enter keeps it.

Run it once after `wb add git` if you have no identity. It is never run for you.

Git may add a new `[user]` section at the end of `~/.gitconfig`. `git-setup-identity` then puts the block that holds your project identities back after it, so a project's identity still wins inside its folder.

The per-project commands, `git-add-project` and `git-update-project`, are on the [Projects](projects.md) page.

### git-signing-keys

```sh
git-signing-keys [filter]
```

Lists the SSH keys you can sign with. It looks in 1Password's agent (when `op-ssh-sign` is installed), Bitwarden's agent, the agent `SSH_AUTH_SOCK` points at, and the `.pub` files in `~/.ssh`. Each key is listed once, with where it was found and its full text to paste into `git-add-project` or `git-update-project --signing-key`. A filter keeps the keys whose source, type or comment contain it, in any case. It shows no prompts: agents give their key list without one.

### git-test-sign

```sh
git-test-sign
```

Signs a test message with the key, format and signer that apply where you run it, exactly as a commit there would, and says whether it worked. Run it in a repository inside a project. Nothing is written. For a GPG key it uses workbench-gpg's `gpg-test-sign` when that is installed.

### git-push-signing-key

```sh
git-push-signing-key <context> <provider>
```

Registers the project's signing key with its provider, using the project's CLI login. See [Publishing the key](#publishing-the-key).

## Files and undoing it

Signing settings live in these places:

- `~/.gitconfig`, for the global key. Yours.
- `~/.config/git/profiles/<context>-<provider>.inc`, for a project. Yours. For an SSH key it also holds `gpg.ssh.program`, `gpg.ssh.allowedSignersFile` and, for `wb-ssh-sign`, `workbench.sshSigningAgent`, the socket to use.
- `~/.config/git/allowed_signers`. workbench-git writes it, and rebuilds it from `projects.yml`, so edits to it are lost. It is removed when no project signs with an SSH key. A file there that workbench-git didn't write is left alone.
- `~/.local/share/workbench/modules/git/files/bin/wb-ssh-sign`, the signing script. It comes with the module and is updated with it.

To turn signing off in one project, remove `signingkey`, `gpg.format`, `commit.gpgsign`, `tag.gpgsign` and any `[gpg "ssh"]` and `[workbench]` lines from its profile, and remove `signing_key` and `signing_agent` from its entry in `projects.yml`. To turn it off globally, run `git config --global commit.gpgsign false`.

## Related

- [Projects](projects.md): the folder-based identities that carry a key.
- workbench-ssh, [SSH agents](https://github.com/GingerGraham/workbench-ssh/blob/main/docs/agents.md): where each password manager's agent socket is.
- [Setting up a new employer or client](new-identity.md): choosing and creating the key as part of a full set-up.
- workbench-gpg, [Keys and subkeys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/keys.md), [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) and [password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md).
