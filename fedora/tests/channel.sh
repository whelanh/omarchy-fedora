#!/bin/bash
# The Fedora channel commands (fedora/overlay/bin/omarchy-channel-*,
# omarchy-version*), against stub rpm/dnf/sudo/gum/omarchy-update: which
# package is installed decides the channel, and a switch is one dnf swap
# followed by omarchy update, or nothing at all. Run by static.sh.
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
d="$(mktemp -d)"
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/stub"

# State: $d/installed holds the installed payload's NAME VERSION-RELEASE,
# $d/available the package names the repositories offer, $d/log every call.
cat > "$d/stub/rpm" <<EOF
#!/bin/bash
state=$d
if [[ \$* == *--whatprovides* ]]; then
  [[ -s \$state/installed ]] || { echo "no package provides omarchy-fedora-payload"; exit 1; }
  awk '{print \$2}' "\$state/installed"; exit 0
fi
name=\${@: -1}
[[ -s \$state/installed && \$(awk '{print \$1}' "\$state/installed") == "\$name" ]]
EOF
cat > "$d/stub/dnf" <<EOF
#!/bin/bash
state=$d
echo "dnf \$*" >> "\$state/log"
case "\$1" in
  repoquery) grep -qx "\${@: -1}" "\$state/available" && echo "\${@: -1}-0:4.6.1-3.fc45.noarch"; exit 0 ;;
  swap) [[ \$3 == "\$(awk '{print \$1}' "\$state/installed")" ]] || exit 1
        echo "\$4 4.6.1-3.fc45" > "\$state/installed" ;;
esac
EOF
cat > "$d/stub/sudo" <<'EOF'
#!/bin/bash
exec "$@"
EOF
cat > "$d/stub/gum" <<EOF
#!/bin/bash
echo "gum \$*" >> $d/log
exit \${GUM_ANSWER:-0}
EOF
cat > "$d/stub/omarchy-update" <<EOF
#!/bin/bash
echo "omarchy-update \$* unattended=\${OMARCHY_UPDATE_UNATTENDED:-}" >> $d/log
EOF
chmod +x "$d/stub"/*

export PATH="$d/stub:$repo/fedora/overlay/bin:$PATH"
export OMARCHY_PATH=/usr/share/omarchy OMARCHY_UPDATE_LOGGED=1
unset OMARCHY_UPDATE_UNATTENDED

fail() { echo "FAIL: $*" >&2; exit 1; }
reset() { : > "$d/log"; printf '%s\n' "$@" > "$d/available"; }

# Detection and version.
echo "omarchy-fedora-edge 4.6.1^202612101846git8058f42c-1.fc45" > "$d/installed"
[[ $(omarchy-channel-current) == edge ]] || fail "edge not detected"
[[ $(omarchy-version-channel) == edge ]] || fail "version-channel"
[[ $(omarchy-version) == "4.6.1^202612101846git8058f42c-1" ]] || fail "edge version: $(omarchy-version)"
echo "omarchy-fedora 4.6.1-3.fc45" > "$d/installed"
[[ $(omarchy-channel-current) == stable ]] || fail "stable not detected"
[[ $(omarchy-version) == "4.6.1-3" ]] || fail "stable version"
[[ $(OMARCHY_PATH=/home/u/omarchy omarchy-channel-current) == dev ]] || fail "dev not detected"
: > "$d/installed"
[[ $(omarchy-channel-current) == unknown ]] || fail "unknown"
! omarchy-version >/dev/null || fail "version without a payload"

# Edge -> Stable: asks (it can go backwards), swaps, then updates interactively.
echo "omarchy-fedora-edge 4.6.1^202612101846git8058f42c-1.fc45" > "$d/installed"
reset omarchy-fedora omarchy-fedora-edge
omarchy-channel-set stable > "$d/out"
grep -q "older Omarchy" "$d/out" || fail "no downgrade note"
grep -qx "gum confirm Switch to Stable?" "$d/log" || fail "not asked"
grep -qx "dnf swap -y omarchy-fedora-edge omarchy-fedora" "$d/log" || fail "no swap: $(cat "$d/log")"
grep -qx "omarchy-update -y unattended=0" "$d/log" || fail "no update"
[[ $(omarchy-channel-current) == stable ]] || fail "not stable after the switch"

# Already there: nothing.
reset omarchy-fedora omarchy-fedora-edge
omarchy-channel-set stable | grep -q "Already on the stable channel" || fail "already"
[[ ! -s $d/log ]] || fail "acted while already on stable: $(cat "$d/log")"

# Stable -> Edge: no question, it only moves forward.
reset omarchy-fedora omarchy-fedora-edge
omarchy-channel-set edge >/dev/null
! grep -q "^gum" "$d/log" || fail "asked going to edge"
grep -qx "dnf swap -y omarchy-fedora omarchy-fedora-edge" "$d/log" || fail "no swap to edge"
[[ $(omarchy-channel-current) == edge ]] || fail "not edge"

# Declined: nothing changes.
reset omarchy-fedora omarchy-fedora-edge
GUM_ANSWER=1 omarchy-channel-set stable | grep -q Cancelled || fail "not cancelled"
! grep -q "^dnf swap\|^omarchy-update" "$d/log" || fail "acted after no"
[[ $(omarchy-channel-current) == edge ]] || fail "changed after no"

# Stable not offered for this release (Rawhide): refused before anything.
reset omarchy-fedora-edge
! omarchy-channel-set stable 2>"$d/err" >/dev/null || fail "switched to an unavailable package"
grep -q "not available for this Fedora release" "$d/err" || fail "no reason given"
! grep -q "^gum\|^dnf swap\|^omarchy-update" "$d/log" || fail "acted on an unavailable package"

# No RC, no dev yet, no junk, nothing to switch from, nothing past a dev link.
reset omarchy-fedora omarchy-fedora-edge
for c in rc dev junk ""; do
  ! omarchy-channel-set $c >/dev/null 2>&1 || fail "accepted '$c'"
done
! OMARCHY_PATH=/home/u/omarchy omarchy-channel-set stable >/dev/null 2>"$d/err" || fail "switched past a dev link"
grep -q "linked checkout" "$d/err" || fail "dev link not explained"
: > "$d/installed"
! omarchy-channel-set stable >/dev/null 2>&1 || fail "switched with no payload"
! grep -q "^dnf swap\|^omarchy-update" "$d/log" || fail "acted on a refusal: $(cat "$d/log")"

echo "channel.sh: ok"
