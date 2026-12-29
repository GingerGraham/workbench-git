# Changelog

All notable changes to `workbench-git` are documented here.

## [Unreleased]

## [1.10.1] - 2026-12-29

### Fixed

- **The project commands show when your own settings file overrides a
  project.** `git-sync-projects --status` lists the settings as
  `overridden`, `git-list-projects` marks them with `(*)`, and
  `git-update-project` warns when a change has no effect. `git-edit-project`
  now also warns about `commit.gpgsign`, `tag.gpgsign` and settings in files
  your file includes.

## [1.10.0] - 2026-12-28

### Added

- **`git-edit-project` opens your own git settings for one project**, such as
  `pull.rebase` or a hooks path. The file is yours: updates don't rewrite it,
  and `git-remove-project` keeps it.

## [1.9.6] - 2026-12-28

### Fixed

- **Your own global ignore and attributes files are used when you have them.**
  workbench-git's defaults switched `~/.config/git/ignore` and
  `~/.config/git/attributes` off. To use workbench's lists instead, run
  `wb files use git gitconfig-ignore` or `gitconfig-attributes`.
- **Settings in `~/.config/git/config` are no longer overridden** by
  workbench-git's defaults, such as `pull.rebase`. Needs workbench-core with
  Core API 1.19.

## [1.9.5] - 2026-12-26

### Fixed

- **Project settings stay ahead of logins added to `~/.gitconfig`.**
  `gh auth login`, `gh auth setup-git` and 1Password can add settings after
  workbench-git's project block, so an IDE or script used your default login
  or signing key in a project. Entering a project now moves the block back to
  the end.

## [1.9.4] - 2026-12-26

### Fixed

- **SSH signing finds the Bitwarden Flatpak after a move from the native
  app.** Bitwarden leaves its socket file behind when it closes, and
  workbench-git used the native app's leftover file instead of the running
  Flatpak's agent. It now uses the newest one. If a project was set up while
  this was wrong, run `git-update-project <context> <provider>
  --signing-agent auto`.
- **SSH signing finds the Bitwarden snap's agent.**

## [1.9.3] - 2026-12-23

### Fixed

- **`gwt-cd` lists `master` in its usage line.** It has always accepted `main`
  or `master` and goes to the repository's main working folder for either;
  only the help text named just `main`.

## [1.9.2] - 2026-12-21

### Changed

- check tag rulesets

## [1.9.1] - 2026-12-18

### Fixed

- **The `use workbench_context` link target is now a heading.** The
  documentation site drops raw HTML, so the old hidden anchor in CLI contexts
  was missing there and links to it failed. The section is now headed "Use
  workbench context", and the links to it work on GitHub and on the site.
- **The `gwt` entry in the reference lists its two forms in one cell.** The
  site dropped the line break between them and ran the commands together.

## [1.9.0] - 2026-12-17

### Added

- **Every project gets a generated `.envrc` that calls `use workbench_context
  <context>`**, so other modules can follow the Context you are in. It exports
  `WORKBENCH_CONTEXT` and runs each hook another module defines in
  `~/.config/direnv/lib/`, in name order; a hook that fails is reported and the
  others still run. It does nothing until a module adds a hook;
  [Claude Contexts](https://github.com/GingerGraham/workbench-ai/blob/main/docs/claude-contexts.md) in workbench-ai is the first. A project with a CLI keeps
  its `use git_context` line first. A project without a CLI gets the file too,
  but a hand-written `.envrc` there is left as it is, and the sync tells you
  the line to add. Run `git-sync-projects` to write them.

### Changed

- **Removing a project's CLI rewrites its `.envrc` instead of deleting it**, so
  the Context line stays.
- **A machine without direnv is warned only for projects that have a CLI.**
  Every project has an `.envrc` now, and a warning for each on every sync would
  be noise.

## [1.8.0] - 2026-12-17

### Added

- **`git-add-project`, `git-update-project` and `git-remove-project` ask for
  what they need when you run them in a terminal.** Run `git-add-project` with
  no arguments to be asked for each field, with the email and name another
  project in the same Context uses suggested, and to confirm a summary before
  anything is created. Give some fields and it asks only for the missing or
  invalid ones, and for a name when none would apply. `git-update-project`
  and `git-remove-project` with no arguments pick the project from a list, and
  `git-update-project <context> <provider>` opens a menu of fields. Without a
  terminal they never ask.
- **`--email`, `--name`, `--signing-key` and `--help` on `git-add-project`**,
  and `--help` on `git-update-project` and `git-remove-project`. The
  positional form is unchanged.
- **`gpg` as a project's signing key** picks a GPG key from your keyring, as
  `ssh` picks an SSH key. It needs workbench-gpg with `gpg-pick-signing-key`.
  A GPG key with no user ID for the project's email is warned about, because
  GitHub and GitLab would show its commits as Unverified.
- **`git-list-projects` has a NAME column**: the project's name, `(global)`,
  or `✗ none` where git would refuse to commit. `git-sync-projects --status`
  flags a project where no name applies.

### Fixed

- **`git-add-project` accepted a missing email.** A GPG key ID in the email
  place became the project's email with no signing key. The email is now
  checked, and a key ID gets a message saying the email was probably left out.
- **Unknown options and extra arguments were taken as positional ones.**
  `git-add-project acme github me@acme.example --name "Your Name"` stored
  `--name` as the signing key, and every commit in the project then failed to
  sign. Unknown options and more than five arguments are now errors.
- **Two projects that differ only in case shared one profile silently.** The
  second `git-add-project` is now refused, naming the first. When a profile
  that was already there differs from what you gave, the command says which
  values differ.
- **`git-update-project` dropped the name when it recreated a missing
  profile.** It now keeps it.
- **No warning when no name applies in a project.** With no name of its own
  and no global `user.name`, git refuses every commit there (`empty ident
  name`). `git-add-project` now asks for a name, or in a script warns.

## [1.7.0] - 2026-12-16

### Changed

- **Choosing a signing key with `ssh` uses the same numbered picker as the
  other modules.** Type a number, or part of the comment, type or source to
  narrow the list; `q` gives up.

## [1.6.0] - 2026-12-16

### Added

- **Projects can sign with an SSH key held in 1Password or Bitwarden, from
  an IDE too.** Give `git-add-project` or `git-update-project --signing-key`
  an SSH public key, or `ssh` to pick one from a list. workbench-git finds
  which agent holds the key (1Password, Bitwarden including its Flatpak, or
  `SSH_AUTH_SOCK`) and writes the matching signer into the project's
  profile, so signing works without `SSH_AUTH_SOCK`. `--signing-agent`
  chooses it yourself. See `workbench-core`'s `docs/decisions-log.md` D168.
- **`git-signing-keys`** lists the SSH keys you can sign with and where each
  is.
- **`git-test-sign`** signs a test message the way a commit in the current
  folder would.
- **`git-push-signing-key <context> <provider>`** registers the project's
  signing key with its provider using the project's own CLI login: SSH keys
  as signing keys with `gh` or `glab`, GPG keys through workbench-gpg.
- **`~/.config/git/allowed_signers`** is generated for your SSH-signing
  projects, so `git log --show-signature` can check them locally. A file
  already there that workbench-git didn't write is left as it is.

### Changed

- **`git-sync-projects --status`** names each SSH project's signer and
  whether its agent is running. `git-sync-projects` rewrites the signer from
  `projects.yml` without asking any agent.

## [1.5.1] - 2026-12-16

### Fixed

- **Forge CLI checks could report a CLI as the wrong one, or a version as
  missing, at random.** Checking whether `gt` is Gitea's CLI and `fj` is
  Forgejo's, whether a package version matches, and whether a Forgejo host
  name is valid piped the text into `grep -q`. `grep -q` stops at its first
  match, so the sender could be cut off and the shell reported a match that
  was there as missing. The text is now given to `grep` directly, so the
  answer no longer depends on timing.

## [1.5.0] - 2026-12-16

### Added

- **`git-sync-projects --status` shows each project's signing format.** Each
  project with a key gets a `signing:` line: `✓ openpgp`, or `✗` when the
  profile has no `gpg.format` or one that doesn't match its key.
- **`git-add-project`, `git-update-project` and `git-sync-projects` put the
  project block back at the end of `~/.gitconfig`.** 1Password's **Edit
  Automatically** appends its signing settings after that block, where they
  beat every project's own key. Run `wb files settle git` after using it. See
  `workbench-core`'s `docs/decisions-log.md` D160.

### Changed

- **`git-setup-identity` and the project commands accept an SSH public key
  as the signing key.** The prompt says so. An SSH key is saved as given and
  never sent to `gpg-resolve-signing-key`, so pressing Enter on 1Password's
  key no longer warns that it isn't in your keyring.

### Fixed

- **`git push` from an IDE, a GUI client or a script said "Repository not
  found", or used the wrong account.** The project's credential helper was
  `!gh auth git-credential`, which reads `GH_CONFIG_DIR` from the
  environment, and only a direnv-loaded shell has it. The helper now sets the
  CLI's config directory on the command itself, for example
  `!GH_CONFIG_DIR='/home/you/.config/git/gh/acme' gh auth git-credential`
  (`GLAB_CONFIG_DIR` for `glab`, `GITEA_CLI_CONFIG_DIR` for `gt`, and
  `XDG_DATA_HOME` for `fj` on Linux), so git over HTTPS uses the Context's
  login wherever the project's profile applies. Run `git-sync-projects` once
  to convert existing projects. Running the CLI itself outside direnv still
  needs `direnv exec <project-folder> gh …`. See `workbench-core`'s
  `docs/decisions-log.md` D161.
- **Commits in a project failed when 1Password's commit signing was set up.**
  1Password sets `gpg.format = ssh` in `~/.gitconfig`. A project profile set
  the signing key but not the format, inherited `ssh`, and git handed the GPG
  key ID to the SSH signer. Every signing key workbench-git writes now comes
  with the `gpg.format` it needs, and `git-sync-projects` adds a missing one
  to existing profiles without changing one you set. Signing is turned on
  only when that format's signer is installed: `gpg` for a GPG key,
  `ssh-keygen` (or a configured `gpg.ssh.program`) for an SSH key.

## [1.4.0] - 2026-12-16

### Changed

- **`git-list-projects` sizes its columns to the data.** Long noreply
  addresses, such as `12345678+you@users.noreply.github.com`, no longer push
  the SIGNING KEY, CLI and SSH KEY columns out of line. On a terminal too
  narrow for the table, each project is shown as a block titled
  `<context>/<provider>`. Piped or redirected output is always the table,
  one project per line. This needs a workbench core that has the table
  helper; run `wb update`, which updates core first. On an older core the
  table is aligned by `column -t` and never folds.

## [1.3.2] - 2026-12-15

### Fixed

- **`git-sync-projects` no longer prints `name=value` lines under zsh.**
  With two or more projects, `git-sync-projects --status` printed about 16
  of them per project after the first, and a normal sync about 11.
  `git-update-project` printed `prev_cli=...` and `prev_host=...` when
  `--cli` and `--cli-host` were passed together. zsh prints `name=value`
  when a variable that is already local is declared again without a value,
  and these functions declared theirs inside a loop. Bash was not affected.
  See `workbench-core`'s `docs/decisions-log.md` D157.

## [1.3.1] - 2026-12-15

### Added

- **Getting started with git projects**, a new guide (`wb module docs git
  getting-started`). It takes you from a machine with nothing installed to a
  cloned repository with the right email, a signed and Verified commit, the
  right SSH key and the right `gh` login: installing workbench and the tools,
  an optional password manager and nvm, your global identity, a signing key
  (new or restored), an SSH key, the project, the CLI login and publishing
  the key. It ends with a one-block summary and a table of common faults.

### Fixed

- **`gpg-push-github` in the new-employer guide** was shown with a key
  fingerprint, which the command refuses. The guide now runs it with no
  argument so you pick the signing subkey from the list, and adds the
  one-off `gh auth refresh -s write:gpg_key` that `gh` needs before it can
  upload a GPG key. It also now says to run the command from inside the
  client's folder, so the key goes to the client's account and not your
  default one.

## [1.3.0] - 2026-12-11

### Added

- **CLI contexts for `gt` (Gitea) and `fj` (Forgejo, Codeberg)**, next to `gh`
  and `glab` (workbench-core D153). `git-add-project`, `git-add-project-cli`
  and `git-update-project --cli` accept `gt` and `fj`, infer them from a
  Gitea, Forgejo or Codeberg Provider, and keep each Context's login in
  `~/.config/git/<cli>/<context>/`. `gt` is pointed there with
  `GITEA_CLI_CONFIG_DIR` and gets its scoped git credential helper. `fj` has
  no setting for where it keeps logins and no credential helper, so on Linux
  the project's `.envrc` puts a small `fj` command first on `PATH` that runs
  the real `fj` with `XDG_DATA_HOME` set to the Context's directory for that
  one process. On macOS `fj` ignores that setting, so every Context shares one
  `fj` login, and wiring a project says so.
- **`wb tools install gt` and `wb tools install fj`**, with `installed-gt`,
  `installed-fj` and cached shell completions for both. Every `gt` download
  is checked against the SHA-256 in the release's checksums file. Forgejo CLI
  publishes no checksums, so its release binary is only downloaded after the
  installer tells you so and you agree, and never without a terminal; a
  package from your distribution or Homebrew is used first where there is one.
  A different `gt` or `fj` on your `PATH` (Graphite's CLI is also `gt`) stops
  the install, and is not treated as Gitea's or Forgejo's.

### Changed

- **The host prompt shows the default host** for the CLI being wired, such as
  `Host for fj (Enter for codeberg.org):`.

- **CLI-context wiring reads every per-CLI detail from one place.** The
  `gh`/`glab` differences (default host, credential helper, adopt
  locations, auth check) moved into a single block of descriptor functions,
  ready for more CLIs (workbench-core D153). No behaviour change.

## [1.2.2] - 2026-12-10

### Fixed

- Opening a shell no longer makes the distro offer to install `gh` or `glab` when it isn't installed (Fedora's PackageKit prompt).

## [1.2.1] - 2026-12-08

### Changed

- Updating documentation

## [1.2.0] - 2026-12-02

### Added

- **`wb tools install lazygit` and `wb tools install hunk`.** lazygit is a
  terminal UI for git; hunk is a terminal diff viewer. Both install from the
  upstream release into your home directory (lazygit uses Homebrew on macOS
  and pacman on Arch), only when the download matches the SHA-256 GitHub
  publishes for it. Running the installer again upgrades the tool, and a copy
  that workbench didn't install is left alone. hunk installs the way its own
  installer does (`~/.hunk`, linked from `~/.local/bin/hunk`) and never edits
  your shell startup files. Once lazygit is installed, `lg` opens it.
- **hunk as a `git difftool`.** The gitconfig layer defines `difftool.hunk`
  and selects nothing, so `git difftool` behaves as before until you choose
  it. `git-use-hunk` sets `diff.tool=hunk` for the current repo,
  `git-use-hunk --global` for every repo (remembering the tool it replaced),
  `--off` undoes either, and `--status` shows what is in effect.
  `wb tools install hunk` offers to switch every repo to it.

## [1.1.2] - 2026-11-29

### Changed

- **`wb tools install gh` and `wb tools install yq` on a Mac without Homebrew now say how to get it.**
  The stop used to read only "Homebrew required on macOS" or "brew is required
  on macOS". On a host that has workbench-distro it now names
  `wb tools install brew`; anywhere else it links https://brew.sh.

## [1.1.1] - 2026-11-22

### Fixed

- **The git aliases no longer replace an alias or function you already
  have.** Every alias (`gd`, `gst`, `gcm`, ...) is now defined through
  workbench-core's `workbench_alias_define`. When your shell already uses a
  name, yours is kept and workbench's isn't defined; the first interactive
  shell says so once, and `wb status` lists it. This fixes `bashsource`
  failing with `syntax error near unexpected token '('` on a host that
  defines its own `gd()` function: the `gd` alias made bash read the
  function's name as `git diff`. Same names, same values on a host with
  nothing in the way. Needs workbench-core 2.30.0 or later
  (`core_api: ">=1.10 <2.0"`); `wb update core` first.

## [1.1.0] - 2026-11-21

### Added

- **A project's `ssh_key` is now used.** `git-add-project --ssh-key <path>`
  and `git-update-project --ssh-key <path|none>` write
  `core.sshCommand = ssh -i '<path>' -o IdentitiesOnly=yes` into the
  project's profile, so git over SSH inside that project tree uses that
  key. Before, the manifest field had a writer that nothing called and no
  reader, and the README listed SSH auth as out of scope. The key must be
  a readable file at an absolute or `~/` path with no quote, backtick, `$`,
  backslash or control character in it; a `.pub` file is accepted with a
  warning. `git-list-projects` gains an `SSH KEY` column,
  `git-sync-projects --status` marks a missing key file, and
  `git-sync-projects` writes the key into a profile it recreates.
  Fixes #44.

### Changed

- **Agent and contributor guidance covers the stale-base CHANGELOG trap
  (workbench-core D115).** `AGENTS.md`, `.github/copilot-instructions.md`,
  `CONTRIBUTING.md`, the PR template and the conventional-commits skill
  checklist now say to check, before opening a PR and before any later
  push, that a release which landed on `main` since you branched hasn't
  left your `[Unreleased]` entry inside the released section, and to look
  at the Release run after merging.

### Fixed

- **Values in the generated `includeIf` sections are now validated.**
  `context`, `provider` and `projects_base` went into
  `~/.config/git/project-includes` unchecked, so a `*`, `?`, `[`, `]` or
  `\` changed which directories a project's identity applied to, and a
  quote or newline could end the value and add config of its own. The
  generated `.envrc` values were already checked; these were not. `context` and
  `provider` may now use only letters, digits, spaces, `.`, `_` and `-`,
  and must not start with `-` or `.`; `projects_base` must not contain
  control characters, quotes, backslashes or `* ? [ ]`.
  `git-add-project` refuses a bad value before creating anything.
  `git-sync-projects` and the includes regeneration skip a project with a
  bad `context` or `provider` with a warning (and create no directory or
  profile for it), and refuse a bad `projects_base` without touching the
  existing file. **A project whose names use other characters is left out
  of `project-includes` until renamed in `projects.yml`.** Fixes #45.

## [1.0.2] - 2026-11-12

### Fixed

- **No more host aliases inside module code (workbench-core D110).**
  `gwt-cd` used a bare `cd`, and `shell/git.sh` and `shell/installers.sh`
  called `ls`, `cat`, `cp`, `mv`, `rm` and `find` bare, so a host profile's
  `cd` function, zoxide, `eza` or `bat` ran inside workbench code. They are
  now `builtin cd` and `command ...`. The `cd <dir>` hint that
  `git-add-project` and `git-add-project-cli` print is unchanged. Adds
  `tests/check-no-bare-cd.sh` and `tests/check-cd-wrapper.sh` to keep it
  that way.

### Changed

- **Bug report template asks for OS family and environment separately.**
  The single "Platform" dropdown is replaced by an "Operating system"
  dropdown (Fedora/RHEL, Debian/Ubuntu, Arch, SUSE, other Linux, macOS),
  an optional distribution and version field, and an "Environment"
  dropdown (directly on the OS, container, or WSL2), so a report says
  which distro it ran on and whether that was WSL2 or a container.

## [1.0.1] - 2026-10-27

### Fixed

- **`wb tools install yq` on Arch installs mikefarah's yq v4.** Arch's
  `yq` package is the Python wrapper (kislyuk/yq), not the yq
  workbench-git needs, and with `yay` present the installer went through
  the AUR. It now runs `pacman -S --needed --noconfirm go-yq`, Arch's
  official package for mikefarah's yq, and never uses `yay`. If the
  Python `yq` is already installed, pacman reports the conflict and the
  installer falls back to the verified binary in `~/.local/bin`.

## [1.0.0] - 2026-10-27

### Fixed

- **zsh with `gh` or `glab` installed no longer prints `command not found:
  compdef` at start.** Their cached completions are sourced only after
  zsh's completion system is initialised, with the same guard
  workbench-core uses for `wb`'s own completions.

- **CLI contexts work the first time you `cd` into the project.** direnv
  blocks a new or changed `.envrc` until it is allowed, so after
  `git-add-project-cli` the context's `GH_CONFIG_DIR` was never set and
  `gh auth login` stored credentials in the default `~/.config/gh`.
  workbench-git now runs `direnv allow` on the `.envrc` it generates,
  including one that is already up to date (a project wired before this
  fix). Without direnv installed, the `.envrc` is still written and the
  warning gives the `direnv allow <path>` to run once it is.
- Because the generated `.envrc` is now allowed automatically, the values
  written into it are checked first: the context slug must use only
  `a-z 0-9 . _ -`, the CLI must be `gh` or `glab`, and a host must be a
  hostname with an optional `:port`. Anything else is refused with an
  error and no `.envrc` is written. Anything in `.envrc.local` runs once
  the generated file is allowed (README, "CLI context").
- **`get-git-functions` lists the functions and aliases in zsh too.** The
  hand-written getter used `${BASH_SOURCE[0]}`, which zsh doesn't set, so
  in zsh it printed `(none)`. workbench-core now generates the getter from
  `register.getters[]` (workbench-core D89). Its headers read
  `[INFO] Git identity, project-context, and CLI-wiring helpers —
  functions:` and `… — aliases:`, and it no longer lists itself.

- **`git-cleanup` deletes the right branches.** It read the first column of
  `git branch -vv`, which is `*` for the current branch and `+` for one
  checked out in another worktree, so it ran `git branch -D` on the marker
  (or, unquoted, on file names `*` matched). It now reads each branch's
  upstream state (`%(upstream:track)` is `[gone]`), stops if `git fetch -p`
  fails, and warns instead of failing silently when a branch can't be
  deleted because a worktree has it checked out.
- **`gwt` and `gwt-cd` agree on where worktrees live.** `gwt` created
  `.worktrees/` in the current directory and named `feat/x` as `feat-x`,
  while `gwt-cd` looked for `.worktrees/feat/x` in the current directory.
  `gwt` now always uses `<repo root>/.worktrees/`, from any subdirectory or
  worktree, and `gwt-cd` asks git where a branch's worktree is.
  `gwt-cd main` returns to the main worktree from inside a linked one.
  `gwt --local <branch>` (which ran `git worktree add .` and always failed)
  now creates `./<branch>` in the current directory, slashes as dashes.
- **Setting a signing key no longer breaks every commit on a host without
  gpg.** `git-setup-identity`, `git-add-project` and `git-update-project
  --signing-key` save the key either way, but turn on `commit.gpgsign` and
  `tag.gpgsign` only when gpg is installed, and warn otherwise.
- **No credential helper pointing at a CLI that isn't installed.** CLI
  wiring writes the project's `gh`/`glab` credential helper only when that
  CLI exists (git would otherwise have no helper for the host), and says to
  install it and run `git-sync-projects`, which writes the helper then.
- With `XDG_CONFIG_HOME` set to somewhere other than `~/.config`, CLI
  wiring checks the deployed `~/.config/direnv/lib/workbench-git-context.sh`
  (it checked the XDG path, where it never is) and warns once, with the
  `ln -s` to run, that direnv looks in `$XDG_CONFIG_HOME/direnv/lib`.
- **The `copilot` alias no longer hides a real `copilot`.** It is skipped
  when a `copilot` command is on `PATH` (workbench-ai installs GitHub's
  standalone Copilot CLI under that name); `upgrade-copilot` is unchanged.
- `get-git-functions` says what each function needs:
  `git-projects-base` is listed under yq v4, `git-add-project-cli` under
  "yq v4 (mikefarah/yq), and gh or glab", and `copilot`/`upgrade-copilot`
  under "gh with the gh-copilot extension". `git-projects-base` now fails
  with the yq error, rather than printing an empty path, when the projects
  manifest exists but yq doesn't work.

### Changed

- Requires workbench-core Core API 1.8 (`core_api: ">=1.8 <2.0"`) for the
  generated getter and `_wb_gh_release_asset_url`, which replaces this
  module's own copy in `install-yq` (workbench-core D90).
- Signing-key resolution uses workbench-gpg's public
  `gpg-resolve-signing-key` (when it is defined) instead of its private
  `_gpg_resolve_signing_key`, and `git-setup-identity` now resolves its key
  the same way as `git-add-project` and `git-update-project`. Without
  workbench-gpg the key is used as given, as before.
- The README says `wb tools install <name>`, not
  `install-<name>`.

### Removed

- **`git-remove-untracked`** (an alias for `git-cleanup`). The name says it
  removes untracked files; it force-deletes local branches whose upstream
  is gone. Use `git-cleanup` (or `gitcleanup`).

## [0.3.2] - 2026-10-26

### Fixed

- The "direnv is not installed" warning now points at `wb tools install
  direnv` rather than `install-direnv`, which can't be called from your
  shell. Required by workbench-core's module CI clean-shell check (its
  `docs/decisions-log.md` D94).

## [0.3.1] - 2026-10-24

### Fixed

- **`get-git-functions` now says what the project-management functions
  need.** Without a working mikefarah/yq v4, the seven yq-dependent
  functions are listed under "available once tooling is installed" with
  `yq v4 (mikefarah/yq) — install: wb tools install yq`, instead of only
  "7 more hidden". They are still defined and callable. Requires
  workbench-core Core API 1.7 (`core_api: ">=1.7 <2.0"`, workbench-core
  D86). The README now uses `wb tools install`, not the removed
  `wb tools update`.

## [0.3.0] - 2026-10-21

### Changed

- **Your `~/.gitconfig` stays yours; workbench-git's defaults sit
  underneath it** (workbench-core D82). The module now declares two
  gitconfig layers: workbench-core adds one marked block at the top of
  `~/.gitconfig` including `files/gitconfig` (`init.defaultBranch`,
  push/pull behaviour, colour, the excludes and attributes files) and one
  at the end including `files/gitconfig-contexts` (`profiles/local.inc`
  and your per-project identities). Anything you set outside the blocks
  wins. Opt out with `wb files policy git gitconfig skip`. Needs
  workbench-core 2.19.0 (Core API 1.6).
- **No post-deploy hook, so no `--allow-hooks`.** On the first update, the
  lines the old hook wrote into `~/.gitconfig` are removed (after a
  backup) and replaced by the blocks. `projects.yml` is created by
  `git-add-project` on first use; `git-list-projects` and
  `git-sync-projects` say "No projects yet" instead of failing.
- **`git-setup-identity` writes only the values you enter.** It no longer
  sets `init.defaultBranch`, `push.autoSetupRemote`, `pull.rebase`,
  `color.ui` or the excludes/attributes files — those come from the layer.
- **Works without workbench-shell** (workbench-core D83). With CLI contexts
  configured, the module hooks direnv into your shell itself when nothing
  else has.

## [0.2.3] - 2026-10-21

### Fixed

- **A `core.excludesfile` or `core.attributesfile` you set yourself is no
  longer replaced.** The post-deploy hook and `git-setup-identity` now set
  each only when it's unset, already workbench's, or points at a
  byte-identical copy of workbench's file; otherwise they keep yours and
  say where workbench's is (workbench-core D81, Phase 1 interim).

## [0.2.2] - 2026-10-10

### Security

- **`install-gh` now trusts only the pinned GitHub CLI key(s), stored
  locally** (review follow-up R1, R2; workbench-core D79). Previously a
  downloaded key file passed if it merely contained a pinned key, and the
  whole file was then imported into rpm or installed as the apt keyring, so
  any extra key in it was trusted too; and the dnf/yum repo kept a remote
  `gpgkey=https://...`, so a later `dnf -y` would import whatever that URL
  served. It now uses Core API 1.5's `_wb_dnf_vendor_repo`,
  `_wb_rpm_import_pinned_key` and `_wb_apt_keyring_pinned`: only the pinned
  primary keys are kept, the dnf/yum repo points at a local
  `gpgkey=file://...` copy and is limited to `gh` via `includepkgs`, and the
  repo file is rewritten on every run, replacing one left by an older
  version. A vendor key rotation now fails the install until this module
  ships a new pin.
- **The expired GitHub CLI key is no longer pinned.** Only the current key
  (`...313325`) is trusted. GitHub's served keyring still carries the old
  key (`...716059`, expired 2026-09-05); it is dropped with a warning
  instead of being trusted.

### Fixed

- **`install-gh` key verification always failed in zsh.** The pinned
  fingerprints were a space-separated string relied on to word-split, which
  zsh does not do, so both arrived as one bogus fingerprint. They are now an
  array.

### Changed

- `core_api:` raised to `">=1.5 <2.0"` for the Core API 1.5 vendor-key
  helpers.

## [0.2.1] - 2026-09-24

### Security

- **`GITHUB_PERSONAL_ACCESS_TOKEN` is no longer exported by default.** Both
  the eager, out-of-tree export in `shell/git.sh` and the per-project export
  in `use git_context` (`files/workbench-git-context.sh`) now require
  `export WORKBENCH_GIT_CONTEXT_EXPORT_TOKEN=true` in
  `~/.config/workbench/local/settings.sh` to opt in. An exported token is
  readable by every process the shell starts and typically carries `repo`
  and `workflow` scope.
- **`hooks/post-deploy.sh` no longer deletes the user's own `include.path`
  entries.** It used to run `git config --global --unset-all include.path`
  unconditionally on every run, then re-add only workbench's own two paths —
  silently dropping anything the user had added themselves (e.g. a
  work-identity include, or a `credential.helper` override). It now removes
  only its own two entries (`--fixed-value`) before re-adding them.
- **Installer downloads and third-party keys are now verified before use**
  (findings M3, M4). `install-gh`'s tarball fallback and `install-yq`'s
  binary install now check the downloaded asset's SHA-256 against the
  digest GitHub publishes for that release, refusing to install on a
  mismatch. `install-glab`'s `.deb`/`.rpm`/tarball paths verify against
  GitLab's own release `checksums.txt`. On Fedora, `install-gh` now
  prefers the distro's own signed `gh` package over adding GitHub's
  third-party rpm repo; when it does add that repo, it first verifies the
  repo's signing key against a pinned fingerprint (`rpm --import` only
  runs after that check) and constrains the repo to the `gh` package via
  `includepkgs`. `install-gh`'s Debian/apt path verifies the same pinned
  fingerprint before installing the downloaded apt keyring.
- Requires `workbench-core` Core API `>=1.4` (`core_api:` updated) for the
  new `_wb_fetch_verified`/`_wb_gh_asset_digest`/`_wb_key_has_fingerprint`
  helpers this depends on.

### Changed

- `core_api:` raised to `">=1.4 <2.0"`.

## [0.2.0] - 2026-09-22

### Added

- **Manual `workflow_dispatch` release override.** `release.yml` now
  accepts a `bump_type` (patch/minor/major) input to force a release
  through `workbench-core`'s reusable `module-release.yml`, regardless of
  what Conventional Commits since the last tag would compute — a floor,
  never a downgrade of a higher severity already pending. Manual dispatch
  only runs from `main`. See `workbench-core`'s `docs/decisions-log.md` D64.

## [0.1.2] - 2026-09-16

### Fixed

- yq-gated project-management functions (`git-list-projects`,
  `git-add-project`, `git-add-project-cli`, `git-remove-project-cli`,
  `git-update-project`, `git-remove-project`, `git-sync-projects`) no
  longer appear in `wb functions`/module-getter listings when yq is
  missing or the wrong variant (e.g. `python3-yq` shadowing
  mikefarah/yq v4) — they would previously list but immediately fail
  via `_git_require_yq`. Uses `workbench-core`'s new
  `_wb_alias_availability` predicate convention, backed by a quiet twin
  (`_git_yq_present`) of `_git_require_yq`'s existing version check.

## [0.1.1] - 2026-09-14

### Added

- **Agent-instruction files** (`AGENTS.md`, `CLAUDE.md`,
  `.github/copilot-instructions.md`,
  `.claude/skills/conventional-commits/SKILL.md`) — ports
  `workbench-core`'s D32 agent-instruction topology to this repo. See
  `workbench-core`'s `docs/decisions-log.md` D58.
- **Repo governance files** (`.github/PULL_REQUEST_TEMPLATE.md`,
  `.github/ISSUE_TEMPLATE/{bug_report,feature_request,config}.yml`,
  `.github/CODEOWNERS`, `CONTRIBUTING.md`, `SECURITY.md`) — ports
  `workbench-core`'s D31 governance-file topology to this repo, piloted
  here before the other ten module repos. See `workbench-core`'s
  `docs/decisions-log.md` D60.

## [0.1.0] - 2026-09-09

### Fixed

- Moved `files/attributes`/`files/ignore`'s `deploy:` destination from
  `~/.config/git/` to `~/.local/share/workbench/modules/git/files/` —
  `~/.config/git/` is on `workbench-core`'s `dest` denylist
  (`contracts/manifest-spec.md` §dest validation), so `manifest validate`
  was failing CI for every PR. `core.excludesfile`/`core.attributesfile`
  (set by `hooks/post-deploy.sh` and `git-setup-identity`) now point at the
  new location — no user-visible behaviour change. See README.md's "File
  ownership" table for the full explanation.

### Added

- Added `installed-gh`, `installed-glab`, `installed-yq` — reports install
  status to `wb tools upgrade`/`wb tools list --status` (workbench-core
  §12 D43).
- Initial decomposition from `workbench-precursor` (Wave C): git aliases,
  worktree helpers (`gwt`/`gwt-cd`), multi-context project identity
  management (`git-add-project`/`git-update-project`/`git-remove-project`/
  `git-list-projects`/`git-sync-projects`), CLI context wiring for `gh`/
  `glab` (`git-add-project-cli`/`git-remove-project-cli`), `gh`/`glab`
  shell completions, and `install-gh`/`install-glab`/`install-yq`.
- New `git-setup-identity` (interactive) — replaces the Ansible
  `gitconfig.j2` templating from `workbench-precursor`; no equivalent
  exists in `workbench-core`'s model, since setting git identity requires
  a human.
- `hooks/post-deploy.sh` (`run_on: initial`) scaffolds `projects.yml`,
  `project-includes`, `profiles/local.inc`, and wires
  `core.excludesfile`/`core.attributesfile`/`include.path` — replacing
  Ansible's one-time `~/.gitconfig`/`projects.yml` rendering.

### Changed

- Dropped the `host_vars/localhost.yml` mirror present in
  `workbench-precursor`'s `tools/git.sh` — `workbench-core` has no
  equivalent host_vars concept, so `projects.yml` is now the sole source
  of truth rather than one of two.
