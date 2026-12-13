#!/bin/bash
# Upstream's hardware leaves on Fedora.
#
# Upstream's installer runs install/hardware/all.sh once: a list of small
# scripts ("leaves"), each checking for its own hardware (a laptop model, a
# PCI id, a CPU family) before installing a package, writing a modprobe.d or
# udev file, or setting a boot parameter. omarchy-apply-hardware runs the same
# list on an installed Arch machine. This runs the leaves that
# fedora/mappings/upstream-hardware.conf marks `run`, in all.sh's order, the
# way upstream's run_logged does (bash -eE, sourced), and skips leaves upstream
# marks aarch64.
#
#   upstream-hardware.sh apply [--user USER] [--first-install] [INSTALL_DIR]
#       As root. Runs the `run` leaves, and with --first-install the
#       `first-install` ones too. Exits 1 if any leaf failed (the others
#       still run); every leaf is safe to rerun.
#   upstream-hardware.sh list [INSTALL_DIR]
#       Prints "<verdict> <platform> <leaf>" for every leaf.
#   upstream-hardware.sh check INSTALL_DIR...
#       Prints "unlisted: <leaf>" for each non-aarch64 leaf without a line in
#       the conf, and exits 1 if there is one.
#
# INSTALL_DIR defaults to /usr/share/omarchy/install.

_UPSTREAM_HW_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_FEDORA_UPSTREAM_HARDWARE_CONF="${OMARCHY_FEDORA_UPSTREAM_HARDWARE_CONF:-$_UPSTREAM_HW_LIB_DIR/../../mappings/upstream-hardware.conf}"

# The leaves all.sh runs, in order, as paths under install/
# (hardware/amd/rocm.sh).
omarchy_fedora_hardware_leaves() {
  sed -nE 's|^[[:space:]]*run_logged[[:space:]]+"\$OMARCHY_INSTALL/(hardware/[^"]+\.sh)".*|\1|p' \
    "$1/hardware/all.sh"
}

# Upstream's platform for a leaf (x86, aarch64, aarch64-qualcomm, ...), from
# omarchy_leaf_platform in its own logging helpers; "any" for a leaf it does
# not restrict.
omarchy_fedora_hardware_platform() {
  local install=$1 leaf=$2
  (
    # shellcheck source=/dev/null
    . "$install/helpers/logging.sh" >/dev/null 2>&1 || { echo any; exit 0; }
    declare -F omarchy_leaf_platform >/dev/null || { echo any; exit 0; }
    platform=""
    if omarchy_leaf_platform "$leaf" platform; then echo "$platform"; else echo any; fi
  )
}

# The conf's verdict for a leaf (hardware/x.sh or x.sh): run, skip or
# unlisted.
omarchy_fedora_hardware_verdict() {
  local rel=${1#hardware/}
  awk -v rel="$rel" '
    { sub(/#.*/, "") }
    NF >= 2 && $1 == rel { print $2; found = 1; exit }
    END { if (!found) print "unlisted" }
  ' "$OMARCHY_FEDORA_UPSTREAM_HARDWARE_CONF"
}

_omarchy_fedora_hardware_list() {
  local install=$1 leaf platform
  while IFS= read -r leaf; do
    platform=$(omarchy_fedora_hardware_platform "$install" "$leaf")
    case $platform in
      aarch64*) echo "skip $platform $leaf" ;;
      *) echo "$(omarchy_fedora_hardware_verdict "$leaf") $platform $leaf" ;;
    esac
  done < <(omarchy_fedora_hardware_leaves "$install")
}

omarchy_fedora_hardware_apply() {
  local install=$1 first=${2:-0} verdict platform leaf failed=0
  while read -r verdict platform leaf; do
    case $verdict in
      run) ;;
      first-install) [ "$first" = 1 ] || continue ;;
      *) continue ;;
    esac
    echo "== Hardware: ${leaf#hardware/}"
    if ! bash -eE -c 'source "$1"' bash "$install/$leaf" </dev/null; then
      echo "Warning: ${leaf#hardware/} failed; it runs again on the next try" >&2
      failed=1
    fi
  done < <(_omarchy_fedora_hardware_list "$install")
  return "$failed"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -uo pipefail
  cmd=${1:-}
  shift || true
  case $cmd in
    apply)
      user="" first=0
      while (($#)); do
        case $1 in
          --user) user=${2:-}; shift 2 ;;
          --first-install) first=1; shift ;;
          *) break ;;
        esac
      done
      install=${1:-/usr/share/omarchy/install}
      if ((EUID != 0)); then
        echo "upstream-hardware.sh apply must run as root" >&2
        exit 1
      fi
      export OMARCHY_PATH=${install%/install}
      export OMARCHY_INSTALL=$install
      export PATH="$OMARCHY_PATH/bin:$PATH"
      export OMARCHY_INSTALL_USER=$user
      export OMARCHY_FIRST_INSTALL=$first
      unset OMARCHY_IMAGE_DEFERRED_HARDWARE OMARCHY_PKG_QUEUE_FILE OMARCHY_SERVICE_QUEUE_FILE
      omarchy_fedora_hardware_apply "$install" "$first"
      ;;
    list)
      _omarchy_fedora_hardware_list "${1:-/usr/share/omarchy/install}"
      ;;
    check)
      (($#)) || set -- /usr/share/omarchy/install
      bad=0
      for install in "$@"; do
        while read -r verdict platform leaf; do
          if [ "$verdict" = unlisted ]; then
            echo "unlisted: $leaf (add a line to fedora/mappings/upstream-hardware.conf)"
            bad=1
          fi
        done < <(_omarchy_fedora_hardware_list "$install")
      done
      exit "$bad"
      ;;
    *)
      echo "Usage: upstream-hardware.sh apply [--user USER] [--first-install] [INSTALL_DIR] | list [INSTALL_DIR] | check INSTALL_DIR..." >&2
      exit 2
      ;;
  esac
fi
