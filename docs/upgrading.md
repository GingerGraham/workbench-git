# Upgrading

Notes for moving to a newer workbench-git from an older one.

## From a version that used a post-deploy hook

Older versions ran a hook after each update. It wrote these four lines straight into your `~/.gitconfig`:

```text
core.excludesfile ~/.local/share/workbench/modules/git/files/ignore
core.attributesfile ~/.local/share/workbench/modules/git/files/attributes
include.path ~/.config/git/profiles/local.inc
include.path ~/.config/git/project-includes
```

Current versions have no hook, so `wb add git` needs no `--allow-hooks`. Instead workbench adds two marked blocks to `~/.gitconfig`: one at the top with the defaults, and one at the end with your project identities.

On the first update to a current version, workbench:

1. backs up your `~/.gitconfig`;
2. removes exactly those four lines, and only when they match exactly;
3. adds the two blocks in their place.

A line that doesn't match exactly is left alone, and you get a warning that names it. Delete it yourself if you no longer want it.

Nothing else changes. `projects.yml`, your profiles and `local.inc` stay as they are.

To check what workbench now manages, run `wb files status git`. To put your `~/.gitconfig` back as it was, see [Your config files](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/config-files.md#putting-things-back).

## Related

- [Reference](reference.md#files): every file this module touches.
