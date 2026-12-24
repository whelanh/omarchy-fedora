#!/bin/bash
#
# Omarchy Quattro for Fedora - opt-in session chooser migration
#
# Installs written before install.sh --with-session-chooser existed have the
# stock Omarchy greeter: logo, lock icon, password box, no session picker. On a
# machine converted from Fedora KDE/Sway/GNOME that is a one-way door back into
# Omarchy. This one-time helper opts an EXISTING install into the omarchy-plus
# greeter (session + username choice) -- the Fedora-native equivalent of running
# `install.sh --with-session-chooser` on a fresh install.
#
# Deliberately NOT in fedora/migrations/: those run automatically on every
# `omarchy update`, and opting in is a user decision (it also stops the machine
# logging in by itself). Run it once, by hand:
#
#   sudo ./fedora/scripts/enable-session-chooser.sh
#
# If install.sh --keep-display-manager is keeping a display manager other than
# SDDM, this refuses rather than silently replacing it; pass
# --no-keep-display-manager to switch to SDDM anyway (it clears that choice).
#
# What it does:
#   1. Publishes the canonical omarchy-plus theme from THIS checkout, replacing
#      any hand-installed copy (e.g. the upstream reference project's `make
#      install`, which writes a different Main.qml), so the greeter is the
#      version this repo tests.
#   2. Selects it with /etc/sddm.conf.d/zz-omarchy-plus.conf and records the
#      /var/lib/omarchy-fedora/session-chooser marker, so `omarchy update`
#      re-asserts the choice (install.sh update mode reads the marker).
#   3. Disables SDDM autologin: a leftover [Autologin] block in /etc/sddm.conf
#      and/or an upstream-style /etc/sddm.conf.d/autologin.conf. Autologin
#      bypasses the greeter entirely, so the chooser is unreachable at boot
#      while it is on. The Fedora port seeds /var/lib/sddm/state.conf instead
#      (install.sh configure_sddm_login), so removing autologin matches a fresh
#      --with-session-chooser install, where the greeter still preselects Omarchy.
#
# Idempotent. Takes effect at the next login (or reboot); it never restarts
# SDDM, which would kill the running session.
#
# Revert: `sudo ./fedora/scripts/install.sh` (drops the zz- drop-in), and
# restore the ${sddm_conf}.omarchy-session-chooser.bak this leaves behind to
# re-enable autologin.

set -euo pipefail
# SDDM and `omarchy update` read these files as other users, whatever umask a
# hardened machine gives root (lib/state.sh).
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

REPLACE_KEPT_DM=0
for arg in "$@"; do
  case "$arg" in
    --no-keep-display-manager) REPLACE_KEPT_DM=1 ;;
    *) echo "usage: $0 [--no-keep-display-manager]" >&2; exit 2 ;;
  esac
done

log()  { printf '\033[1;34m[omarchy-session-chooser] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[omarchy-session-chooser] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[omarchy-session-chooser] %s\033[0m\n' "$*" >&2; exit 1; }

# Root is required to touch /usr/share/sddm and /etc/sddm.conf.d.
if (( EUID != 0 )); then
  exec sudo "$0" "$@" || die "need root (or sudo) to install the session chooser"
fi

# Restore root ownership and SELinux labels on a system path written from the
# home checkout. `cp -a` carries the invoking user's owner and user_home_t
# label; confined daemons (SDDM, PID 1) must be able to read these trees.
# Only entries not already root:root are chowned, so a clean tree's ctimes
# stay untouched.
restore_root_path() {
  local path="$1"
  [ -e "$path" ] || [ -L "$path" ] || return 0
  find "$path" \( ! -uid 0 -o ! -gid 0 \) \
    -exec chown --no-dereference root:root {} + >/dev/null 2>&1 || true
  if command -v restorecon >/dev/null 2>&1; then
    restorecon -R "$path" >/dev/null 2>&1 || true
  fi
}

# Copy a checkout directory's entries into a system directory without copying
# the source directory's own metadata onto the destination (which a home
# checkout owned by the desktop user would transfer), then root-own and label
# the result before anything reads it.
copy_system_tree() {
  local src="$1" dest="$2" old_shopt
  local -a entries=()
  old_shopt="$(shopt -p dotglob nullglob || true)"
  shopt -s dotglob nullglob
  entries=("$src"/*)
  eval "$old_shopt"
  mkdir -p "$dest"
  if (( ${#entries[@]} )); then
    cp -a --no-preserve=ownership,context "${entries[@]}" "$dest"/
  fi
  restore_root_path "$dest"
}

plus_src="$OMARCHY_ROOT/fedora/sddm-omarchy-plus"
plus_dir=/usr/share/sddm/themes/omarchy-plus
stock_dir=/usr/share/sddm/themes/omarchy
dropin=/etc/sddm.conf.d/zz-omarchy-plus.conf
marker=/var/lib/omarchy-fedora/session-chooser
sddm_conf=/etc/sddm.conf
upstream="$OMARCHY_ROOT/upstream"
# Upstream removed SDDM with greetd (d0190471d); the port keeps the last copy of
# what this greeter needs, and prefers it, falling back to upstream if a future
# sync brings the files back.
conf_src="$OMARCHY_ROOT/fedora/sddm/sddm.conf.d"
[ -d "$conf_src" ] || conf_src="$upstream/etc/sddm.conf.d"
lua_src="$OMARCHY_ROOT/fedora/sddm/hyprland.lua"
[ -f "$lua_src" ] || lua_src="$upstream/default/sddm/hyprland.lua"
stock_src="$OMARCHY_ROOT/fedora/sddm/omarchy"
[ -d "$stock_src" ] || stock_src="$upstream/default/sddm/omarchy"
keep_dm_marker=/var/lib/omarchy-fedora/keep-display-manager

# --- preconditions --------------------------------------------------------
[ -d "$plus_src" ] || die "no theme source at $plus_src (run this from the omarchy-fedora checkout)"

# install.sh --keep-display-manager asked for the current display manager to
# stay. The chooser is an SDDM theme, so honouring it here would mean a silent
# switch to SDDM: refuse unless the user explicitly hands login back. Already on
# SDDM (or no DM at all) is fine -- nothing gets replaced.
current_dm="$(basename "$(readlink /etc/systemd/system/display-manager.service 2>/dev/null)" 2>/dev/null || true)"
replace_kept_dm=0
if [ "$REPLACE_KEPT_DM" = 1 ]; then
  # --no-keep-display-manager is an explicit "hand login back", so the choice
  # is cleared even when SDDM already owns the alias. The marker goes only
  # after SDDM is enabled (below): a failure in between must not erase the
  # preference while leaving another display manager in charge, or the next
  # plain `omarchy update` would silently take over.
  if [ -f "$keep_dm_marker" ]; then
    replace_kept_dm=1
    if [ -n "$current_dm" ] && [ "$current_dm" != sddm.service ]; then
      log "Replacing the kept display manager ($current_dm) with SDDM (--no-keep-display-manager)"
    fi
  fi
elif [ -f "$keep_dm_marker" ] && [ -n "$current_dm" ] && [ "$current_dm" != sddm.service ]; then
  die "install.sh --keep-display-manager is keeping $current_dm, and the session chooser needs SDDM. Re-run with --no-keep-display-manager to switch to SDDM, or keep $current_dm and pick Omarchy from its own session menu."
fi

# A default (greetd) install has no SDDM assets: publish the stock Omarchy
# theme and its config from the port's vendored copy (fedora/sddm, kept because
# upstream removed SDDM), exactly as install.sh --with-session-chooser does,
# before the plus theme symlinks the artwork. Idempotent when already there.
if [ -d "$stock_src" ]; then
  log "Installing the stock Omarchy SDDM theme + config from $stock_src"
  copy_system_tree "$stock_src" "$stock_dir"
  [ -d "$conf_src" ] && copy_system_tree "$conf_src" /etc/sddm.conf.d
  if [ -f "$lua_src" ]; then
    mkdir -p /usr/share/sddm
    cp -a --no-preserve=ownership,context "$lua_src" /usr/share/sddm/hyprland.lua
    restore_root_path /usr/share/sddm/hyprland.lua
  fi
fi
[ -d "$stock_dir" ] || die "stock omarchy SDDM theme missing at $stock_dir; run 'omarchy update' (or install.sh) first, then retry"

# --- 1. publish the canonical omarchy-plus theme --------------------------
log "Installing the omarchy-plus SDDM greeter (session + username choice)"
mkdir -p "$plus_dir"
# Replace the theme files wholesale: a hand-installed copy (the reference
# project's `make install` writes a different Main.qml) must not linger. Artwork
# stays symlinked to the stock theme so omarchy-plymouth-set recolors track.
rm -f "$plus_dir/Main.qml" "$plus_dir/metadata.desktop" "$plus_dir/theme.conf"
cp -a --no-preserve=ownership,context "$plus_src/Main.qml" "$plus_src/metadata.desktop" "$plus_src/theme.conf" "$plus_dir"/
for art in logo.png lock.png lock-failed.png entry.png entry-failed.png bullet.png; do
  ln -sfn "$stock_dir/$art" "$plus_dir/$art"
done
restore_root_path "$plus_dir"

# --- 2. select it and record the opt-in -----------------------------------
mkdir -p /etc/sddm.conf.d
printf '[Theme]\nCurrent=omarchy-plus\n' > "$dropin"
restore_root_path /etc/sddm.conf.d
restore_root_path "$dropin"
mkdir -p /var/lib/omarchy-fedora
printf 'plus\n' > "$marker"
restore_root_path "$marker"

# --- 2b. make SDDM the display manager again ------------------------------
# greetd (the Omarchy login screen) is the default; the chooser is an SDDM
# theme, so take the display-manager alias back and stop greetd starting.
# Older install.sh copies from a home checkout could leave /etc/systemd/system
# user-owned or user_home_t (denying PID 1 the drop-ins and alias); heal it
# before asking systemd to switch.
restore_root_path /etc/systemd/system
log "Switching the display manager from greetd to SDDM"
if systemctl enable --force sddm.service; then
  systemctl disable greetd.service 2>/dev/null || true
  if [ "$replace_kept_dm" = 1 ]; then
    rm -f "$keep_dm_marker"
  fi
else
  warn "could not enable sddm.service"
fi

# --- 3. disable the leftover SDDM autologin -------------------------------
# Autologin bypasses the greeter, so the chooser can't be reached at boot.
if [ -f /etc/sddm.conf.d/autologin.conf ]; then
  log "Removing /etc/sddm.conf.d/autologin.conf (autologin bypasses the greeter)"
  rm -f /etc/sddm.conf.d/autologin.conf
fi

# Comment the active [Autologin] keys in /etc/sddm.conf (only that section).
if [ -f "$sddm_conf" ] \
   && grep -qE '^[[:space:]]*(Session|User|Relogin)[[:space:]]*=' "$sddm_conf"; then
  log "Disabling SDDM autologin in $sddm_conf (backup: ${sddm_conf##*/}.omarchy-session-chooser.bak)"
  cp -a "$sddm_conf" "${sddm_conf}.omarchy-session-chooser.bak"
  python3 - "$sddm_conf" <<'PYEOF'
import re, sys
path = sys.argv[1]
out, in_autologin = [], False
with open(path) as f:
    for line in f:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            in_autologin = (stripped == "[Autologin]")
            out.append(line)
            continue
        if in_autologin and re.match(r"^[ \t]*(Session|User|Relogin)[ \t]*=", line):
            out.append("# omarchy-session-chooser: " + line)
            continue
        out.append(line)
with open(path, "w") as f:
    f.writelines(out)
PYEOF
else
  log "No SDDM autologin configured (already correct)"
fi

log "Done. The session chooser appears at the next login; Omarchy is still preselected."
log "Revert: sudo ./fedora/scripts/install.sh --without-session-chooser  (returns to the greetd Omarchy login screen; restore ${sddm_conf}.omarchy-session-chooser.bak to re-enable autologin)"
