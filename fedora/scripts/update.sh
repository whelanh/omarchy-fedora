#!/bin/bash
#
# Omarchy Quattro for Fedora - update entry point.
#
# `omarchy update` runs upstream's own bin/omarchy-update, with the steps that
# drive pacman replaced by the Fedora overlay (fedora/overlay/; the package
# step is fedora/scripts/update-system-pkgs.sh). See UPDATING.md.
#
# This script remains as an entry point for two callers:
#   - installs from before the overlay, whose omarchy-update is a shim that
#     execs this file: the first update after `git pull` installs the overlay
#     here (files only; no packages change before upstream's snapshot), then
#     hands over to upstream's omarchy-update;
#   - running it directly, e.g. `./fedora/scripts/update.sh` or with sudo.
#
# Arguments are passed through to omarchy-update (e.g. -y).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INSTALL_SH="$SCRIPT_DIR/install.sh"
OMARCHY_UPDATE=/usr/share/omarchy/bin/omarchy-update
MARKER="omarchy-fedora: generated from upstream bin/omarchy-update"

# omarchy-update works on the desktop user's state (migrations, mise, the
# shell), so a sudo invocation drops back to the user who ran sudo, with a
# login shell for OMARCHY_PATH and PATH.
if (( EUID == 0 )); then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    exec sudo -u "$SUDO_USER" -H bash -l "$0" "$@"
  fi
  printf '\033[1;31m[omarchy-update] run this as your desktop user, not as root\033[0m\n' >&2
  exit 1
fi

# The installed flow must be the overlay build, bound to this checkout: its
# package step runs <checkout>/fedora/scripts/update-system-pkgs.sh, so a
# checkout that moved (or a second one) needs the overlay rebuilt from here.
# The bootstrap only installs files; every package change waits for the
# package step, after upstream's confirmation and pre-update snapshot.
PKG_STEP="$(cd "$SCRIPT_DIR" && pwd)/update-system-pkgs.sh"
installed_flow_ok() {
  grep -qF "$MARKER" "$OMARCHY_UPDATE" 2>/dev/null \
    && grep -qF "\"$PKG_STEP\"" /usr/share/omarchy/bin/omarchy-update-system-pkgs 2>/dev/null
}

if ! installed_flow_ok; then
  printf '\033[1;34m[omarchy-update] Installing the upstream update flow for Fedora...\033[0m\n'
  bash "$INSTALL_SH" --bootstrap-update
  if ! installed_flow_ok; then
    printf '\033[1;31m[omarchy-update] %s is still not the Fedora build of upstream omarchy-update; see the output above\033[0m\n' "$OMARCHY_UPDATE" >&2
    exit 1
  fi
fi

export OMARCHY_PATH="${OMARCHY_PATH:-/usr/share/omarchy}"
exec "$OMARCHY_UPDATE" "$@"
