#!/usr/bin/env bash
# Build the omarchy-fedora source RPM from this repository's HEAD.
#
#   make-srpm.sh <edge|stable> <outdir>
#
# COPR runs it through .copr/Makefile ("make" SRPM method) with the full clone
# and network access; the mock build that follows is offline, so everything
# that needs git or the network happens here. Modeled on omedora's
# .copr/srpm.sh (self-source mode). It fills in omarchy-fedora.spec:
#
#   Version   Edge:   <tag>^<YYYYMMDDHHMM>git<sha>   (Fedora's snapshot form:
#                     sorts after <tag>, before the next release; the
#                     timestamp is HEAD's commit time, so every commit sorts
#                     higher)
#             Stable: <tag>
#   Release   Edge:   1
#             Stable: commits to this repository since upstream-stable/ last
#                     changed, so it restarts at 1 with each tag and rises with
#                     every Fedora-layer change
#   <tag>     upstream-stable/.omarchy-fedora-tag, the release Stable vendors
#             (fallback: the newest non-rc v* tag of omacom/omarchy)
#   Source0   this commit, minus the other channel's tree
#   Source1   the Go modules that tree's programs need (upstream/cmd), at the
#             versions its go.sum pins
#   /usr/share/omarchy/version
#             <tag>-<upstream commit>, the upstream commit the subtree holds
#             (git-subtree-split), as install.sh writes it today
#   Recommends
#             the package set install.sh installs (fedora/packages/*.txt, the
#             nett00n/hyprland desktop packages and the default first-party
#             apps), minus retired packages
#
# Needs git, python3, python3-pyyaml, rpm-build and golang.
#
# OMARCHY_FEDORA_TAG=<vX.Y.Z>  use this tag instead of asking omacom/omarchy
#                              (offline builds, tests)
# OMARCHY_FEDORA_SPEC_ONLY=1   write only the filled-in spec to <outdir>
#                              (tests; needs no rpm-build)
set -euo pipefail

channel="${1:?usage: make-srpm.sh <edge|stable> <outdir>}"
outdir="${2:?usage: make-srpm.sh <edge|stable> <outdir>}"
case "$channel" in edge|stable) ;; *) echo "make-srpm.sh: channel must be edge or stable" >&2; exit 2 ;; esac

here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
repo="$(git -C "$here" rev-parse --show-toplevel)"
cd "$repo"

if [ "$channel" = stable ]; then
  upstream_dir=upstream-stable other_dir=upstream
else
  upstream_dir=upstream other_dir=upstream-stable
fi
[ -d "$upstream_dir/bin" ] || { echo "make-srpm.sh: no $upstream_dir/ tree" >&2; exit 1; }

# The release tag.
if [ -n "${OMARCHY_FEDORA_TAG:-}" ]; then
  tag="$OMARCHY_FEDORA_TAG"
elif [ -f upstream-stable/.omarchy-fedora-tag ]; then
  tag="$(tr -d '[:space:]' < upstream-stable/.omarchy-fedora-tag)"
else
  tag="$(git ls-remote --tags --refs https://github.com/omacom/omarchy.git 'v*' \
         | awk '{print $2}' | sed 's#refs/tags/##' | grep -v -- '-rc' | sort -V | tail -1)"
fi
[[ $tag =~ ^v[0-9]+(\.[0-9]+)+$ ]] || { echo "make-srpm.sh: no release tag found (got '$tag')" >&2; exit 1; }

# The upstream commit the subtree holds.
split="$(git log -1 --format=%B --grep="git-subtree-dir: $upstream_dir\$" \
         | sed -n 's/^git-subtree-split: \([0-9a-f]*\)$/\1/p' | head -1)"
omarchy_version="$tag${split:+-${split:0:10}}"

stamp="$(git log -1 --format=%cd --date=format:%Y%m%d%H%M HEAD)"
sha="$(git rev-parse --short=8 HEAD)"
if [ "$channel" = edge ]; then
  version="${tag#v}^${stamp}git${sha}"
  release=1
else
  version="${tag#v}"
  since="$(git log -1 --format=%H -- "$upstream_dir")"
  release="$(( $(git rev-list --count "$since"..HEAD) + 1 ))"
fi

# Recommends: what install.sh's install_packages installs.
recommends="$(bash "$here/recommends.sh")"

topdir="$(mktemp -d)"
trap 'rm -rf "$topdir"' EXIT
mkdir -p "$topdir"/{SOURCES,SPECS,SRPMS}
git archive --format=tar.gz --prefix=omarchy-fedora-src/ -o "$topdir/SOURCES/omarchy-fedora-src.tar.gz" \
  HEAD -- . ":(exclude)$other_dir"

python3 - "$here/omarchy-fedora.spec" "$topdir/SPECS/omarchy-fedora.spec" <<PY
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src).read()
fields = {
    "@CHANNEL@": "$channel",
    "@OMARCHY_VERSION@": "$omarchy_version",
    "@UPSTREAM_DIR@": "$upstream_dir",
    "@VERSION@": "$version",
    "@RELEASE@": "$release",
    "@RECOMMENDS@": """$recommends""",
}
for k, v in fields.items():
    assert k in s, k
    s = s.replace(k, v)
assert "@" not in "".join(l for l in s.splitlines() if not l.startswith("#") and "noreply@" not in l), "unfilled field"
open(dst, "w").write(s)
PY

mkdir -p "$outdir"
if [ "${OMARCHY_FEDORA_SPEC_ONLY:-0}" = 1 ]; then
  cp "$topdir/SPECS/omarchy-fedora.spec" "$outdir/"
  echo "make-srpm.sh: $outdir/omarchy-fedora.spec ($version-$release, Omarchy $omarchy_version)"
  exit 0
fi
# shellcheck source=../../scripts/lib/go-cores.sh
. "$repo/fedora/scripts/lib/go-cores.sh"
omarchy_fedora_vendor_go_cores "$repo/$upstream_dir" "$topdir/go-vendor"
tar -C "$topdir" --sort=name --owner=0 --group=0 --mtime="@$(git log -1 --format=%ct HEAD)" \
  -czf "$topdir/SOURCES/omarchy-fedora-go-vendor.tar.gz" go-vendor
rpmbuild -bs --define "_topdir $topdir" "$topdir/SPECS/omarchy-fedora.spec" >/dev/null
cp "$topdir"/SRPMS/*.src.rpm "$outdir/"
echo "make-srpm.sh: $(basename "$topdir"/SRPMS/*.src.rpm) (Omarchy $omarchy_version)"
