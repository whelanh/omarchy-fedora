#!/bin/bash
# Run upstream's hardware fixes once on machines installed before Fedora ran
# them. Upstream's installer runs install/hardware/all.sh, and upstream ships
# a migration for each fix it adds later; Fedora skipped both, so a machine
# here has none of them. This runs the leaves fedora/mappings/upstream-hardware.conf
# marks `run` (not the first-install ones, which are defaults an existing
# machine keeps as they are). Each leaf checks for its own hardware first, so
# on most machines most do nothing; all are safe to rerun.
#
# Some set boot parameters through omarchy-boot-cmdline, which refuses in a
# booted snapshot: defer to a normal boot (75). A failed leaf fails the
# migration, so the next update runs them again.
set -euo pipefail

# OMARCHY_BOOT_ROOT_FSTYPE: the test seam omarchy-boot-cmdline has too.
if [[ ${OMARCHY_BOOT_ROOT_FSTYPE:-$(findmnt -no FSTYPE / 2>/dev/null)} == overlay ]] \
   || grep -qE 'rootflags=[^ ]*subvol=[^ ,]*/\.snapshots/[0-9]+/snapshot' /proc/cmdline; then
  echo "Booted into a snapshot: the hardware fixes wait for a normal boot"
  exit 75
fi

lib="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib" && pwd)/upstream-hardware.sh"
install=/usr/share/omarchy/install
[ -f "$install/hardware/all.sh" ] || { echo "No $install/hardware/all.sh yet" >&2; exit 75; }

user="${SUDO_USER:-}"
if [ -z "$user" ] || [ "$user" = root ]; then
  user="$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)"
fi

# What needs a reboot to take effect: boot parameters and module options.
boot_state() {
  cat /etc/kernel/cmdline 2>/dev/null || true
  cat /etc/modprobe.d/*.conf 2>/dev/null || true
}
before="$(boot_state | sha256sum)"

bash "$lib" apply --user "$user" "$install"

if [ "$before" != "$(boot_state | sha256sum)" ] && [ -n "$user" ]; then
  home="$(getent passwd "$user" | cut -d: -f6)"
  if [ -d "$home" ]; then
    runuser -u "$user" -- env HOME="$home" /usr/share/omarchy/bin/omarchy-state set reboot-required 2>/dev/null || true
  fi
fi
