#!/bin/bash
# omarchy-fedora-uninstall's record (fedora/scripts/lib/before.sh), against a
# stub dnf and rpm: what "before Omarchy" means, and what the uninstall removes.
set -euo pipefail
cd "$(dirname "$0")/../.."
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
export OMARCHY_FEDORA_BEFORE_DIR="$d/before" OMARCHY_FEDORA_SETUP_MARKER="$d/upstream-etc.list"
. fedora/scripts/lib/before.sh

# The machine: tree and cowsay before; the omarchy-fedora transaction (4)
# installed the payload, hyprland and sddm, and upgraded tree; setup's own
# transaction (5) installed htop. Later the user installed fortune-mod by name
# (7) and an Omarchy update pulled in a new dependency, libfoo (6).
INSTALLED="tree cowsay omarchy-fedora hyprland sddm htop"
tx() { printf '{"id":%s,"packages":[%s]}' "$1" "$2"; }
pkg() { printf '{"nevra":"%s-0:1.0-1.fc45.x86_64","action":"%s","reason":"%s"}' "$1" "$2" "$3"; }
_before_rpm_names() { printf '%s\n' $INSTALLED | sort -u; }
_before_display_manager() { echo gdm.service; }
_before_default_target() { echo graphical.target; }
_before_plymouth_theme() { echo bgrt; }
_before_dnf() {
  case "$*" in
    "history list --contains-pkgs="*) echo '[{"id":4}]' ;;
    "history list --json") ids=""; for i in $(seq 1 "$LAST"); do ids+="${ids:+,}{\"id\":$i}"; done; echo "[$ids]" ;;
    "history info 4 --json")
      echo "[$(tx 4 "$(pkg omarchy-fedora Install User),$(pkg hyprland Install 'Weak Dependency'),$(pkg sddm Install Dependency),$(pkg tree Upgrade User)")]" ;;
    "history info 6..7 --json")
      echo "[$(tx 7 "$(pkg fortune-mod Install User)"),$(tx 6 "$(pkg libfoo Install Dependency)")]" ;;
    "repo list --enabled --json") echo '[{"id":"fedora"},{"id":"updates"},{"id":"copr:copr.fedorainfracloud.org:whelanh:omarchy"}]' ;;
    *) echo "unexpected dnf $*" >&2; return 1 ;;
  esac
}
home="$d/home"; mkdir -p "$home/.config/mine"
LAST=4
omarchy_fedora_record_before tester "$home"
r="$OMARCHY_FEDORA_BEFORE_DIR"
[ -e "$r/recorded" ]
[ "$(cat "$r/display-manager")" = gdm.service ]
[ "$(cat "$r/payload-tx")" = 4 ]
# Before = installed minus what transaction 4 installed; tree was only upgraded.
[ "$(tr '\n' ' ' < "$r/packages")" = "cowsay htop tree " ] || { echo "packages: $(cat "$r/packages")"; exit 1; }
grep -qx mine "$r/config"
grep -qx copr:copr.fedorainfracloud.org:whelanh:omarchy "$r/repos"

# A second setup run never overwrites it, and a machine setup already touched
# is never recorded.
_before_display_manager() { echo greetd.service; }
omarchy_fedora_record_before tester "$home"
[ "$(cat "$r/display-manager")" = gdm.service ]
rm -rf "$r"; touch "$OMARCHY_FEDORA_SETUP_MARKER"
omarchy_fedora_record_before tester "$home"
[ ! -e "$r" ]
rm "$OMARCHY_FEDORA_SETUP_MARKER"; _before_display_manager() { echo gdm.service; }

# htop was there before this (simplified) record; take it as setup's instead.
INSTALLED="tree cowsay omarchy-fedora hyprland sddm"
omarchy_fedora_record_before tester "$home"
LAST=5; omarchy_fedora_record_setup_end
[ "$(cat "$r/setup-end-tx")" = 5 ]

# Now: setup added htop, a migration removed cowsay, an update added libfoo,
# the user added fortune-mod.
INSTALLED="tree omarchy-fedora hyprland sddm htop libfoo fortune-mod"
LAST=7
added="$(omarchy_fedora_added_packages | tr '\n' ' ')"
[ "$added" = "htop hyprland libfoo omarchy-fedora sddm " ] || { echo "added: $added"; exit 1; }
[ "$(omarchy_fedora_missing_before_packages | tr '\n' ' ')" = "cowsay " ]
echo "uninstall record: ok"
