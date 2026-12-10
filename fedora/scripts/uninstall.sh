#!/bin/bash
#
# Omarchy Quattro for Fedora - uninstall
#
# Removes the packages and installed files added by the installer and returns
# the system toward a stock Fedora desktop. It does NOT remove pre-existing
# user data.
#
# WARNING: this is destructive to the Omarchy desktop configuration.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/lib/pkg.sh"

log()  { printf '\033[1;34m[omarchy-uninstall] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;31m[omarchy-uninstall] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[omarchy-uninstall] %s\033[0m\n' "$*" >&2; exit 1; }

if (( EUID != 0 )); then
  exec sudo "$0" "$@" || die "need root (or sudo) to uninstall"
fi

log "Removing Omarchy system files..."
rm -rf /usr/share/omarchy || true
# Omarchy's Plymouth theme, back to Fedora's default. The image that still has
# it is rebuilt below.
rm -rf /usr/share/plymouth/themes/omarchy || true
if command -v plymouth-set-default-theme >/dev/null 2>&1; then
  plymouth-set-default-theme --reset >/dev/null 2>&1 || true
fi
rm -rf /usr/share/sddm/themes/omarchy-plus || true
rm -rf /usr/share/sddm/themes/omarchy || true
rm -f /usr/share/sddm/hyprland.lua || true
rm -f /etc/sddm.conf.d/zz-omarchy-plus.conf || true
rm -f /etc/sddm.conf.d/10-theme.conf /etc/sddm.conf.d/10-wayland.conf || true
rm -f /var/lib/omarchy-fedora/session-chooser || true
rm -f /var/lib/omarchy-fedora/keep-display-manager || true
rm -rf /etc/greetd || true
rm -f /etc/pam.d/omarchy-login || true
rm -rf /var/lib/omarchy/login || true
# Drop the display-manager alias only when it points at a DM the installer set
# up; a GDM/Plasma Login kept with --keep-display-manager stays the login screen.
case "$(readlink /etc/systemd/system/display-manager.service 2>/dev/null)" in
  */greetd.service|*/sddm.service) rm -f /etc/systemd/system/display-manager.service || true ;;
esac
systemctl disable greetd.service sddm.service >/dev/null 2>&1 || true
# Upstream's etc/ files, as install_upstream_etc recorded them (sysctl,
# tmpfiles, systemd drop-ins, udev rules, sudoers, NetworkManager, XKB, ...).
etc_state=/var/lib/omarchy-fedora/upstream-etc.list
if [ -f "$etc_state" ]; then
  while IFS= read -r rel; do
    case "$rel" in ''|/*|*..*) continue ;; esac
    rm -f -- "/etc/$rel"
  done < "$etc_state"
  rm -f "$etc_state"
fi
# Installs that predate the list: the port's own sysctl copies.
rm -f /etc/sysctl.d/90-omarchy-file-watchers.conf /etc/sysctl.d/99-omarchy-sysctl.conf
rm -f /etc/dracut.conf.d/50-omarchy.conf
rm -f /etc/dracut.conf.d/60-omarchy-kms.conf
# Drop the theme and early KMS from the images as well; a kernel update would
# otherwise be the first rebuild.
if command -v dracut >/dev/null 2>&1; then
  dracut --regenerate-all --force >/dev/null 2>&1 || true
fi
# The port's own udev rule and journald cap (upstream's went with the list above).
rm -f /etc/udev/rules.d/99-omarchy-framework16-qmk-hid.rules
rm -f /etc/systemd/journald.conf.d/10-omarchy-fedora.conf
systemctl daemon-reload >/dev/null 2>&1 || true

log "Removing Fedora packages installed for Omarchy (desktop + applications)..."
# Remove the Fedora desktop/app packages. Base system packages are left intact.
omarchy_pkg_remove greetd sddm hyprland quickshell hyprpicker hyprsunset \
  hyprland-guiutils uwsm gtk4-layer-shell fcitx5 fcitx5-gtk fcitx5-qt \
  xdg-desktop-portal-hyprland 2>/dev/null || true

log "Uninstall complete. You may remove COPR repos manually:"
log "  dnf copr remove nett00n/hyprland"
log "  systemctl disable sddm.service"
