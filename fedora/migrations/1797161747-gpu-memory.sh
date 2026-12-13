#!/bin/bash
# Let an integrated AMD or Intel GPU map all of RAM but 8 GiB, as upstream's
# migrations 1794855305 (AMD APUs), 1795354093 (Intel on xe) and 1796559010
# (not with a discrete AMD GPU) do on Arch. Fedora skipped them because
# upstream's omarchy-boot-cmdline reached no kernel here; the overlay's applies
# the group with grubby now, so this runs upstream's own
# omarchy-apply-gpu-memory once, with its current rules: an AMD APU (every AMD
# GPU an APU) or Intel graphics at 00:02.0 on xe, and more than 16 GB of RAM.
# Anything else is left alone. The cap (ttm.pages_limit) applies from the next
# boot, so a change asks for a reboot. New installs get it from install.sh.
#
# Booted into a snapshot, /boot is outside it: defer (75) to the next normal
# boot rather than change the real boot entries from a throwaway root.
set -euo pipefail

# OMARCHY_BOOT_ROOT_FSTYPE: the test seam omarchy-boot-cmdline has too.
if [[ ${OMARCHY_BOOT_ROOT_FSTYPE:-$(findmnt -no FSTYPE / 2>/dev/null)} == overlay ]] \
   || grep -qE 'rootflags=[^ ]*subvol=[^ ,]*/\.snapshots/[0-9]+/snapshot' /proc/cmdline; then
  echo "Booted into a snapshot: the GPU memory cap waits for a normal boot"
  exit 75
fi

bin=/usr/share/omarchy/bin
[ -x "$bin/omarchy-apply-gpu-memory" ] || { echo "omarchy-apply-gpu-memory missing" >&2; exit 75; }
export PATH="$bin:$PATH"

before="$(omarchy-boot-cmdline get amd-gpu-memory)"
omarchy-apply-gpu-memory
after="$(omarchy-boot-cmdline get amd-gpu-memory)"
[ "$before" != "$after" ] || exit 0

# Upstream's migrations ask for a reboot as the user; this runs as root.
user="${SUDO_USER:-}"
if [ -z "$user" ] || [ "$user" = root ]; then
  user="$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)"
fi
home="$(getent passwd "$user" | cut -d: -f6)"
if [ -n "$user" ] && [ -d "$home" ]; then
  # omarchy-state writes under $HOME, which runuser -u keeps as root's.
  runuser -u "$user" -- env HOME="$home" "$bin/omarchy-state" set reboot-required 2>/dev/null || true
fi
