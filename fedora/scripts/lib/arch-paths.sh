# shellcheck shell=bash
# Programs Arch keeps in /usr/lib and Fedora in /usr/libexec, which upstream
# names by path outside bin/ (the overlay covers bin/).
#
#   omarchy_fedora_fix_arch_paths <directory>
#
# So far at-spi2-core's two: the desktop agents work in (cmd/omarchy-computer,
# default/computer/dbus) starts its own accessibility bus by path, and without
# it an agent there cannot read a window's text or find its buttons.

omarchy_fedora_fix_arch_paths() {
  local file
  # Only files that need it: a rewrite changes the time the copy goes by.
  { grep -rlE '/usr/lib/at-spi(-bus-launcher|2-registryd)' "$1" || true; } |
    while IFS= read -r file; do
      sed -i -E 's#/usr/lib/(at-spi(-bus-launcher|2-registryd))#/usr/libexec/\1#g' "$file" || exit 1
    done
}
