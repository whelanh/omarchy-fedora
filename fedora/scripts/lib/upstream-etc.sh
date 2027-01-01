#!/usr/bin/env bash
# Upstream's etc/ tree on Fedora.
#
# On Arch, upstream/etc reaches /etc through the omarchy-settings package:
# sysctl and tmpfiles drop-ins, systemd manager and unit drop-ins, udev rules,
# sudoers grants, NetworkManager and PipeWire config, the XKB option the
# Hyprland input config uses. Upstream migrations that need one of these files
# wait for the package to deliver it. Here install.sh installs the tree the
# same way, on install and on every `omarchy update`, minus the files
# fedora/mappings/upstream-etc.conf marks as Arch-only, splash plumbing or
# needing adaptation (docs/UPSTREAM_ETC_AUDIT.md).
#
# Installed files are recorded in $OMARCHY_FEDORA_ETC_STATE, so a file
# upstream drops (or a verdict that changes away from install) is removed on
# the next run, as uninstalling a package file would.
#
#   upstream-etc.sh report [etc-dir...]  verdict for every file
#   upstream-etc.sh check  [etc-dir...]  fail on files no line covers, or lines
#                                        that cover no file in any tree
#   (default etc-dirs: upstream/etc, and upstream-stable/etc when present)

if [ -n "${OMARCHY_FEDORA_UPSTREAM_ETC_LIB:-}" ]; then return 0 2>/dev/null || exit 0; fi
OMARCHY_FEDORA_UPSTREAM_ETC_LIB=1

_UPSTREAM_ETC_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_FEDORA_UPSTREAM_ETC_CONF="${OMARCHY_FEDORA_UPSTREAM_ETC_CONF:-$_UPSTREAM_ETC_LIB_DIR/../../mappings/upstream-etc.conf}"
# Where the files go. Tests point it at a scratch directory, which also skips
# sudo, ownership and the live reloads.
OMARCHY_FEDORA_ETC_ROOT="${OMARCHY_FEDORA_ETC_ROOT:-}"
OMARCHY_FEDORA_ETC_STATE="${OMARCHY_FEDORA_ETC_STATE:-${OMARCHY_FEDORA_ETC_ROOT}/var/lib/omarchy-fedora/upstream-etc.list}"

# Prints the verdict for one path under etc/ (e.g. sysctl.d/x.conf): the exact
# line if there is one, else the longest directory line ending in /, else
# "unlisted".
omarchy_fedora_upstream_etc_verdict() {
  awk -v p="$1" '
    { sub(/#.*/, "") }
    NF < 2 { next }
    $1 == p { exact = $2 }
    substr($1, length($1)) == "/" && index(p, $1) == 1 && length($1) > best {
      best = length($1); dir = $2
    }
    END {
      if (exact != "") print exact
      else if (dir != "") print dir
      else print "unlisted"
    }' "$OMARCHY_FEDORA_UPSTREAM_ETC_CONF"
}

# Files under an etc/ tree, relative to it, sorted.
_omarchy_fedora_upstream_etc_files() {
  (cd "$1" && find . \( -type f -o -type l \) -printf '%P\n' | LC_ALL=C sort)
}

_uetc_root() {
  if [ -n "$OMARCHY_FEDORA_ETC_ROOT" ] || (( EUID == 0 )); then "$@"; else sudo "$@"; fi
}

# True when dest already has src's content and the given mode. Reads without
# sudo where it can (everything but the 0440 sudoers files).
_omarchy_fedora_upstream_etc_same() {
  local src="$1" dest="$2" mode="$3"
  [ -e "$dest" ] || return 1
  [ "$(stat -c %a "$dest" 2>/dev/null)" = "${mode#0}" ] || return 1
  if [ -r "$dest" ]; then cmp -s "$src" "$dest"; else _uetc_root cmp -s "$src" "$dest"; fi
}

# Prints the file to install for a path under etc/: upstream's own, or for a
# file that names greetd's user a copy in the scratch directory $3, with Arch's
# name for it (greeter) replaced by Fedora's (greetd). sudo ignores a rule for a
# user that does not exist, without a word.
_omarchy_fedora_upstream_etc_source() {
  case "$1" in
    sudoers.d/omarchy-login)
      sed 's/^greeter\([[:space:]]\)/greetd\1/' "$2" > "$3/omarchy-login" && echo "$3/omarchy-login" ;;
    *) echo "$2" ;;
  esac
}

# Mode for an installed file: sudoers 0440, NetworkManager dispatcher scripts
# 0755 (NetworkManager refuses any other), else 0755 for an executable source
# and 0644 for the rest.
_omarchy_fedora_upstream_etc_mode() {
  case "$1" in
    sudoers.d/*) echo 0440 ;;
    NetworkManager/dispatcher.d/*) echo 0755 ;;
    *) if [ -x "$2" ]; then echo 0755; else echo 0644; fi ;;
  esac
}

# Installs every "install" file of an etc/ tree (default upstream/etc) into
# /etc, removes the ones a previous run installed that are no longer shipped,
# and applies what can be applied without a reboot. Prints what changed.
omarchy_fedora_upstream_etc_install() {
  local src="${1:-$_UPSTREAM_ETC_LIB_DIR/../../../upstream/etc}" root="$OMARCHY_FEDORA_ETC_ROOT"
  [ -d "$src" ] || { echo "upstream-etc: no tree at $src" >&2; return 0; }

  local rel verdict from dest mode tmp scratch
  local -a installed=() changed=() removed=()
  scratch="$(mktemp -d)"
  while IFS= read -r rel; do
    verdict="$(omarchy_fedora_upstream_etc_verdict "$rel")"
    case "$verdict" in
      install|unlisted) ;;
      *) continue ;;
    esac
    from="$(_omarchy_fedora_upstream_etc_source "$rel" "$src/$rel" "$scratch")"
    dest="$root/etc/$rel"
    mode="$(_omarchy_fedora_upstream_etc_mode "$rel" "$from")"
    if [[ $rel == sudoers.d/* ]]; then
      if ! command -v visudo >/dev/null 2>&1; then
        echo "upstream-etc: visudo not found; not installing $rel" >&2
        continue
      fi
      if ! visudo -c -q -f "$from" >/dev/null 2>&1; then
        echo "upstream-etc: $rel does not pass visudo -c; not installing it" >&2
        continue
      fi
    fi
    installed+=("$rel")
    if _omarchy_fedora_upstream_etc_same "$from" "$dest" "$mode"; then
      continue
    fi
    if [ -n "$root" ]; then
      install -D -m "$mode" "$from" "$dest"
    else
      _uetc_root install -D -m "$mode" -o root -g root "$from" "$dest"
    fi
    changed+=("$rel")
  done < <(_omarchy_fedora_upstream_etc_files "$src")
  rm -rf -- "$scratch"

  # Remove what an earlier run installed and this one did not.
  if [ -f "$OMARCHY_FEDORA_ETC_STATE" ]; then
    while IFS= read -r rel; do
      [ -n "$rel" ] || continue
      printf '%s\n' "${installed[@]}" | grep -qxF -- "$rel" && continue
      if [ -e "$root/etc/$rel" ] || [ -L "$root/etc/$rel" ]; then
        _uetc_root rm -f -- "$root/etc/$rel"
        removed+=("$rel")
      fi
    done < "$OMARCHY_FEDORA_ETC_STATE"
  fi
  tmp="$(mktemp)"
  printf '%s\n' "${installed[@]}" > "$tmp"
  _uetc_root install -D -m 0644 "$tmp" "$OMARCHY_FEDORA_ETC_STATE"
  rm -f "$tmp"

  for rel in "${changed[@]}"; do echo "upstream-etc: installed /etc/$rel"; done
  for rel in "${removed[@]}"; do echo "upstream-etc: removed /etc/$rel (no longer shipped)"; done
  (( ${#changed[@]} + ${#removed[@]} )) || return 0
  [ -z "$root" ] || return 0
  _omarchy_fedora_upstream_etc_apply "${changed[@]}" "${removed[@]}"
}

# Applies changed files where that is safe without a reboot. Manager settings
# (logind, journald, resolved, oomd, system.conf) take effect at the next
# boot: restarting logind would end the desktop session.
_omarchy_fedora_upstream_etc_apply() {
  local rel reload_systemd=0 reload_udev=0 reload_nm=0 manager=0
  local -a sysctl=() tmpfiles=() sysusers=() relabel=()
  for rel in "$@"; do
    [ -e "/etc/$rel" ] && relabel+=("/etc/$rel")
    case "$rel" in
      systemd/system/*|systemd/user/*) reload_systemd=1 ;;
      systemd/*) manager=1 ;;
      sysctl.d/*) [ -e "/etc/$rel" ] && sysctl+=("/etc/$rel") ;;
      tmpfiles.d/*) [ -e "/etc/$rel" ] && tmpfiles+=("/etc/$rel") ;;
      sysusers.d/*) [ -e "/etc/$rel" ] && sysusers+=("/etc/$rel") ;;
      udev/*) reload_udev=1 ;;
      NetworkManager/conf.d/*) reload_nm=1 ;;
    esac
  done
  # Files copied out of $HOME keep no label of their own, but relabel anyway:
  # NetworkManager runs dispatcher scripts only with the dispatcher type.
  if (( ${#relabel[@]} )) && command -v restorecon >/dev/null 2>&1; then
    _uetc_root restorecon -F "${relabel[@]}" >/dev/null 2>&1 || true
  fi
  (( reload_systemd )) && { _uetc_root systemctl daemon-reload >/dev/null 2>&1 || true; }
  (( ${#sysusers[@]} )) && { _uetc_root systemd-sysusers "${sysusers[@]}" >/dev/null 2>&1 || true; }
  (( ${#sysctl[@]} )) && { _uetc_root /usr/lib/systemd/systemd-sysctl "${sysctl[@]}" >/dev/null 2>&1 || true; }
  (( ${#tmpfiles[@]} )) && { _uetc_root systemd-tmpfiles --create "${tmpfiles[@]}" >/dev/null 2>&1 || true; }
  (( reload_udev )) && { _uetc_root udevadm control --reload >/dev/null 2>&1 || true; }
  (( reload_nm )) && command -v nmcli >/dev/null 2>&1 && { _uetc_root nmcli general reload conf >/dev/null 2>&1 || true; }
  (( manager )) && echo "upstream-etc: changed systemd manager settings apply after a reboot"
  return 0
}

# Run directly.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  _cmd="${1:-report}"
  shift || true
  # Default: every vendored tree, upstream/ (Edge) and upstream-stable/ (Stable).
  if [ $# -eq 0 ]; then
    set -- "$_UPSTREAM_ETC_LIB_DIR/../../../upstream/etc"
    [ -d "$_UPSTREAM_ETC_LIB_DIR/../../../upstream-stable/etc" ] \
      && set -- "$@" "$_UPSTREAM_ETC_LIB_DIR/../../../upstream-stable/etc"
  fi
  case "$_cmd" in
    report)
      while IFS= read -r _rel; do
        printf '%-8s %s\n' "$(omarchy_fedora_upstream_etc_verdict "$_rel")" "$_rel"
      done < <(for _etc in "$@"; do _omarchy_fedora_upstream_etc_files "$_etc"; done | sort -u)
      ;;
    check)
      # A file in any tree needs a verdict; a line is stale only when no tree
      # has its file (Stable can lag Edge by a release).
      _rc=0
      while IFS= read -r _rel; do
        [ "$(omarchy_fedora_upstream_etc_verdict "$_rel")" = unlisted ] || continue
        echo "unlisted: etc/$_rel (add a line to fedora/mappings/upstream-etc.conf)"
        _rc=1
      done < <(for _etc in "$@"; do _omarchy_fedora_upstream_etc_files "$_etc"; done | sort -u)
      while read -r _path _verdict _; do
        case "$_verdict" in
          install|port|adapt|splash|skip) ;;
          *) echo "bad verdict for $_path: $_verdict"; _rc=1; continue ;;
        esac
        for _etc in "$@"; do
          if [[ $_path == */ ]]; then
            [ -d "$_etc/$_path" ] && [ -n "$(_omarchy_fedora_upstream_etc_files "$_etc/$_path")" ] && continue 2
          else
            [ -e "$_etc/$_path" ] && continue 2
          fi
        done
        echo "stale: $_path is not in upstream's etc/ (remove its line)"
        _rc=1
      done < <(sed 's/#.*//' "$OMARCHY_FEDORA_UPSTREAM_ETC_CONF" | awk 'NF >= 2')
      exit "$_rc"
      ;;
    *) echo "usage: upstream-etc.sh report|check [etc-dir...]" >&2; exit 2 ;;
  esac
fi
