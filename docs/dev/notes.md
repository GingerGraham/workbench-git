# workbench-git: design notes

Internals and decisions that don't belong in the user pages. Nothing here is published as a `wb module docs` topic.

## Why `attributes` and `ignore` don't live in `~/.config/git/`

`~/.config/git/` is on workbench-core's `deploy[].dest` denylist (`contracts/manifest-spec.md`, "dest validation"). That is a deliberate trust boundary, not specific to this module. `core.excludesfile` and `core.attributesfile` don't have to point at `~/.config/git/` for git to honour them, so `files/gitconfig` points them at the files' engine-managed deploy location under `~/.local/share/workbench/modules/git/files/`.

Everything else that does live under `~/.config/git/` (`projects.yml`, `project-includes`, `profiles/`) is generated at runtime by the shell functions, not by a `deploy:` entry. The denylist only constrains `deploy:` destinations, so that placement is unaffected.

## The dropped Ansible `host_vars` mirroring

The donor codebase (`workbench-precursor`) also mirrored every manifest change into Ansible's `host_vars/localhost.yml`, so that a later Ansible re-run stayed convergent with live edits. `workbench-core` has no equivalent concept: `wb apply` never re-renders this module's config from a second source of truth. The whole mirror was dropped (`DOTFILES_REPO_DIR` detection, the `_git_host_vars_*` helpers and every call site) rather than carried as dead code. `projects.yml` is the only source of truth.

Ansible's one-time `~/.gitconfig` templating is replaced by two gitconfig layers (`workbench.yml` `layers:`, decisions log D82): the defaults, and the project contexts. The interactive `git-setup-identity` covers the values only the user can supply.

## Layer order and `local.inc`

`files/gitconfig-contexts` is `position: over`, so it is included at the end of `~/.gitconfig`. Inside it, `profiles/local.inc` is listed before `project-includes`. A key set in both `local.inc` and a project profile (for example `user.email`) therefore takes its value from the profile inside that project. The old README said `local.inc` "wins everywhere". That is true against `~/.gitconfig`, not against a project profile.

## `gpg-resolve-signing-key`: the soft dependency, from git's side

`git-setup-identity`, `git-add-project` and `git-update-project --signing-key` call `gpg-resolve-signing-key` (workbench-gpg's public function for other modules) through `_git_resolve_signing_key`, only when the key is an OpenPGP key (`_git_signing_format`) and both `gpg` and that function exist. Otherwise the key is used as given. This is a soft dependency, not a `core_api:` one.

The contract git relies on:

- Exit 0 and a key on stdout: use that key. It may be unchanged.
- Exit 1: the key's master has no `[S]` subkey. git aborts the command.
- A key not in the local secret keyring comes back unchanged, with warnings.

## Every signing write goes through `_git_write_signing` (D160)

`_git_write_signing` writes `user.signingkey` and always `gpg.format`, chosen by `_git_signing_format` from the key: SSH key text, `key::…` or anything with a `/` is `ssh`, the rest `openpgp`. A profile that inherits `gpg.format` from `~/.gitconfig` breaks as soon as the global format differs (1Password sets `ssh`), so never write a key without its format. `_git_signing_ready <format>` then gates `commit.gpgsign` and `tag.gpgsign` on that format's signer: `gpg`, or `ssh-keygen` / a configured `gpg.ssh.program`. `git-sync-projects` backfills a missing format through `_git_backfill_signing_format`, and never changes a format that is set.

`git-add-project`, `git-update-project` (when something changed) and `git-sync-projects` end with `_git_settle_layers`, which calls Core API `_wb_layers_settle git` when core is loaded. Tools that append to `~/.gitconfig` (1Password's **Edit Automatically**) otherwise leave lines after the `position: over` block, where they beat every profile.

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
