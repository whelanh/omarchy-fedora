#!/usr/bin/env bash
# Install this commit's omarchy-fedora RPM on a real Fedora release, in a
# disposable container that boots systemd, and update it:
#
#   fedora/tests/install/run.sh <fedora release> [stable|edge]
#
# static.sh checks this repository against itself. This checks it against what
# Fedora and the COPRs publish today, which changes without a commit here. It
# tests HEAD: uncommitted changes are not in the RPM. in-container.sh has the
# checks. Not covered: the kernel, /boot, the GPU, the login screen and the
# desktop session, which need a VM (TESTING.md).
#
# Needs podman (PODMAN="sudo podman" for rootful), git and the network.
# RUN_ARGS adds options to the container under test. CI passes --privileged:
# under rootful podman /sys is otherwise read-only, and upstream's kernel tuning
# migration fails on it. Not on your own machine, whose kernel it would tune.
# Set KEEP=1 to keep the container for a look around.
set -euo pipefail

release="${1:?usage: run.sh <fedora release> [stable|edge]}"
channel="${2:-stable}"
case "$channel" in
  stable) spec=omarchy-fedora.spec ;;
  edge) spec=omarchy-fedora-edge.spec ;;
  *) echo "run.sh: channel must be stable or edge" >&2; exit 2 ;;
esac
read -ra podman <<<"${PODMAN:-podman}"
read -ra run_args <<<"${RUN_ARGS:-}"
image="registry.fedoraproject.org/fedora:$release"
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
name="omarchy-install-test-$release-$channel-$$"
cleanup() {
  [ -n "${KEEP:-}" ] && { echo "kept: container $name"; return; }
  "${podman[@]}" rm -f -t 2 "$name" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

# The RPM, built in its own container so its build tools are not on the
# machine under test. A clone, because a worktree's .git is only a pointer.
echo "== Building the $channel RPM for Fedora $release =="
git -c advice.detachedHead=false clone -q "$(git -C "$here" rev-parse --show-toplevel)" "$work/src"
mkdir "$work/out"
"${podman[@]}" run --rm -v "$work/src:/src:ro,z" -v "$work/out:/out:z" "$image" bash -euc '
  dnf -y -q install --setopt=install_weak_deps=False git-core make python3 python3-pyyaml rpm-build golang >/tmp/log 2>&1 || { cat /tmp/log; exit 1; }
  # Rootful podman: /src belongs to the user who ran this, not to root.
  git config --global --add safe.directory "*"
  { git -c advice.detachedHead=false clone -q /src /tmp/src && cd /tmp/src &&
    make -f .copr/Makefile srpm outdir=/tmp/srpm "spec=fedora/rpm/omarchy-fedora/$1" &&
    rpmbuild --define "_topdir /tmp/rb" --rebuild /tmp/srpm/*.src.rpm; } >/tmp/log 2>&1 || { tail -40 /tmp/log; exit 1; }
  cp /tmp/rb/RPMS/*/*.rpm /out/' _ "$spec"
ls "$work/out"

"${podman[@]}" run -d --name "$name" --systemd=always "${run_args[@]}" \
  -v "$work/out:/rpm:ro,z" -v "$here/in-container.sh:/in-container.sh:ro,z" "$image" \
  bash -c 'dnf -y -q install systemd >/dev/null 2>&1; exec /sbin/init' >/dev/null
for _ in $(seq 90); do
  "${podman[@]}" exec "$name" systemctl is-system-running 2>/dev/null | grep -qE 'running|degraded' && break
  sleep 1
done
"${podman[@]}" exec -e GITHUB_ACTIONS="${GITHUB_ACTIONS:-}" "$name" bash /in-container.sh
