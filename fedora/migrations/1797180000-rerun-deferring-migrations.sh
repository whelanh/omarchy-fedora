#!/bin/bash
# Run twenty upstream migrations that Fedora used to skip because they can
# defer (exit 75).
#
# The default rule skips any migration that can exit 75, and the update marked
# them done unrun. Each waits only for a file install.sh now installs before
# omarchy-migrate runs (an etc/ drop-in, a unit, a file in the Omarchy tree),
# and fedora/mappings/upstream-migrations.conf now says `run` for each (the
# reasons are there). A `run` line alone does nothing for a migration already
# marked done, so this removes the marker in every user's state; upstream's
# omarchy-migrate, which follows this step in the same `omarchy update`, then
# runs them as that user. Most apply live what the installed drop-ins already
# apply at boot, and do nothing where that is already so.
set -euo pipefail

rerun=(
  1795450903.sh 1795538865.sh 1795551325.sh 1795600968.sh 1795692660.sh
  1795697268.sh 1795709363.sh 1795719018.sh 1795756159.sh 1795770783.sh
  1795775300.sh 1795775400.sh 1795790700.sh 1795944847.sh 1795944906.sh
  1795954705.sh 1795972629.sh 1796163594.sh 1796372352.sh 1796457399.sh
)

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib" && pwd)/users.sh"
while IFS=: read -r user _ _ _ _ home _; do
  state="$home/.local/state/omarchy/migrations"
  [ -d "$state" ] || continue
  removed=0
  for name in "${rerun[@]}"; do
    if [ -e "$state/$name" ]; then
      rm -f -- "$state/$name"
      removed=$((removed + 1))
    fi
  done
  (( removed == 0 )) || echo "rerun-deferring-migrations: $removed for $user run in this update's migrations"
done < <(omarchy_fedora_human_passwd)
