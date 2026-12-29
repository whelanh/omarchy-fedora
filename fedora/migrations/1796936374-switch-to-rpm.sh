#!/bin/bash
# Switch this machine from the git checkout to the omarchy-fedora-edge RPM
# (Phase 2, docs/CHANNELS_DESIGN.md section 7).
#
# 1. Install omarchy-fedora-edge from the whelanh/omarchy COPR. It takes over
#    /usr/share/omarchy, /usr/bin/omarchy* and the Fedora layer
#    (/usr/share/omarchy-fedora). install.sh copied those files and no package
#    owns them, so rpm replaces them without a conflict. Weak dependencies are
#    not pulled in: the checkout's update already installed the package set,
#    and a package the user removed stays removed.
# 2. Remove what is left in /usr/share/omarchy that no package owns (the
#    stale files `cp -au` never deleted) and the /usr/bin links to them,
#    archived first in /var/lib/omarchy-fedora/switch-to-rpm/.
#
# From the next `omarchy update` on, the package step runs from the RPM and
# nothing pulls the checkout. Runs after upstream's pre-update snapshot.
#
# Defers (exit 75, retried on the next update) when the RPM is not published
# for this Fedora release or dnf cannot install it, and changes nothing then.
# On a machine installed from the RPM it only does step 2, which finds
# nothing to remove.
set -uo pipefail

PAYLOAD=omarchy-fedora-edge
# OMARCHY_FEDORA_SWITCH_ROOT prefixes the paths below, for
# fedora/tests/switch-to-rpm.sh only.
root="${OMARCHY_FEDORA_SWITCH_ROOT:-}"
TREE="$root/usr/share/omarchy"
BINDIR="$root/usr/bin"
STATE="$root/var/lib/omarchy-fedora/switch-to-rpm"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../scripts/lib/unowned-tree.sh
. "$HERE/../scripts/lib/unowned-tree.sh"

say() { printf '%s\n' "$*"; }
defer() { say "switch-to-rpm: $*" >&2; exit 75; }

if ! rpm -q --whatprovides omarchy-fedora-payload >/dev/null 2>&1; then
  release="$(. /etc/os-release && echo "${VERSION_ID:-?}")"
  # Not `| grep -q .`: the COPR lists many builds, grep -q stops at the first,
  # and under pipefail dnf's SIGPIPE (141) reads as "not available".
  if [ -z "$(dnf -q repoquery --available "$PAYLOAD" 2>/dev/null)" ]; then
    defer "$PAYLOAD is not available for Fedora $release yet (is the whelanh/omarchy COPR enabled?); staying on the checkout for now."
  fi
  say "Installing $PAYLOAD: Omarchy now updates through dnf instead of the git checkout."
  if ! dnf install -y --setopt=install_weak_deps=False "$PAYLOAD"; then
    defer "dnf could not install $PAYLOAD (see above); nothing was changed. Will retry on the next update."
  fi
fi

# Never clean up a tree the package does not own: that would remove all of it.
if ! rpm -qf "$TREE/bin/omarchy" 2>/dev/null | grep -q .; then
  defer "$TREE/bin/omarchy is not owned by a package after the install; not removing anything."
fi

owned="$(mktemp)"
rpm -qa --qf '[%{FILENAMES}\n]' > "$owned"
archive="$STATE/removed-$(date +%Y%m%d-%H%M%S).tar.gz"
removed="$(omarchy_fedora_remove_unowned "$TREE" "$BINDIR" "$owned" "$archive")" || removed=0
rm -f "$owned"
if [ "${removed:-0}" != 0 ]; then
  say "Removed $removed file(s) from $TREE that upstream no longer ships (archived in $archive)."
fi

if [ -n "${SUDO_USER:-}" ]; then
  checkout="$(cd "$HERE/../.." && pwd)"
  if [ -d "$checkout/.git" ]; then
    say "Omarchy is now installed from the $PAYLOAD package. The checkout at $checkout is no longer used by 'omarchy update': you can delete it, or keep it for development."
  fi
fi
exit 0
