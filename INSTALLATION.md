# INSTALLATION

## Supported target

- Fedora **Rawhide** (or recent stable), **x86_64**
- systemd
- Wayland-capable hardware

## Prerequisites

- A fresh or clean Fedora installation (Sway recommended)
- Network access
- Root or sudo
- ~4 GB free disk space

## 1. Get the repo

```bash
git clone https://github.com/whelanh/omarchy-fedora.git
cd omarchy-fedora
```

## 2. (Optional) static validation

```bash
bash fedora/tests/static.sh
```

## 3. Bootstrap (recommended on minimal installs)

Ensures network + development tools:

```bash
sudo ./fedora/scripts/bootstrap.sh
```

## 4. Install

```bash
sudo ./fedora/scripts/install.sh
```

The installer is **idempotent** — re-running is safe.

Options:

```bash
sudo ./fedora/scripts/install.sh --dry-run   # check only, no changes
sudo ./fedora/scripts/install.sh --no-omarchy # deps/system only
sudo ./fedora/scripts/install.sh --user bob    # configure files for bob
sudo ./fedora/scripts/install.sh --nvidia      # also enable RPM Fusion + NVIDIA
sudo ./fedora/scripts/install.sh --with-session-chooser    # omarchy-plus greeter (see below)
sudo ./fedora/scripts/install.sh --without-session-chooser # back to stock greeter
sudo ./fedora/scripts/install.sh --keep-display-manager    # keep GDM/PLM (see below)
sudo ./fedora/scripts/install.sh --no-keep-display-manager # let the installer take login over
```

## 5. Reboot

```bash
sudo systemctl reboot
```

On reboot, SDDM is preselected to the **Omarchy** session for the installing
user, so logging in lands directly in Omarchy. If no session is selected (e.g.
you log in a different account), choose **Omarchy (Hyprland uwsm)** at the login
screen; the stock Omarchy greeter theme has no session picker of its own, so the
installer writes the selection to `/var/lib/sddm/state.conf`. Re-running the
installer (or `omarchy update`) re-asserts it.

Fedora 44+ **KDE** bases default to Plasma Login Manager (`plasmalogin.service`),
which owns the `display-manager.service` alias; the installer disables it (and
GDM/LightDM/LXDM) and force-enables SDDM. If you would rather keep a session
chooser at the login screen instead of the Omarchy-only greeter, install the
opt-in `omarchy-plus` theme:

```bash
sudo ./fedora/scripts/install.sh --with-session-chooser
```

It keeps the Omarchy look but adds a session picker and an editable username
field, and never modifies the stock `omarchy` theme. Revert with
`--without-session-chooser`. See `fedora/sddm-omarchy-plus/README.md`.

To keep your existing login screen instead (GDM on Workstation, Plasma Login on
KDE), pass `--keep-display-manager`. The installer then leaves the display
manager alone, and you pick **Omarchy** from its session menu. This matters on
GNOME: GNOME's lock screen only works under GDM, so a machine that keeps its
GNOME session should keep GDM. The choice is recorded in
`/var/lib/omarchy-fedora/keep-display-manager`, so `omarchy update` and plain
re-runs honour it; `--no-keep-display-manager` hands login back to the installer.

> **Note:** Some Omarchy first-party binaries are available from COPRs. See COMPATIBILITY.md.
