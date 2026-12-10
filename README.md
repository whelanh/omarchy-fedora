# Omarchy Fedora

> This is a Fedora compatibility implementation of Omarchy Quattro. The
> upstream Omarchy repository remains authoritative for the desktop experience.

**Omarchy Fedora** is a thin Fedora adapter for
[Omarchy Quattro](https://github.com/omacom/omarchy) (branch `quattro`). It
provides the Omarchy desktop experience on Fedora by solving the Fedora-side
problems — package acquisition, naming differences, repository/COPR
configuration, system integration, initramfs, and installation — while keeping
the desktop/configuration code driven by upstream.

The upstream Omarchy tree is vendored under [`upstream/`](upstream) via git
subtree and stays authoritative. **This is not intended as an independent fork of
Omarchy -- it is meant to duplicate the Omarchy experience as closely as possible
.**

This has been sucessfully deployed in Fedora Rawhide, Fedora 44 and Fedora 45.  Omarchy "1st party" packages are available in the COPR repo for all three Fedora versions.

---

## Status

> **IN DEVELOPMENT.**  Bug reports are welcome.

<img width="1267" height="790" alt="screenshot-2026-09-02_12-59-51" src="https://github.com/user-attachments/assets/9e159b6e-e4f6-401c-8eaf-4c9fc7a546e7" />
<img width="1273" height="790" alt="screenshot-2026-09-02_12-54-14" src="https://github.com/user-attachments/assets/ac7628ed-43a5-4a23-b6a5-a9b1dc451a22" />
<img width="1257" height="787" alt="screenshot-2026-09-02_12-53-20" src="https://github.com/user-attachments/assets/21a8025e-a1e6-4c9c-be45-7585eb118344" />

## Supported target

- Fedora Rawhide, 44 or 45 **x86_64** (starting with Fedora Sway spin recommended, although KDE is also a good starting point)

## Rawhide vs. stable releases

The project builds for **Rawhide**, **Fedora 44**, and **Fedora 45**. For a daily
driver, prefer a **stable** release (45, then 44).

**Rawhide is the rolling development branch.** Its libraries (Qt, aquamarine,
Lua, …) churn almost daily, while the Omarchy packages are built in COPRs that
rebuild on their own schedule. During a library transition — Qt 6.11 → 6.12, an
aquamarine soname bump, a Lua update — the COPR builds can fall out of sync: one
COPR rebuilds against the new library before another has, and `dnf` reports a
dependency conflict like:

```
Problem: package omarchy-folio … requires libQt6Quick.so.6(Qt_6.12_PRIVATE_API) …
  - cannot install both qt6-qtdeclarative-6.12.0 … and qt6-qtdeclarative-6.11.2 …
```

These are **not bugs in the port** — they are Rawhide churn catching the COPRs
mid-rebuild. They clear on their own once every COPR has rebuilt against the same
library version (usually within a few days). In the meantime a specific package
can be held back with `dnf upgrade --exclude=<stale-package>`, and `omarchy
update` is deliberately best-effort so a transient conflict never blocks the
userspace sync.

On a **stable** release the libraries are frozen, so the COPR builds stay
consistent and this class of conflict does not occur. The trade-off is a package
set a few weeks behind Rawhide and a 6-monthly upgrade cadence (45 → 46 when it
branches), which the nightly upstream sync, the Fedora migrations, and `omarchy
update` handle.

## Layout

```
fedora/
  packages/       Fedora package manifests (base, desktop, applications, optional)
  mappings/       packages.yaml (Arch->Fedora), repositories.yaml (COPR/rpmfusion),
                  retired-packages.conf, retired-replacements.conf and
                  package-audit-baseline.conf
  system/         systemd, sysctl, udev, dracut configs
  scripts/        bootstrap.sh, install.sh, update.sh, update-system-pkgs.sh,
                  uninstall.sh, lib/
  overlay/        Fedora replacements for upstream's pacman update steps
  tests/          static + VM test suites
patches/          Fedora-specific patches against upstream (documented)
upstream/         vendored upstream Omarchy quattro (via git subtree)
docs/             reconnaissance inventory and engineering notes
```

## Quick start (MVP)

```bash
# On a fresh Fedora system:
git clone https://github.com/whelanh/omarchy-fedora.git
cd omarchy-fedora

# Static validation (no system changes):
bash fedora/tests/static.sh

# Bootstrap (optional on a minimal install), then install:
sudo ./fedora/scripts/bootstrap.sh

# The --with-session-chooser flag installs an alternative 
# Omarchy SDDM theme that allows you to select a session at login.  
# Without this option, you won't be able to log back into 
# your original desktop environment.  
sudo ./fedora/scripts/install.sh --with-session-chooser

systemctl reboot
```

The installer is **idempotent** — running it again is safe.

> Note: Omarchy's first-party binaries and plugins (aether, cliamp,
> disktree-bin, fantasi, flowtunes,
> gliff, herdr, hype, hyprland-preview-share-picker, maplemono-nf-cn-basic,
> monologue, omacalc, omacut, omapresent, omaview, omarchy-boot-secure,
> omarchy-folio,
> omarchy-hyprland-titlebars,
> omarchy-local-ai, omarchy-screensaver, omarchy-speedtest, omarchy-splashd, omarchy-themes-backgrounds, omarchy-themes-intros,
> omarchy-themes-loops, omarchy-tiny-background, omarchy-tiny-launcher,
> omarchy-tiny-status, omawrite, omasnap, owe, owe-lockfeed,
> omarchy-pi-coding-agent, plain, playwright-cli, qtengine, signed, ssh-tpm-agent, superwhisper-bin, try, ttfx) are built as Fedora RPMs
> and installed from the `whelanh/omarchy` COPR by the installer (see
> `fedora/rpm/copr/README.md`). Pass `--no-firstparty` to skip.
> `omarchy-emacs`, `openai-codex-desktop` and `voxtype-bin` are published there
> for on-demand install from the menu. (Cards and Checkmate are retired: upstream
> replaced those desktop apps with web pages inside Game Vibes, so their RPMs are
> no longer built and `omarchy update` removes them if present. The
> `elsewhen` world-clock plugin is retired: upstream moved it in-tree as
> `omarchy.elsewhen`. The Codex CLI is retired from RPM:
> upstream installs it via mise. `tensaku` is retired: upstream replaced it with
> `omasnap`.)

## Login screen

**Default (Omarchy only).** The stock Omarchy SDDM greeter is deliberately
minimal — a logo, a lock icon and a password box. It reads the username from
`/var/lib/sddm/state.conf` and logs straight into Omarchy; there is no session
picker. On a machine converted from KDE, Sway or GNOME that is a one-way door:
once you log out there is no way back to the desktop you came from.

**`--with-session-chooser`.** Pass the flag to `install.sh` (also shown in
[Quick start](#quick-start-mvp)) to install the opt-in **omarchy-plus** theme
instead: the same look, plus a session picker and an editable username field. It
installs *alongside* the stock theme, leaves it untouched, and points SDDM at
the new one with a single drop-in. Revert with `--without-session-chooser`, or by
re-running the installer with no flag:

```bash
sudo ./fedora/scripts/install.sh --with-session-chooser   # opt in
sudo ./fedora/scripts/install.sh                          # back to stock
```

**Already installed? (`enable-session-chooser.sh`).** Installs made *before* the
flag existed have the stock greeter, so the choice is unreachable. Opt in once,
by hand:

```bash
cd omarchy-fedora        # your checkout, updated (git pull, or omarchy update)
sudo ./fedora/scripts/enable-session-chooser.sh
```

That script publishes the omarchy-plus theme, selects it, and **turns SDDM
autologin off** — while autologin is on, the machine logs straight into Omarchy
and the greeter never appears, so the chooser cannot be reached at boot. It is
safe to re-run, takes effect at the next login or reboot (it never restarts
SDDM, which would end your session), and records the choice so `omarchy update`
keeps it. Undo with `sudo ./fedora/scripts/install.sh` and restore
`/etc/sddm.conf.omarchy-session-chooser.bak` if your autologin was changed.

See [`fedora/sddm-omarchy-plus/README.md`](fedora/sddm-omarchy-plus/README.md)
for the full details and the theme's maintenance contract.

**`--keep-display-manager`.** Keep the login screen you already have (GDM on
Workstation, Plasma Login on KDE) and pick **Omarchy** from its session menu.
The installer, `omarchy update` and the greetd migration then leave the
display manager alone. Use it on a converted GNOME machine you still log into:
GNOME's lock screen only works under GDM (gnome-shell creates it only when GDM
answers on the system bus), so GNOME cannot lock under greetd or SDDM.

```bash
sudo ./fedora/scripts/install.sh --keep-display-manager      # opt out of the takeover
sudo ./fedora/scripts/install.sh --no-keep-display-manager   # let the installer take over again
```

The choice is stored in `/var/lib/omarchy-fedora/keep-display-manager`, and
unlike the session chooser a plain re-run keeps it. If no display manager is
enabled at all, the installer still takes over so the machine has a graphical
login. Already switched? Re-enable yours (`sudo systemctl enable --force
gdm.service`), then run the installer once with the flag.

The session chooser is an SDDM theme, so it only shows when the display
manager you keep is SDDM. With GDM or Plasma Login kept, the installer warns
that the chooser won't appear, and `enable-session-chooser.sh` refuses to
replace the kept display manager unless you pass `--no-keep-display-manager`.

## Update
This repo runs a daily workflow to keep it in line with upstream Omarchy.  Users
run `omarchy update` to update. It is upstream Omarchy's own update, with the same
screens, snapshot, migrations and restart prompts; only the pacman steps are
replaced. Its package step fast-forwards your checkout (`git pull --ff-only`),
runs `dnf upgrade` and reinstalls the Omarchy tree. See [UPDATING.md](UPDATING.md).

> **Installed before this change?** Run `git pull` in your checkout once, then
> `omarchy update`. After that, `omarchy update` pulls by itself.  You may occasionally get hyprland config errors during an update -- just
let the update complete and then reboot.

## Rollback
In an attempt to emulate Omarchy's Limine rollback structure, the install script sets up `snapper`, `btrfs-assistant` and `grub-btrfs` (from COPR) on btrfs systems.  Snapshots are created pre and post upgrade and on a time-line (with retention limits), and `grub-btrfs` lists them in the GRUB menu so you can boot one.  To actually re-set to a snapshot, follow directions for `snapper`, or use `btrfs-assistant`'s Snapper view to browse, diff and restore.

Note: when `/boot` is a separate (non-btrfs) filesystem -- Fedora's default layout -- kernels are not part of the snapshots, so a snapshot entry boots the kernel currently in `/boot` rather than the one it was taken with.  A snapshot from before a kernel update restores `/` only.

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — design and upstream integration model
- [UPSTREAM.md](UPSTREAM.md) — how upstream stays authoritative
- [COMPATIBILITY.md](COMPATIBILITY.md) — complete package/dependency status
- [INSTALLATION.md](INSTALLATION.md)
- [TESTING.md](TESTING.md) — how to validate on a Fedora VirtManager VM
- [UPDATING.md](UPDATING.md)
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md)
- [QUATTRO_FEATURES.md](QUATTRO_FEATURES.md)
- [CONTRIBUTING.md](CONTRIBUTING.md)
- [docs/ARCH_SPECIFIC_INVENTORY.md](docs/ARCH_SPECIFIC_INVENTORY.md)
- [fedora/sddm-omarchy-plus/README.md](fedora/sddm-omarchy-plus/README.md) — opt-in login session chooser

## Contributors

- [Hugh Whelan](https://github.com/whelanh) — project author and maintainer.
- [Lukas Dolzer](https://github.com/luke-29) — SDDM/login-screen installer fix and root-ownership hardening (#15, #16).
- [Brandon Adams](https://github.com/adamsb6) — `--keep-display-manager` so a converted GNOME/KDE machine can keep GDM or Plasma Login (#111).

## License

The Fedora compatibility layer is MIT licensed. Upstream Omarchy is MIT
licensed; see `upstream/LICENSE`. All upstream copyright/license information is
preserved.
