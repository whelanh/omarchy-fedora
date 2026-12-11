#!/bin/bash
# The machine as it was before Omarchy, recorded by the first
# omarchy-fedora-setup so omarchy-fedora-uninstall can put it back.
#
# The record lives in $OMARCHY_FEDORA_BEFORE_DIR (/var/lib/omarchy-fedora/before):
#   recorded         when (written last, so a half-written record has none)
#   user             the account setup configured
#   display-manager  the unit display-manager.service pointed at, or empty
#   default-target   systemctl get-default
#   plymouth-theme   the boot splash theme
#   repos            enabled repository ids
#   packages         installed package names, without what `dnf install
#                    omarchy-fedora` added (that transaction ran before setup)
#   payload-tx       the dnf transaction that installed the omarchy-fedora package
#   config           top-level entries of the user's ~/.config
#   skel-config      top-level entries of /etc/skel/.config
#   snapper-root     present if a snapper root config already existed
#   setup-end-tx     the last dnf transaction when setup finished
#
# Each command is a function the tests replace, so this file runs nothing at
# source time. dnf here is dnf5 (Fedora 41+), whose history speaks JSON.

OMARCHY_FEDORA_BEFORE_DIR="${OMARCHY_FEDORA_BEFORE_DIR:-/var/lib/omarchy-fedora/before}"

_before_dnf() { dnf "$@"; }
_before_rpm_names() { rpm -qa --qf '%{NAME}\n' | sort -u; }
_before_display_manager() {
  local link
  link="$(readlink /etc/systemd/system/display-manager.service 2>/dev/null || true)"
  [ -n "$link" ] && basename "$link"
  return 0
}
_before_default_target() { systemctl get-default 2>/dev/null || true; }
_before_plymouth_theme() { plymouth-set-default-theme 2>/dev/null || true; }

# The id of the dnf transaction that first installed an omarchy-fedora payload.
omarchy_fedora_payload_tx() {
  _before_dnf history list --contains-pkgs=omarchy-fedora,omarchy-fedora-edge --json 2>/dev/null \
    | python3 -c '
import json, sys
try:
    ids = [t["id"] for t in json.load(sys.stdin) if isinstance(t, dict) and "id" in t]
except Exception:
    ids = []
if ids:
    print(min(ids))
'
}

# The newest dnf transaction id (0 when there is none).
omarchy_fedora_last_tx() {
  _before_dnf history list --json 2>/dev/null | python3 -c '
import json, sys
try:
    ids = [t["id"] for t in json.load(sys.stdin) if isinstance(t, dict) and "id" in t]
except Exception:
    ids = []
print(max(ids) if ids else 0)
'
}

# Names of the packages dnf installed (not upgraded) in transactions $1..$2
# ($2 defaults to $1). With "user" as $3, only those installed by name: dnf's
# reason User, as opposed to a dependency it pulled in.
omarchy_fedora_tx_installs() {
  local range="$1"
  [ -n "${2:-}" ] && [ "$2" != "$1" ] && range="$1..$2"
  _before_dnf history info "$range" --json 2>/dev/null | python3 -c '
import json, sys
only_user = len(sys.argv) > 1 and sys.argv[1] == "user"
try:
    txs = json.load(sys.stdin)
except Exception:
    txs = []
if isinstance(txs, dict):
    txs = [txs]
names = set()
for t in txs:
    for p in t.get("packages") or []:
        if p.get("action") != "Install":
            continue
        if only_user and p.get("reason") != "User":
            continue
        nevra = p.get("nevra", "")
        # name-[epoch:]version-release.arch
        name = nevra.rsplit(".", 1)[0].rsplit("-", 2)[0]
        if name:
            names.add(name)
print("\n".join(sorted(names)))
' "${3:-}"
}

# Record the machine before setup changes it. Only on a machine Omarchy has
# not set up yet (setup's upstream-etc list is its first trace): a re-run of
# setup on an installed machine would record Omarchy itself as "before".
#   omarchy_fedora_record_before <user> <home>
omarchy_fedora_record_before() {
  local user="$1" home="$2" dir="$OMARCHY_FEDORA_BEFORE_DIR" tmp tx
  local marker="${OMARCHY_FEDORA_SETUP_MARKER:-/var/lib/omarchy-fedora/upstream-etc.list}"
  [ -e "$dir/recorded" ] && return 0
  [ -e "$marker" ] && return 0
  tmp="$dir.new"
  rm -rf "$tmp"
  mkdir -p "$tmp" || return 1
  printf '%s\n' "$user" > "$tmp/user"
  _before_display_manager > "$tmp/display-manager"
  _before_default_target > "$tmp/default-target"
  _before_plymouth_theme > "$tmp/plymouth-theme"
  _before_dnf repo list --enabled --json 2>/dev/null | python3 -c '
import json, sys
try:
    print("\n".join(sorted(r["id"] for r in json.load(sys.stdin))))
except Exception:
    pass
' > "$tmp/repos"
  _before_rpm_names > "$tmp/all"
  tx="$(omarchy_fedora_payload_tx)"
  if [ -n "$tx" ]; then
    printf '%s\n' "$tx" > "$tmp/payload-tx"
    omarchy_fedora_tx_installs "$tx" > "$tmp/payload-installs"
    comm -23 "$tmp/all" <(sort -u "$tmp/payload-installs") > "$tmp/packages"
    rm -f "$tmp/payload-installs"
  else
    cp "$tmp/all" "$tmp/packages"
  fi
  rm -f "$tmp/all"
  [ -d "$home/.config" ] && ls -A "$home/.config" > "$tmp/config" || : > "$tmp/config"
  [ -d /etc/skel/.config ] && ls -A /etc/skel/.config > "$tmp/skel-config" || : > "$tmp/skel-config"
  [ -e /etc/snapper/configs/root ] && : > "$tmp/snapper-root"
  date -Is > "$tmp/recorded"
  rm -rf "$dir"
  mv "$tmp" "$dir"
}

# The last dnf transaction of the first setup: later installs by name are the
# user's own, and the uninstall keeps them.
omarchy_fedora_record_setup_end() {
  local dir="$OMARCHY_FEDORA_BEFORE_DIR"
  [ -e "$dir/recorded" ] || return 0
  [ -e "$dir/setup-end-tx" ] && return 0
  omarchy_fedora_last_tx > "$dir/setup-end-tx"
}

# What omarchy-fedora-uninstall removes: installed packages that were not on
# the machine before Omarchy, except those the user installed by name after
# setup finished (dnf's reason User in a later transaction).
omarchy_fedora_added_packages() {
  local dir="$OMARCHY_FEDORA_BEFORE_DIR" end last keep
  keep="$(mktemp)"
  sort -u "$dir/packages" > "$keep"
  end="$(cat "$dir/setup-end-tx" 2>/dev/null || true)"
  last="$(omarchy_fedora_last_tx)"
  if [ -n "$end" ] && [ "${last:-0}" -gt "$end" ]; then
    omarchy_fedora_tx_installs "$((end + 1))" "$last" user >> "$keep"
    sort -u -o "$keep" "$keep"
  fi
  _before_rpm_names | comm -23 - "$keep"
  rm -f "$keep"
}

# Packages that were there before Omarchy and are gone now: the ones its
# migrations replaced (nautilus by Folio, evince by Papers, ...).
omarchy_fedora_missing_before_packages() {
  _before_rpm_names | comm -13 - <(sort -u "$OMARCHY_FEDORA_BEFORE_DIR/packages")
}
