#!/usr/bin/env bash
# The switch-over to the RPM (fedora/migrations/*-switch-to-rpm.sh,
# docs/CHANNELS_DESIGN.md section 7) and the cleanup it runs
# (fedora/scripts/lib/unowned-tree.sh), against a fake root.
#
# rpm and dnf are stubs on PATH. The fake rpm database is a file listing the
# owned paths; "installing" the payload adds the payload's paths to it.
# Nothing outside a temporary directory is touched.
set -euo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIGRATION="$(ls "$REPO"/fedora/migrations/*-switch-to-rpm.sh)"
d="$(mktemp -d)"; trap 'rm -rf "$d"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# A tree as Phase 1 left it: current files, stale ones, links.
mkroot() {
  rm -rf "$d/root" "$d/db"; mkdir -p "$d/root/usr/share/omarchy/bin" "$d/root/usr/bin" \
    "$d/root/usr/share/omarchy/manual/old" "$d/root/usr/share/omarchy/themes/t/backgrounds"
  local T="$d/root/usr/share/omarchy"
  echo current > "$T/bin/omarchy"; echo current > "$T/bin/omarchy-update"
  echo stale > "$T/bin/omarchy-removed-upstream"
  echo stale > "$T/manual/old/page.md"
  echo still > "$T/themes/t/backgrounds/1.webp"   # owned by another package
  ln -s "$T/bin/omarchy-update" "$d/root/usr/bin/omarchy-update"
  ln -s "$T/bin/omarchy-removed-upstream" "$d/root/usr/bin/omarchy-removed-upstream"
  ln -s /opt/elsewhere "$d/root/usr/bin/omarchy-other-tool"
  # The payload ships these; another package owns the still.
  printf '%s\n' "$T" "$T/bin" "$T/bin/omarchy" "$T/bin/omarchy-update" "$d/root/usr/bin/omarchy-update" > "$d/payload"
  printf '%s\n' "$T/themes/t/backgrounds" "$T/themes/t/backgrounds/1.webp" > "$d/db"
}

mkdir -p "$d/bin"
cat > "$d/bin/rpm" <<STUB
#!/bin/bash
db="$d/db"
case "\$1" in
  -q) [ "\$2" = --whatprovides ] && grep -qx PAYLOAD "\$db" && exit 0; exit 1 ;;
  -qf) grep -qxF "\$2" "\$db" && { echo owner; exit 0; }; echo "file \$2 is not owned"; exit 1 ;;
  -qa) grep -vx PAYLOAD "\$db" ;;
esac
STUB
cat > "$d/bin/dnf" <<STUB
#!/bin/bash
case " \$* " in
  *" repoquery "*) # The COPR lists every build it keeps. dnf exits 141 (SIGPIPE)
                   # when its reader stops after the first line.
                   [ -n "\${AVAILABLE:-}" ] || exit 0
                   trap 'exit 141' PIPE
                   for i in 1 2 3; do echo "omarchy-fedora-edge-\$i-1.noarch" || exit 141; sleep 0.2; done ;;
  *" install "*) [ -n "\${INSTALL_FAILS:-}" ] && exit 1
                 { echo PAYLOAD; cat "$d/payload"; } >> "$d/db" ;;
esac
STUB
chmod +x "$d/bin/rpm" "$d/bin/dnf"

run() { env PATH="$d/bin:$PATH" OMARCHY_FEDORA_SWITCH_ROOT="$d/root" "$@" bash "$MIGRATION" >"$d/out" 2>&1; }
T="$d/root/usr/share/omarchy"

# Not published for this release: defer, change nothing.
mkroot; rc=0; run || rc=$?
[ "$rc" = 75 ] || fail "unpublished: exit $rc, want 75"
[ -f "$T/manual/old/page.md" ] || fail "unpublished: removed files"

# dnf fails: defer, change nothing.
mkroot; rc=0; run AVAILABLE=1 INSTALL_FAILS=1 || rc=$?
[ "$rc" = 75 ] || fail "dnf failure: exit $rc, want 75"
[ -f "$T/bin/omarchy-removed-upstream" ] || fail "dnf failure: removed files"

# The payload is installed but does not own the tree: never remove anything.
mkroot; echo PAYLOAD >> "$d/db"; rc=0; run || rc=$?
[ "$rc" = 75 ] || fail "unowned tree: exit $rc, want 75"
[ -f "$T/manual/old/page.md" ] && [ -f "$T/bin/omarchy" ] || fail "unowned tree: removed files"

# The switch: installs, removes exactly the unowned files and dangling links.
mkroot; rc=0; run AVAILABLE=1 || { rc=$?; cat "$d/out"; }
[ "$rc" = 0 ] || fail "switch: exit $rc"
[ -f "$T/bin/omarchy" ] && [ -f "$T/bin/omarchy-update" ] || fail "switch: removed an owned file"
[ -f "$T/themes/t/backgrounds/1.webp" ] || fail "switch: removed another package's file"
[ ! -e "$T/bin/omarchy-removed-upstream" ] && [ ! -e "$T/manual" ] || fail "switch: left stale files"
[ -L "$d/root/usr/bin/omarchy-update" ] || fail "switch: removed an owned link"
[ ! -L "$d/root/usr/bin/omarchy-removed-upstream" ] || fail "switch: left a dangling link"
[ -L "$d/root/usr/bin/omarchy-other-tool" ] || fail "switch: removed a link outside the tree"
grep -q "Removed 3 file(s)" "$d/out" || { cat "$d/out"; fail "switch: wrong count"; }
a=$(ls "$d"/root/var/lib/omarchy-fedora/switch-to-rpm/removed-*.tar.gz)
# Not grep -q: it stops at the match, and under pipefail tar's SIGPIPE fails this.
tar -tzf "$a" 2>/dev/null | grep 'manual/old/page.md' >/dev/null || fail "switch: archive lacks a removed file"

# Run again (or on an RPM install): nothing to do.
rc=0; run || rc=$?
[ "$rc" = 0 ] || fail "rerun: exit $rc"
! grep -q "Removed" "$d/out" || fail "rerun: removed something"
echo "switch-to-rpm: all cases pass"
