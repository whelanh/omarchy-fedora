#!/bin/bash
# Run eleven upstream migrations that Fedora used to skip.
#
# They add packages through omarchy-pkg-add, so the default rule skipped them,
# and the update marked them done unrun. Reviewed later, they change user or
# system config that still applies on Fedora, and fedora/mappings/upstream-migrations.conf
# now says `run` for each (the reasons are there). A `run` line alone does
# nothing for a migration already marked done, so this removes the marker in
# every user's state; upstream's omarchy-migrate, which follows this step in
# the same `omarchy update`, then runs them as that user. Each is guarded by
# the hardware, package or file it fixes, and safe to rerun, so a machine that
# never had the problem sees them do nothing.
set -euo pipefail

rerun=(
  1780517689.sh 1784960000.sh 1786273938.sh 1787689809.sh 1791345484.sh
  1791367434.sh 1791479273.sh 1794210626.sh 1794741886.sh 1795799308.sh
  1796190364.sh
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
  (( removed == 0 )) || echo "rerun-upstream-migrations: $removed for $user run in this update's migrations"
done < <(omarchy_fedora_human_passwd)
