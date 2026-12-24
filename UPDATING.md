# UPDATING

## End-user update

```bash
omarchy update
```

`omarchy update` runs **upstream Omarchy's own `omarchy-update`**, the same
script Arch installs run, with the same screens, update log
(`/tmp/omarchy-update.log`), pre-update snapshot, migrations, mise step and
restart/reboot prompts. Only the steps that drive pacman are replaced, by the
Fedora overlay in [`fedora/overlay/`](fedora/overlay/README.md):

| Upstream step | On Fedora |
|---|---|
| `omarchy-update-pkg-prune` (paccache) | reports orphaned snapper metadata; dnf keeps no package cache |
| `omarchy-snapshot create` | upstream's, unchanged (snapper) |
| `omarchy-update-keyring` | nothing to do (dnf checks repo keys per transaction) |
| `omarchy-update-system-pkgs` (`pacman -Syu`) | `fedora/scripts/update-system-pkgs.sh`, below |
| `omarchy-migrate` | upstream's, unchanged; Arch-only migrations are marked done first |
| `omarchy-update-orphan-pkgs` | nothing to do (no automatic `dnf autoremove`) |
| `omarchy-update-aur-pkgs` | nothing to do (no AUR) |
| `omarchy-update-restart` | upstream's, with the kernel check asking whether the running kernel is the newest installed (dnf keeps old kernels) |
| everything else | upstream's, unchanged |

The package step, `fedora/scripts/update-system-pkgs.sh` (run from the
installed package, `/usr/share/omarchy-fedora`), does what `pacman -Syu` does
for an Arch install, which also delivers the new Omarchy tree:

1. **Upgrade Fedora packages**: `dnf --refresh upgrade`, including the
   payload package, `omarchy-fedora` (Stable) or `omarchy-fedora-edge` (Edge),
   and the first-party RPMs, all from the `whelanh/omarchy` COPR. The payload
   holds the Omarchy tree with the overlay already applied, the `omarchy-*`
   commands and the Fedora layer; packages a new release adds arrive as its
   weak dependencies. The upgrade runs in its own systemd scope (as upstream
   runs pacman), so a systemd upgrade cannot kill the transaction.
   Best-effort: a transient repo or COPR conflict warns and the update
   continues. When the payload changed, the step restarts from the new copy
   of itself.
2. **Configure the machine**: the packaged `install.sh --update` (what
   `omarchy-fedora-setup --update` runs) re-applies system config (services,
   the login screen, snapper, udev, dracut) and your user's state, removes
   retired packages, and installs upstream's `etc/` tree into `/etc`, the
   files Arch gets from the `omarchy-settings` package, minus those
   [`fedora/mappings/upstream-etc.conf`](fedora/mappings/upstream-etc.conf)
   excludes (see "Upstream etc/ files" below).
   It also retries any package of Omarchy's set that setup could not install
   because Fedora or a COPR had no working build that day, and names those still
   missing. They are listed in `/var/lib/omarchy-fedora/missing-packages`.
3. **Fedora migrations**: `fedora/migrations/*.sh`, once each, as root.
4. **Skip Arch-only upstream migrations**: they are marked done so that
   upstream's `omarchy-migrate`, the next step, runs only the rest. See
   "Upstream migrations" below.

### Channels

`omarchy channel set stable|edge` swaps the payload package (`dnf swap`) and
runs `omarchy update`; `omarchy channel current` prints the channel and
`omarchy version` the package version. Stable is upstream's latest release
(`upstream-stable/`), Edge its `quattro` branch (`upstream/`), both with the
same Fedora layer; Stable is not built for Rawhide. Moving from Edge to Stable
can install an older tree; migrations already run stay applied. Fedora has no
RC channel, and no dev channel yet.

### Installs from a git checkout

Before the RPM, the port ran from a clone and `omarchy update` fast-forwarded
it. On such a machine the next `omarchy update` installs
`omarchy-fedora-edge` and removes the files the package does not own,
keeping an archive in `/var/lib/omarchy-fedora/switch-to-rpm/`
(`fedora/migrations/1796936374-switch-to-rpm.sh`). The clone stays, as a
development copy: running its `install.sh` on a machine with the package
leaves the package's files alone.

### Testing a branch

To try a branch on an installed machine, build its Edge RPM in the checkout
(no root needed) and install it:

```bash
make -f .copr/Makefile srpm outdir=$PWD/out spec=fedora/rpm/omarchy-fedora/omarchy-fedora-edge.spec
rpmbuild --rebuild --define "_topdir $PWD/rb" out/*.src.rpm
sudo dnf install ./rb/RPMS/noarch/omarchy-fedora-edge-*.rpm
omarchy update
```

The next Edge build from `main` replaces it; `sudo dnf distro-sync
omarchy-fedora-edge` goes back sooner. Use `omarchy-fedora.spec` for Stable.

## Upstream migrations

Upstream ships a migration with most changes to user config, themes, the shell
and system settings. On Fedora they run through upstream's own
`omarchy-migrate`, except the ones that cannot apply here.
`fedora/scripts/lib/upstream-migrations.sh` decides, per migration:

- **listed** in `fedora/mappings/upstream-migrations.conf` (`run` or `skip`):
  that decision wins;
- **otherwise skipped** when it drives pacman or the AUR (including the
  `omarchy-pkg-*` helpers), Arch boot tooling (mkinitcpio, Limine, Plymouth,
  systemd-boot), or hardware support scripts that install drivers or change
  boot settings (`install/hardware`, `omarchy-boot-*`), or when it can defer
  with `exit 75`.
  Upstream's `omarchy-migrate` stops at a deferral, and most deferring
  migrations wait for files from the `omarchy-settings` package that Fedora
  does not install yet. One that waits forever would hold back every later
  migration;
- **otherwise run.** That includes hardware fixes that only check the
  machine (`omarchy-hw-*`) and change config: nothing in them drives Arch
  tooling, and on other hardware they do nothing. One that fails on Fedora
  stops the update like any failed migration; add a `skip` line for it, and
  the update's snapshot is the way back.

Skipped migrations are marked done before `omarchy-migrate` runs. A fresh
install marks every shipped migration done, as upstream's first install does.

The rule also looks one level into what a migration calls: an upstream
command it runs, or another migration it sources, that drives pacman or Arch
boot tooling makes it skip too.

### Catching up after the old update

Before this flow, every `omarchy update` marked **all** upstream migrations
done without running them. Migrations that reached a machine after it was
installed therefore never ran there. Those already present at install time are
genuinely done, because the installer laid down the tree they lead to. On each
user's first update with this flow, the package step removes the markers of
the late arrivals that Fedora runs, and `omarchy-migrate` runs them in order.
That is what an Arch machine does when it catches up after a long gap. The
install time is when the migration state directory was created. A migration's
arrival is the upstream-sync commit that brought it into this checkout. This
happens once per user, recorded in
`~/.local/state/omarchy-fedora/upstream-migrations-catch-up`. To preview it:

```bash
fedora/scripts/lib/upstream-migrations.sh catch-up
```

The update's own snapshot, taken before the package step, is the way back if
a migration misbehaves.

To see how the migrations a sync brings are decided:

```bash
fedora/scripts/lib/upstream-migrations.sh report upstream/migrations/<file>.sh ...
```

The nightly upstream-sync PR lists this for every new migration. Review it
before merging, and add a `run` line for a skipped migration that works on
Fedora. A `run` decision only reaches machines that have not marked the
migration done yet, so make it in the sync PR.

The report labels a migration **review** when the default rule skips it only
because it uses the `omarchy-pkg-*` helpers. Those often work on Fedora: the
helpers are dnf shims, mapped through `fedora/mappings/menu-packages.conf`.
Give each one a line in the sync PR:

- **run** when every package it adds installs on Fedora (a Fedora name, a
  mapping, or our COPR);
- **skip** when a package it adds does not, or when the base manifest and a
  Fedora migration already deliver the change. Say which in the reason.
  Watch for a **tool swap** (`omarchy-pkg-add new && omarchy-pkg-drop old`,
  from omedora's rebase notes): if Fedora cannot install the new tool, the
  shim skips it with a warning and the drop then removes the old one, leaving
  neither. That failure is silent, so it is decided here, not found later.

`fedora/tests/upstream-migrations-runtime.sh` (part of `static.sh`) runs every
`run` migration in a sandbox, with a temporary home, the Fedora package shims,
and stubs for sudo, systemctl and dnf. It fails if one reaches pacman, the AUR
helpers, mkinitcpio or Limine.

## Upstream etc/ files

Upstream ships its system configuration (sysctl, tmpfiles, systemd and udev
drop-ins, sudoers grants, NetworkManager, PipeWire and XKB config) in `etc/`,
which Arch installs through the `omarchy-settings` package. On Fedora,
`install.sh` installs every file `fedora/mappings/upstream-etc.conf` marks
`install`, on install and on every update, and removes the ones a later tree
no longer ships. Installed files are listed in
`/var/lib/omarchy-fedora/upstream-etc.list`. Sysctl, tmpfiles, udev and unit
changes apply right away. Manager settings (logind, resolved, oomd)
apply after the next reboot.

The other verdicts are `skip` (Arch-only, or Fedora has its own mechanism),
`adapt` (wanted, but it needs a Fedora change first), `splash` (waits for the
boot-splash work) and `port` (`install.sh` writes that file itself). A file
upstream adds fails `fedora/tests/static.sh` until it has a line, and the
nightly sync PR lists each new one with its current verdict. To see every
verdict:

```bash
fedora/scripts/lib/upstream-etc.sh report
```

The reasoning behind the verdicts is in
[`docs/UPSTREAM_ETC_AUDIT.md`](docs/UPSTREAM_ETC_AUDIT.md).

## Development sync

The live upstream pull is opt-in. With `OMARCHY_FEDORA_UPDATE_UPSTREAM=1` in a
git checkout that has an `upstream` remote and the `git subtree` helper
(`dnf install git-subtree`), the package step also pulls the latest upstream
`quattro` subtree:

```bash
sudo dnf install -y git-subtree
OMARCHY_FEDORA_UPDATE_UPSTREAM=1 omarchy update
```

`upstream/` is a **squashed** subtree (the workflow adds it with `--squash`), so
the pull must use `--squash` as well; a plain `git subtree pull` fails with
`refusing to merge unrelated histories`.

## Upstream change model

- Upstream changes are classified per `UPSTREAM.md`.
- The `upstream-sync` GitHub workflow runs daily and opens a draft PR with the
  static test result, the overlay report and the decision for each new
  upstream migration.
- When upstream adds/removes a package, update `fedora/mappings/packages.yaml`
  and re-run `fedora/tests/static.sh`.
- The overlay follows upstream's edits to the scripts it replaces by itself.
  `overlay.py check` fails only when upstream adds a new pacman call or a new
  pacman step to its update; `fedora/overlay/README.md` says what to add.

## Agent and toolchain CLIs

Agent/toolchain CLIs (opencode, codex, claude, ...) are **not** RPMs. Upstream
installs them through mise at user setup (`install/user/mise.sh` →
`omarchy-mise-install`), and the Fedora layer does the same on a fresh install
(`fedora/scripts/lib/mise.sh`). Machines installed before that wiring get them
from the one-time `fedora/migrations/*-mise-agents.sh` migration; upstream's
`omarchy-update-mise` step then keeps them current. One consequence: `openai-codex-bin` was a Fedora
repack of the Codex CLI, but upstream moved Codex to mise and removes the old
pacman package, so it is now retired here too (`fedora/mappings/
retired-packages.conf` prunes it). The `openai-codex-desktop` ChatGPT GUI stays
in the COPR.

### Limitations

- The Omarchy **userspace** (the `/usr/share/omarchy` tree) comes from the
  payload package: Edge's from `upstream/`, which follows upstream's rolling
  `quattro` branch through the reviewed nightly sync, Stable's from
  `upstream-stable/`, upstream's latest release.
