#!/bin/bash
#
# omarchy-fedora-uninstall: put Fedora back the way it was before Omarchy.
#
# The first omarchy-fedora-setup records the machine before it changes it
# (fedora/scripts/lib/before.sh, in /var/lib/omarchy-fedora/before). From that
# record this script:
#   - re-enables the login screen the machine had, and its default target;
#   - removes the packages Omarchy added (dnf marks them as dependencies, then
#     autoremove takes whatever nothing you kept still needs), keeping
#     everything you had before and anything you installed by name since;
#   - reinstalls packages Omarchy replaced (nautilus, evince, ...);
#   - deletes the snapshots Omarchy's snapper config took;
#   - disables the repositories Omarchy enabled;
#   - removes Omarchy's files in /etc and /usr, and its boot splash;
#   - moves Omarchy's configs in your home out of the way, into
#     ~/omarchy-fedora-removed-<date>/, without deleting anything.
#
# What stays: changes the Fedora migrations made to packages you kept, and
# settings Omarchy apps wrote inside config folders you already had.
#
# A machine set up before the record existed gets a smaller uninstall: the
# login screen, the Omarchy packages themselves and the files, but not the
# hundreds of packages setup added.
#
# Usage: sudo omarchy-fedora-uninstall [--yes]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LAYER="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=lib/before.sh
. "$SCRIPT_DIR/lib/before.sh"

log()  { printf '\033[1;34m[omarchy-uninstall] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[omarchy-uninstall] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[omarchy-uninstall] %s\033[0m\n' "$*" >&2; exit 1; }

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) sed -n '3,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $arg (see --help)" ;;
  esac
done

if (( EUID != 0 )); then
  exec sudo bash "${BASH_SOURCE[0]}" "$@" || die "needs root (sudo)"
fi

BEFORE="$OMARCHY_FEDORA_BEFORE_DIR"
HAVE_RECORD=0
[ -e "$BEFORE/recorded" ] && HAVE_RECORD=1

# --- what to do -------------------------------------------------------------

user="$(cat "$BEFORE/user" 2>/dev/null || true)"
[ -n "$user" ] || user="${SUDO_USER:-}"
[ "$user" = root ] && user=""
home=""
[ -n "$user" ] && home="$(getent passwd "$user" | cut -d: -f6)"

# The login screen to go back to. --keep-display-manager never replaced it.
KEEP_DM=0
[ -e /var/lib/omarchy-fedora/keep-display-manager ] && KEEP_DM=1
target_dm=""
if (( HAVE_RECORD )); then
  target_dm="$(cat "$BEFORE/display-manager" 2>/dev/null || true)"
else
  for dm in gdm.service plasmalogin.service lightdm.service sddm.service; do
    if systemctl list-unit-files "$dm" >/dev/null 2>&1; then target_dm="$dm"; break; fi
  done
fi
case "$target_dm" in greetd.service) target_dm="" ;; esac

added=() missing=()
if (( HAVE_RECORD )); then
  mapfile -t added < <(omarchy_fedora_added_packages)
  mapfile -t missing < <(omarchy_fedora_missing_before_packages)
fi

DELETE_SNAPSHOTS=0
if [ -e /etc/snapper/configs/root ] && (( HAVE_RECORD )) && [ ! -e "$BEFORE/snapper-root" ]; then
  DELETE_SNAPSHOTS=1
fi

echo
log "This puts Fedora back the way it was before Omarchy:"
if (( KEEP_DM )); then
  echo "  - login screen: unchanged (setup kept it)"
elif [ -n "$target_dm" ]; then
  echo "  - login screen: back to ${target_dm%.service}"
else
  echo "  - login screen: none was enabled before Omarchy, so the machine boots to a text login"
fi
if (( HAVE_RECORD )); then
  echo "  - remove the ${#added[@]} packages Omarchy added, and any package nothing else then needs"
  (( ${#missing[@]} )) && echo "  - reinstall ${#missing[@]} packages Omarchy replaced: ${missing[*]:0:8}$( (( ${#missing[@]} > 8 )) && echo ' ...')"
  (( DELETE_SNAPSHOTS )) && echo "  - delete the snapper config Omarchy created, with all its snapshots"
  echo "  - disable the repositories Omarchy enabled"
  [ -n "$home" ] && echo "  - move Omarchy's configs out of $home/.config into $home/omarchy-fedora-removed-<date>/"
else
  warn "No record of this machine before Omarchy (it was set up before the record existed):"
  warn "the Omarchy packages are removed, but the packages setup added stay installed."
fi
echo "  - remove Omarchy's system files and boot splash"
echo
if pgrep -x Hyprland >/dev/null 2>&1; then
  warn "Omarchy is running. It keeps working until you log out; reboot when this finishes."
fi
if (( ! ASSUME_YES )); then
  read -r -p "Continue? [y/N] " reply
  case "$reply" in [yY]|[yY][eE][sS]) ;; *) echo "Nothing changed."; exit 0 ;; esac
fi

# Files the payload's tree names (copied by setup, owned by no package), read
# before the packages go.
UPSTREAM="$LAYER/upstream"
user_units=() uwsm_env=()
[ -d "$UPSTREAM/default/systemd/user" ] && mapfile -t user_units < <(ls -A "$UPSTREAM/default/systemd/user")
[ -d "$UPSTREAM/default/uwsm/env.d" ] && mapfile -t uwsm_env < <(ls -A "$UPSTREAM/default/uwsm/env.d")

# Remove paths no package owns (a package's file is dnf's to remove).
rm_unowned() {
  local p
  for p in "$@"; do
    [ -e "$p" ] || [ -L "$p" ] || continue
    rpm -qf "$p" >/dev/null 2>&1 && continue
    rm -rf -- "$p"
  done
}

# --- 1. login screen ----------------------------------------------------------

if (( ! KEEP_DM )); then
  log "Restoring the login screen..."
  systemctl disable greetd.service >/dev/null 2>&1 || true
  [ "$target_dm" = sddm.service ] || systemctl disable sddm.service >/dev/null 2>&1 || true
  if [ -n "$target_dm" ]; then
    systemctl enable --force "$target_dm" || warn "could not enable $target_dm"
  else
    case "$(readlink /etc/systemd/system/display-manager.service 2>/dev/null)" in
      */greetd.service|*/sddm.service) rm -f /etc/systemd/system/display-manager.service ;;
    esac
  fi
fi
rm -f /etc/sddm.conf.d/zz-omarchy-plus.conf /etc/sddm.conf.d/10-theme.conf /etc/sddm.conf.d/10-wayland.conf
rm_unowned /usr/share/sddm/themes/omarchy-plus /usr/share/sddm/themes/omarchy /usr/share/sddm/hyprland.lua
rm -f /etc/pam.d/omarchy-login /etc/pam.d/omarchy-lock-password
rm -rf /var/lib/omarchy/login
if (( HAVE_RECORD )); then
  target="$(cat "$BEFORE/default-target" 2>/dev/null || true)"
  if [ -n "$target" ] && [ "$(systemctl get-default 2>/dev/null)" != "$target" ]; then
    systemctl set-default "$target" >/dev/null 2>&1 || warn "could not restore the default target $target"
  fi
fi

# --- 2. snapshots ---------------------------------------------------------------

if (( DELETE_SNAPSHOTS )); then
  log "Deleting Omarchy's snapper config and its snapshots..."
  snapper --no-dbus -c root delete-config || warn "could not delete the snapper config; remove the snapshots with btrfs-assistant"
fi

# --- 3. packages --------------------------------------------------------------

if (( HAVE_RECORD )); then
  if (( ${#added[@]} )); then
    log "Removing the packages Omarchy added..."
    dnf -y -q mark dependency "${added[@]}" >/dev/null 2>&1 || warn "could not mark Omarchy's packages for removal"
    dnf -y autoremove || warn "package removal failed; run 'sudo dnf autoremove' to finish it"
  fi
  if (( ${#missing[@]} )); then
    log "Reinstalling the packages Omarchy replaced..."
    dnf -y install --skip-unavailable "${missing[@]}" || warn "some packages could not be reinstalled"
  fi
else
  log "Removing the Omarchy packages..."
  mapfile -t ours < <(rpm -q --qf '%{NAME}\n' omarchy-fedora omarchy-fedora-edge greetd 2>/dev/null | grep -v "not installed")
  (( ${#ours[@]} )) && { dnf -y remove "${ours[@]}" || warn "could not remove the Omarchy packages"; }
fi

# --- 4. repositories ------------------------------------------------------------

log "Disabling the repositories Omarchy enabled..."
mapfile -t enabled < <(dnf repo list --enabled --json 2>/dev/null | python3 -c '
import json, sys
try:
    print("\n".join(r["id"] for r in json.load(sys.stdin)))
except Exception:
    pass
')
for id in "${enabled[@]}"; do
  if (( HAVE_RECORD )); then
    grep -qx -- "$id" "$BEFORE/repos" && [ "$id" != copr:copr.fedorainfracloud.org:whelanh:omarchy ] && continue
  else
    case "$id" in
      copr:copr.fedorainfracloud.org:whelanh:omarchy|copr:copr.fedorainfracloud.org:nett00n:hyprland|\
      copr:copr.fedorainfracloud.org:atim:*|copr:copr.fedorainfracloud.org:brycensranch:gpu-screen-recorder-git|\
      copr:copr.fedorainfracloud.org:jmarcoshp:grub-btrfs|mise-repo) ;;
      *) continue ;;
    esac
  fi
  case "$id" in
    copr:copr.fedorainfracloud.org:*)
      owner_name="${id#copr:copr.fedorainfracloud.org:}"
      dnf -y -q copr remove "${owner_name%%:*}/${owner_name#*:}" >/dev/null 2>&1 \
        || warn "could not remove the COPR ${owner_name/://}"
      ;;
    *)
      dnf -y -q config-manager setopt "$id.enabled=0" >/dev/null 2>&1 \
        || warn "could not disable the repository $id"
      ;;
  esac
done

# --- 5. system files ------------------------------------------------------------

log "Removing Omarchy's system files..."
rm_unowned /usr/share/omarchy /usr/share/plymouth/themes/omarchy
for u in "${user_units[@]}"; do rm_unowned "/usr/lib/systemd/user/$u"; done
for e in "${uwsm_env[@]}"; do rm_unowned "/usr/share/uwsm/env.d/$e"; done
rm_unowned /usr/share/wayland-sessions/omarchy.desktop /usr/share/applications/chromium.desktop
rm_unowned /usr/share/fonts/omarchy /usr/share/fonts/jetbrainsmono-nerd \
  /usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf
rm -f /etc/fonts/conf.d/50-omarchy.conf
command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null 2>&1
rpm -q greetd >/dev/null 2>&1 || rm -rf /etc/greetd
# Upstream's etc/ files, as install_upstream_etc recorded them (sysctl,
# tmpfiles, systemd drop-ins, udev rules, sudoers, NetworkManager, XKB, ...).
etc_state=/var/lib/omarchy-fedora/upstream-etc.list
if [ -f "$etc_state" ]; then
  while IFS= read -r rel; do
    case "$rel" in ''|/*|*..*) continue ;; esac
    rm -f -- "/etc/$rel"
  done < "$etc_state"
fi
# Installs that predate the list: the port's own sysctl copies.
rm -f /etc/sysctl.d/90-omarchy-file-watchers.conf /etc/sysctl.d/99-omarchy-sysctl.conf
rm -f /etc/dracut.conf.d/50-omarchy.conf /etc/dracut.conf.d/60-omarchy-kms.conf
# The port's own udev rule and journald cap (upstream's went with the list above).
rm -f /etc/udev/rules.d/99-omarchy-framework16-qmk-hid.rules
rm -f /etc/systemd/journald.conf.d/10-omarchy-fedora.conf
# The port's display-manager drop-ins (fedora/system/systemd).
rm -f /etc/systemd/system/sddm.service.d/15-omarchy-fedora-wait-display-gpu.conf \
      /etc/systemd/system/greetd.service.d/15-omarchy-fedora-wait-display-gpu.conf
# New accounts: the Omarchy configs setup put in /etc/skel.
if (( HAVE_RECORD )) && [ -d /etc/skel/.config ]; then
  while IFS= read -r entry; do
    grep -qx -- "$entry" "$BEFORE/skel-config" || rm -rf -- "/etc/skel/.config/$entry"
  done < <(ls -A /etc/skel/.config)
fi
systemctl daemon-reload >/dev/null 2>&1 || true

# --- 6. boot splash, initramfs and boot menu -------------------------------------

log "Restoring the boot splash and rebuilding the initramfs (a minute or two)..."
theme="$(cat "$BEFORE/plymouth-theme" 2>/dev/null || true)"
if command -v plymouth-set-default-theme >/dev/null 2>&1; then
  if [ -n "$theme" ] && [ "$theme" != omarchy ] && [ -d "/usr/share/plymouth/themes/$theme" ]; then
    plymouth-set-default-theme "$theme" >/dev/null 2>&1 || true
  else
    plymouth-set-default-theme --reset >/dev/null 2>&1 || true
  fi
fi
command -v dracut >/dev/null 2>&1 && { dracut --regenerate-all --force >/dev/null 2>&1 || warn "could not rebuild the initramfs"; }
# grub-btrfs's snapshot submenu, now that its package is gone.
if [ -e /boot/grub2/grub-btrfs.cfg ] && ! rpm -q grub-btrfs >/dev/null 2>&1; then
  rm -f /boot/grub2/grub-btrfs.cfg
  command -v grub2-mkconfig >/dev/null 2>&1 && grub2-mkconfig -o /boot/grub2/grub.cfg >/dev/null 2>&1
fi

# --- 7. your home ------------------------------------------------------------------

moved=""
if [ -n "$home" ] && [ -d "$home" ]; then
  dest="$home/omarchy-fedora-removed-$(date +%Y%m%d-%H%M%S)"
  as_user() { runuser -u "$user" -- "$@"; }
  move() { as_user mkdir -p "$dest/$2" && as_user mv -- "$1" "$dest/$2/" && moved=1; }
  if (( HAVE_RECORD )) && [ -d "$home/.config" ]; then
    while IFS= read -r entry; do
      grep -qx -- "$entry" "$BEFORE/config" || move "$home/.config/$entry" config
    done < <(ls -A "$home/.config")
  fi
  [ -d "$home/.local/share/omarchy" ] && move "$home/.local/share/omarchy" local-share
  [ -d "$home/.local/state/omarchy" ] && move "$home/.local/state/omarchy" local-state
  # Setup hides KDE's xwaylandvideobridge with this stub; it hides it in KDE too.
  stub="$home/.config/autostart/org.kde.xwaylandvideobridge.desktop"
  if [ -f "$stub" ] && [ "$(cat "$stub")" = "$(printf '[Desktop Entry]\nHidden=true')" ]; then
    rm -f "$stub"
  fi
fi

# --- 8. Omarchy's own state ---------------------------------------------------------

rm -rf /var/lib/omarchy-fedora /var/lib/omarchy

echo
log "Done. Reboot to finish."
if (( ! KEEP_DM )) && [ -n "$target_dm" ]; then
  log "The login screen is ${target_dm%.service} again."
fi
[ -n "$moved" ] && log "Omarchy's configs from your home are in $dest; delete it when you no longer need them."
exit 0
