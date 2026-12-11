# Phase 2: RPM delivery and Stable / Edge channels

Status: **implemented** (December 2026). All four rollout stages (section 10)
have shipped: the port is delivered as the `omarchy-fedora` (Stable, the
default for new installs) and `omarchy-fedora-edge` (Edge) RPMs from COPR
`whelanh/omarchy`, and checkout installs were moved to Edge by the switch-over
migration. The one piece left for later is `dev-link.sh` (the dev channel; see
Open questions 3). The "As built" notes record where the result differs from
the design. For how to use the channels, see README ("Channels") and
UPDATING.md; this document is the design record.

Phase 1 (`omarchy update` runs upstream's own `omarchy-update` with a Fedora
overlay, PR #121) is the base this builds on.

## Goals

1. Deliver the Omarchy tree and this port's Fedora layer as an **RPM**, so
   `dnf` delivers updates the way pacman delivers them on Arch. No more git
   checkout on users' machines.
2. Offer two channels, like upstream's `stable` and `edge`:
   - **Stable**: upstream's tagged releases (v4.6.0, v4.6.1, ...). The default
     for new installs.
   - **Edge**: upstream's `quattro` branch, synced nightly (what everyone runs
     today). Existing users move here.
3. Keep the git checkout as a developer-only **dev** channel.
4. Bring every existing user over with no manual steps beyond the
   `omarchy update` they already run.

Decisions already made (see the discussion that led here):

| Question | Decision |
|---|---|
| COPR layout | One project, the existing `whelanh/omarchy`, with two package names |
| How Stable tracks releases | One branch (`main`), two vendored upstream trees |
| Versions | Stable `<tag>-<rev>`, Edge `<tag>^<timestamp>git<sha>` (below) |
| The checkout | `omarchy update` stops pulling; the checkout becomes the dev channel |
| Fedora releases | Edge: 44, 45 and Rawhide. Stable: 44 and 45. Rawhide is always Edge |

## 1. Repository layout

```
upstream/          omacom/omarchy quattro, synced nightly          -> Edge
upstream-stable/   omacom/omarchy at the latest release tag        -> Stable
fedora/            one Fedora layer for both
  rpm/omarchy-fedora/omarchy-fedora.spec   the payload spec (both channels)
.copr/Makefile     builds the SRPM for either channel (COPR make_srpm)
```

`upstream-stable/` is a second squashed `git subtree`, pulled from a release
tag instead of a branch (stage 3 vendored `v4.6.1`):

```bash
git subtree pull --prefix upstream-stable --squash upstream v4.6.1
```

Upstream's release tags sit on release branches, not on `quattro` (`v4.6.0` is
not an ancestor of `quattro`). That does not matter to a squashed subtree,
which only takes the tree at the tag.

`upstream-stable/.omarchy-fedora-tag` records the tag it holds (e.g. `v4.6.1`),
for the sync job and the RPM version.

As built (stage 3): `v4.6.1` and `quattro` differ in 194 commits one way and
52 the other. What the Fedora layer meets is small: one package list entry
(`omarchy-boot-secure`, in a list the layer does not read), two
hardware-specific migrations (Wi-Fi power save; skipped as `install/hardware`),
no new `etc/` files, and the fingerprint commands under their older names
(`omarchy-setup-security-fingerprint`, `omarchy-remove-security-fingerprint`),
which the same rewrite rules cover. Each SRPM carries only its own tree.

**Why one branch and not a `stable` branch:** a Fedora fix lands once, on
`main`, and reaches both channels in the same commit. With a `stable` branch,
every fix would have to be cherry-picked, because merging `main` would also
bring `main`'s nightly `upstream/` over the pinned release.

**What it costs:** the repository carries a second copy of upstream, and the
Fedora layer must work with both trees. A release is an older snapshot of the
same code, which the layer already handles. CI enforces it (section 6).

## 2. The packages

Both live in `whelanh/omarchy` beside the 44 first-party apps. Every current
user already has that COPR enabled.

| Package | Built from | Chroots |
|---|---|---|
| `omarchy-fedora` | `upstream-stable/` + `fedora/` | fedora-44, fedora-45 |
| `omarchy-fedora-edge` | `upstream/` + `fedora/` | fedora-44, fedora-45, rawhide |

One spec builds both, selected by a macro (`%{channel}`), so the two cannot
drift apart. Each package:

- `Provides: omarchy` and `Provides: omarchy-fedora-payload`, and
  `Conflicts:` the other. Exactly one is installed, and switching is one
  atomic `dnf swap`.
- **Owns `/usr/share/omarchy`**: the upstream tree with the Phase 1 overlay
  already applied at build time (generated `omarchy-update`,
  `omarchy-update-restart`, the other overrides and rewrites, fingerprint
  setup among them, and the `omarchy-pkg-*` shims). Installed paths stay exactly upstream's, so every
  upstream script keeps working unchanged (omedora does the same).
- **Owns `/usr/bin/omarchy` and `/usr/bin/omarchy-*`**, as symlinks into the
  tree (today `install.sh` creates them).
- **Owns `/usr/share/omarchy-fedora/`**: the Fedora layer in
  `/usr/share/omarchy-fedora/fedora/` (`scripts/`, `mappings/`, `migrations/`,
  `packages/`, `overlay/`, `system/`, `sddm/`), so the update and setup scripts
  run from the package instead of a checkout. It keeps the checkout's
  `fedora/` level, so every `$OMARCHY_ROOT/fedora/...` path works unchanged,
  and `/usr/share/omarchy-fedora/upstream` links to `/usr/share/omarchy`.
  `fedora/scripts/build-tree.sh` assembles all of this at build time.
- **Ships `/etc/skel/.local/state/omarchy/migrations/*`**: a marker per shipped
  upstream migration. A user account created later starts at the shipped
  level, as upstream's first install does (omedora does this too).
- **`Recommends:` the base package set** (`fedora/packages/base.txt`,
  `desktop.txt`, `applications.txt` and the default first-party apps).
  `dnf upgrade` then installs a package a new release adds, which replaces
  today's backfill step. Weak dependencies are deliberate: a package missing
  on one Fedora release must not make the whole payload uninstallable (today's
  `--skip-unavailable`). Removals stay in `fedora/migrations/` and
  `retired-packages.conf`.

`omarchy-fedora` is the Stable name because Stable is the default. Upstream
names its edge packages the same way (`omarchy` and `omarchy-dev`).

## 3. Versions

| Channel | Version-Release | Example |
|---|---|---|
| Stable | `<tag>-<rev>` | `omarchy-fedora-4.6.1-3.fc45` |
| Edge | `<tag>^<YYYYMMDDHHMM>git<sha>-1` | `omarchy-fedora-edge-4.6.1^202612081530git1a2b3c4d-1.fc45` |

- **Stable `<rev>`** counts the commits to `main` since `upstream-stable/` last
  changed. It restarts at 1 with each new tag, and rises with every Fedora-layer
  change in between.
- **Edge** uses Fedora's snapshot convention: `^` sorts after `4.6.1` and before
  `4.6.2`. The timestamp is the commit time, so every new build sorts higher.
  `<tag>` is the newest release tag in `upstream-stable/`, because `quattro`'s
  own `version` file is not a release number (`4.0.0.alpha`).
- `.copr/Makefile` computes both from git when it builds the SRPM, so nothing
  is bumped by hand.
- `omarchy-version` (overridden in the overlay) reports the package version.
  As built (stage 4): the payload's Version-Release without the dist tag,
  `4.6.1-3` or `4.6.1^202612101846git8058f42c-1`, because its callers
  (snapper's snapshot description, `omarchy rollcall`) want a bare version;
  `omarchy-version-channel` names the channel beside it.

## 4. How updates work after Phase 2

`omarchy update` is still upstream's `omarchy-update`, now from the RPM. The
package step (`/usr/share/omarchy-fedora/scripts/update-system-pkgs.sh`):

1. runs `dnf upgrade` (own systemd scope, as in Phase 1). That delivers the new
   `omarchy-fedora[-edge]` RPM, whose new tree and Fedora layer land the way
   pacman lands upstream's: by rename, so the running update is unaffected;
2. re-executes itself from the newly installed copy when the RPM changed it;
3. reconciles the machine and the user: `omarchy-fedora-setup --update`,
   today's `install.sh --update` minus the steps the RPM now owns (the tree
   copy, the overlay, the `/usr/bin` links, the package backfill). What is left
   is system config (services, display manager, snapper, sysctl/udev/dracut)
   and per-user state;
4. runs the Fedora migrations, then marks the Arch-only upstream migrations done
   (both as in Phase 1).

There is no `git pull`. The Phase 1 auto-pull code stays only for the dev
channel.

An RPM's install scriptlets run as root and cannot touch anyone's home
directory. Per-user work (config seeding, migration state, mise) therefore
stays in `omarchy update` and in first login, the same split upstream uses.

## 5. Channels

`omarchy channel set <stable|edge|dev>` and `omarchy channel current` are
upstream's commands (`omarchy-channel-set`, `omarchy-channel-current`). They
drive pacman, so they become overlay overrides:

| Command | On Fedora |
|---|---|
| `channel set stable` | `dnf swap omarchy-fedora-edge omarchy-fedora`, then `omarchy update`. Refused on Rawhide |
| `channel set edge` | `dnf swap omarchy-fedora omarchy-fedora-edge`, then `omarchy update` |
| `channel set dev` | needs a checkout: see below |
| `channel current` | `rpm -q` on the two package names; `dev` when `OMARCHY_PATH` points elsewhere |
| `omarchy-version-channel` | same answer as `channel current` (upstream reads pacman's mirror list) |

**Moving from Edge to Stable can be a downgrade:** Edge is ahead of the last
release, so the swap can install an older tree. Migrations never run backwards,
so config Edge already migrated stays migrated. Upstream has the same behaviour
for edge to stable, and the command says so before it acts.

**The dev channel** keeps the payload RPM installed (it carries the
dependencies), and points `OMARCHY_PATH` at a tree built from a checkout:
`fedora/scripts/dev-link.sh` assembles `upstream/` plus the overlay into
`~/.local/share/omarchy-dev` and sets `OMARCHY_PATH` there. Upstream's
`omarchy-update-dev` already runs only when `OMARCHY_PATH` is not
`/usr/share/omarchy`. The Fedora override of it does `git pull --ff-only` and
rebuilds the tree, so the Phase 1 auto-pull logic lives on there.

As built (stage 4): `omarchy-channel-set`, `omarchy-channel-current`,
`omarchy-version` and `omarchy-version-channel` are whole-file overrides in
`fedora/overlay/bin` (tested by `fedora/tests/channel.sh`). `channel set`
checks the target package is available before anything (which covers Rawhide
and a Fedora release the COPR does not build yet), asks before moving to
Stable, then runs `dnf swap` and `omarchy update -y` under upstream's update
log. `rc` and `dev` are refused with a reason; the menu still lists them,
because the menu is upstream's file. The dev channel (`dev-link.sh`) is not
built yet.

## 6. Build and sync automation

**Two upstream syncs:**

| Workflow | Watches | Updates | Cadence |
|---|---|---|---|
| `upstream-sync.yml` (exists) | `quattro` | `upstream/` | nightly |
| `upstream-stable-sync.yml` (new) | the newest non-rc `v*` tag | `upstream-stable/` | nightly check; a PR only on a new tag |

Both open a draft PR with the Phase 1 report: static tests, `overlay.py report`
and the decision for each new migration, run against the tree the PR changes.
`overlay.py` and `upstream-migrations.sh` gain an `--upstream <dir>` option. The
static tests run against both trees, so a Fedora-layer change that breaks
either channel fails CI.

As built (stage 3): the checks that read upstream (`overlay.py check`,
`upstream-etc.sh check`, the package mappings, the `upstream-migrations.conf`
names) take every vendored tree by default. A file in either tree needs its
decision; a rule or verdict is stale only when no tree has its file, because
Stable lags Edge by up to a release. Per-tree tests in `static.sh` build the
Stable tree and fill the Stable spec. The PR CI builds both payload RPMs.

**Builds:** a workflow on pushes to `main` builds through COPR's API
(`copr-cli build-package`, with a COPR token as a repository secret) and picks
the chroots per package:

- a change under `upstream/` or `fedora/` rebuilds Edge;
- a change under `upstream-stable/` or `fedora/` rebuilds Stable.

A Fedora fix therefore ships to both channels from one merge. `auto-update.sh`
and the 44 first-party app specs are untouched.

As built (stage 3): `copr-edge.yml` and `copr-stable.yml` hold only the path
triggers and call `copr-publish.yml`. Stable passes `exclude_chroots:
rawhide`, matched against the project's chroots at build time, so a chroot
added later is built for Stable unless it is Rawhide.

## 7. Bringing existing users over

Every existing install runs the Phase 1 flow, which fast-forwards its checkout
on each `omarchy update`. That is the delivery channel for the switch:

1. Build and publish `omarchy-fedora-edge` first (rollout step 1, below).
2. Merge a Fedora migration, `fedora/migrations/<ts>-switch-to-rpm.sh`. On each
   machine's next `omarchy update` (after the snapshot), it runs
   `dnf install omarchy-fedora-edge`. The RPM takes over `/usr/share/omarchy`
   and the `/usr/bin/omarchy-*` links. Those files were copied there by
   `install.sh` and belong to no package, so rpm replaces them without
   conflict. The migration then deletes what is left in `/usr/share/omarchy`
   that the RPM does not own (`rpm -qf`): `install.sh` copies with `cp -au`,
   which never deletes, so a machine installed in September had about 2,900
   files upstream has since removed (the manual, tests, 48 commands, 9
   migrations), and rpm never removes files it does not own.
3. The rest of that update already runs the RPM's copies of the later steps.
   From then on the package step no longer pulls, and the checkout is unused.
   The migration prints that the checkout can be deleted, or kept for
   `omarchy channel set dev`.
4. Users stay on Edge, the closest to what they run today. Any of them can
   `omarchy channel set stable`.

The migration defers (`exit 75`) until the Edge RPM is published for the
machine's Fedora release.

As built (`fedora/migrations/1796936374-switch-to-rpm.sh`, stage 2):

- `dnf install --setopt=install_weak_deps=False omarchy-fedora-edge`: the
  checkout's update has already installed the package set, so the switch pulls
  in nothing else, and a package the user removed stays removed. If dnf fails
  (a conflict, the network), the migration defers and nothing has changed.
- It removes unowned files only once `rpm -qf /usr/share/omarchy/bin/omarchy`
  names a package, so it can never empty a tree the RPM does not own. What it
  removes (files, and `/usr/bin/omarchy-*` links left pointing at them) is
  archived in `/var/lib/omarchy-fedora/switch-to-rpm/removed-<date>.tar.gz`.
  The cleanup is `fedora/scripts/lib/unowned-tree.sh`; on the owner's laptop a
  dry run counted 3,023 files (99 MB) and 48 links.
- On a machine installed from the RPM it only runs the cleanup, which finds
  nothing.
- A checkout's `install.sh` run afterwards sees the payload installed and
  skips the steps the RPM owns, as the packaged copy does. Archive installs (no `.git`) never receive Fedora-layer
changes, so they need a fresh install. The announcement will say so.

## 8. New installs

With the payload in COPR, installing no longer needs a clone:

```bash
sudo dnf copr enable whelanh/omarchy
sudo dnf install omarchy-fedora          # or omarchy-fedora-edge
sudo omarchy-fedora-setup                # today's install.sh: repos, services, display manager, user config
```

`omarchy-fedora-setup` is `install.sh` shipped in the RPM. It keeps its flags
(`--with-session-chooser`, `--nvidia`, ...), refuses `omarchy-fedora` (Stable)
on Rawhide, and points Rawhide users to Edge. A one-line `boot.sh` wrapper can
come later.

How the packaged copy knows (stage 1c): `build-tree.sh` writes
`/usr/share/omarchy-fedora/packaged`. When `install.sh` finds that marker next
to its layer, it skips the tree copy, the overlay, the `/usr/bin` links, the
`omarchy-pkg-*` shims and the version file, and in `--update`
it only prunes retired packages instead of backfilling (new packages arrive as
Recommends). `update-system-pkgs.sh` with the marker never downloads a tree,
and re-executes itself (`OMARCHY_FEDORA_REEXEC=1`) when `dnf upgrade` changed
the package that provides `omarchy-fedora-payload`.

A checkout's `install.sh` has no marker, so on a machine that also has the RPM
it would still copy over the files the RPM owns. Stage 2 (the switch-over)
has to stop that: the checkout's install refuses those steps, or leaves them
to the dev channel, once `rpm -q omarchy-fedora-payload` succeeds.

## 9. Risks and how they are handled

| Risk | Handling |
|---|---|
| A package retired on Edge is still in Stable's release | `retired-packages.conf` pruning skips a package the installed tree's `install/omarchy-base.packages` still lists |
| Stable needs an older first-party app than the COPR's latest | Rare: apps rarely change interface between releases. If it happens, the Stable spec pins it (`Requires: app < x`), or the app gets `hold:` in `fedora/rpm/manifest.yaml` |
| The Fedora layer breaks on one tree only | Static tests run against both trees in every PR |
| An unowned file blocks the RPM on an unusual install | The switch migration checks `rpm -qf` for conflicts first, and on a conflict defers with a message instead of forcing |
| The switch-over fails partway | It runs after upstream's pre-update snapshot; dnf transactions are atomic |
| `dnf system-upgrade` to a Fedora release the COPR does not build yet | Out of scope here (omedora's `omedora-upgrade-fedora` is the model). Noted for later |

## 10. Rollout

Each step ships on its own and is tested before the next:

1. **Edge RPM (no users affected).** Spec, `.copr/Makefile`, build workflow,
   overlay applied at build time, `omarchy-fedora-setup`. Test: fresh F45 VM
   (VirtManager) installed from the RPM.
2. **Switch-over.** The migration from section 7, tested on one laptop first,
   then merged and announced.
3. **Stable.** `upstream-stable/` at the current tag, the second sync workflow,
   the Stable package. Test: fresh F45 VM on Stable, plus an Edge-to-Stable swap
   on the second laptop.
4. **Channels and docs.** The `channel set/current` overrides, `dev-link.sh`,
   README install instructions (Stable as the default), UPDATING.md. (As built:
   everything but `dev-link.sh`, which is left for later.)

## Open questions

1. **Package split.** Upstream ships two packages per channel: `omarchy`
   (runtime) and `omarchy-settings` (`/etc` drop-ins, units, skel). This design
   ships one, which is simpler. A split would let the `/etc` files upstream
   delivers through `omarchy-settings` arrive by RPM too. Phase 1 skips the
   migrations that wait for those files (`exit 75`) for exactly this reason.
   Shipped as one package; the split is still open, now that Phase 2 works.
2. **Upstream's rc channel.** Not offered. It could be added later as a third
   package built from the newest `-rc` tag.
3. **Where the dev tree lives** (open: `dev-link.sh` is not built yet).
   `~/.local/share/omarchy-dev` is proposed.
   Upstream uses the checkout itself (`~/omarchy`), which needs no overlay
   build.
