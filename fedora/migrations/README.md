# Fedora-native migrations

`omarchy update` runs the scripts in this directory exactly once each (as
root), in filename order, and records completion in
`/var/lib/omarchy-fedora/migrations/`. They run during the package step of
`omarchy update`, before upstream's own `omarchy-migrate`. That one runs
upstream's migrations, apart from the Arch-only ones that
`fedora/scripts/lib/upstream-migrations.sh` marks done (see UPDATING.md,
"Upstream migrations").

## When to add one

Add a timestamped `.sh` script here when an upstream change needs a one-time
action on Fedora that `dnf upgrade` + the userspace tree sync can't do on
their own. The two cases are:

1. **Package removal/replacement** — when upstream drops or renames a package.
   The new package is added to the COPR + `fedora/packages/*.txt`, but dnf does
   not auto-remove the obsolete one, so a migration does it explicitly.
2. **Fedora's half of a skipped upstream migration**: when an upstream
   migration is skipped because it drives pacman or Arch tooling, but the
   change behind it matters on Fedora too (a config rewrite that sits next to
   a package swap, for example). Distro-neutral config migrations need nothing
   here: upstream's own migration runs.

## Example: upstream replaces `oldPackage` with `newPackage`

1. Add a `newPackage` SPEC under `fedora/rpm/`, mark it `verified`, build +
   submit to the COPR.
2. Drop `oldPackage` from `fedora/rpm/manifest.yaml` (and add it to both
   `retired-packages.conf` files if it was first-party).
3. Add a migration here, e.g. `1789000000-replace-oldPackage.sh`:

```sh
#!/bin/bash
# Replace oldPackage (retired upstream) with newPackage.
set -euo pipefail
dnf -y remove oldPackage
# newPackage is installed on the next dnf upgrade (or immediately):
dnf -y install newPackage
```

The timestamp (Unix epoch) determines run order and must increase; use
`date +%s`.

## Exit codes

`omarchy update` treats the three cases differently:

| exit | meaning | marker written | update reports |
|---|---|---|---|
| `0` | done | yes | nothing |
| `75` (`EX_TEMPFAIL`) | precondition not met yet, retry later | no | `deferred` |
| anything else | failed | no | `failed` |

Use `75` when the script can tell that the machine simply is not ready — for
example when a replacement package has not been published in the COPR yet.
Never exit `0` without doing the work: that records the migration as complete
and it will not run again.

If a retirement is the reason for the wait, add the old→new pair to
`fedora/mappings/retired-replacements.conf` as well, so `omarchy_fedora_prune_retired`
does not remove the old package (and leave the user without the capability)
before the new one is installed.

## Rules

- Scripts run as root (they are invoked with `sudo` from `omarchy update`).
- For work in users' home directories, take the users from
  `fedora/scripts/lib/users.sh`: a uid range alone also matches service accounts.
- Use `set -euo pipefail`; a non-zero exit leaves no marker, so the script
  retries on the next update.
- Prefer `dnf` for package operations; never `pacman`/`yay`.
- Keep them idempotent where possible (they normally run once, but a marker
  could be lost if `/var/lib` is reset).
- Do not add a script for something the userspace tree sync already handles
  (new default config ships with the tree itself).
