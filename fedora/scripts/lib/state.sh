#!/bin/bash
# The port's record of this machine, /var/lib/omarchy-fedora: which login screen
# to keep, the migrations that ran, what is still missing.
#
# Root writes it, but `omarchy update` reads it as the desktop user, and a file
# that user cannot see looks like one that is not there. Root's umask is 0077 on
# a hardened machine, and sudo can impose one whatever the caller's is, so do
# not rely on it: an update then took login away from a GDM the user had asked
# to keep (issue #210).
OMARCHY_FEDORA_STATE_DIR="${OMARCHY_FEDORA_STATE_DIR:-/var/lib/omarchy-fedora}"

# Create the directory if need be, and let everyone read what the update reads.
# before/ is for omarchy-fedora-uninstall, which runs as root: left as it is.
# Fails if the caller still cannot look inside.
omarchy_fedora_open_state_dir() {
  local dir="$OMARCHY_FEDORA_STATE_DIR"
  local -a sudo_cmd=()
  (( EUID == 0 )) || sudo_cmd=(sudo)
  # Nothing to do on most machines: no sudo then.
  if [ ! -r "$dir" ] || [ ! -x "$dir" ] ||
     [ -n "$(find "$dir" -maxdepth 1 ! -name before \( -type d ! -perm -0005 -o -type f ! -perm -0004 \) 2>/dev/null)" ]; then
    "${sudo_cmd[@]}" install -d -m 0755 "$dir" &&
      "${sudo_cmd[@]}" find "$dir" -maxdepth 1 ! -name before \
        \( -type d -exec chmod a+rx {} + -o -type f -exec chmod a+r {} + \)
  fi
  [ -r "$dir" ] && [ -x "$dir" ]
}
