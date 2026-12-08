#!/usr/bin/env bash
# Which upstream migrations (upstream/migrations/*.sh) run on Fedora.
#
# `omarchy update` runs upstream's own omarchy-migrate, so new upstream
# migrations reach Fedora like they reach Arch. Some cannot run here: they
# drive pacman or the AUR, rebuild Arch's boot images (mkinitcpio, Limine,
# Plymouth), or apply hardware fixes whose packages and kernel modules Fedora
# provides itself. Before omarchy-migrate runs, those are marked done in the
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

# Package managers and the AUR; Arch boot tooling; hardware support (Fedora
# ships its own); the Arch package helpers (omarchy-pkg-*: new base packages
# reach Fedora through the base manifest and retired ones through
# fedora/migrations, and an unmapped Arch name would fail the update).
#
# Also `exit 75`: a migration that defers (EX_TEMPFAIL) until a package
# delivers a file. Upstream's omarchy-migrate stops at a deferral and runs
# nothing after it, and most of these wait on files from the omarchy-settings
# package (/etc drop-ins, units) that the Fedora installer does not ship yet.
# One that never stops deferring would hold back every later migration, so
# these run only once they are reviewed and listed as "run".
OMARCHY_FEDORA_ARCH_MIGRATION_RE='pacman|paccache|makepkg|\byay\b|\bparu\b|archlinux|arch-chroot|omarchy-pkg-|mkinitcpio|initcpio|limine|plymouth|sbctl|bootctl|systemd-boot|/boot/|omarchy-boot-|omarchy-update-boot|install/hardware|omarchy-hw-|asahi|aurora|exit 75'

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
  if grep -qE "$OMARCHY_FEDORA_ARCH_MIGRATION_RE" "$file"; then
    echo skip
  else
    echo run
  fi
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
    [ -n "$_why" ] || _why="$(grep -oE "$OMARCHY_FEDORA_ARCH_MIGRATION_RE" "$_f" | sort -u | tr '\n' ' ')"
    printf '%-6s %s  %s  [%s]\n' "$_d" "$(basename "$_f")" "$(grep -m1 '^echo' "$_f" | cut -c6- | tr -d '"')" "${_why% }"
  done
fi
