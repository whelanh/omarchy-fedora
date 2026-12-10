#!/bin/bash
# Remove the kb_layout = "(unset)" block that install.sh wrote into new users'
# ~/.config/hypr/input.lua on current Fedora. install.sh copies the system
# keyboard layout from `localectl status`, which in systemd 262 prints
# "(unset)" when no X11 layout is set; install.sh only recognised the older
# "n/a". Hyprland then shows "Invalid keyboard layout passed ... layout
# (unset)". Without the block, upstream's default input.lua reads the layout
# from /etc/vconsole.conf (us when it names none), as it should.
#
# Only the exact auto-detected block, still active and naming "(unset)", is
# removed; a block the user edited or commented out is left alone.
set -euo pipefail

user="${SUDO_USER:-}"
if [ -z "$user" ] || [ "$user" = root ]; then
  user="$(awk -F: '$3>=1000 && $3<60000 {print $1; exit}' /etc/passwd)"
fi
[ -n "$user" ] || exit 0
home="$(getent passwd "$user" | cut -d: -f6)"
file="$home/.config/hypr/input.lua"
[ -f "$file" ] || exit 0
grep -q '^    kb_layout = "(unset)",$' "$file" || exit 0

runuser -u "$user" -- python3 - "$file" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path).read()
block = re.compile(
    r'-- Auto-detected from the system keyboard layout \(localectl\) at install time\.\n'
    r'-- Edit or remove freely -- this only ran once, on first setup\.\n'
    r'hl\.config\(\{\n  input = \{\n    kb_layout = "\(unset\)",\n'
    r'(?:    kb_(?:variant|model) = "[^"\n]*",\n)*'
    r'  \},\n\}\)\n\n?')
new, n = block.subn('', text, count=1)
if n:
    open(path + '.omarchy-fedora-new', 'w').write(new)
    import os
    os.replace(path + '.omarchy-fedora-new', path)
    print(f"Removed the invalid kb_layout = \"(unset)\" block from {path}")
PY
