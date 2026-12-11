# Omarchy for Fedora

**Want [Omarchy](https://omarchy.org) on your laptop, but you'd rather run
Fedora?** This project gives you the real Omarchy desktop on Fedora: Hyprland,
the Omarchy shell, the themes, the menus and the first-party apps. Installing
takes one repository and two commands. After that, a nightly sync tracks
upstream Omarchy, and staying current is just `omarchy update`.

<img width="1267" height="790" alt="Omarchy on Fedora" src="https://github.com/user-attachments/assets/9e159b6e-e4f6-401c-8eaf-4c9fc7a546e7" />

## Get started

On Fedora 44 or 45 (x86_64):

```bash
sudo dnf copr enable whelanh/omarchy
sudo dnf install omarchy-fedora
sudo omarchy-fedora-setup --with-session-chooser
systemctl reboot
```

Then pick **Omarchy** at the login screen.

- **Where to start:** any fresh Fedora install that isn't an immutable
  (Atomic) edition such as Silverblue or Kinoite. Trying it on the computer
  you use every day? Read [Trying it out, and removing it](#trying-it-out-and-removing-it)
  first.
- **Minimal Fedora installs:** if `dnf copr` is missing, run
  `sudo dnf install dnf5-plugins` first.
- **Running setup again** is safe.

## Choose your login screen

Setup replaces your login screen. Pick how:

| Setup option | Login screen | Use it when |
|---|---|---|
| `--with-session-chooser` (as above) | An Omarchy-styled screen with a session menu | You want to keep your old desktop around |
| *(no option)* | Omarchy's own login screen, which starts only Omarchy | Omarchy is all you'll use |
| `--keep-display-manager` | Your existing one (GDM, Plasma Login, SDDM); pick Omarchy from its session menu | You'll keep using GNOME, whose lock screen needs GDM |

`omarchy update` keeps whichever you chose. Running setup again without
`--with-session-chooser` goes back to Omarchy's own login screen. The session
menu is an SDDM theme, so it only appears when SDDM is the login screen in use.
More in [fedora/sddm-omarchy-plus/README.md](fedora/sddm-omarchy-plus/README.md).

Other setup options:

- `--nvidia` enables RPM Fusion and the NVIDIA driver.
- `--user <name>` sets up another account.
- `--dry-run` checks the machine without changing anything.
- `--no-firstparty` skips the first-party apps.

The full walkthrough is in [INSTALLATION.md](INSTALLATION.md).

## Staying up to date

```bash
omarchy update
```

That's upstream Omarchy's own update, with the same screens, snapshot,
migrations and restart prompts. Only the Arch package steps are swapped for
Fedora ones: `dnf upgrade` brings the new release, then the Fedora setup and
migrations run.

Behind it, this repository syncs upstream Omarchy every night and publishes the
result to the COPR. Upstream's first-party apps, such as Omasnap, Aether and
Folio, are built as Fedora RPMs in the same COPR and update along with
everything else. See [UPDATING.md](UPDATING.md).

> **Installed from a git checkout,** before the RPM existed? Your next
> `omarchy update` moves you to the `omarchy-fedora-edge` package
> automatically. It keeps an archive of the old files in
> `/var/lib/omarchy-fedora/switch-to-rpm/`.

## Channels

| Channel | Package | Follows | Fedora |
|---|---|---|---|
| **Stable** (default) | `omarchy-fedora` | upstream's latest release (e.g. v4.6.1) | 44, 45 |
| **Edge** | `omarchy-fedora-edge` | upstream's `quattro` branch, synced nightly | 44, 45, Rawhide |

Both carry the same Fedora layer, so a Fedora fix reaches both.

- **To install Edge instead,** run `sudo dnf install omarchy-fedora-edge`.
- **To switch later,** run `omarchy channel set stable` or
  `omarchy channel set edge`, or use the menu under Update > Channel.
  Moving from Edge to Stable can install an older Omarchy.
- **To see what's installed,** run `omarchy channel current` or
  `omarchy version`.

## Rollback

On btrfs, which is Fedora's default, setup configures snapper and
`grub-btrfs`, in the spirit of Omarchy's Limine rollback:

- Snapshots are taken before and after each update, and on a timeline.
- The GRUB menu lists them, so you can boot one.
- `btrfs-assistant` browses, diffs and restores them.

Fedora keeps `/boot` on a separate filesystem, so kernels aren't part of the
snapshots. Restoring a snapshot from before a kernel update restores `/` only.

## Fedora Rawhide

Rawhide runs the **Edge** channel only. Its libraries change almost daily, so
while the COPRs rebuild against a new library, `dnf` can briefly report a
dependency conflict. That is Rawhide churn, not a bug in the port, and it
usually clears within a few days. `omarchy update` is best-effort, so such a
conflict never blocks the rest of the update. For a daily driver, prefer
Fedora 45 or 44.

## How it works

This is **not a fork**. Upstream Omarchy stays authoritative, and the goal is
the Omarchy experience as close to the original as Fedora allows.

| Path | What it holds |
|---|---|
| `upstream/` | Omarchy's `quattro` branch (Edge), vendored unedited with git subtree |
| `upstream-stable/` | Omarchy's latest release (Stable), vendored the same way |
| `fedora/` | the Fedora layer: package mappings (Arch to Fedora), setup and update scripts, system files, the migrations Fedora needs, and small overrides for upstream's pacman steps |
| `fedora/rpm/` | the RPM specs: the `omarchy-fedora` packages and the first-party apps |

See [ARCHITECTURE.md](ARCHITECTURE.md) and [UPSTREAM.md](UPSTREAM.md).

## Trying it out, and removing it

A fresh install or a virtual machine is the safest way to try Omarchy. It
also works on the Fedora you already use, but know that setup changes the
whole system, not just your account:

- the login screen;
- several hundred packages, and a few extra repositories;
- system settings in `/etc`, and the boot splash;
- snapshots, on btrfs.

If it isn't for you, this undoes it:

```bash
sudo omarchy-fedora-uninstall
systemctl reboot
```

It lists what it will do and asks first. The first setup records the machine
before it changes anything, and the uninstall works from that record:

- your old login screen comes back;
- the packages Omarchy added are removed, while everything you had before,
  and anything you installed yourself since, stays;
- packages Omarchy replaced, such as Files (nautilus), are reinstalled;
- the repositories and system files Omarchy added go, and the boot splash is
  restored;
- the snapshots taken while Omarchy was installed are deleted;
- Omarchy's configs in your home folder are moved into
  `~/omarchy-fedora-removed-<date>/`, not deleted.

**What it can't undo:** changes that Omarchy's updates made to software you
kept, and settings Omarchy apps wrote into config folders you already had.
Machines set up before December 2026 have no record. For those, the uninstall
restores the login screen and removes Omarchy itself, but the extra packages
stay installed.

## Documentation

- [INSTALLATION.md](INSTALLATION.md): install options in detail
- [UPDATING.md](UPDATING.md): the update flow, channels, testing a branch
- [TROUBLESHOOTING.md](TROUBLESHOOTING.md)
- [COMPATIBILITY.md](COMPATIBILITY.md): every package and where it comes from
- [ARCHITECTURE.md](ARCHITECTURE.md) and [UPSTREAM.md](UPSTREAM.md): design, and how upstream stays authoritative
- [TESTING.md](TESTING.md): validating on a VM
- [QUATTRO_FEATURES.md](QUATTRO_FEATURES.md)
- [CONTRIBUTING.md](CONTRIBUTING.md)

The project is in active development, and bug reports are welcome:
[open an issue](https://github.com/whelanh/omarchy-fedora/issues).

## Contributors

- [Hugh Whelan](https://github.com/whelanh): project author and maintainer.
- [Lukas Dolzer](https://github.com/luke-29): SDDM login-screen installer fix
  and root-ownership hardening (#15, #16).
- [Brandon Adams](https://github.com/adamsb6): `--keep-display-manager`, so a
  converted GNOME or KDE machine can keep GDM or Plasma Login (#111).

## License

The Fedora compatibility layer is MIT licensed. Upstream Omarchy is MIT
licensed; see `upstream/LICENSE`. All upstream copyright and license
information is preserved.
