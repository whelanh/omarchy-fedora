#!/bin/bash
#
# Omarchy Quattro for Fedora - the package step of `omarchy update`.
#
# `omarchy update` runs upstream's own bin/omarchy-update. Its package step,
# omarchy-update-system-pkgs, is overridden on Fedora (fedora/overlay/) to run
# this script. Upstream's step is one `pacman -Syu` that upgrades the system
# and delivers the new Omarchy tree that the following migrations are written
# against. Here that is:
#
#   1. fast-forward this checkout (git pull --ff-only), then restart from the
#      new copy of this script when it moved
#   2. upgrade Fedora packages with dnf, including the first-party COPR RPMs
#   3. reinstall the Omarchy tree, CLI wiring and overlay (install.sh --update)
#   4. run the Fedora migrations (fedora/migrations/)
#   5. mark the upstream migrations Fedora skips as done, so the
#      omarchy-migrate step that follows runs only the ones that apply (and,
#      once, unmark the ones earlier updates marked done without running)
#
# Everything else upstream's update does (snapshot, sudo keepalive, logging,
# migrations, mise, service and reboot prompts) is upstream's own code.
#
# Runs as the desktop user, like the rest of omarchy-update; escalates per
# command with sudo.

set -uo pipefail
# System files are for everyone to read, whatever umask a hardened machine gives
# root (lib/state.sh).
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
INSTALL_SH="$SCRIPT_DIR/install.sh"
# shellcheck source=lib/pkg.sh
. "$SCRIPT_DIR/lib/pkg.sh"
# shellcheck source=lib/state.sh
. "$SCRIPT_DIR/lib/state.sh"
# shellcheck source=lib/upstream-migrations.sh
. "$SCRIPT_DIR/lib/upstream-migrations.sh"

heading() { echo -e "\e[32m\n$*\e[0m"; }
log() { printf '%s\n' "$*"; }
warn() { echo -e "\e[33m$*\e[0m" >&2; }

if (( EUID == 0 )); then
  warn "Run 'omarchy update' as your desktop user, not as root: migrations and mise tools are per user."
  exit 1
fi

# --- 1. Fast-forward the checkout -------------------------------------------
# The checkout is this port's delivery channel until the Omarchy tree ships as
# an RPM: without a pull, `omarchy update` keeps reinstalling the tree the
# checkout already has. Only a fast-forward of a clean `main` that tracks a
# remote is attempted; anything else is left alone with a note, so local work
# is never touched. Opt out with either of:
#   git -C <checkout> config omarchyFedora.autoPull false
#   OMARCHY_FEDORA_AUTO_PULL=0 omarchy update
omarchy_fedora_self_update() {
  [ "${OMARCHY_FEDORA_PULLED:-0}" = 1 ] && return 0
  [ -d "$OMARCHY_ROOT/.git" ] || return 0
  local -a g=(git -C "$OMARCHY_ROOT")
  local branch before after

  if [ "${OMARCHY_FEDORA_AUTO_PULL:-1}" = 0 ] \
     || [ "$("${g[@]}" config --bool omarchyFedora.autoPull 2>/dev/null)" = false ]; then
    log "Not updating the omarchy-fedora checkout (auto-pull is turned off)."
    return 0
  fi

  heading "Updating omarchy-fedora ($OMARCHY_ROOT)"
  if [ "$(stat -c %u "$OMARCHY_ROOT/.git")" != "$EUID" ]; then
    warn "The checkout belongs to another user; not pulling. Update it with 'git pull' as its owner."
    return 0
  fi
  branch="$("${g[@]}" symbolic-ref --short -q HEAD || true)"
  if [ "$branch" != main ]; then
    warn "The checkout is on '${branch:-a detached HEAD}', not main; not pulling."
    return 0
  fi
  if ! "${g[@]}" rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then
    warn "main does not track a remote branch; not pulling."
    return 0
  fi
  if [ -n "$("${g[@]}" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
    warn "The checkout has local changes; not pulling. Commit or stash them, then run 'git pull'."
    return 0
  fi

  before="$("${g[@]}" rev-parse HEAD)"
  if ! "${g[@]}" pull --ff-only --quiet; then
    warn "git pull --ff-only failed (offline, or main has diverged from its remote); continuing with the current checkout."
    return 0
  fi
  after="$("${g[@]}" rev-parse HEAD)"
  if [ "$before" = "$after" ]; then
    log "Already up to date."
    return 0
  fi
  log "Updated ${before:0:8}..${after:0:8}:"
  "${g[@]}" log --oneline --no-decorate "$before..$after" | head -20
  # Continue with the pulled copy of this script, so the rest of the update
  # is the new code.
  exec env OMARCHY_FEDORA_PULLED=1 bash "$OMARCHY_ROOT/fedora/scripts/update-system-pkgs.sh" "$@"
}

# --- 3a. Refresh upstream/ without git ---------------------------------------
# Fetch the Omarchy userspace directly from GitHub (quattro branch) and rsync it
# into the checkout's vendored `upstream/` tree. Used when there is no git
# checkout to pull (the checkout was downloaded as a tarball). After this,
# `install.sh --update` copies the refreshed tree into /usr/share/omarchy and
# re-applies wiring. The tree is a rolling branch, so this is the
# live-source-of-truth path.
omarchy_fedora_sync_userspace_tarball() {
  local dest="$OMARCHY_ROOT/upstream"
  local url="https://github.com/omacom/omarchy/archive/refs/heads/quattro.tar.gz"
  local tmp srcdir rc
  tmp="$(mktemp -d)"
  log "Downloading the Omarchy userspace (quattro) from GitHub..."
  if ! curl -fsSL "$url" -o "$tmp/quattro.tar.gz"; then
    warn "download failed: $url"
    rm -rf "$tmp"
    return 1
  fi
  if ! tar xzf "$tmp/quattro.tar.gz" -C "$tmp"; then
    warn "failed to extract the downloaded tarball"
    rm -rf "$tmp"
    return 1
  fi
  srcdir="$tmp/omarchy-quattro"
  [ -d "$srcdir" ] || srcdir="$(find "$tmp" -maxdepth 1 -mindepth 1 -type d | head -1)"
  log "Syncing the userspace into $dest ..."
  mkdir -p "$dest"
  sudo rsync -a --delete "$srcdir"/ "$dest"/
  rc=$?
  rm -rf "$tmp"
  return $rc
}

# --- 3b. Development sync ----------------------------------------------------
# Opt-in live pull of upstream quattro into the vendored subtree, for working
# on the port. upstream/ is a *squashed* subtree (the upstream-sync workflow
# adds it with `git subtree --squash`), so the pull must use --squash too; a
# plain `git subtree pull` fails with "refusing to merge unrelated histories".
# It also needs the separate git-subtree package. End users get upstream/
# through the reviewed sync merge and the fast-forward in step 1.
omarchy_fedora_dev_subtree_pull() {
  [ "${OMARCHY_FEDORA_UPDATE_UPSTREAM:-0}" = "1" ] || return 0
  [ -d "$OMARCHY_ROOT/.git" ] || return 0
  (cd "$OMARCHY_ROOT" && git remote get-url upstream >/dev/null 2>&1) || return 0
  if ! (cd "$OMARCHY_ROOT" && git subtree --help >/dev/null 2>&1); then
    warn "git-subtree is not installed; skipping the live upstream pull (dnf install git-subtree)"
    return 0
  fi
  log "Syncing the Omarchy userspace to upstream quattro (git subtree pull --squash)..."
  if ! (cd "$OMARCHY_ROOT" && git subtree pull --prefix upstream --squash upstream quattro \
          -m "chore(upstream): sync Omarchy quattro"); then
    warn "upstream pull failed (manual review required; see UPSTREAM.md)"
  fi
}

# --- 4. Fedora migrations ----------------------------------------------------
# Fedora-native migrations: timestamped *.sh scripts under fedora/migrations/
# that run ONCE (as root), tracked by a marker in /var/lib/omarchy-fedora/
# migrations. They cover what the Fedora port needs beyond upstream's
# migrations: package removals/replacements (dnf) and Fedora-specific config.
# A failed script leaves no marker, so it retries next update.
# See fedora/migrations/README.md.
omarchy_fedora_migrate() {
  local mdir="$OMARCHY_ROOT/fedora/migrations"
  local state="/var/lib/omarchy-fedora/migrations"
  [ -d "$mdir" ] || return 0

  # Unreadable markers would run every migration again.
  omarchy_fedora_open_state_dir || { warn "cannot read $OMARCHY_FEDORA_STATE_DIR; not running the Fedora migrations"; return 1; }
  local file name rc
  for file in "$mdir"/*.sh; do
    [ -f "$file" ] || continue
    name="$(basename "$file")"
    [ -e "$state/$name" ] && continue
    heading "Running Fedora migration ${name%.sh}"
    rc=0
    sudo bash "$file" || rc=$?
    if (( rc == 0 )); then
      sudo mkdir -p "$state" && sudo touch "$state/$name" || rc=1
    fi
    case "$rc" in
      0) ;;
      # 75 (EX_TEMPFAIL): the script deliberately did nothing because its
      # precondition is not met yet (e.g. a replacement RPM is not published).
      # No marker is written, so the next update retries; this is not a failure.
      75) warn "migration $name deferred (will retry next update)" ;;
      *) warn "migration $name failed (will retry next update)" ;;
    esac
  done
}

omarchy_fedora_self_update "$@"

# Installed from the omarchy-fedora RPM (docs/CHANNELS_DESIGN.md, section 4):
# dnf upgrade below delivers the new tree and this layer, so there is nothing
# to pull or download.
PACKAGED=0
[ -f "$OMARCHY_ROOT/packaged" ] && PACKAGED=1
omarchy_fedora_payload() {
  rpm -q --whatprovides omarchy-fedora-payload --qf '%{NEVRA}\n' 2>/dev/null | sort | head -1
}

# --- 2. Fedora packages ------------------------------------------------------
# Best-effort: a package conflict (e.g. a transient COPR ABI mismatch on
# Rawhide) must not block the userspace sync or the migrations below; the
# warning stays in the update log.
heading "$(omarchy-i18n update.systemPackages 2>/dev/null || echo 'Updating system packages')"
if [ "${OMARCHY_FEDORA_REEXEC:-0}" = 1 ]; then
  log "Continuing with the updated omarchy-fedora package."
else
  payload_before="$( [ "$PACKAGED" = 1 ] && omarchy_fedora_payload )"
  omarchy_pkg_update >/dev/null || warn "dnf makecache failed; continuing"
  omarchy_pkg_upgrade || warn "dnf upgrade failed (package conflicts or a transient repo issue); continuing with the Omarchy update"
  # The upgrade replaced this script and the rest of the layer by rename, so
  # this run still reads the old copy. Finish the update with the new one.
  if [ "$PACKAGED" = 1 ] && [ "$(omarchy_fedora_payload)" != "$payload_before" ]; then
    exec env OMARCHY_FEDORA_REEXEC=1 bash "$SCRIPT_DIR/update-system-pkgs.sh" "$@"
  fi
fi

# --- 3. The Omarchy tree -----------------------------------------------------
omarchy_fedora_dev_subtree_pull
if [ "$PACKAGED" = 0 ] && [ ! -d "$OMARCHY_ROOT/.git" ] && ! omarchy_fedora_sync_userspace_tarball; then
  warn "userspace download failed; reinstalling the Omarchy tree this checkout already has"
fi
# install.sh narrates every step it takes. Upstream's update shows none of
# that (pacman installs its tree quietly), so the full output goes to a log
# and only the installer's warnings are shown. On a failure, the end of the log
# is shown too.
if [ "$PACKAGED" = 1 ]; then
  heading "Configuring Omarchy"
else
  heading "Installing the Omarchy tree"
fi
install_log="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-fedora/install-update.log"
mkdir -p "$(dirname "$install_log")"
install_rc=0
bash "$INSTALL_SH" --update >"$install_log" 2>&1 || install_rc=$?
grep -F $'\033[1;33m[omarchy]' "$install_log" >&2 || true
if (( install_rc != 0 )); then
  tail -n 40 "$install_log" >&2
  warn "install.sh --update failed; the Omarchy tree may be only partly updated. Full output: $install_log"
  exit 1
fi
log "Done. Installer output: $install_log"

# --- 4. Fedora migrations ----------------------------------------------------
omarchy_fedora_migrate

omarchy_fedora_open_state_dir || true

# --- 5. Upstream migrations Fedora skips -------------------------------------
# install.sh --update marks them too; doing it here as well keeps the
# omarchy-migrate step that follows correct even if a skipped migration
# arrived some other way.
state="${OMARCHY_MIGRATION_STATE:-$HOME/.local/state/omarchy/migrations}"
# Once per user: rerun the migrations the old update marked done unrun.
catch_up_rc=0
caught_up="$(omarchy_fedora_upstream_migrations_catch_up "${OMARCHY_PATH:-/usr/share/omarchy}/migrations" "$state")" || catch_up_rc=$?
case "$catch_up_rc" in
  0) ;;
  2) warn "Could not tell when this install was made, so upstream migrations that earlier updates skipped were not caught up. Run 'OMARCHY_FEDORA_INSTALL_TIME=YYYY-MM-DD omarchy update' with your install date to do it." ;;
  *) warn "could not prepare the upstream migration catch-up" ;;
esac
[ "${caught_up:-0}" = 0 ] || log "Catching up on $caught_up upstream migration(s) that earlier updates marked done without running."
skipped="$(omarchy_fedora_mark_skipped_upstream_migrations "${OMARCHY_PATH:-/usr/share/omarchy}/migrations" "$state")" \
  || warn "could not record the upstream migrations Fedora skips"
[ "${skipped:-0}" = 0 ] || log "Skipping $skipped Arch-only upstream migration(s) on Fedora."
exit 0
