#!/usr/bin/env bash
# Which upstream migrations (upstream/migrations/*.sh) run on Fedora.
#
# `omarchy update` runs upstream's own omarchy-migrate, so new upstream
# migrations reach Fedora like they reach Arch. Some cannot run here: they
# drive pacman or the AUR, rebuild Arch's boot images (mkinitcpio, Limine,
# Plymouth), or apply hardware fixes that install packages, kernel modules or
# boot settings (install/hardware, omarchy-boot-*), which Fedora provides itself.
# A migration that only checks the hardware (omarchy-hw-*) and changes config
# runs: nothing in its text, its hardware branch included, drives Arch tooling,
# and the commands it calls are checked one level deep. Before omarchy-migrate runs, those are marked done in the
# user's migration state, so omarchy-migrate skips them, the same way
# omarchy-provision-user marks every shipped migration done on a fresh install.
#
# Decision, per migration file:
#   1. fedora/mappings/upstream-migrations.conf, if it lists the file
#      ("run" or "skip"), wins;
#   2. otherwise the file is skipped when it mentions any token in
#      OMARCHY_FEDORA_ARCH_MIGRATION_RE, and run when it does not.
# The default leans towards skipping: a skipped migration that Fedora wanted
# is added to the .conf as "run" (and runs on the next update, since nothing
# was marked done for it). A run migration that fails stops the update the way
# it does upstream, so the rule must not let Arch-only ones through.

if [ -n "${OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_LIB:-}" ]; then return 0 2>/dev/null || exit 0; fi
OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_LIB=1

_UPSTREAM_MIG_LIB_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF="${OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF:-$_UPSTREAM_MIG_LIB_DIR/../../mappings/upstream-migrations.conf}"

# Package managers and the AUR; Arch boot tooling; hardware support scripts
# (install/hardware: Fedora ships its own drivers and firmware); the Arch package helpers (omarchy-pkg-*: new base packages
# reach Fedora through the base manifest and retired ones through
# fedora/migrations, and an unmapped Arch name would fail the update).
#
# Also `exit 75`: a migration that defers (EX_TEMPFAIL) until a package
# delivers a file. Upstream's omarchy-migrate stops at a deferral and runs
# nothing after it, and most of these wait on files from the omarchy-settings
# package (/etc drop-ins, units) that the Fedora installer does not ship yet.
# One that never stops deferring would hold back every later migration, so
# these run only once they are reviewed and listed as "run".
OMARCHY_FEDORA_ARCH_MIGRATION_RE='pacman|paccache|makepkg|\byay\b|\bparu\b|archlinux|arch-chroot|omarchy-pkg-|mkinitcpio|initcpio|limine|plymouth|sbctl|bootctl|systemd-boot|/boot/|omarchy-boot-|omarchy-update-boot|install/hardware|asahi|aurora|exit 75'

# Prints "run" or "skip" for one migration file.
omarchy_fedora_upstream_migration_decision() {
  local file="$1" name decision
  name="$(basename "$file")"
  if [ -f "$OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF" ]; then
    decision="$(awk -v n="$name" '{ sub(/#.*/, "") } $1 == n { print $2; exit }' "$OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF")"
    case "$decision" in
      run|skip) printf '%s\n' "$decision"; return 0 ;;
    esac
  fi
  if grep -qE "$OMARCHY_FEDORA_ARCH_MIGRATION_RE" "$file" \
     || [ -n "$(omarchy_fedora_upstream_migration_indirect "$file")" ]; then
    echo skip
  else
    echo run
  fi
}

# Hard Arch tokens, for the commands and migrations a migration calls. Looser
# than the rule above on purpose: a called command that merely checks hardware
# or goes through the omarchy-pkg-* helpers (dnf shims on Fedora) is fine.
OMARCHY_FEDORA_ARCH_COMMAND_RE='pacman|paccache|makepkg|\byay\b|\bparu\b|arch-chroot|mkinitcpio|limine|sbctl|bootctl'

# Commands whose upstream text mentions pacman but that are fine on Fedora:
# the Fedora overlay replaces or rewrites them, install.sh shims them, or
# (omarchy-migrate) the mention is a wait on pacman's lock file that is never
# there.
#
# omarchy-boot-rebuild rebuilds Limine or systemd-boot images; with neither
# managed on Fedora it does nothing and succeeds, and a kernel parameter set
# through the overlay's omarchy-boot-cmdline (grubby) needs no rebuild. It is
# harmless, not proof that a migration works: one that relies on it to rebuild
# an initramfs still needs a person's review. omarchy-apply-gpu-memory
# mentions Limine only as its drop-in's default path, which it writes through
# omarchy-boot-cmdline.
_omarchy_fedora_command_is_fedora_safe() {
  case "$1" in
    omarchy-migrate|omarchy-pkg-*|omarchy-boot-rebuild|omarchy-apply-gpu-memory) return 0 ;;
  esac
  [ -e "$_UPSTREAM_MIG_LIB_DIR/../../overlay/bin/$1" ] \
    || grep -q "^    \"$1\":" "$_UPSTREAM_MIG_LIB_DIR/../../overlay/rewrites.py"
}

# Prints what a migration calls that drives Arch tooling, one level deep:
# upstream omarchy-* commands it runs and other migrations it sources. Empty
# when nothing does. Looks the commands up next to the migrations directory
# (upstream/bin, or /usr/share/omarchy/bin on an installed system).
omarchy_fedora_upstream_migration_indirect() {
  local file="$1" bin cmd other found=""
  bin="$(cd "$(dirname "$file")/../bin" 2>/dev/null && pwd)"
  for cmd in $(grep -v '^[[:space:]]*#' "$file" | grep -oE '\bomarchy-[a-z0-9-]+' | sort -u); do
    [ -n "$bin" ] && [ -f "$bin/$cmd" ] || continue
    _omarchy_fedora_command_is_fedora_safe "$cmd" && continue
    if grep -v '^[[:space:]]*#' "$bin/$cmd" | grep -qE "$OMARCHY_FEDORA_ARCH_COMMAND_RE"; then
      found+="$cmd "
    fi
  done
  for other in $(grep -oE 'migrations/[0-9]+\.sh' "$file" | sort -u); do
    other="$(dirname "$file")/${other#migrations/}"
    [ -f "$other" ] && grep -qE "$OMARCHY_FEDORA_ARCH_MIGRATION_RE" "$other" && found+="$(basename "$other") "
  done
  printf '%s' "${found% }"
}

# True when a migration's skip reasons are only the omarchy-pkg-/omarchy-boot-
# tokens and the omarchy-boot-* commands it runs are only omarchy-boot-cmdline
# and omarchy-boot-rebuild.
#   _omarchy_fedora_boot_cmdline_only <file> <reasons>
_omarchy_fedora_boot_cmdline_only() {
  local file="$1" why="$2" tok cmd seen=0
  for tok in $why; do
    case "$tok" in
      omarchy-boot-) seen=1 ;;
      omarchy-pkg-) ;;
      *) return 1 ;;
    esac
  done
  [ "$seen" = 1 ] || return 1
  for cmd in $(grep -v '^[[:space:]]*#' "$file" | grep -oE '\bomarchy-boot-[a-z0-9-]+' | sort -u); do
    case "$cmd" in
      omarchy-boot-cmdline|omarchy-boot-rebuild) ;;
      *) return 1 ;;
    esac
  done
}

# Marks every pending migration Fedora skips as done.
#   omarchy_fedora_mark_skipped_upstream_migrations <migrations dir> <state dir> [runner...]
# The optional runner (e.g. "runuser -u alice --") creates the markers as the
# user who owns the state directory. Prints how many it marked.
omarchy_fedora_mark_skipped_upstream_migrations() {
  local mdir="$1" state="$2" file name marked=0
  shift 2
  [ -d "$mdir" ] || { echo 0; return 0; }
  "$@" mkdir -p "$state" || return 1
  for file in "$mdir"/*.sh; do
    [ -f "$file" ] || continue
    name="$(basename "$file")"
    [ -e "$state/$name" ] && continue
    if [ "$(omarchy_fedora_upstream_migration_decision "$file")" = skip ]; then
      "$@" touch "$state/$name" || return 1
      marked=$((marked + 1))
    fi
  done
  echo "$marked"
}

# --- One-time catch-up --------------------------------------------------------
# Before upstream migrations ran on Fedora, every update marked all of them
# done without running them. A migration that reached a machine after it was
# installed therefore never ran there (those present at install time are
# genuinely done: the installer laid down the tree they lead to). The first
# update with this flow removes the markers of those migrations that Fedora
# runs, so upstream's omarchy-migrate runs them, oldest first, as it would on
# an Arch machine catching up after a long gap. It happens once per user,
# recorded in $OMARCHY_FEDORA_CATCHUP_MARKER.
OMARCHY_FEDORA_CATCHUP_MARKER="${OMARCHY_FEDORA_CATCHUP_MARKER:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-fedora/upstream-migrations-catch-up}"

# When this user's Omarchy was installed (epoch seconds): the creation (birth)
# time of the upstream migration state directory, which the installer creates.
# OMARCHY_FEDORA_INSTALL_TIME (epoch seconds, or a date `date -d` reads)
# overrides it. Prints nothing when neither is known: no other record is old
# enough to trust (Fedora migration markers, for one, can be written by the
# very update that runs the catch-up).
omarchy_fedora_install_time() {
  local state="$1" t
  if [ -n "${OMARCHY_FEDORA_INSTALL_TIME:-}" ]; then
    case "$OMARCHY_FEDORA_INSTALL_TIME" in
      *[!0-9]*) date -d "$OMARCHY_FEDORA_INSTALL_TIME" +%s 2>/dev/null ;;
      *) echo "$OMARCHY_FEDORA_INSTALL_TIME" ;;
    esac
    return 0
  fi
  t="$(stat -c %W "$state" 2>/dev/null || echo 0)"
  if [ "${t:-0}" -gt 0 ] 2>/dev/null; then
    echo "$t"
  fi
}

# When each upstream migration arrived in this checkout: the time of the
# commit that added it to upstream/ (the sync that brought it). Without git
# history, the migration's own timestamp (its file name). Prints
# "<name> <epoch>" per migration.
omarchy_fedora_migration_arrivals() {
  local mdir="$1" root="$_UPSTREAM_MIG_LIB_DIR/../../.."
  {
    # upstream/ is a squashed subtree: files enter it in the sync merge
    # commits, so diff each first-parent commit against its first parent.
    if git -C "$root" rev-parse --git-dir >/dev/null 2>&1; then
      git -C "$root" log --first-parent -m --diff-filter=A --format='@%ct' --name-only -- upstream/migrations 2>/dev/null \
        | awk '/^@/ { t = substr($0, 2); next } /\.sh$/ { n = $0; sub(/.*\//, "", n); print n, t }'
    fi
    local f
    for f in "$mdir"/*.sh; do
      [ -f "$f" ] && printf '%s %s\n' "$(basename "$f")" "$(basename "$f" .sh)"
    done
  } | awk '!seen[$1]++'
}

# Lists the migrations the catch-up would rerun: Fedora runs them, they are
# marked done, and they arrived after <since>.
omarchy_fedora_catch_up_candidates() {
  local mdir="$1" state="$2" since="$3" name when
  while read -r name when; do
    [ -n "$name" ] && [ "$when" -gt "$since" ] 2>/dev/null || continue
    [ -e "$state/$name" ] && [ -f "$mdir/$name" ] || continue
    [ "$(omarchy_fedora_upstream_migration_decision "$mdir/$name")" = run ] || continue
    printf '%s\n' "$name"
  done < <(omarchy_fedora_migration_arrivals "$mdir") | sort
}

# The catch-up. Prints how many markers it removed (0 when already done).
# Returns 2 without recording anything when the install time is unknown, so a
# later update (with OMARCHY_FEDORA_INSTALL_TIME set) can still do it.
omarchy_fedora_upstream_migrations_catch_up() {
  local mdir="$1" state="$2" since name count=0
  [ -e "$OMARCHY_FEDORA_CATCHUP_MARKER" ] && { echo 0; return 0; }
  [ -d "$state" ] && [ -d "$mdir" ] || { echo 0; return 0; }
  since="$(omarchy_fedora_install_time "$state")"
  [ -n "$since" ] || { echo 0; return 2; }
  while read -r name; do
    [ -n "$name" ] || continue
    rm -f "$state/$name" && count=$((count + 1))
  done < <(omarchy_fedora_catch_up_candidates "$mdir" "$state" "$since")
  mkdir -p "$(dirname "$OMARCHY_FEDORA_CATCHUP_MARKER")"
  printf 'install-time=%s rerun=%s date=%s\n' "$since" "$count" "$(date -Is)" >"$OMARCHY_FEDORA_CATCHUP_MARKER"
  echo "$count"
}

# Run directly:
#   upstream-migrations.sh report [files...]   each migration's decision and why
#   upstream-migrations.sh catch-up            what the one-time catch-up would
#                                              rerun for this user (changes nothing)
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = catch-up ]; then
  _mdir="${OMARCHY_PATH:-/usr/share/omarchy}/migrations"
  _state="${OMARCHY_MIGRATION_STATE:-$HOME/.local/state/omarchy/migrations}"
  if [ -e "$OMARCHY_FEDORA_CATCHUP_MARKER" ]; then
    echo "The catch-up already ran: $(cat "$OMARCHY_FEDORA_CATCHUP_MARKER")"
    exit 0
  fi
  _since="$(omarchy_fedora_install_time "$_state")"
  [ -n "$_since" ] || { echo "Could not tell when this install was made (the filesystem does not record creation times). Rerun with OMARCHY_FEDORA_INSTALL_TIME=YYYY-MM-DD."; exit 0; }
  echo "Installed: $(date -d "@$_since" '+%Y-%m-%d %H:%M')"
  mapfile -t _names < <(omarchy_fedora_catch_up_candidates "$_mdir" "$_state" "$_since")
  echo "The next 'omarchy update' will run ${#_names[@]} upstream migration(s) that were marked done without running:"
  for _n in "${_names[@]}"; do
    printf '  %s  %s\n' "$_n" "$(grep -m1 '^echo' "$_mdir/$_n" | cut -c6- | tr -d '"')"
  done
  exit 0
fi

# Run directly: report each migration's decision and the reason.
#   upstream-migrations.sh report [files...]   (default: every upstream migration)
if [ "${BASH_SOURCE[0]}" = "$0" ] && [ "${1:-}" = report ]; then
  shift
  if [ "$#" -eq 0 ]; then
    set -- "$_UPSTREAM_MIG_LIB_DIR"/../../../upstream/migrations/*.sh
  fi
  for _f in "$@"; do
    [ -f "$_f" ] || continue
    _d="$(omarchy_fedora_upstream_migration_decision "$_f")"
    _why="$(awk -v n="$(basename "$_f")" '$1 == n { sub(/^[^#]*#? ?/, ""); print; exit }' "$OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF" 2>/dev/null)"
    if [ -z "$_why" ]; then
      _why="$(grep -oE "$OMARCHY_FEDORA_ARCH_MIGRATION_RE" "$_f" | sort -u | tr '\n' ' ')$(omarchy_fedora_upstream_migration_indirect "$_f" | sed 's/^./calls &/')"
      # Skipped by the default rule only because it goes through the
      # omarchy-pkg-* helpers (dnf shims on Fedora): it may well work here,
      # so a person decides (a .conf line) instead of the skip passing
      # unnoticed. The decision itself stays "skip".
      if [ "$_d" = skip ] && [ "${_why% }" = omarchy-pkg- ]; then
        _d=review
      fi
      # The same when the only boot tooling it uses is omarchy-boot-cmdline
      # (applied with grubby by the overlay) and omarchy-boot-rebuild (a
      # no-op here): a hardware fix that sets kernel parameters may now work.
      if [ "$_d" = skip ] && _omarchy_fedora_boot_cmdline_only "$_f" "${_why% }"; then
        _d=review
      fi
    fi
    printf '%-6s %s  %s  [%s]\n' "$_d" "$(basename "$_f")" "$(grep -m1 '^echo' "$_f" | cut -c6- | tr -d '"')" "${_why% }"
  done
fi
