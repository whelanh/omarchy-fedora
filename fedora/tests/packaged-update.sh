#!/usr/bin/env bash
# The update step installed from the omarchy-fedora RPM (Phase 2,
# docs/CHANNELS_DESIGN.md section 4). dnf upgrade replaces the Fedora layer
# while update-system-pkgs.sh runs from it; when the payload package changed,
# the update must finish with the new copy (OMARCHY_FEDORA_REEXEC=1), and it
# must never download a tree over the RPM's.
#
# Runs a tree built by build-tree.sh with stubs on PATH: sudo and systemd-run
# just run their command, dnf records the upgrade and (with NEW set) changes the
# payload that rpm reports, and the layer's install.sh is replaced by a stub
# that logs how it was called. The layer's Fedora migrations are removed and
# HOME is a temporary directory, so nothing outside it is touched.
set -e
d=$(mktemp -d); trap "rm -rf $d" EXIT
PATH="$PWD/fedora/tests/stubs:$PATH" bash fedora/scripts/build-tree.sh --destdir "$d/root" --root "$d/layer" >/dev/null
L="$d/root$d/layer"
rm -f "$L"/fedora/migrations/*.sh
printf '#!/bin/bash\necho "install $* reexec=${OMARCHY_FEDORA_REEXEC:-0}" >> "%s/log"\n' "$d" > "$L/fedora/scripts/install.sh"
mkdir "$d/bin"
printf '#!/bin/bash\nexec "$@"\n' > "$d/bin/sudo"
printf '#!/bin/bash\nwhile [[ $1 == --* ]]; do shift; done\nexec "$@"\n' > "$d/bin/systemd-run"
printf '#!/bin/bash\ncase " $* " in *" upgrade "*) echo upgrade >> "%s/log"; [ -z "$NEW" ] || echo "$NEW" > "%s/payload";; esac\n' "$d" "$d" > "$d/bin/dnf"
printf '#!/bin/bash\ncat "%s/payload"\n' "$d" > "$d/bin/rpm"
chmod +x "$d"/bin/*
run() { echo omarchy-fedora-edge-1 > "$d/payload"; : > "$d/log"
  env PATH="$d/bin:$PATH" HOME="$d/home" OMARCHY_PATH="$d/root/usr/share/omarchy" NEW="$1" \
    bash "$L/fedora/scripts/update-system-pkgs.sh" >"$d/out" 2>&1 || { cat "$d/out"; exit 1; }; }
run omarchy-fedora-edge-2
[ "$(cat "$d/log")" = "$(printf "upgrade\ninstall --update reexec=1")" ] || { echo "changed:"; cat "$d/log"; exit 1; }
grep -q "Continuing with the updated omarchy-fedora package" "$d/out"
run ""
[ "$(cat "$d/log")" = "$(printf "upgrade\ninstall --update reexec=0")" ] || { echo "unchanged:"; cat "$d/log"; exit 1; }
! grep -q "Downloading the Omarchy userspace" "$d/out"
