---
name: omarchy-fedora-maintenance
description: Procedures for maintaining this Fedora port of Omarchy. Covers a failed upstream-sync run, a new upstream release (the Stable sync PR), a new upstream package that Fedora lacks (COPR spec), new upstream etc/ files or migrations, testing a branch on the owner's real machine, and recovering from a bad update (snapper, the login screen). Use for any of these, and before changing install.sh, the mappings or the update flow.
---

# Maintaining omarchy-fedora

The always-on rules are in `AGENTS.md` ("Working rules"); this skill holds the
procedures. Since 10 December 2026 the owner's machine installs the port from
the `omarchy-fedora-edge` RPM (`docs/CHANNELS_DESIGN.md`, Phase 2), not from
the checkout.

## Check omedora first

`~/Downloads/omedora` (github.com/AndrewGaspar/omedora) is a Fedora port of
Omarchy 4 that works well, and it has usually met an upstream change before
this port does. Before designing a Fedora answer, see how it handled the
same thing (`git -C ~/Downloads/omedora pull` first; cite `path:line`).

The philosophies differ, so translate rather than copy:

| | omedora | this port |
|---|---|---|
| Upstream | fork, rebased onto pinned releases | `upstream/` vendored unedited, synced nightly |
| Fedora changes | edits upstream files in place (dispatch at the top of `bin/` scripts, gates inside migrations) | shims outside `upstream/`: `fedora/overlay`, `fedora/mappings`, `install.sh` |
| Delivery | RPMs (`omedora-settings.spec`) | RPMs (`omarchy-fedora`, `omarchy-fedora-edge`) built from `upstream/` plus `fedora/` |

Where to look (paths inside the clone; its own docs live in an `omedora/`
folder, e.g. `~/Downloads/omedora/omedora/rebase-workflow.md`). Not to be
confused with omadora (elpritchos), a curated Fedora setup that does not aim to
reproduce Omarchy faithfully, and is not a reference for this port:

- `omedora/rebase-workflow.md`: its checklist for each upstream change type
  (new package, `etc/` drop-in, migration, tool swap), the most reusable part.
- `omedora/architecture.md`, `omedora/update-and-upgrade.md`,
  `omedora/packages.md` (package tiers: Fedora, RPM Fusion, COPR, Flathub).
- `omedora/testing.md` and `test/`, such as `test/migration-gating-test.sh`,
  which `fedora/tests/upstream-migrations-runtime.sh` is adapted from.
- `bin/fedora/`: Fedora versions of upstream commands (package helpers,
  `locale-generate`, `setup-lock`, `update-system-pkgs`).
- `omedora/packaging/copr` and the specs: how it packages for COPR.
- `omedora/CHANGELOG.md`: grep it for an upstream migration or feature
  name to find how it was handled.

## How a change reaches the machine

A push to `main` that touches `upstream/`, `fedora/` or `.copr/` triggers
`.github/workflows/copr-edge.yml`, which builds `omarchy-fedora-edge` in the
COPR (about two minutes). Its version is `<tag>^<commit date>git<sha>`
(`fedora/rpm/omarchy-fedora/make-srpm.sh`). `omarchy update` runs upstream's
`bin/omarchy-update`, whose package step is the overlay's
`fedora/scripts/update-system-pkgs.sh`: `dnf upgrade`, then, if the payload
package changed, a re-exec of the new copy, then the packaged `install.sh --update`
and the Fedora migrations. So merging a
PR ships it to the owner's machine on their next update.

Do all branch work in a worktree under the scratchpad, and leave
`~/Downloads/omarchy-fedora` on `main`. It no longer feeds updates, but running
its `install.sh` on the machine still applies that branch's configuration
steps (it detects the installed RPM and leaves the tree to it):

```sh
git worktree add -q -b <branch> <scratchpad>/<name>-wt origin/main
# ... edit, test, commit, push, gh pr create ...
git worktree remove <scratchpad>/<name>-wt
```

To test a draft PR on the real machine, build its Edge RPM in the worktree
(no root needed) and give the owner the install command; they choose whether
to run it:

```sh
make -f .copr/Makefile srpm outdir=<scratchpad>/srpm \
  spec=fedora/rpm/omarchy-fedora/omarchy-fedora-edge.spec
rpmbuild --define "_topdir <scratchpad>/rpmbuild" --rebuild <scratchpad>/srpm/*.src.rpm
# owner: sudo dnf install <scratchpad>/rpmbuild/RPMS/noarch/omarchy-fedora-edge-*.rpm
#        omarchy update
```

The branch's newest commit is later than `main`'s, so its version sorts
higher and `dnf upgrade` keeps it until the next Edge build from `main`
replaces it. To go back sooner: `sudo dnf distro-sync omarchy-fedora-edge`.
A fresh VM test of a branch still works from a clone of it
(`sudo ./fedora/scripts/install.sh`); its first `omarchy update` then
switches it to the published Edge RPM
(`fedora/migrations/1796936374-switch-to-rpm.sh`).

On 9 December 2026, a checkout left on a draft branch installed 77 untested
`/etc` files on the next update. That route is closed now, but a test RPM
left installed does the same until it is replaced.

## The nightly upstream-sync workflow failed

`.github/workflows/upstream-sync.yml` merges upstream `quattro` into
`upstream/` and runs `fedora/tests/static.sh`. Read the failing test in the
run log (`gh run view --log-failed`). The usual causes:

- **Upstream added a package to `install/omarchy-*.packages`.** Map it in
  `fedora/mappings/packages.yaml`. If Fedora's repos have it (check
  `dnf repoquery`, and whether it is only in Rawhide), map the Fedora name.
  If not, package it in the COPR (below).
- **Upstream added an `etc/` file.** Give it a verdict in
  `fedora/mappings/upstream-etc.conf` (below).
- **Upstream added a migration.** Decide `run` or `skip` in
  `fedora/mappings/upstream-migrations.conf` (below).
- **A command runs a compiled program (`exec omarchy-<name>-core`).** Its Go
  source is `upstream/cmd/omarchy-<name>/`; `fedora/scripts/lib/go-cores.sh`
  builds it into the payload, offline and with the standard library only. A
  module that gains a dependency fails the RPM build and needs vendoring.
- **Upstream added an update step that calls pacman.** Add an override in
  `fedora/overlay/bin/` (see `fedora/overlay/README.md`).

Fix the cause on `main` in its own PR. Once that merges, re-run the workflow
(`gh workflow run upstream-sync.yml`). Anything that refers to a file
only the new upstream has, such as a migration `run` line, belongs in the
sync PR, because the static tests check that it exists in `upstream/` or
`upstream-stable/`.

## A new upstream release (the Stable sync PR)

`.github/workflows/upstream-stable-sync.yml` checks nightly for a `v*` tag
(release candidates excluded) newer than `upstream-stable/.omarchy-fedora-tag`.
On one, it pulls the tag into `upstream-stable/` (`git subtree pull --squash`),
records it, runs `static.sh` against both trees, and opens the draft PR
`chore(upstream-stable): sync Omarchy vX.Y.Z`. The PR body has the overlay
check over both trees and the new migrations and `etc/` files.

- A release is a snapshot of `quattro` that Edge has usually already met, so
  most findings were already decided. What is new is a release-branch
  backport, or a script under an older name (the fingerprint commands were
  renamed after v4.6.1, and `rewrites.py` lists both names).
- Rules, verdicts and mappings are shared by both trees. A check fails on a
  file in either tree with no decision; a rule is stale only once no tree has
  its file. So when Edge renames a script, keep the old name's rule until
  Stable moves past it.
- Merging the PR publishes Stable (`copr-stable.yml`). Test it first: build
  the Stable RPM from the PR branch (as in "How a change reaches the machine",
  with `spec=fedora/rpm/omarchy-fedora/omarchy-fedora.spec`) on a Stable
  machine or VM.
- On a subtree conflict the workflow opens an issue instead. Pull by hand
  with `git subtree pull --prefix upstream-stable --squash
  https://github.com/omacom/omarchy.git vX.Y.Z` (git-subtree is a separate
  Fedora package), then update `.omarchy-fedora-tag`.

## Adding a package to the COPR (`whelanh/omarchy`)

The model is `fedora/rpm/ssh-tpm-agent/` (PR #124). It repacks upstream's
release binaries, builds the man pages, and renders the systemd units.
Touch all of these:

- `fedora/rpm/<pkg>/<pkg>.spec`
- `fedora/rpm/manifest.yaml`, `fedora/mappings/packages.yaml`,
  `fedora/mappings/repositories.yaml`
- The published and default package counts, which appear in prose. At PR #124
  they were 42 published and 39 default. Grep for the old numbers in
  `README.md`, `COMPATIBILITY.md`, `Ongoing_Update_Maintenance.md`,
  `docs/CHANNELS_DESIGN.md`, `fedora/rpm/README.md`, `fedora/rpm/copr/README.md`,
  `fedora/rpm/copr/create-project.sh`, `fedora/scripts/install.sh` and
  `fedora/scripts/lib/deps.sh`.
- `fedora/tests/static.sh`

After the PR merges, submit the build as `fedora/rpm/copr/README.md`
describes (`bash fedora/rpm/copr/submit-builds.sh`; it needs a `copr-cli`
token). Check that it succeeded for every chroot (f44, f45, rawhide) with
`copr-cli list-builds whelanh/omarchy` before re-running the sync. Do not run downloaded binaries to inspect them: read the upstream
source instead.

## Upstream `etc/` files

Upstream's `etc/` is the payload of the Arch package `omarchy-settings`.
`fedora/scripts/lib/upstream-etc.sh` installs it on every update, following
the verdicts in `fedora/mappings/upstream-etc.conf`:

- `install`: copied as written.
- `adapt`: wanted, but held back until something Fedora-specific is done.
- `port`: the port ships its own version.
- `splash`: waits for the boot-splash decision.
- `skip`: Arch-only, or Fedora has its own mechanism.

Every verdict line gives a reason. `upstream-etc.sh report` lists each file
with its verdict, and `upstream-etc.sh check` fails on a file that has no
verdict. The full reasoning is in `docs/UPSTREAM_ETC_AUDIT.md`. Before
choosing `install`, check:

- **Paths and IDs:** Arch paths (`/usr/lib/ufw`) and Arch UIDs (cups 209)
  differ on Fedora.
- **Distro choices:** Fedora uses firewalld (the owner decided to keep it),
  chrony rather than timesyncd, and SELinux in enforcing mode (does the file
  need a label?).
- **Who handles the behaviour:** a drop-in can assume Omarchy deals with
  something that the port's SDDM login screen does not. Example: logind's
  `HandlePowerKey=ignore` needed a power-key binding in
  `fedora/sddm/hyprland.lua`. Upstream's greeter is greetd; the port's is
  SDDM running Hyprland.
- **Side effects on the first boot:** journald's `SystemMaxUse=100M` deleted
  the logs that were needed to diagnose a failure.

## Upstream migrations

`bash fedora/scripts/lib/upstream-migrations.sh report` lists each with its
decision. Mark a migration `run` only if every command it calls works on
Fedora: it must not call pacman, and any file or package it waits for must
already be installed (exit 75 defers it until the next update). Otherwise mark
it `skip`, with a reason. Machines mark skipped migrations as done, so turning
a skip into a `run` later changes nothing on them. Deliver the effect through
`install.sh` instead.

Hardware fixes that only check the machine (`omarchy-hw-*`) run by default
(decided 10 December 2026). The owner's view: run them, and add a `skip` line
if one fails. Read them rather than judging by the title: the NVIDIA and
fingerprint-PAM ones that looked risky turned out to be no-ops or identical
on Fedora (the port uses upstream's fingerprint PAM setup unchanged). The
report's **review** label means the default rule skipped a migration only for
`omarchy-pkg-*`: decide it in the sync PR by the rule in `UPDATING.md`. It
does not stay pending: an unanswered review is marked done as a skip at the
next update.
`fedora/tests/upstream-migrations-runtime.sh` runs every `run` migration in a
sandbox and fails on any call to an Arch tool. Run it with `-v` and the files
you are about to mark `run`.

## Testing

- **Static tests:** `python3 fedora/tests/static-parallel.py` runs the sections of
  `fedora/tests/static.sh` side by side, in about a minute; CI runs `static.sh`.
  Compare the pass count with `main`'s at the same time, not with a number
  from an earlier session.
- **Hyprland Lua configs:** `Hyprland --verify-config --config <file>` checks
  them, and it does evaluate binds. Confirm a check catches errors by giving
  it a deliberately broken copy.
- **Scripts that run as root:** give them environment overrides that only
  work for non-root, as upstream does (`OMARCHY_LOCALE_REGISTRY`), and test
  them with a stub `dnf` and stub inputs. Example:
  `fedora/overlay/bin/omarchy-locale-generate`.
- **The agent has no passwordless sudo.** For root-only state, give the owner
  the exact command. Their text console may not show your reply, so put
  longer procedures in a script in their home directory.

## Recovering on the owner's machine

- **Snapshots:** the machine uses snapper with grub-btrfs. `omarchy update`
  snapshots first. Undo with `sudo snapper -c root undochange N..0`. Do not use
  `snapper rollback`, which expects snapper's own subvolume layout. Booting a
  snapshot from the GRUB menu is read-only triage. Confirm which root booted
  with `findmnt /` and `/proc/cmdline` (`subvol=root` is the normal one).
- **The login screen does not appear:** the SDDM greeter runs Hyprland as
  the `sddm` user (uid 978). Its log is in `/run/user/978/hypr/*/hyprland.log`,
  which is in memory and is lost at reboot. From a text console
  (Ctrl+Alt+F3), have the owner run `sudo bash ~/greeter-capture.sh` before
  rebooting. On 9 December 2026 it failed on three boots in a row with
  "There are no outputs", then booted normally. The cause is not yet known.
  The laptop has two GPUs (AMD amdgpu and NVIDIA nouveau). Upstream makes
  greetd wait for the GPU (`omarchy-system-wait-drm`); the port's SDDM does
  not.
