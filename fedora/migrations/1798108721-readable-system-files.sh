#!/bin/bash
# Setup used root's umask for the files it writes itself. Where that is 0077, on
# a hardened machine, they came out for root only (issue #210): apps did not
# start through uwsm-app, and Omarchy's fonts and lock screen password service
# could not be read. Setup now sets its own umask; this opens what earlier ones
# wrote. It only ever adds read access, and changes nothing elsewhere.
set -euo pipefail

# For fedora/tests/static.sh only.
root="${OMARCHY_FEDORA_READABLE_ROOT:-}"

for path in \
  /usr/bin/uwsm-app \
  /etc/pam.d/omarchy-lock-password \
  /etc/skel/.config/omarchy \
  /usr/share/applications/chromium.desktop \
  /usr/share/fonts/TTF \
  /usr/share/fonts/jetbrainsmono-nerd \
  /usr/share/fonts/omarchy \
  /usr/share/icons/hicolor/icon-theme.cache \
  /usr/share/plymouth/themes/omarchy \
  /usr/share/uwsm/env.d \
  /usr/lib/fontconfig/cache; do
  [ -e "$root$path" ] || continue
  find "$root$path" \( -type d -o -type f \) ! -perm -0004 -exec chmod a+rX {} +
done
