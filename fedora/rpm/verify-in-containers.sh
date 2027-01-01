#!/usr/bin/env bash
# Build first-party packages the way CI does (build-rpm-in-ci.sh), each in its
# own disposable Fedora container, before they are submitted to the COPR. Needs
# podman, and no root: auto-update.sh --verify runs it on the host.
#
# Usage: fedora/rpm/verify-in-containers.sh <pkg>...
#
# VERIFY_IMAGE  the image to build in (default: registry.fedoraproject.org/fedora:45)
# VERIFY_JOBS   how many packages to build at once (default: 3)
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
IMAGE="${VERIFY_IMAGE:-registry.fedoraproject.org/fedora:45}"
JOBS="${VERIFY_JOBS:-3}"
[ $# -gt 0 ] || { echo "usage: $0 <pkg>..." >&2; exit 2; }
command -v podman >/dev/null 2>&1 || { echo "podman required" >&2; exit 2; }
for pkg in "$@"; do
  [ -f "$REPO/fedora/rpm/$pkg/$pkg.spec" ] || { echo "no spec for $pkg" >&2; exit 2; }
done

LOGS="$(mktemp -d "${TMPDIR:-/tmp}/omarchy-verify.XXXXXX")"
build() {
  local pkg="$1" start=$SECONDS
  # The setup steps of the rpm-build job in .github/workflows/fedora-build.yml.
  if podman run --rm --security-opt label=disable -v "$REPO:/src:ro" "$IMAGE" bash -c '
      set -e
      dnf -y --setopt=retries=5 --setopt=timeout=60 install rpm-build dnf-plugins-core python3-pyyaml
      dnf -y copr enable nett00n/hyprland
      bash /src/fedora/rpm/build-rpm-in-ci.sh "$1"' _ "$pkg" >"$LOGS/$pkg.log" 2>&1; then
    echo "  OK: $pkg ($((SECONDS - start)) s)"
  else
    echo "  FAILED: $pkg; the end of $LOGS/$pkg.log:"
    tail -n 25 "$LOGS/$pkg.log" | sed 's/^/    /'
    return 1
  fi
}

failed=0
for pkg in "$@"; do
  while [ "$(jobs -rp | wc -l)" -ge "$JOBS" ]; do sleep 1; done
  build "$pkg" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
[ "$failed" = 1 ] || rm -rf -- "$LOGS"
exit "$failed"
