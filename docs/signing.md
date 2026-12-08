# Commit signing

This page covers how workbench-git turns on signed commits, how it picks the key, and how to choose between one key for everything and a key per client.

## The problem

Anyone can set `user.email` to your address and make a commit. A **signed** commit carries a cryptographic signature that only your private key can produce. GitHub and GitLab check it and show a **Verified** badge. That is how your colleagues, and your own future self, know the commit is yours.

Signing needs three things to line up: a key, a git setting that names it, and the same key registered with your provider account. workbench-git handles the git setting. [workbench-gpg](https://github.com/GingerGraham/workbench-gpg) can create and look after the key.

## How it works

Git signs a commit with the key named in `user.signingkey`, when `commit.gpgsign` is `true`. `tag.gpgsign` does the same for tags. workbench-git sets all three, either:

- once, for every repository, with `git-setup-identity`. They go in `~/.gitconfig`.
- per [project](projects.md), with `git-add-project` or `git-update-project`. They go in that project's profile, so they apply only inside its folder.

A key is made of a **master key** and **subkeys**. The master key proves who you are and is meant to stay offline. A subkey with the **signing** capability, shown as `[S]`, does the day-to-day signing. Git should be pointed at the `[S]` subkey, not the master key. [Keys and subkeys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/keys.md) explains the parts.

### The key you pass is resolved for you

Everyone points git at the master key at least once, because it is the key ID you see first. When workbench-gpg and `gpg` are installed, workbench-git corrects this. It looks the key up in your local keyring and:

- If you gave the `[S]` subkey already, it uses it as it is.
- If you gave a master key, or a subkey that cannot sign, and the master has exactly one `[S]` subkey, it warns you and switches to that subkey.
- If the master has several `[S]` subkeys, it lists them and asks which to use.
- If the master has no `[S]` subkey, the command stops with an error and tells you how to add one.
- If the key is not in your local keyring, it warns you and saves the key exactly as you gave it. This is what you want for a key held on a smartcard or kept on another machine.

Without workbench-gpg, the key you pass is saved as it is, and nothing checks it.

### Without gpg

If `gpg` is not installed, workbench-git saves the key but leaves `commit.gpgsign` and `tag.gpgsign` off, so that commits keep working. It prints a warning. Install GnuPG and run the same command again to turn signing on.

## Walkthrough

Add a project with a signing key, then make a signed commit inside it.

```sh
git-add-project Acme GitHub you@acme.example 0xABCD1234EF567890
cd ~/Projects/Acme/GitHub
git init billing-service && cd billing-service
git config user.signingkey        # the [S] subkey, resolved from what you passed
git config commit.gpgsign         # true
git commit --allow-empty -m "Check signing"
git log --show-signature -1
```

The last command should print `Good signature from "Your Name <you@acme.example>"`. Push the repository, and the provider shows **Verified** on the commit once your public key is registered there. The workbench-gpg page on [publishing keys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/publishing.md) does that step.

If the signature check fails or `gpg` asks for a passphrase and cannot, see [GPG troubleshooting](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/troubleshooting.md).

## One key or a key per Context

You can sign everything with one key, or give each Context its own.

**One key, several email addresses.** Add the Acme address to your existing key as an extra **UID** (an identity: a name and an email stored on the key). Every project then names the same key. It is the least to manage: one key to back up and one to register. The cost is that the key is yours, not the client's. If you leave, the client's address stays on your key, and revoking the key affects every Context.

**A dedicated key for a Context.** Create a separate key for Acme, with Acme's address. It can be revoked on its own when the engagement ends, and Acme can ask you to prove which key they trust without seeing your personal one. The cost is more keys to back up and keep alive.

Use one key with extra UIDs for your own accounts. Use a dedicated key when an employer or client controls the identity, wants its own revocation, or you expect to leave cleanly. [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) covers both, and [Adding an email address to a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/lifecycle.md) covers the UID route.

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

This rewrites the key in the profile and in `projects.yml`. For your global identity, run `git-setup-identity` again and give the new key.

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
- a default signing key. Press Enter to skip. A key you give is resolved as described above, and `commit.gpgsign` and `tag.gpgsign` are set when `gpg` is installed.

Run it once after `wb add git` if you have no identity. It is never run for you.

Git may add a new `[user]` section at the end of `~/.gitconfig`. `git-setup-identity` then puts the block that holds your project identities back after it, so a project's identity still wins inside its folder.

The per-project commands, `git-add-project` and `git-update-project`, are on the [Projects](projects.md) page.

## Files and undoing it

Signing settings live in two places, and both are yours:

- `~/.gitconfig`, for the global key.
- `~/.config/git/profiles/<context>-<provider>.inc`, for a project.

To turn signing off in one project, remove `signingkey`, `commit.gpgsign` and `tag.gpgsign` from its profile, and remove `signing_key` from its entry in `projects.yml`. To turn it off globally, run `git config --global commit.gpgsign false`.

## Related

- [Projects](projects.md): the folder-based identities that carry a key.
- [Setting up a new employer or client](new-identity.md): choosing and creating the key as part of a full set-up.
- workbench-gpg, [Keys and subkeys](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/keys.md), [Creating a key](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/new-key.md) and [password managers](https://github.com/GingerGraham/workbench-gpg/blob/main/docs/password-managers.md).
