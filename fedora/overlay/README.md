# Fedora overlay for upstream `bin/`

`omarchy update` on Fedora runs **upstream's own `bin/omarchy-update`**: its
screens, logging, sudo keepalive, snapshot, migrations, mise step and restart
prompt. Only the steps that drive pacman are replaced. The vendored
`upstream/` tree is never edited. `install.sh` (and so every `omarchy update`)
generates the replacements and installs them into `/usr/share/omarchy/bin`
after copying the tree.

There are two kinds of replacement:

| Kind | Where | Used for |
|---|---|---|
| Whole-file override | `bin/<name>` | Steps that are pacman/Arch-only end to end: keyring, AUR, orphans, cache prune, Apple Silicon graphics, the mkinitcpio log check, and the package step itself |
| Targeted rewrite | `rewrites.py` | Scripts that are distro-neutral except for a line or two: `omarchy-update` (AUR check, support link) and `omarchy-update-restart` (kernel ownership via `rpm -qf`) |

`@OMARCHY_FEDORA_ROOT@` in an override is replaced with the checkout's path.

## Keeping it in step with upstream

`upstream.sha256` records the upstream file each whole-file override replaces.
`fedora/scripts/lib/overlay.py check` (part of `fedora/tests/static.sh`, so of
the nightly upstream-sync job) fails when:

- upstream changed a file that has a whole-file override (review the change,
  carry anything relevant into the override, then refresh the hash), or
- a rewrite's `old` text no longer occurs exactly once in upstream's file.

After reviewing, refresh the recorded hashes with:

```bash
python3 fedora/scripts/lib/overlay.py hashes --write
```

## The package step

`bin/omarchy-update-system-pkgs` runs `fedora/scripts/update-system-pkgs.sh`.
That script takes the place of upstream's `pacman -Syu`, which also delivers
the new Omarchy tree:

1. fast-forward this checkout (`git pull --ff-only`, see UPDATING.md),
2. `dnf upgrade` (best-effort, in its own systemd scope),
3. `install.sh --update`: reinstall the Omarchy tree and this overlay,
4. run the Fedora migrations (`fedora/migrations/`),
5. mark the upstream migrations Fedora skips as done
   (`fedora/mappings/upstream-migrations.conf`).

Upstream's `omarchy-migrate` then runs the remaining upstream migrations as
the next step of `omarchy-update`.
