#!/usr/bin/env bash
# Assemble the files the omarchy-fedora RPM installs, at build time, into a
# staging root (the spec's %{buildroot}). This is the part of install.sh that
# a package owns (docs/CHANNELS_DESIGN.md, section 2), done once at build time
# instead of on every machine:
#
#   /usr/share/omarchy/                 the upstream tree, with the Fedora
#                                       overlay (overrides, rewrites, helpers),
#                                       the omarchy-pkg-* shims and the
#                                       version file already applied
#   /usr/bin/omarchy, omarchy-*         relative symlinks into /usr/share/omarchy/bin
#   /usr/share/omarchy-fedora/fedora/   the Fedora layer (scripts, mappings,
#                                       migrations, packages, overlay, system,
#                                       sddm), which the update and setup run
#   /usr/share/omarchy-fedora/packaged  a marker: install.sh and the update step
#                                       skip what the RPM owns when they see it
#   /usr/bin/omarchy-fedora-setup       runs the layer's install.sh (section 8)
#   /usr/bin/omarchy-fedora-uninstall   runs the layer's uninstall.sh
#   /usr/share/omarchy-fedora/upstream  a relative symlink to /usr/share/omarchy, so the
#                                       layer finds the tree where a checkout
#                                       has upstream/
#   /etc/skel/.local/state/omarchy/migrations/<each>.sh
#                                       a marker per shipped upstream migration:
#                                       an account created later starts at the
#                                       shipped level, as on upstream's first
#                                       install
#
# Generated scripts embed the installed layer's path (--root), never the build
# directory. Nothing here needs root or the network.
#
#   build-tree.sh --destdir <dir> [--upstream <tree>] [--root <path>] [--version <string>]
#
# --upstream  the upstream tree to package (default: upstream/; Stable will
#             pass upstream-stable/)
# --root      where the Fedora layer is installed (default /usr/share/omarchy-fedora)
# --version   written to /usr/share/omarchy/version (upstream's own file is not
#             a release number)
set -euo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
destdir="" upstream="$REPO/upstream" root=/usr/share/omarchy-fedora version=""
while [ $# -gt 0 ]; do
  case "$1" in
    --destdir) destdir="$2"; shift 2 ;;
    --upstream) upstream="$2"; shift 2 ;;
    --root) root="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    *) echo "build-tree.sh: unknown argument $1" >&2; exit 2 ;;
  esac
done
[ -n "$destdir" ] || { echo "build-tree.sh: --destdir is required" >&2; exit 2; }
[ -d "$upstream/bin" ] || { echo "build-tree.sh: no upstream tree at $upstream" >&2; exit 1; }
case "$root" in /*) ;; *) echo "build-tree.sh: --root must be absolute" >&2; exit 2 ;; esac

tree="$destdir/usr/share/omarchy"
layer="$destdir$root"
mkdir -p "$tree" "$destdir/usr/bin" "$layer"

# 1. The upstream tree, as install_omarchy_tree copies it (upstream/*: the
#    repository dotfiles, .github and the like, are not part of the tree).
cp -a "$upstream"/* "$tree/"

# 2. The update overlay (fedora/overlay), as install_omarchy_update_overlay
#    builds it. A rewrite that no longer matches fails the build: a package
#    must not ship upstream's pacman step.
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
python3 "$REPO/fedora/scripts/lib/overlay.py" build --root "$root" --out "$stage/overlay" --upstream "$upstream"
install -m 0755 "$stage/overlay"/* "$tree/bin/"

# 3. The omarchy-pkg-* shims.
# shellcheck source=lib/generate.sh
. "$REPO/fedora/scripts/lib/generate.sh"
omarchy_fedora_generate_pkg_shims "$stage/pkg" "$root/fedora/scripts/lib/pkg.sh"
install -m 0755 "$stage/pkg"/* "$tree/bin/"

# The compiled programs some commands are only wrappers for (upstream/cmd). A
# wrapper without its program fails the build.
# shellcheck source=lib/go-cores.sh
. "$REPO/fedora/scripts/lib/go-cores.sh"
# OMARCHY_GO_VENDOR: the modules make-srpm.sh fetched for them.
omarchy_fedora_build_go_cores "$upstream" "$tree/bin" "${OMARCHY_GO_VENDOR:-}"
omarchy_fedora_fix_arch_paths "$tree/default"
missing="$(omarchy_fedora_missing_go_cores "$tree/bin")"
[ -z "$missing" ] || { echo "build-tree.sh: commands run programs the tree lacks: $missing" >&2; exit 1; }

# 4. The version file.
[ -z "$version" ] || printf '%s\n' "$version" > "$tree/version"

# 5. The commands on PATH, as install_omarchy_bin links them (relative, as
#    Fedora packaging prefers).
for cmd in "$tree/bin/omarchy" "$tree/bin"/omarchy-*; do
  [ -e "$cmd" ] || continue
  ln -sfn "../share/omarchy/bin/${cmd##*/}" "$destdir/usr/bin/${cmd##*/}"
done

# 6. The Fedora layer, minus the build-only parts (RPM specs, tests).
mkdir -p "$layer/fedora"
for d in "$REPO"/fedora/*; do
  case "${d##*/}" in rpm|tests) continue ;; esac
  cp -a "$d" "$layer/fedora/"
done
ln -sfn "$(realpath -m --relative-to="$root" /usr/share/omarchy)" "$layer/upstream"
# install.sh and update-system-pkgs.sh skip the steps above when they find it.
printf 'omarchy-fedora payload, Omarchy %s\n' "$version" > "$layer/packaged"
# install.sh finds its layer from its own path, so this runs it rather than
# linking to it.
cat > "$destdir/usr/bin/omarchy-fedora-setup" <<EOF
#!/bin/bash
# Sets up Fedora for Omarchy from the installed omarchy-fedora package:
# repositories, packages, services, the display manager, user config.
# Usage: sudo omarchy-fedora-setup [install.sh options]
exec bash $root/fedora/scripts/install.sh "\$@"
EOF
chmod 0755 "$destdir/usr/bin/omarchy-fedora-setup"
cat > "$destdir/usr/bin/omarchy-fedora-uninstall" <<EOF
#!/bin/bash
# Puts Fedora back the way it was before Omarchy, from the record the first
# omarchy-fedora-setup made. Usage: sudo omarchy-fedora-uninstall [--yes]
exec bash $root/fedora/scripts/uninstall.sh "\$@"
EOF
chmod 0755 "$destdir/usr/bin/omarchy-fedora-uninstall"

# 7. A marker per shipped upstream migration, for accounts created later.
skel="$destdir/etc/skel/.local/state/omarchy/migrations"
mkdir -p "$skel"
for m in "$upstream"/migrations/*.sh; do
  [ -f "$m" ] && : > "$skel/${m##*/}"
done

echo "build-tree.sh: assembled $(find "$tree" -type f | wc -l) tree files, $(find "$destdir/usr/bin" -type l | wc -l) commands, $(find "$skel" -type f | wc -l) migration markers in $destdir"
