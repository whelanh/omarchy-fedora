# INSTALLATION

## Supported target

- Fedora **44** or **45**, **x86_64**, for the Stable channel; Fedora
  **Rawhide** too for the Edge channel (see README, "Channels")
- systemd
- Wayland-capable hardware

## Prerequisites

- A fresh or clean Fedora installation (Sway recommended)
- Network access
- Root or sudo
- ~4 GB free disk space
- Room in `/boot`, which Fedora keeps on a partition of its own. Omarchy loads
  the graphics drivers early, as on Arch, and that makes each kernel's boot
  image larger: with NVIDIA's driver, one kernel was measured at about 260 MB.
  Setup checks before it rebuilds them, and says so if they do not fit.

## 1. Enable the COPR

```bash
sudo dnf copr enable whelanh/omarchy
```

On a minimal install without the `copr` command, run
`sudo dnf install dnf5-plugins` first.

## 2. Install the package

```bash
sudo dnf install omarchy-fedora        # Stable: upstream's latest release
sudo dnf install omarchy-fedora-edge   # or Edge: upstream's quattro branch (needed on Rawhide)
```

The package holds the Omarchy tree (`/usr/share/omarchy`), the `omarchy`
commands and this port's Fedora layer (`/usr/share/omarchy-fedora`). The two
conflict: install one. `omarchy channel set` switches later.

## 3. (Minimal installs) Bootstrap

Ensures network, a sudo-capable user and development tools:

```bash
sudo /usr/share/omarchy-fedora/fedora/scripts/bootstrap.sh
```

## 4. Set up

```bash
sudo omarchy-fedora-setup
```

Setup is **idempotent**: re-running is safe.

Options:

```bash
sudo omarchy-fedora-setup --dry-run   # check only, no changes
sudo omarchy-fedora-setup --user bob    # configure files for bob
sudo omarchy-fedora-setup --nvidia      # also enable RPM Fusion + NVIDIA
sudo omarchy-fedora-setup --with-session-chooser    # omarchy-plus greeter (see below)
sudo omarchy-fedora-setup --without-session-chooser # back to stock greeter
sudo omarchy-fedora-setup --keep-display-manager    # keep GDM/PLM (see below)
sudo omarchy-fedora-setup --no-keep-display-manager # let setup take login over
```

### From a git checkout (development)

`sudo ./fedora/scripts/install.sh` in a clone of this repository installs
from the checkout instead, with the same options. Its first `omarchy update`
moves the machine to the `omarchy-fedora-edge` package
(`fedora/migrations/1796936374-switch-to-rpm.sh`). To test a branch on an
installed machine, build its RPM instead (see `UPDATING.md`).

## 5. Reboot

```bash
sudo systemctl reboot
```

On reboot, SDDM is preselected to the **Omarchy** session for the installing
user, so logging in lands directly in Omarchy. If no session is selected (e.g.
you log in a different account), choose **Omarchy (Hyprland uwsm)** at the login
screen; the stock Omarchy greeter theme has no session picker of its own, so the
setup writes the selection to `/var/lib/sddm/state.conf`. Re-running setup
(or `omarchy update`) re-asserts it.

Fedora 44+ **KDE** bases default to Plasma Login Manager (`plasmalogin.service`),
which owns the `display-manager.service` alias; setup disables it (and
GDM/LightDM/LXDM) and force-enables SDDM. If you would rather keep a session
chooser at the login screen instead of the Omarchy-only greeter, install the
opt-in `omarchy-plus` theme:

```bash
sudo omarchy-fedora-setup --with-session-chooser
```

It keeps the Omarchy look but adds a session picker and an editable username
field, and never modifies the stock `omarchy` theme. Revert with
`--without-session-chooser` (or a re-run without the flag); `omarchy update`
keeps it. See `fedora/sddm-omarchy-plus/README.md`.

To keep your existing login screen instead (GDM on Workstation, Plasma Login on
KDE), pass `--keep-display-manager`. Setup then leaves the display
manager alone, and you pick **Omarchy** from its session menu. This matters on
GNOME: GNOME's lock screen only works under GDM, so a machine that keeps its
GNOME session should keep GDM. The choice is recorded in
`/var/lib/omarchy-fedora/keep-display-manager`, so `omarchy update` and plain
re-runs honour it; `--no-keep-display-manager` hands login back to setup.

> **Note:** Some Omarchy first-party binaries are available from COPRs. See COMPATIBILITY.md.
