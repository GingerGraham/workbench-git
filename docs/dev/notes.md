# workbench-git: design notes

Internals and decisions that don't belong in the user pages. Nothing here is published as a `wb module docs` topic.

## Why `attributes` and `ignore` don't live in `~/.config/git/`

`~/.config/git/` is on workbench-core's `deploy[].dest` denylist (`contracts/manifest-spec.md`, "dest validation"). That is a deliberate trust boundary, not specific to this module. The lists are deployed under `~/.local/share/workbench/modules/git/files/` instead.

Setting `core.excludesfile` or `core.attributesfile` switches off git's default file under `~/.config/git/`, so neither is set in `files/gitconfig`. Each is in a file of its own (`files/gitconfig-ignore`, `files/gitconfig-attributes`), which `files/gitconfig` includes and which `yield_to` leaves undeployed when the user has that default file (decisions log D195, Core API 1.19). git skips an include that doesn't exist.

Everything else that does live under `~/.config/git/` (`projects.yml`, `project-includes`, `profiles/`) is generated at runtime by the shell functions, not by a `deploy:` entry. The denylist only constrains `deploy:` destinations, so that placement is unaffected.

## The dropped Ansible `host_vars` mirroring

The donor codebase (`workbench-precursor`) also mirrored every manifest change into Ansible's `host_vars/localhost.yml`, so that a later Ansible re-run stayed convergent with live edits. `workbench-core` has no equivalent concept: `wb apply` never re-renders this module's config from a second source of truth. The whole mirror was dropped (`DOTFILES_REPO_DIR` detection, the `_git_host_vars_*` helpers and every call site) rather than carried as dead code. `projects.yml` is the only source of truth.

Ansible's one-time `~/.gitconfig` templating is replaced by two gitconfig layers (`workbench.yml` `layers:`, decisions log D82): the defaults, and the project contexts. The interactive `git-setup-identity` covers the values only the user can supply.

## Layer order and `local.inc`

`files/gitconfig-contexts` is `position: over`, so it is included at the end of `~/.gitconfig`. The defaults layer is `under`: core puts it at the top of `~/.config/git/config` when that file holds the user's settings, otherwise at the top of `~/.gitconfig`. Inside it, `profiles/local.inc` is listed before `project-includes`. A key set in both `local.inc` and a project profile (for example `user.email`) therefore takes its value from the profile inside that project. The old README said `local.inc` "wins everywhere". That is true against `~/.gitconfig`, not against a project profile.

Inside a project the order is `~/.gitconfig`, `local.inc`, the profile, then `project-settings/<name>.inc` (`git-edit-project`, decisions log D196). The last value wins.

## `gpg-resolve-signing-key`: the soft dependency, from git's side

`git-setup-identity`, `git-add-project` and `git-update-project --signing-key` call `gpg-resolve-signing-key` (workbench-gpg's public function for other modules) through `_git_resolve_signing_key`, only when the key is an OpenPGP key (`_git_signing_format`) and both `gpg` and that function exist. Otherwise the key is used as given. This is a soft dependency, not a `core_api:` one.

The contract git relies on:

- Exit 0 and a key on stdout: use that key. It may be unchanged.
- Exit 1: the key's master has no `[S]` subkey. git aborts the command.
- A key not in the local secret keyring comes back unchanged, with warnings.

## Every signing write goes through `_git_write_signing` (D160)

`_git_write_signing` writes `user.signingkey` and always `gpg.format`, chosen by `_git_signing_format` from the key: SSH key text, `key::…` or anything with a `/` is `ssh`, the rest `openpgp`. A profile that inherits `gpg.format` from `~/.gitconfig` breaks as soon as the global format differs (1Password sets `ssh`), so never write a key without its format. `_git_signing_ready <format>` then gates `commit.gpgsign` and `tag.gpgsign` on that format's signer: `gpg`, or `ssh-keygen` / a configured `gpg.ssh.program`. `git-sync-projects` backfills a missing format through `_git_backfill_signing_format`, and never changes a format that is set.

`git-add-project`, `git-update-project` (when something changed) and `git-sync-projects` end with `_git_settle_layers`, which calls Core API `_wb_layers_settle git` when core is loaded. Tools that append to `~/.gitconfig` (1Password's **Edit Automatically**) otherwise leave lines after the `position: over` block, where they beat every profile.

## SSH signing names its signer (D168)

For an SSH key, `_git_write_signing` also calls `_git_write_ssh_signer`, which writes the signer into the profile from a `signing_agent` value: `1password` writes `gpg.ssh.program = <op-ssh-sign>`; `bitwarden` or an absolute socket path writes `gpg.ssh.program = ~/.local/share/workbench/modules/git/files/bin/wb-ssh-sign` plus `workbench.sshSigningAgent = <socket>`; `default` writes no program. The profile also gets `gpg.ssh.allowedSignersFile`. Globally (`git-setup-identity`) it writes only when `gpg.ssh.program` is unset, and never the allowed-signers setting.

Why a wrapper: git runs `gpg.ssh.program` with `run_command` and no shell, so the D161 trick (an assignment in front of the command) isn't available, and `ssh-keygen -Y sign` ignores `IdentityAgent`. `wb-ssh-sign` is POSIX sh: it reads `workbench.sshSigningAgent` with `git config --get` (git runs it in the repository being signed, so the project's `includeIf` applies), exports `SSH_AUTH_SOCK`, and `exec`s `ssh-keygen "$@"`. The manifest deploys it with `mode: link`, like the `fj` shim, so its executable bit comes from the snapshot.

`_git_ssh_signer_resolve <key> auto` is the only code that asks agents anything (`ssh-add -L` per socket, compared on type and base64 with `_git_ssh_keys_have_blob`). It runs in `git-add-project`, `git-update-project --signing-key/--signing-agent` and `git-setup-identity`, and its answer is stored as `signing_agent` in `projects.yml`. `git-sync-projects` (`_git_sync_ssh_signer`) and `--status` (`_git_ssh_signer_status`) only read that and check files (`-S`, `-x`); the tests run them with an `ssh-add` that records any call. 1Password's socket is asked only when `op-ssh-sign` is installed, because whether listing prompts while 1Password is locked wasn't confirmed. Bitwarden's agent was confirmed (16 Dec 2026, Flatpak on Fedora) to list keys with no prompt while the vault is locked. An agent that answers with no keys (`ssh-add -L` exit 1) is reported by name, never skipped silently.

Known sockets live between `# ── SSH signing agents ──` and `# ── end SSH signing agents ──`: 1Password at `~/.1password/agent.sock` (and macOS's Group Containers path), Bitwarden native at `~/.bitwarden-ssh-agent.sock`, Flathub Flatpak at `~/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock`, snap at `~/snap/bitwarden/current/.bitwarden-ssh-agent.sock`, macOS App Store at `~/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock`. The Flatpak's `cache/com.bitwarden.desktop/s.bw` socket is the app's IPC channel, not an agent. A `bitwarden` signer stores the name, and the socket is looked up each time the profile is written, so moving between the Flatpak and the native app is fixed by a sync. The lookup takes the newest existing socket (`-S`, `-nt`), not the first: Bitwarden removes a stale socket when it starts, never when it exits, so the old install's file stays behind.

`_git_ssh_key_line` checks for key text (`ssh-*`, `sk-*`, `ecdsa-sha2-*`, `key::`) **before** treating a value with `/` as a path: base64 contains `/`. `_git_signing_format` can test `*/*` last for the same reason. The test suite pins this with a fixed key containing `/`, because a random test key only sometimes has one.

`_git_regenerate_allowed_signers` runs at the end of `_git_regenerate_includes`, so every command that changes projects rebuilds `~/.config/git/allowed_signers`. It overwrites or removes the file only when it is empty or missing, or its first line is workbench-git's header: `~/.config/git/allowed_signers` is a path people already use, so anything else there is theirs and is kept, with a warning.

Publishing goes through CLI descriptors (`_git_cli_signing_key_add`, `_git_cli_signing_key_hint`, `_git_cli_gpg_push_fn`, `_git_cli_host_var`), so `git-push-signing-key` names no CLI. The Context's directory and host variables are exported in a subshell around the one call.

## Credential helpers carry the Context's directory (D161)

`_git_cred_helper_value` prefixes the CLI's helper with its directory variable (`_git_cli_dir_var`, a descriptor): `!GH_CONFIG_DIR='<dir>' gh auth git-credential`. git runs `!` helpers through `sh`, so the assignment applies to that one process. This makes git over HTTPS independent of direnv; the `.envrc` is still what points the CLI itself at the Context. `_git_remove_credential_helper` recognises both the prefixed form and the plain pre-D161 form, and nothing else. A config path containing `'` or a newline falls back to the plain helper with a warning.

## Two copies of the hunk difftool steps

`git-use-hunk --global` (`shell/git.sh`) and `_git_hunk_use_global` (`shell/installers.sh`) do the same thing on purpose. `shell/installers.sh` may be loaded in the `wb tools` process without `shell/git.sh`, and the other way round. Change them together.

## The direnv stdlib file hard-codes `~/.config/git`

`files/workbench-git-context.sh` uses `${HOME}/.config/git` for the CLI config directories, matching `shell/git.sh`. It is not XDG-driven, unlike its own install path under `$XDG_CONFIG_HOME/direnv/lib/`. Honouring `XDG_CONFIG_HOME` in one place and not the other would point `GH_CONFIG_DIR` at an empty directory.

The file runs in direnv's own bash, where workbench-core's `log_info` and friends aren't loaded, so it uses direnv's `log_status`. Leave that as it is.

## `git-list-projects` prints through core's `workbench_table`

`git-list-projects` builds TAB-separated rows in `_git_list_projects_rows` and pipes them into `workbench_table --title-columns 2` (workbench-core D158, Core API 1.16). Columns are as wide as their longest value. Too wide for the terminal, each project prints as a block titled `<context>/<provider>`. The old `%-35s` EMAIL column overran on GitHub and GitLab noreply addresses.

The call is guarded with `command -v`, with `column -t` as the fallback. A host on an older core can refuse the new `core_api` and keep its previous register list, which may still source the updated `shell/git.sh`. `_git_list_projects_rows` prints `-` or `(none)` for an unset value, never an empty cell, because `column -t` merges empty fields on some platforms.

## Choosing a signing key

`_git_pick_ssh_key` passes `WHERE`, `TYPE`, `COMMENT` and a hidden `KEY` column to `workbench_pick` (workbench-core D169, Core API 1.17). The call is guarded with `command -v`, falling back to the numbered list this module printed before, for a host still on an older core.
