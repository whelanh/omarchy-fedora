#!/usr/bin/env bash
# Every package upstream's own Omarchy packages depend on must be classified in
# fedora/mappings/packages.yaml, like every package in
# upstream/install/omarchy-base.packages (the manifest-check job).
#
# Upstream installs some packages only as dependencies of its omarchy,
# omarchy-dev and omarchy-settings packages (PKGBUILDs in omacom/omarchy-pkgs),
# not through omarchy-base.packages, so checking that list alone missed them:
# omarchy-themes-backgrounds (fresh installs had no theme backgrounds) and
# omarchy-speedtest (no network speed test). This reads the depends=() arrays
# of those PKGBUILDs and resolves each name.
#
#   check-upstream-deps.sh            # fetch the PKGBUILDs from GitHub
#   check-upstream-deps.sh FILE...    # check these PKGBUILD files instead
#   check-upstream-deps.sh --list [FILE...]  # print the dependency names, one
#                                            # per line (check-updates.sh
#                                            # --packages counts them as upstream's)
#
# Exits 1 on an unclassified package. A fetch that fails (GitHub down) is a
# warning, not a failure: it is not a fault in this repository.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PKGS_URL=https://raw.githubusercontent.com/omacom/omarchy-pkgs/master/pkgbuilds
UPSTREAM_PACKAGES=(omarchy omarchy-dev omarchy-settings omarchy-settings-dev)

LIST=0
if [ "${1:-}" = "--list" ]; then LIST=1; shift; fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
files=("$@")
if (( ${#files[@]} == 0 )); then
  for p in "${UPSTREAM_PACKAGES[@]}"; do
    if curl -fsSL --max-time 30 "$PKGS_URL/$p/PKGBUILD" -o "$tmp/$p.PKGBUILD"; then
      files+=("$tmp/$p.PKGBUILD")
    else
      echo "warning: could not fetch $PKGS_URL/$p/PKGBUILD; not checked" >&2
    fi
  done
fi

# depends=( ... ): one or more names per line, quoted or not, with comments
# and version constraints (>=, =, <). Prints the bare names. Comments go
# first: a ")" in one ("package()") must not end the array early.
deps_of() {
  sed -e 's/#.*//' "$1" \
    | sed -n '/^depends=(/,/)/p' \
    | sed -e 's/^depends=(//' -e 's/)//' \
    | tr -s " \t'\"" '\n' \
    | sed -e 's/[<>=].*//' \
    | grep -E '^[A-Za-z0-9@._+-]+$' || true
}

if (( LIST )); then
  for f in "${files[@]}"; do deps_of "$f"; done | sort -u
  exit 0
fi

missing=0
for f in "${files[@]}"; do
  while IFS= read -r dep; do
    if ! python3 "$REPO/fedora/scripts/lib/resolve.py" --package "$dep" >/dev/null 2>&1; then
      echo "Unmapped dependency of upstream's $(basename "$f" .PKGBUILD): $dep (add it to fedora/mappings/packages.yaml)"
      missing=1
    fi
  done < <(deps_of "$f")
done
(( missing == 0 )) && echo "All dependencies of upstream's Omarchy packages are mapped."
exit "$missing"
