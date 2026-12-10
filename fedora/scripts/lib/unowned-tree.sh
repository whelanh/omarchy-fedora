# shellcheck shell=bash
# Removes what is left in the Omarchy tree that no package owns, after the
# omarchy-fedora RPM has taken it over (docs/CHANNELS_DESIGN.md, section 7).
#
# Phase 1 installed the tree with `cp -au`, which never deletes, so a machine
# installed months ago carries thousands of files upstream has since removed
# (the old manual, tests, commands, migrations, the theme stills that now ship
# in omarchy-themes-backgrounds). rpm takes over the files it ships and never
# touches the rest. Everything removed is archived first.
#
#   omarchy_fedora_remove_unowned <tree> <bindir> <owned-list> <archive>
#
# <owned-list>  every path rpm owns, one per line (rpm -qa --qf '[%{FILENAMES}\n]')
# <bindir>      where the omarchy-* links live (/usr/bin): a link there into
#               <tree>/bin that no package owns and whose target is gone is
#               removed too
# <archive>     a .tar.gz written with the removed files (not written when
#               nothing is removed)
#
# Prints how many files and links it removed. Never removes <tree> itself or
# a directory a package owns.
omarchy_fedora_remove_unowned() {
  local tree="$1" bindir="$2" owned="$3" archive="$4"
  local tmp n=0 link
  [ -d "$tree" ] && [ -s "$owned" ] || { echo 0; return 1; }
  tmp="$(mktemp -d)"
  sort -u "$owned" > "$tmp/owned"
  find "$tree" \( -type f -o -type l \) | sort > "$tmp/disk"
  comm -23 "$tmp/disk" "$tmp/owned" > "$tmp/remove"
  # Links into the tree from <bindir> that no package owns.
  for link in "$bindir"/omarchy "$bindir"/omarchy-*; do
    [ -L "$link" ] || continue
    case "$(readlink "$link")" in
      "$tree"/bin/*|../share/omarchy/bin/*) ;;
      *) continue ;;
    esac
    grep -qxF "$link" "$tmp/owned" && continue
    printf '%s\n' "$link" >> "$tmp/links"
  done
  if [ -s "$tmp/remove" ] || [ -s "$tmp/links" ]; then
    mkdir -p "$(dirname "$archive")"
    cat "$tmp/remove" "$tmp/links" 2>/dev/null \
      | tar -czf "$archive" --no-recursion -P -T - 2>/dev/null || true
    while IFS= read -r f; do rm -f -- "$f" && n=$((n + 1)); done < "$tmp/remove"
    # A link goes once the tree file it pointed to is gone (owned files stay).
    if [ -s "$tmp/links" ]; then
      while IFS= read -r link; do
        [ -e "$link" ] || { rm -f -- "$link" && n=$((n + 1)); }
      done < "$tmp/links"
    fi
    # Directories emptied above, deepest first, unless a package owns them.
    # (rmdir leaves any that still hold files; -empty would test a parent
    # before its emptied children are gone.)
    find "$tree" -mindepth 1 -depth -type d | while IFS= read -r d; do
      grep -qxF "$d" "$tmp/owned" || rmdir -- "$d" 2>/dev/null || true
    done
  fi
  rm -rf "$tmp"
  echo "$n"
}
