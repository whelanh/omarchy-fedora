#!/usr/bin/env bash
# Runs every upstream migration that Fedora decides to "run"
# (fedora/scripts/lib/upstream-migrations.sh) in a sandbox, and fails if one
# reaches an Arch-only tool (pacman, the AUR helpers, mkinitcpio, Limine, ...).
#
# The run/skip decision is a text search over each migration and the commands
# it calls. This executes them instead, the way upstream's omarchy-migrate does
# (OMARCHY_PATH=... bash -euo pipefail <file>), so a path the text search
# missed shows up here before it stops a real `omarchy update`.
#
# The sandbox:
#   - HOME, XDG_RUNTIME_DIR and the state dirs are empty temporary dirs, and
#     the live session (Wayland, D-Bus, Hyprland) is unset.
#   - Arch tools are stubs that log the call and fail, as they would on Fedora.
#   - Commands with system-wide or session side effects (sudo, systemctl,
#     hyprctl, dnf, network tools, ...) are stubs that log the call and
#     succeed without doing anything. sudo also checks the command it was
#     asked to run, so `sudo pacman ...` counts as reaching pacman.
#   - PATH has the Fedora omarchy-pkg-* shims (fedora/scripts/lib/pkg.sh, as
#     install.sh installs them), then fedora/overlay/bin, then upstream/bin.
#
# Only reaching an Arch tool fails the test. A migration that exits non-zero
# here usually wants something the sandbox lacks (a session, a package) and is
# listed with -v.
#
#   upstream-migrations-runtime.sh [-v] [migration.sh ...]   (default: every "run" migration)
set -uo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
verbose=0
[ "${1:-}" = -v ] && { verbose=1; shift; }

# shellcheck source=../scripts/lib/upstream-migrations.sh
. "$ROOT/fedora/scripts/lib/upstream-migrations.sh"

if [ $# -gt 0 ]; then
  migrations=(); for f in "$@"; do migrations+=("$(cd "$(dirname "$f")" && pwd)/$(basename "$f")"); done
else
  migrations=()
  for f in "$ROOT"/upstream/migrations/*.sh; do
    [ "$(omarchy_fedora_upstream_migration_decision "$f")" = run ] && migrations+=("$f")
  done
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
stub="$T/stub" shims="$T/shims" log="$T/calls.log"
mkdir -p "$stub" "$shims"

# Arch-only tools: log and fail.
ARCH_TOOLS="pacman pacman-key pacman-conf makepkg paccache yay paru arch-chroot
  mkinitcpio limine limine-mkinitcpio limine-update limine-entry-tool
  limine-snapper-sync sbctl"
for c in $ARCH_TOOLS; do
  printf '#!/bin/bash\nprintf "ARCH %s %%s\\n" "$*" >>"%s"\nexit 1\n' "$c" "$log" >"$stub/$c"
done

# Side effects outside the sandbox: log and succeed.
SIDE_TOOLS="systemctl loginctl busctl dbus-send gdbus udevadm hyprctl notify-send
  makoctl gsettings dconf flatpak dnf curl wget git mise omarchy-mise-install
  uwsm uwsm-app systemd-run setsid pkill killall pkexec sleep plymouth
  update-desktop-database xdg-mime xdg-settings fc-cache gtk-update-icon-cache
  walker elephant quickshell omarchy-notification-wait omarchy-shell
  omarchy-restart-shell omarchy-restart-walker omarchy-restart-waybar
  omarchy-restart-terminal omarchy-hook"
for c in $SIDE_TOOLS; do
  printf '#!/bin/bash\nprintf "SIDE %s %%s\\n" "$*" >>"%s"\nexit 0\n' "$c" "$log" >"$stub/$c"
done
# Nothing in the sandbox is running.
for c in pgrep pidof; do printf '#!/bin/bash\nexit 1\n' >"$stub/$c"; done

# sudo: never runs anything; reports the command it was given, and whether
# that command (or a shell string it carries) is an Arch tool.
arch_re="$(printf '%s\n' $ARCH_TOOLS | paste -sd'|')"
cat >"$stub/sudo" <<EOF
#!/bin/bash
printf 'SIDE sudo %s\n' "\$*" >>"$log"
args=("\$@")
while [ \${#args[@]} -gt 0 ]; do
  case "\${args[0]}" in
    -u|-g|-C|-D|-h|-p|-r|-t|-U) args=("\${args[@]:2}") ;;
    -*|*=*|env) args=("\${args[@]:1}") ;;
    *) break ;;
  esac
done
if printf '%s\n' "\${args[*]}" | grep -qE '(^|[^[:alnum:]_-])($arch_re)([^[:alnum:]_-]|\$)'; then
  printf 'ARCH sudo %s\n' "\${args[*]}" >>"$log"
  exit 1
fi
exit 0
EOF
chmod +x "$stub"/*

# The Fedora omarchy-pkg-* shims, as install.sh writes them.
for pair in add:omarchy_pkg_add drop:omarchy_pkg_drop missing:omarchy_pkg_missing present:omarchy_pkg_present; do
  printf '#!/bin/bash\n. "%s" || exit 1\n%s "$@"\n' "$ROOT/fedora/scripts/lib/pkg.sh" "${pair#*:}" >"$shims/omarchy-pkg-${pair%%:*}"
done
chmod +x "$shims"/*

fails=0 nonzero=0
for f in "${migrations[@]}"; do
  name="$(basename "$f")"
  : >"$log"
  home="$T/home/$name"
  mkdir -p "$home/.config" "$home/.local/state" "$home/.local/share" "$T/run/$name"
  out="$(cd "$home" && env -i \
      HOME="$home" USER="${USER:-user}" LOGNAME="${USER:-user}" LANG=C.UTF-8 TERM=dumb \
      XDG_RUNTIME_DIR="$T/run/$name" \
      PATH="$stub:$shims:$ROOT/fedora/overlay/bin:$ROOT/upstream/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
      OMARCHY_PATH="$ROOT/upstream" \
      timeout 60 bash -euo pipefail "$f" </dev/null 2>&1)"
  rc=$?
  if grep -q '^ARCH ' "$log"; then
    fails=$((fails + 1))
    echo "FAIL $name reaches an Arch tool (exit $rc):"
    grep '^ARCH ' "$log" | sed 's/^/       /'
  elif [ $rc -ne 0 ]; then
    nonzero=$((nonzero + 1))
    if [ $verbose = 1 ]; then
      echo "note $name exits $rc in the sandbox: $(printf '%s\n' "$out" | grep -v '^\s*$' | tail -1 | cut -c1-140)"
    fi
  fi
done

echo "${#migrations[@]} migrations run: $fails reach an Arch tool, $nonzero exit non-zero in the sandbox"
[ $fails = 0 ]
