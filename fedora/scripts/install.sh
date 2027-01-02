#!/bin/bash
#
# Omarchy Quattro for Fedora - installer
#
# Converts a supported Fedora installation (Workstation or minimal, x86_64,
# systemd, Wayland-capable) into an Omarchy Quattro desktop.
#
# This is the MVP deliverable (spec Phase 7). It is IDEMPOTENT: running it
# multiple times is safe.
#
# Current supported target:
#   Fedora Rawhide / recent stable, x86_64, systemd, Wayland-capable hardware
#
# Usage:
#   sudo ./install.sh                # install everything
#   sudo omarchy-fedora-setup        # the same, from the omarchy-fedora RPM
#   sudo ./install.sh --no-omarchy   # install deps/system only (no desktop copy)
#   sudo ./install.sh --dry-run      # check prerequisites, make no changes
#   sudo ./install.sh --user USER    # configure user files for USER
#   sudo ./install.sh --with-session-chooser    # opt-in omarchy-plus SDDM greeter
#   sudo ./install.sh --without-session-chooser # revert to stock omarchy greeter
#   sudo ./install.sh --keep-display-manager    # leave GDM/PLM/etc. in charge of login
#   sudo ./install.sh --no-keep-display-manager # let the installer take login over again

set -euo pipefail
# System files are for everyone to read, whatever umask a hardened machine gives
# root (lib/state.sh).
umask 022

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OMARCHY_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
UPSTREAM="$OMARCHY_ROOT/upstream"
# Run from the omarchy-fedora RPM (as omarchy-fedora-setup) rather than a
# checkout: the RPM already installed the Omarchy tree with the overlay, the
# /usr/bin links, the shims and the version file (fedora/scripts/build-tree.sh),
# and dnf brings new packages as its Recommends. Those steps are skipped.
PACKAGED=0
[ -f "$OMARCHY_ROOT/packaged" ] && PACKAGED=1
# A checkout run on a machine that has the RPM (after the switch-over,
# fedora/migrations/*-switch-to-rpm.sh) must not copy over the files the RPM
# owns either: rpm would report them modified, and the next RPM update would
# replace them again.
CHECKOUT_UNDER_RPM=0
if [ "$PACKAGED" = 0 ] && rpm -q --whatprovides omarchy-fedora-payload >/dev/null 2>&1; then
  PACKAGED=1
  CHECKOUT_UNDER_RPM=1
fi

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------
COPY_OMARCHY=1
DRY_RUN=0
TARGET_USER=""
NVIDIA=0
INSTALL_FIRSTPARTY=1
UPDATE_MODE=0
# --bootstrap-update: install only the files `omarchy update` runs on (the
# Omarchy tree, the update overlay, CLI wiring and shims). No packages change:
# fedora/scripts/update.sh uses it to hand an older install over to upstream's
# omarchy-update, which then takes its snapshot before the package step does
# the full `install.sh --update`.
BOOTSTRAP_UPDATE=0
SESSION_CHOOSER=0
SESSION_CHOOSER_EXPLICIT=0
KEEP_DISPLAY_MANAGER=0
KEEP_DISPLAY_MANAGER_EXPLICIT=0
KEEP_DM_MARKER=/var/lib/omarchy-fedora/keep-display-manager
# What enable_services actually did: KEPT_DM is the pre-existing manager left
# in charge (empty when this run took over), TAKEOVER_DM the one this run
# enabled. Seeing the alias afterwards cannot tell the two apart once the
# fallback has enabled greetd on a machine that had no display manager.
KEPT_DM=""
TAKEOVER_DM=""

# Set by the steps that change what the initramfs must carry, so the rebuild at
# the end runs only when something actually changed.
DRACUT_CHANGED=0
PLYMOUTH_THEME_CHANGED=0
# There while a rebuild is owed: the config that asked for it is already in
# place, so a later run would see no change and never try again.
INITRAMFS_PENDING=/var/lib/omarchy-fedora/initramfs-pending
# What the user must know about /boot. Setup prints it last. `omarchy update`
# goes on for a while after this script, so its last step prints the copy kept
# in the marker (fedora/overlay/bin/omarchy-update-boot).
BOOT_WARNING=""

for arg in "$@"; do
  case "$arg" in
    --no-omarchy)    COPY_OMARCHY=0 ;;
    --dry-run)       DRY_RUN=1 ;;
    --no-firstparty) INSTALL_FIRSTPARTY=0 ;;
    --update)        UPDATE_MODE=1 ;;
    --bootstrap-update) UPDATE_MODE=1; BOOTSTRAP_UPDATE=1 ;;
    --user)          TARGET_USER="__NEXT__" ;;
    --nvidia)        NVIDIA=1 ;;
    --with-session-chooser)    SESSION_CHOOSER=1; SESSION_CHOOSER_EXPLICIT=1 ;;
    --without-session-chooser) SESSION_CHOOSER=0; SESSION_CHOOSER_EXPLICIT=1 ;;
    --keep-display-manager)    KEEP_DISPLAY_MANAGER=1; KEEP_DISPLAY_MANAGER_EXPLICIT=1 ;;
    --no-keep-display-manager) KEEP_DISPLAY_MANAGER=0; KEEP_DISPLAY_MANAGER_EXPLICIT=1 ;;
    *)
      if [ "$TARGET_USER" = "__NEXT__" ]; then
        TARGET_USER="$arg"
      fi
      ;;
  esac
done

if [ "$TARGET_USER" = "__NEXT__" ]; then
  echo "error: --user requires a username" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
log() { printf '\033[1;34m[omarchy] %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m[omarchy] %s\033[0m\n' "$*" >&2; }
die()  { printf '\033[1;31m[omarchy] %s\033[0m\n' "$*" >&2; exit 1; }

# Run a command as root, in place when already root. `omarchy update` runs this
# script as the desktop user and escalates per command.
as_root() {
  if (( EUID == 0 )); then "$@"; else sudo "$@"; fi
}

# Resolve which account the desktop is being configured for: an explicit
# --user wins, then the user who invoked sudo, then the first person's
# account (lib/users.sh). Shared by every install step that needs a username.
resolve_target_user() {
  local user="${TARGET_USER:-}"
  if [ -z "$user" ] && [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    user="$SUDO_USER"
  fi
  if [ -z "$user" ]; then
    user="$(omarchy_fedora_human_passwd | sed -n 1p | cut -d: -f1)"
  fi
  printf '%s\n' "$user"
}

# Which display manager this install uses: upstream's greetd + Omarchy login
# screen by default, or SDDM when the user opted into the omarchy-plus session
# chooser. In update mode with no explicit flag, the marker the chooser writes
# is the preference, so an existing choice survives `omarchy update`.
selected_display_manager() {
  local want="$SESSION_CHOOSER"
  if [ "$SESSION_CHOOSER_EXPLICIT" = 0 ] && [ "$UPDATE_MODE" = 1 ]; then
    [ -f /var/lib/omarchy-fedora/session-chooser ] && want=1 || want=0
  fi
  if [ "$want" = 1 ]; then printf '%s\n' sddm.service; else printf '%s\n' greetd.service; fi
}

# Opt out of the display-manager takeover. GNOME's lock screen only exists
# under GDM (gnome-shell creates its screen shield only when
# org.gnome.DisplayManager answers on the system bus), so a converted GNOME
# machine that keeps its old session needs GDM to stay. GDM, Plasma Login and
# the rest list the Omarchy session like any other, so nothing is lost.
# An explicit flag wins; otherwise the marker decides, in update mode and on a
# plain re-run alike: re-running the installer to repair something must not
# silently swap the login screen this option exists to protect.
keep_display_manager() {
  if [ "$KEEP_DISPLAY_MANAGER_EXPLICIT" = 1 ]; then
    [ "$KEEP_DISPLAY_MANAGER" = 1 ]
  else
    [ -f "$KEEP_DM_MARKER" ]
  fi
}

# Persist an explicit --keep-display-manager / --no-keep-display-manager so
# `omarchy update` (install.sh --update, no flags) keeps honouring it.
record_keep_display_manager() {
  [ "$KEEP_DISPLAY_MANAGER_EXPLICIT" = 1 ] || return 0
  if [ "$KEEP_DISPLAY_MANAGER" = 1 ]; then
    as_root mkdir -p "${KEEP_DM_MARKER%/*}"
    printf 'keep\n' | as_root tee "$KEEP_DM_MARKER" >/dev/null
  else
    as_root rm -f "$KEEP_DM_MARKER"
  fi
}

# The unit behind display-manager.service, or empty when no DM is enabled.
current_display_manager() {
  local link
  link="$(readlink /etc/systemd/system/display-manager.service 2>/dev/null || true)"
  [ -n "$link" ] && basename "$link"
}

# The machine before Omarchy, for omarchy-fedora-uninstall (lib/before.sh).
# Recorded by the first setup only, before it changes anything; the library
# refuses on a machine setup already touched.
record_before_state() {
  local user home
  user="$(resolve_target_user)"
  home="$(getent passwd "$user" | cut -d: -f6)"
  as_root bash -c '. "$1"; omarchy_fedora_record_before "$2" "$3"' _ \
    "$SCRIPT_DIR/lib/before.sh" "$user" "$home" \
    || warn "could not record the machine's state before Omarchy; omarchy-fedora-uninstall will do less"
}

record_setup_end() {
  as_root bash -c '. "$1"; omarchy_fedora_record_setup_end' _ "$SCRIPT_DIR/lib/before.sh" || true
}

# Who has an account here (resolve_target_user).
. "$SCRIPT_DIR/lib/users.sh"
# shellcheck source=lib/state.sh
. "$SCRIPT_DIR/lib/state.sh"
# Source the dnf abstraction + deps libraries.
. "$SCRIPT_DIR/lib/pkg.sh"
. "$SCRIPT_DIR/lib/deps.sh"
# mise user-toolchain setup (agent CLIs), used by configure_user on fresh
# installs. See fedora/scripts/lib/mise.sh.
. "$SCRIPT_DIR/lib/mise.sh"
# Bundled application icons -> /usr/share/icons/hicolor, so the shipped
# launchers' Icon= keys resolve. See fedora/scripts/lib/app-icons.sh.
. "$SCRIPT_DIR/lib/app-icons.sh"
# shellcheck source=lib/go-cores.sh
. "$SCRIPT_DIR/lib/go-cores.sh"

# ---------------------------------------------------------------------------
# Phase A - Prerequisite verification
# ---------------------------------------------------------------------------

verify_fedora() {
  [ -r /etc/os-release ] || die "no /etc/os-release"
  . /etc/os-release
  case "${ID:-}" in
    fedora) ;;
    *) die "This installer targets Fedora (found ID=$ID). Aborting." ;;
  esac
  log "Detected Fedora ${VERSION_ID:-?} (${VARIANT_ID:-?}) on ${ID_LIKE:-}"
}

verify_arch() {
  local arch
  arch="$(uname -m)"
  case "$arch" in
    x86_64|amd64) log "Architecture OK (x86_64)" ;;
    *) die "Unsupported architecture: $arch (x86_64 required for now)" ;;
  esac
}

verify_systemd() {
  command -v systemctl >/dev/null 2>&1 || die "systemd (systemctl) not found"
  log "systemd present (PID 1: $(ps -p 1 -o comm= 2>/dev/null || echo 'unknown'))"
}

verify_network() {
  if [ "$DRY_RUN" = 1 ]; then
    log "network check skipped (--dry-run)"
    return 0
  fi
  if ! (command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1); then
    warn "neither curl nor wget found; network will be exercised by dnf"
    return 0
  fi
  local host="copr.fedorainfracloud.org"
  if curl -fsS --max-time 10 -o /dev/null "https://$host" 2>/dev/null \
     || wget -q --spider --timeout=10 "https://$host" 2>/dev/null; then
    log "network reachable"
  else
    die "network check failed: could not reach $host"
  fi
}

verify_sudo() {
  if (( EUID == 0 )); then
    log "running as root (OK)"
  elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    log "passwordless sudo available (OK)"
  elif command -v sudo >/dev/null 2>&1; then
    log "sudo available (password will be requested)"
  else
    die "need root or sudo to run the installer"
  fi
}

verify_disk() {
  local needed_mb=4096
  local avail_mb
  avail_mb="$(df -Pk / | awk 'NR==2 {print $4}' 2>/dev/null || echo 0)"
  avail_mb=$((avail_mb / 1024))
  if [ "$avail_mb" -lt "$needed_mb" ]; then
    die "insufficient disk space (${avail_mb} MB free, need >= ${needed_mb} MB)"
  fi
  log "disk OK (${avail_mb} MB free)"
}

verify_prereqs() {
  log "== Verifying prerequisites =="
  verify_fedora
  verify_arch
  verify_systemd
  verify_network
  verify_sudo
  verify_disk
  command -v dnf >/dev/null 2>&1 || die "dnf not found"
  log "== Prerequisites OK =="
}

# ---------------------------------------------------------------------------
# Phase B - Repositories
# ---------------------------------------------------------------------------

install_repos() {
  log "== Installing required repositories =="
  omarchy_fedora_enable_coprs || die "failed to enable COPR repositories"
  # gpu-screen-recorder is part of the desktop; enable its COPR.
  omarchy_fedora_enable_optional_coprs brycensranch/gpu-screen-recorder-git \
    || die "failed to enable gpu-screen-recorder COPR"
  # First-party Omarchy packages (aether, cliamp, disktree-bin, fantasi, flowtunes, gliff,
  # herdr, hype, hyprland-preview-share-picker, monologue, omacalc, omacut,
  # omapresent, omaview, omarchy-dictation, omarchy-folio, omarchy-hyprland-titlebars, omarchy-voice,
  # omarchy-voice-commands,
  # omarchy-local-ai, omarchy-screensaver, omarchy-splashd, omarchy-themes-intros,
  # omarchy-themes-loops, omawrite, omasnap, owe, owe-lockfeed, plain,
  # playwright-cli, qtengine, signed, ssh-tpm-agent, superwhisper-bin, try,
  # ttfx) live in the whelanh/omarchy COPR (see fedora/rpm/copr/README.md) and
  # are installed by default. cards and checkmate
  # are retired (upstream replaced them with games inside Game Vibes, 64c0b627c),
  # and omarchy-emacs, openai-codex-desktop, voxtype-bin and the coding agents
  # (antigravity-cli, claude-code, openai-codex, opencode) are published there
  # too, but installed on demand from Omarchy's Install menu. The retired elsewhen, openai-codex-bin
  # and tensaku RPMs are excluded via retired-packages.conf (upstream moved
  # Elsewhen in-tree, the Codex CLI to mise, and screenshots to omasnap).
  if [ "$INSTALL_FIRSTPARTY" = 1 ]; then
    omarchy_fedora_enable_optional_coprs whelanh/omarchy \
      || die "failed to enable whelanh/omarchy COPR"
  fi
  # mise (runtime version manager, used by omarchy-default-agent and
  # omarchy-install-dev-env) is NOT in Fedora official; enable its upstream
  # RPM repo. Required so `mise` in base.txt resolves.
  omarchy_fedora_enable_external_repo "https://mise.jdx.dev/rpm/mise.repo" \
    || die "failed to enable the mise RPM repository"
  if [ "$NVIDIA" = 1 ]; then
    omarchy_fedora_enable_rpmfusion || die "failed to enable RPM Fusion"
  fi
  log "repositories configured"
}

# ---------------------------------------------------------------------------
# Phase C - Packages
# ---------------------------------------------------------------------------

# `dnf install omarchy-fedora` runs before setup enables the COPRs, so each of
# the package's Recommends that Fedora also ships comes from Fedora. For
# quickshell that is an old snapshot that rejects the shell's
# `//@ pragma OmarchyLoadPatch` line as an error, so the first login had no bar
# or dock until an `omarchy update` brought nett00n/hyprland's build. Installing
# a package that is already present does not upgrade it, so upgrade every
# installed package a COPR now offers newer (quickshell and gtk4-layer-shell
# on a fresh Fedora 45). A checkout install enabled the COPRs first and finds
# none.
upgrade_from_coprs() {
  local -a names
  mapfile -t names < <(_omarchy_dnf -q repoquery --upgrades --qf '%{name}\n' --repo 'copr:*' 2>/dev/null | grep -v '^$' | sort -u)
  [ "${#names[@]}" -gt 0 ] || return 0
  log "Upgrading to the COPR builds: ${names[*]}"
  _omarchy_dnf upgrade -y "${names[@]}"
}

install_packages() {
  log "== Installing packages =="
  upgrade_from_coprs || die "upgrading packages to their COPR builds failed"
  # One package that cannot be installed today does not stop the others, or
  # setup: record_missing decides, on what is there afterwards.
  local -a set_opts=()
  omarchy_fedora_install_base || warn "some base packages failed to install"
  omarchy_fedora_install_desktop || warn "some desktop packages failed to install"
  omarchy_fedora_install_applications || warn "some application packages failed to install"
  if [ "$INSTALL_FIRSTPARTY" = 1 ]; then
    omarchy_fedora_install_firstparty || warn "some first-party packages failed to install"
  else
    set_opts=(--no-firstparty)
  fi
  omarchy_fedora_record_missing "${set_opts[@]}" || die "package installation failed"
  log "packages installed"
}

# Update-mode backfill: install any manifest packages missing on disk (e.g.
# added to the manifests by an upstream sync since the initial install).
# Best-effort so a missing/unavailable package or a transient repo issue cannot
# abort an update. Repositories are not re-enabled here (they persist from the
# initial install, and re-enabling them would re-run `dnf copr enable`, which
# could fail on a transient network problem and kill the update).
backfill_packages() {
  log "== Backfilling newly-added packages =="
  omarchy_fedora_install_base || warn "base package backfill failed"
  omarchy_fedora_install_desktop || warn "desktop package backfill failed"
  omarchy_fedora_install_applications || warn "application package backfill failed"
  if [ "$INSTALL_FIRSTPARTY" = 1 ]; then
    omarchy_fedora_install_firstparty || warn "first-party package backfill failed"
  fi
  log "== Removing packages retired from upstream Omarchy =="
  omarchy_fedora_prune_retired || warn "retired-package cleanup failed"
}

# ---------------------------------------------------------------------------
# Phase D - System configuration (services, udev, sysctl, dracut)
# ---------------------------------------------------------------------------

# Re-apply the policy's SELinux labels to a path this installer wrote.
# Best-effort: a no-op without SELinux/restorecon.
_restorecon_path() {
  local path="$1"
  command -v restorecon >/dev/null 2>&1 || return 0
  as_root restorecon -R "$path" >/dev/null 2>&1 || true
}

# Root-own a path and everything below it, touching only entries not already
# root:root. chown updates ctime even when ownership is unchanged, and files
# under /usr/share/omarchy are watched across updates.
_root_own_path() {
  local path="$1"
  [ -e "$path" ] || [ -L "$path" ] || return 0
  as_root find "$path" \( ! -uid 0 -o ! -gid 0 \) \
    -exec chown --no-dereference root:root {} + >/dev/null 2>&1
}

# Copy the contents of a checkout directory ($1) into a root-owned system
# destination ($2). `cp -a "$src"/. "$dest"/` also copies $src's own metadata
# onto $dest; from a home checkout this left /etc/systemd/system itself owned
# by the desktop user and labelled user_home_t. PID 1 (init_t) then could not
# read the new drop-ins or switch display-manager.service, and the desktop user
# could modify unit files. Copy only the entries, root-own the destination, and
# restore its labels before returning so the caller's immediate reload or
# service switch sees a valid tree.
copy_system_tree() {
  local src="$1" dest="$2" rc=0 old_shopt
  local -a entries=()
  old_shopt="$(shopt -p dotglob nullglob || true)"
  shopt -s dotglob nullglob
  entries=("$src"/*)
  eval "$old_shopt"
  as_root mkdir -p "$dest" || return 1
  if (( ${#entries[@]} )); then
    as_root cp -a --no-preserve=ownership,context "${entries[@]}" "$dest/" || rc=$?
  fi
  _root_own_path "$dest" || rc=1
  _restorecon_path "$dest"
  return "$rc"
}

# Copy one file into a root-owned system path, with the source's mode.
copy_system_file() {
  local src="$1" dest="$2" rc=0 mode
  mode="$(stat -c '%a' "$src")"
  as_root install -D -m "$mode" -o root -g root "$src" "$dest" || rc=$?
  _restorecon_path "$dest"
  return "$rc"
}

install_systemd_units() {
  local src="$OMARCHY_ROOT/fedora/system/systemd"
  [ -d "$src" ] || return 0
  copy_system_tree "$src" /etc/systemd/system \
    || warn "could not copy Omarchy systemd units into /etc/systemd/system"
  _systemctl_daemon_reload
}

_systemctl_daemon_reload() {
  if (( EUID == 0 )); then systemctl daemon-reload; else sudo systemctl daemon-reload; fi
}

# The port's own udev rules. Upstream's (etc/udev/rules.d) arrive with the
# rest of its etc/ tree in install_upstream_etc.
install_udev() {
  local src="$OMARCHY_ROOT/fedora/system/udev"
  [ -d "$src" ] && cp_system_files "$src" /etc/udev/rules.d/
  _reload_udev
}

# Upstream's etc/ tree, which Arch installs whole through the omarchy-settings
# package: sysctl/tmpfiles/systemd/udev drop-ins, sudoers grants, NetworkManager,
# PipeWire and XKB config. Every file fedora/mappings/upstream-etc.conf marks
# "install"; a file a previous run installed that upstream dropped is removed.
# See fedora/scripts/lib/upstream-etc.sh and docs/UPSTREAM_ETC_AUDIT.md.
install_upstream_etc() {
  log "== Installing upstream's etc/ (omarchy-settings) =="
  # shellcheck source=lib/upstream-etc.sh
  . "$OMARCHY_ROOT/fedora/scripts/lib/upstream-etc.sh"
  omarchy_fedora_upstream_etc_install "$UPSTREAM/etc"
}

# The journal size cap, the port's own version of upstream's journald drop-in
# (see the file and fedora/mappings/upstream-etc.conf). journald reads it at
# the next boot.
install_journald() {
  local src="$OMARCHY_ROOT/fedora/system/journald/10-omarchy-fedora.conf"
  local dest=/etc/systemd/journald.conf.d/10-omarchy-fedora.conf sudo_cmd=()
  [ -f "$src" ] || return 0
  cmp -s "$src" "$dest" && return 0
  (( EUID == 0 )) || sudo_cmd=(sudo)
  "${sudo_cmd[@]}" install -D -m 0644 -o root -g root "$src" "$dest"
  command -v restorecon >/dev/null 2>&1 && "${sudo_cmd[@]}" restorecon "$dest" 2>/dev/null
  log "journald: size cap installed (applies at the next boot)"
}

install_dracut() {
  local src="$OMARCHY_ROOT/fedora/system/dracut" f
  [ -d "$src" ] || return 0
  # Only our own files: other drop-ins in /etc/dracut.conf.d are not a change.
  for f in "$src"/*; do
    [ -f "$f" ] || continue
    cmp -s "$f" "/etc/dracut.conf.d/${f##*/}" || DRACUT_CHANGED=1
  done
  cp_system_files "$src" /etc/dracut.conf.d/
}

cp_system_files() {
  copy_system_tree "$1" "$2"
}

_reload_udev() {
  if (( EUID == 0 )); then udevadm control --reload >/dev/null 2>&1 || true
  else sudo udevadm control --reload >/dev/null 2>&1 || true; fi
}

# Relabel and restore root ownership of the system paths this installer writes.
# `cp -a` copies the checkout's SELinux label (user_home_t, because the checkout
# lives in $HOME) as the security.selinux xattr and can apply the checkout
# directory's owner to a destination directory too, so copied files stay
# user_home_t under /etc and /usr/share and destinations can become user-owned.
# Confined readers cannot open mislabelled files: sddm (xdm_t) is denied
# /usr/share/sddm and /etc/sddm.conf.d, udevd (udev_t) is denied
# /etc/udev/rules.d, and the system/user managers are denied their unit files.
# (Unconfined readers such as Hyprland/quickshell are unaffected, but the copy
# window can still surface as a transient "Permission denied" reload error.)
# restorecon applies the policy's fcontext labels and is idempotent; root-owning
# also heals installs that predate copy_system_tree's fix. The relabel is
# best-effort: a no-op without SELinux/restorecon.
restorecon_paths() {
  local -a paths=(
    /usr/share/omarchy
    /usr/lib/systemd/user
    /etc/systemd/system
    /usr/share/wayland-sessions
    /usr/share/uwsm
    /etc/sddm.conf.d
    /usr/share/sddm
    /etc/greetd
    /etc/pam.d/omarchy-login
    /var/lib/omarchy/login
    /etc/sysctl.d
    /etc/udev/rules.d
    /etc/dracut.conf.d
    /usr/share/fonts/omarchy
    /usr/share/fonts/jetbrainsmono-nerd
    /usr/share/plymouth/themes/omarchy
    /etc/skel/.config
  )
  local path
  for path in "${paths[@]}"; do
    [ -e "$path" ] || continue
    _root_own_path "$path" || true
    _restorecon_path "$path"
  done
}

enable_services() {
  log "== Enabling system services =="
  local -a units=(cups.service avahi-daemon.service NetworkManager.service \
                  systemd-resolved.service power-profiles-daemon.service)
  for u in "${units[@]}"; do
    if systemctl list-unit-files "$u" >/dev/null 2>&1; then
      _systemctl_enable "$u" || warn "could not enable $u"
    fi
  done

  # Take over the display manager: greetd (upstream's Omarchy login screen) by
  # default, SDDM only when the omarchy-plus session chooser is opted into.
  # Fedora Workstation/GNOME ships GDM enabled and owning the
  # display-manager.service alias, and Fedora 44+ KDE ships plasmalogin;
  # enable --force replaces whichever owns the alias, after disabling the
  # others (Fedora's own documented DM-switch mechanism).
  # --keep-display-manager skips all of this (see keep_display_manager; main
  # recorded the choice before the package steps).
  local current_dm
  current_dm="$(current_display_manager || true)"
  if ! keep_display_manager; then
    TAKEOVER_DM="$(selected_display_manager)"
    _enable_display_manager "$TAKEOVER_DM"
  elif [ -n "$current_dm" ]; then
    KEPT_DM="$current_dm"
    log "Keeping the current display manager ($current_dm); choose Omarchy from its session menu"
    if [ "$(selected_display_manager)" = sddm.service ] && [ "$current_dm" != sddm.service ]; then
      warn "the session chooser is an SDDM theme, but $current_dm is being kept, so it will not be shown; pass --no-keep-display-manager to switch to SDDM"
    fi
  else
    warn "--keep-display-manager: no display manager is enabled, so taking over anyway to leave a graphical login"
    TAKEOVER_DM="$(selected_display_manager)"
    _enable_display_manager "$TAKEOVER_DM"
  fi

  _systemctl_enable --now systemd-oomd >/dev/null 2>&1 || true
  # Bluetooth
  _systemctl_enable --now bluetooth.service >/dev/null 2>&1 || true
}

_systemctl_enable() {
  if (( EUID == 0 )); then systemctl enable "$@"; else sudo systemctl enable "$@"; fi
}

_systemctl_disable() {
  if (( EUID == 0 )); then systemctl disable "$@"; else sudo systemctl disable "$@"; fi
}

# Make $1 the active display manager, disabling the DMs Fedora ships first so
# the display-manager.service alias points at it deterministically. The final
# enable uses --force so an unknown or new DM owning the alias (e.g. a future
# Fedora default beyond gdm/lightdm/lxdm/plasmalogin) still gets replaced
# instead of failing with "already exists and is a symlink to ...".
_enable_display_manager() {
  local target="$1" dm
  for dm in gdm.service lightdm.service lxdm.service xdm.service plasmalogin.service sddm.service greetd.service; do
    [ "$dm" = "$target" ] && continue
    if systemctl list-unit-files "$dm" >/dev/null 2>&1; then
      _systemctl_disable "$dm" || warn "could not disable $dm"
    fi
  done
  if systemctl list-unit-files "$target" >/dev/null 2>&1; then
    if (( EUID == 0 )); then
      systemctl enable --force "$target" || warn "could not enable $target"
    else
      sudo systemctl enable --force "$target" || warn "could not enable $target"
    fi
  fi
}

# Run snapper as the right user. --no-dbus avoids depending on snapperd, which
# is not running during an unattended install/update.
_snapper() {
  if (( EUID == 0 )); then snapper --no-dbus "$@"; else sudo snapper --no-dbus "$@"; fi
}

# snapper produces the btrfs snapshots that grub-btrfs surfaces in the boot
# menu. Install it, create a root timeline config, cap retained snapshots, and
# keep the timeline + cleanup timers running so the cap is actually enforced.
# Idempotent; gated on btrfs since snapper does not apply to other filesystems.
install_snapper() {
  local rootfs
  rootfs="$(findmnt -no FSTYPE / 2>/dev/null || true)"
  if [ "$rootfs" != "btrfs" ]; then
    log "snapper: skipped (root filesystem is $rootfs, not btrfs)"
    return 0
  fi

  log "== snapper: btrfs snapshot timeline =="

  if omarchy_pkg_is_installed snapper; then
    log "  snapper already installed"
  else
    log "  installing snapper"
    if ! omarchy_pkg_install snapper; then
      warn "  snapper install failed"
      return 0
    fi
  fi

  if [ -e /etc/snapper/configs/root ]; then
    log "  snapper root config already exists"
  else
    log "  creating snapper root config"
    if ! _snapper -c root create-config /; then
      warn "  could not create snapper root config"
      return 0
    fi
  fi

  # GUI front-end for those snapshots (Fedora's btrfs-assistant): browse,
  # diff and restore from the running system or a live ISO. Non-fatal -- the
  # snapshots and grub-btrfs entries work without it.
  if omarchy_pkg_is_installed btrfs-assistant; then
    log "  btrfs-assistant already installed"
  else
    log "  installing btrfs-assistant"
    omarchy_pkg_install btrfs-assistant \
      || warn "  btrfs-assistant install failed (snapshots still work via snapper)"
  fi

  # Cap retained snapshots (tunable). snapper-cleanup.timer enforces this.
  _snapper -c root set-config NUMBER_LIMIT=5 TIMELINE_LIMIT_HOURLY=5 TIMELINE_LIMIT_DAILY=0 TIMELINE_LIMIT_WEEKLY=0 TIMELINE_LIMIT_MONTHLY=0 TIMELINE_LIMIT_YEARLY=0 \
    || warn "  could not set snapper snapshot limits"

  _systemctl_enable --now snapper-timeline.timer \
    || warn "  could not enable snapper-timeline.timer"
  _systemctl_enable --now snapper-cleanup.timer \
    || warn "  could not enable snapper-cleanup.timer"
}

# True when GRUB is this machine's boot loader, i.e. when snapshot entries have
# a menu to land in. /boot/grub2 is mode 0700 root, so testing grub.cfg directly
# answers "absent" for every other user -- and `omarchy update` runs install.sh
# as the desktop user (update.sh calls `bash install.sh --update` without sudo
# and escalates per command), which made the guard report "no GRUB
# configuration found" on machines that boot GRUB perfectly well. Probe what any
# user can stat instead: the directory GRUB owns under /boot plus its own
# /etc/default/grub, falling back to the real config when it is readable (root).
_grub_is_bootloader() {
  local cfg
  for cfg in /boot/grub2/grub.cfg /boot/grub/grub.cfg; do
    [ -e "$cfg" ] && return 0
  done
  if { [ -d /boot/grub2 ] || [ -d /boot/grub ]; } && [ -e /etc/default/grub ]; then
    return 0
  fi
  return 1
}

# Omarchy on Arch ships Limine + snapshots so a broken upgrade can be rolled
# back from the boot menu. Fedora has no Limine, so offer the GRUB equivalent:
# grub-btrfs (jmarcoshp/grub-btrfs COPR) regenerates GRUB entries for btrfs
# snapshots, and grub-btrfsd.service keeps those entries current. Only applies
# on btrfs-on-GRUB systems; fully idempotent so re-running install.sh --update
# is safe and a pre-existing install (COPR/package/service) is detected.
install_grub_btrfs() {
  local rootfs
  rootfs="$(findmnt -no FSTYPE / 2>/dev/null || true)"
  if [ "$rootfs" != "btrfs" ]; then
    log "grub-btrfs: skipped (root filesystem is $rootfs, not btrfs)"
    return 0
  fi
  if ! _grub_is_bootloader; then
    log "grub-btrfs: skipped (GRUB is not the boot loader)"
    return 0
  fi

  log "== grub-btrfs: boot snapshot rollback =="

  if omarchy_pkg_repo_enabled "copr:copr.fedorainfracloud.org:jmarcoshp:grub-btrfs"; then
    log "  grub-btrfs COPR already enabled"
  else
    log "  enabling jmarcoshp/grub-btrfs COPR"
    if ! omarchy_fedora_enable_optional_coprs jmarcoshp/grub-btrfs; then
      warn "  could not enable jmarcoshp/grub-btrfs COPR; skipping grub-btrfs"
      return 0
    fi
  fi

  if omarchy_pkg_is_installed grub-btrfs; then
    log "  grub-btrfs already installed"
  else
    log "  installing grub-btrfs"
    if ! omarchy_pkg_install grub-btrfs; then
      warn "  grub-btrfs install failed"
      return 0
    fi
  fi

  if systemctl is-enabled --quiet grub-btrfsd.service 2>/dev/null; then
    log "  grub-btrfsd.service already enabled"
  else
    log "  enabling grub-btrfsd.service"
    _systemctl_enable --now grub-btrfsd.service || warn "  could not enable grub-btrfsd.service"
  fi
}

# ---------------------------------------------------------------------------
# Phase E - Omarchy desktop (vendored upstream -> /usr/share/omarchy)
# ---------------------------------------------------------------------------

# Checkout installs only: the RPM ships these compiled. A failure warns rather
# than stops, so an update still reaches the switch to the RPM.
install_omarchy_go_cores() {
  local dest="$1" stage
  omarchy_fedora_has_go_cores "$UPSTREAM" || return 0
  log "== Building Omarchy's compiled programs (upstream/cmd) =="
  command -v go >/dev/null || as_root dnf install -y --setopt=install_weak_deps=False golang \
    || warn "could not install golang"
  stage="$(mktemp -d)"
  if omarchy_fedora_vendor_go_cores "$UPSTREAM" "$stage/vendor" &&
     omarchy_fedora_build_go_cores "$UPSTREAM" "$stage/bin" "$stage/vendor"; then
    as_root install -o root -g root -m 0755 "$stage"/bin/* "$dest/bin/"
  else
    warn "could not build upstream/cmd; the theme and agent commands will not work until the omarchy-fedora RPM is installed"
  fi
  rm -rf "$stage"
}

install_omarchy_tree() {
  [ "$COPY_OMARCHY" = 1 ] || { log "skipping Omarchy desktop copy (--no-omarchy)"; return 0; }
  [ -d "$UPSTREAM" ] || die "vendored upstream not found ($UPSTREAM)"

  log "== Installing Omarchy desktop tree =="
  local dest=/usr/share/omarchy
  # cp -a preserves the source's ownership, which is the invoking user's (this
  # checkout), not root. Left alone, that leaves a package tree in /usr/share
  # writable by a non-root account -- code later executed with sudo elsewhere
  # (omarchy-apply-lock, omarchy-plymouth-set, ...) -- so reset it to root
  # after every copy, matching what a real package install would produce.
  #
  # -u (update only) skips files whose destination is not older than the
  # source. Without it every update rewrites all ~2100 files, and Hyprland
  # watches the files it sources under /usr/share/omarchy/default/hypr, so it
  # reloads (and can read a file mid-write) on every no-op update -- the
  # "errors in your config" flash. Timestamps are preserved, so repeated runs
  # copy nothing until the checkout actually changes.
  #
  # --remove-destination replaces a changed file (unlink, then create) instead
  # of rewriting it in place. `omarchy update` runs this from inside
  # /usr/share/omarchy/bin/omarchy-update, and bash reads a running script as
  # it goes: rewriting that file in place would make the running update read
  # the new text at the old offset. A new inode leaves it reading its own copy,
  # as pacman's rename does for upstream.
  if (( EUID == 0 )); then
    mkdir -p "$dest"
    cp -au --remove-destination "$UPSTREAM"/* "$dest/"
    _root_own_path "$dest"
  else
    sudo mkdir -p "$dest"
    sudo cp -au --remove-destination "$UPSTREAM"/* "$dest/"
    _root_own_path "$dest"
  fi
  as_root bash -c '. "$1"; omarchy_fedora_fix_arch_paths "$2"' _ "$SCRIPT_DIR/lib/arch-paths.sh" "$dest/default" \
    || warn "could not correct Arch paths in $dest/default"
  install_omarchy_go_cores "$dest"
  log "Omarchy tree installed to $dest"
  log "NOTE: the 44 first-party packages (aether, cliamp, disktree-bin," \
       "fantasi, flowtunes, gliff, herdr, hype, hyprland-preview-share-picker," \
       "maplemono-nf-cn-basic, monologue, omacalc, omacut, omapresent, omaview," \
       "omarchy-boot-secure, omarchy-dictation, omarchy-folio," \
       "omarchy-hyprland-titlebars, omarchy-local-ai, omarchy-screensaver, omarchy-speedtest," \
       "omarchy-splashd," \
       "omarchy-themes-backgrounds, omarchy-themes-intros, omarchy-themes-loops, omarchy-tiny-background," \
       "omarchy-tiny-launcher, omarchy-tiny-status, omarchy-voice, omarchy-voice-commands," \
       "omawrite, omasnap, owe, owe-lockfeed, omarchy-pi-coding-agent, plain," \
       "playwright-cli, qtengine," \
       "signed," \
       "ssh-tpm-agent, superwhisper-bin, try, ttfx) are packaged" \
       "under fedora/rpm and installed from the whelanh/omarchy COPR (see" \
       "fedora/rpm/copr/README.md). cards and checkmate are retired: upstream" \
       "moved those games into Game Vibes as web pages (64c0b627c), so their" \
       "RPMs are no longer built and omarchy update removes them if present." \
       "omarchy-emacs, openai-codex-desktop, voxtype-bin and the coding agents" \
       "(antigravity-cli, claude-code, openai-codex, opencode) are also published there for on-demand install from the" \
       "menu. The retired elsewhen, openai-codex-bin and tensaku RPMs are no" \
       "longer installed (upstream moved Elsewhen in-tree, the Codex CLI to" \
       "mise, and screenshots to omasnap)."
}

# Install the upstream user systemd units (bt-agent, sleep-lock, crash-watch,
# fcitx5, migrate-notify, recover-internal-monitor, speaker-tuning,
# tailscale-receive, and the app.slice.d oomd drop-in) into /usr/lib/systemd/user/,
# mirroring upstream's omarchy-settings PKGBUILD. On a fresh install these units
# are absent, so omarchy-provision-first-run's "enable user systemd units" step
# fails on every login, never writes the first-run done marker, and re-shows the
# "Learn Keybindings" / "Update System" toasts on every boot.
install_omarchy_user_units() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local src="$UPSTREAM/default/systemd/user"
  [ -d "$src" ] || { warn "no user units dir at $src; skipping"; return 0; }

  log "== Installing Omarchy user systemd units =="
  copy_system_tree "$src" /usr/lib/systemd/user
}

# Install the login-manager session entry so the greeter (SDDM on the Fedora
# Sway/companion spins) offers "Omarchy (Hyprland uwsm)" alongside the stock
# Hyprland sessions. Also install the uwsm env that sources the env-bootstrap
# into the session, since uwsm does not read /etc/profile.d.
install_omarchy_session() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local ws_src="$UPSTREAM/default/wayland-sessions/omarchy.desktop"
  local uwsm_env_src="$UPSTREAM/default/uwsm/env.d"
  if [ -f "$ws_src" ]; then
    log "== Installing Omarchy login session =="
    copy_system_file "$ws_src" /usr/share/wayland-sessions/omarchy.desktop
  else
    warn "no session desktop entry at $ws_src; Omarchy won't appear at the greeter"
  fi
  if [ -d "$uwsm_env_src" ]; then
    copy_system_tree "$uwsm_env_src" /usr/share/uwsm/env.d
  else
    warn "no uwsm env dir at $uwsm_env_src"
  fi
}

# Wire up SDDM's Omarchy greeter for the opt-in session chooser. Upstream used
# to ship these files itself and install them to /etc and /usr/share/sddm, then
# removed SDDM entirely when it moved to greetd (d0190471d), so the port keeps
# its own copy under fedora/sddm and prefers it here (falling back to upstream
# for an older tree):
#   - sddm.conf.d/{10-theme,10-wayland}.conf select the Omarchy theme and point
#     SDDM's Wayland greeter at start-hyprland.
#   - hyprland.lua is the minimal compositor config 10-wayland.conf references;
#     without it the greeter compositor fails to start.
install_omarchy_sddm_config() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  [ "$(selected_display_manager)" = sddm.service ] || {
    log "SDDM config: skipped (greetd is the login screen)"
    return 0
  }
  local conf_src="$OMARCHY_ROOT/fedora/sddm/sddm.conf.d"
  [ -d "$conf_src" ] || conf_src="$UPSTREAM/etc/sddm.conf.d"
  local lua_src="$OMARCHY_ROOT/fedora/sddm/hyprland.lua"
  [ -f "$lua_src" ] || lua_src="$UPSTREAM/default/sddm/hyprland.lua"

  if [ -d "$conf_src" ]; then
    log "== Installing SDDM theme/Wayland config =="
    copy_system_tree "$conf_src" /etc/sddm.conf.d
  else
    warn "no SDDM config at $conf_src; greeter keeps its distro default theme"
  fi

  if [ -f "$lua_src" ]; then
    copy_system_file "$lua_src" /usr/share/sddm/hyprland.lua
  else
    warn "no SDDM Hyprland config at $lua_src; the Wayland greeter compositor will fail to start"
  fi
}

# Publish the Omarchy SDDM theme assets (Main.qml, logo, lock/entry PNGs) into
# /usr/share/sddm/themes/omarchy/ from the port's vendored copy of the last
# upstream theme (upstream removed it with SDDM in d0190471d). The session
# chooser symlinks this artwork, so the greeter is themed on first boot; there
# is no runtime recolouring any more, as upstream's refresh-sddm went with SDDM.
install_omarchy_sddm_theme() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  [ "$(selected_display_manager)" = sddm.service ] || {
    log "SDDM theme: skipped (greetd is the login screen)"
    return 0
  }
  local theme_src="$OMARCHY_ROOT/fedora/sddm/omarchy"
  [ -d "$theme_src" ] || theme_src="$UPSTREAM/default/sddm/omarchy"
  [ -d "$theme_src" ] || { warn "no SDDM theme assets at $theme_src; greeter keeps its default theme"; return 0; }

  log "== Installing SDDM Omarchy theme assets =="
  copy_system_tree "$theme_src" /usr/share/sddm/themes/omarchy
}

# Opt-in omarchy-plus greeter: stock Omarchy look + session/username choice.
# See fedora/sddm-omarchy-plus/README.md. The stock omarchy theme is never
# modified: this installs alongside it as themes/omarchy-plus (owned QML +
# metadata, artwork symlinked so plymouth-set recolors track) and selects it
# with a zz- drop-in that sorts after 10-theme.conf/99-omarchy-login.conf.
# Without the flag (default) the drop-in is removed, reverting to pure stock.
# A marker in /var/lib/omarchy-fedora/session-chooser makes update mode
# re-assert the last-installed state when no explicit flag is passed.
install_omarchy_sddm_chooser() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local want="$SESSION_CHOOSER"
  if [ "$SESSION_CHOOSER_EXPLICIT" = 0 ] && [ "$UPDATE_MODE" = 1 ]; then
    [ -f /var/lib/omarchy-fedora/session-chooser ] && want=1 || want=0
  fi
  local plus_src="$OMARCHY_ROOT/fedora/sddm-omarchy-plus"
  local plus_dir=/usr/share/sddm/themes/omarchy-plus
  local stock_dir=/usr/share/sddm/themes/omarchy
  local dropin=/etc/sddm.conf.d/zz-omarchy-plus.conf
  local marker=/var/lib/omarchy-fedora/session-chooser
  local art
  if [ "$want" = 1 ]; then
    [ -d "$plus_src" ] || { warn "no omarchy-plus source at $plus_src; keeping stock greeter"; return 0; }
    [ -d "$stock_dir" ] || { warn "stock omarchy SDDM theme missing; install it first (install_omarchy_sddm_theme)"; return 0; }
    log "== Installing omarchy-plus SDDM greeter (opt-in session chooser) =="
    if (( EUID == 0 )); then
      mkdir -p "$plus_dir"
      cp -a --no-preserve=ownership,context "$plus_src/Main.qml" "$plus_src/metadata.desktop" "$plus_src/theme.conf" "$plus_dir"/
      for art in logo.png lock.png lock-failed.png entry.png entry-failed.png bullet.png; do
        ln -sfn "$stock_dir/$art" "$plus_dir/$art"
      done
      _root_own_path "$plus_dir"
      printf '[Theme]\nCurrent=omarchy-plus\n' > "$dropin"
      _root_own_path "$dropin"
      mkdir -p /var/lib/omarchy-fedora
      printf 'plus\n' > "$marker"
      _root_own_path "$marker"
      _restorecon_path "$plus_dir"
      _restorecon_path "$dropin"
      _restorecon_path "$marker"
    else
      sudo mkdir -p "$plus_dir"
      sudo cp -a --no-preserve=ownership,context "$plus_src/Main.qml" "$plus_src/metadata.desktop" "$plus_src/theme.conf" "$plus_dir"/
      for art in logo.png lock.png lock-failed.png entry.png entry-failed.png bullet.png; do
        sudo ln -sfn "$stock_dir/$art" "$plus_dir/$art"
      done
      _root_own_path "$plus_dir"
      printf '[Theme]\nCurrent=omarchy-plus\n' | sudo tee "$dropin" >/dev/null
      _root_own_path "$dropin"
      sudo mkdir -p /var/lib/omarchy-fedora
      printf 'plus\n' | sudo tee "$marker" >/dev/null
      _root_own_path "$marker"
      _restorecon_path "$plus_dir"
      _restorecon_path "$dropin"
      _restorecon_path "$marker"
    fi
  else
    if (( EUID == 0 )); then
      rm -f "$dropin" "$marker"
    else
      sudo rm -f "$dropin" "$marker"
    fi
  fi
}

# Set up upstream's greetd login screen: the Quickshell greeter under Hyprland,
# plus the session PAM service greetd names. Only used when SDDM is not selected
# (the omarchy-plus session chooser keeps SDDM). Fedora's greetd package ships a
# text `agreety` config and the `greetd` user, so point the config at that user
# and give it the device groups a graphical greeter needs.
install_greetd_login() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  [ "$(selected_display_manager)" = greetd.service ] || {
    log "greetd: not selected (the session chooser keeps SDDM)"
    return 0
  }
  # Only configure the Omarchy greeter when this run put greetd in charge.
  # --keep-display-manager with greetd already running means someone else's
  # greeter and config: overwriting it is exactly what keeping it should avoid.
  # The no-manager fallback set TAKEOVER_DM, so a machine that had no display
  # manager still gets the Omarchy login screen.
  if [ "$TAKEOVER_DM" != greetd.service ]; then
    log "greetd: skipped (keeping ${KEPT_DM:-the current display manager})"
    return 0
  fi

  local pam_src="$UPSTREAM/etc/pam.d/omarchy-login"
  local syslogin=/usr/share/omarchy/bin/omarchy-system-login
  local cfg=/etc/greetd/config.toml
  local user
  user="$(resolve_target_user)"

  getent passwd greetd >/dev/null 2>&1 \
    || { warn "greetd user missing (install greetd); skipping the login screen"; return 0; }
  [ -f "$syslogin" ] \
    || { warn "no omarchy-system-login at $syslogin; skipping the login screen"; return 0; }

  log "== Configuring greetd + the Omarchy login screen =="

  # The session service greetd reads from [general]: it sets the session type
  # and desktop before pam_systemd records them.
  if [ -f "$pam_src" ]; then
    as_root install -Dm644 "$pam_src" /etc/pam.d/omarchy-login
  else
    warn "no omarchy-login PAM service at $pam_src; greetd will use its default"
  fi

  # A graphical greeter needs the seat's devices; Fedora's greetd user starts
  # in its own group only.
  local grp
  for grp in video render input; do
    getent group "$grp" >/dev/null 2>&1 || continue
    as_root usermod -aG "$grp" greetd 2>/dev/null \
      || warn "could not add greetd to the $grp group"
  done

  as_root mkdir -p /etc/greetd
  if [ -f "$cfg" ] && grep -q 'omarchy/default/splash/greeter' "$cfg"; then
    log "  greetd already points at the Omarchy greeter"
  elif systemctl is-enabled --quiet sddm.service 2>/dev/null || [ -f /var/lib/sddm/state.conf ]; then
    as_root bash "$syslogin" --from-sddm \
      || { warn "omarchy-system-login failed; greetd keeps its default greeter"; return 0; }
  elif [ -n "$user" ]; then
    as_root bash "$syslogin" "$user" \
      || { warn "omarchy-system-login failed; greetd keeps its default greeter"; return 0; }
  else
    as_root bash "$syslogin" --reset \
      || { warn "omarchy-system-login failed; greetd keeps its default greeter"; return 0; }
  fi

  # Upstream's config names a `greeter` account; Fedora ships `greetd`.
  if grep -q '^user = "greeter"$' "$cfg" 2>/dev/null; then
    as_root sed -i 's/^user = "greeter"$/user = "greetd"/' "$cfg"
  fi
  as_root chmod 0644 "$cfg"

  _systemctl_enable --force greetd.service || warn "could not enable greetd.service"
  _systemctl_disable sddm.service 2>/dev/null || true
  log "  the Omarchy login screen will show on the next boot"
}

# Seed SDDM's session memory so the first login lands in Omarchy. SDDM
# preselects the session and user from /var/lib/sddm/state.conf ([Last]), and
# upstream's Omarchy greeter theme (default/sddm/omarchy/Main.qml) has no
# session or user picker of its own -- it reads the username straight from that
# file and logs into sessionModel.lastIndex, which SDDM derives from the same
# [Last] Session record. On a machine converted from another desktop, [Last]
# still names the previous session (Sway/GNOME), so the first Omarchy login
# silently drops back into it; with no state file at all the password field has
# no account to authenticate. Write [Last] with the Omarchy session and the
# target user so the very first login opens Omarchy. Mirrors upstream
# omarchy-provision-owner's configure_login, minus its one-shot autologin (the
# Fedora port has no first-boot wizard to justify skipping the password).
configure_sddm_login() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  [ "$(selected_display_manager)" = sddm.service ] || return 0

  local user
  user="$(resolve_target_user)"
  [ -n "$user" ] || { warn "no user found; not setting the SDDM default session"; return 0; }
  id "$user" >/dev/null 2>&1 || { warn "user $user does not exist; not setting the SDDM default session"; return 0; }

  log "== Defaulting SDDM to the Omarchy session (user $user) =="
  local state_dir=/var/lib/sddm
  local state_conf="$state_dir/state.conf"
  local owner=root:root
  getent passwd sddm >/dev/null 2>&1 && owner=sddm:sddm

  if (( EUID == 0 )); then
    mkdir -p "$state_dir"
    printf '[Last]\nSession=omarchy.desktop\nUser=%s\n' "$user" > "$state_conf"
    chown "$owner" "$state_dir" "$state_conf"
    chmod 0750 "$state_dir"
    chmod 0644 "$state_conf"
  else
    sudo mkdir -p "$state_dir"
    printf '[Last]\nSession=omarchy.desktop\nUser=%s\n' "$user" | sudo tee "$state_conf" >/dev/null
    sudo chown "$owner" "$state_dir" "$state_conf"
    sudo chmod 0750 "$state_dir"
    sudo chmod 0644 "$state_conf"
  fi
}

# Import omarchy-* commands onto PATH, mirroring the upstream architecture's
# package map: bin/omarchy + bin/omarchy-* -> /usr/bin/omarchy* (with symlinks
# kept under /usr/share/omarchy/bin). This is what makes `omarchy`, `omarchy
# plugin`, `omarchy theme`, etc. callable on Fedora. The main `omarchy`
# dispatcher has no hyphen, so it must be linked explicitly alongside the
# `omarchy-*` subcommands (upstream's env-bootstrap expects /usr/bin/omarchy on
# production installs and does not add /usr/share/omarchy/bin to PATH).
install_omarchy_bin() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local tree=/usr/share/omarchy/bin
  [ -d "$tree" ] || { warn "no bin dir at $tree; skipping CLI wiring"; return 0; }

  log "== Wiring omarchy + omarchy-* commands onto PATH =="
  local cmd
  for cmd in "$tree/omarchy" "$tree"/omarchy-*; do
    [ -e "$cmd" ] || continue
    local base
    base="$(basename "$cmd")"
    # Replace any pre-existing symlink, never a real file.
    if [ -L "/usr/bin/$base" ]; then
      if (( EUID == 0 )); then rm -f "/usr/bin/$base"; else sudo rm -f "/usr/bin/$base"; fi
    fi
    if [ ! -e "/usr/bin/$base" ]; then
      if (( EUID == 0 )); then ln -s "$cmd" "/usr/bin/$base"; else sudo ln -s "$cmd" "/usr/bin/$base"; fi
    fi
  done
}

# Upstream's install/config/all.sh runs omarchy-apply-lock, which writes the
# PAM services the Quickshell lock screen authenticates against
# (/etc/pam.d/omarchy-lock-password, and omarchy-lock-fingerprint when a
# fingerprint is enrolled). The Fedora installer otherwise never creates them,
# so the lock screen's password flow is disabled ("missing-pam") until the user
# runs `sudo omarchy-apply-lock` by hand. Run it here (as root) so a fresh
# install locks correctly out of the box. Must come after install_omarchy_bin
# so the omarchy-apply-lock symlink is on PATH.
install_omarchy_lock_pam() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  command -v omarchy-apply-lock >/dev/null 2>&1 \
    || { warn "omarchy-apply-lock not on PATH; skipping lock-screen PAM"; return 0; }

  log "== Configuring lock screen authentication (PAM) =="
  local lock_user
  lock_user="$(resolve_target_user)"
  if (( EUID == 0 )); then
    OMARCHY_PATH=/usr/share/omarchy OMARCHY_INSTALL_USER="$lock_user" omarchy-apply-lock
  else
    sudo OMARCHY_PATH=/usr/share/omarchy OMARCHY_INSTALL_USER="$lock_user" omarchy-apply-lock
  fi
}

# Fedora's uwsm (nett00n/hyprland COPR) ships only the `uwsm app` subcommand,
# not the legacy `uwsm-app` entry point that Omarchy's scripts (o.launch,
# omarchy-launch-terminal, AppLibrary, webapps/tuis) all call. Install a
# system-wide compat shim so `uwsm-app -- <cmd>` works as upstream expects.
install_uwsm_app_shim() {
  local dest=/usr/bin/uwsm-app
  if [ -e "$dest" ]; then
    log "== uwsm-app already present at $dest; skipping shim =="
    return 0
  fi
  command -v /usr/bin/uwsm >/dev/null 2>&1 || { warn "uwsm not found; skipping uwsm-app shim"; return 0; }

  log "== Installing $dest (uwsm-app -> uwsm app) =="
  if (( EUID == 0 )); then
    cat > "$dest" <<'EOF'
#!/bin/sh
# Compat shim: Omarchy calls `uwsm-app -- <cmd>`; Fedora's uwsm ships the
# equivalent as the `uwsm app` subcommand.
exec /usr/bin/uwsm app "$@"
EOF
    chmod +x "$dest"
  else
    sudo tee "$dest" >/dev/null <<'EOF'
#!/bin/sh
# Compat shim: Omarchy calls `uwsm-app -- <cmd>`; Fedora's uwsm ships the
# equivalent as the `uwsm app` subcommand.
exec /usr/bin/uwsm app "$@"
EOF
    sudo chmod +x "$dest"
  fi
}

# Fedora renames Chromium vs what upstream Omarchy hardcodes:
#   - binary        Arch `chromium`       vs Fedora `chromium-browser`
#   - desktop entry Arch `chromium.desktop` vs Fedora `chromium-browser.desktop`
# Omarchy's `omarchy-launch-webapp` (SUPER+SHIFT+A webapps) falls back to
# `chromium.desktop`, and `omarchy-default-browser` uses `chromium.desktop` +
# `command="chromium"`. Rather than patch Omarchy code, present what it expects
# via a compat shim (same philosophy as the uwsm-app shim):
#   - a NoDisplay chromium.desktop stub (hidden from app menus, but resolvable
#     by omarchy-launch-webapp / omarchy-default-browser and usable as the
#     xdg default handler)
#   - a chromium -> chromium-browser binary link
# Never overwrite a real file; idempotent.
install_omarchy_chromium_compat() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  log "== Aligning chromium naming with upstream Omarchy (compat shim) =="

  local -a made=()
  # desktop entry stub: hidden from menus (NoDisplay) but a valid browser handler
  if [ -f /usr/share/applications/chromium-browser.desktop ] \
     && [ ! -e /usr/share/applications/chromium.desktop ]; then
    if (( EUID == 0 )); then
      cat > /usr/share/applications/chromium.desktop <<'EOF'
[Desktop Entry]
Type=Application
Name=Chromium
GenericName=Web Browser
Comment=Omarchy compatibility alias for Fedora's chromium-browser
Exec=/usr/bin/chromium-browser %U
Terminal=false
NoDisplay=true
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;
Categories=Network;WebBrowser;
EOF
    else
      sudo tee /usr/share/applications/chromium.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=Chromium
GenericName=Web Browser
Comment=Omarchy compatibility alias for Fedora's chromium-browser
Exec=/usr/bin/chromium-browser %U
Terminal=false
NoDisplay=true
MimeType=text/html;text/xml;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;
Categories=Network;WebBrowser;
EOF
    fi
    made+=(chromium.desktop)
  fi
  # binary: /usr/bin/chromium -> chromium-browser
  if command -v chromium-browser >/dev/null 2>&1 && [ ! -e /usr/bin/chromium ]; then
    if (( EUID == 0 )); then ln -s chromium-browser /usr/bin/chromium
    else sudo ln -s chromium-browser /usr/bin/chromium; fi
    made+=(/usr/bin/chromium)
  fi

  if [ "${#made[@]}" -gt 0 ]; then
    log "  added chromium compat shim: ${made[*]}"
  else
    log "  no chromium compat shim needed (already present)"
  fi
}


# `omarchy update` runs upstream's own bin/omarchy-update: its screens,
# logging, snapshot, migrations, mise and restart steps. Only the steps that
# drive pacman are replaced, by the Fedora overlay (fedora/overlay/, see its
# README): whole-file overrides for the Arch-only steps, and targeted rewrites
# of omarchy-update and omarchy-update-restart generated from upstream's
# files. Each file is written next to its target and renamed into place, so a
# running omarchy-update keeps reading the copy it started with. Runs after
# install_omarchy_tree, which would otherwise put upstream's copies back.
install_omarchy_update_overlay() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local tree=/usr/share/omarchy/bin
  [ -d "$tree" ] || { warn "no bin dir at $tree; skipping the update overlay"; return 0; }

  log "== Installing the Fedora update overlay for upstream omarchy-update =="
  local stage f name
  stage="$(mktemp -d)"
  python3 "$OMARCHY_ROOT/fedora/scripts/lib/overlay.py" build --root "$OMARCHY_ROOT" --out "$stage" \
    || warn "an overlay rewrite no longer matches upstream; upstream's copy of that script stays installed (see fedora/overlay/README.md)"
  for f in "$stage"/*; do
    [ -f "$f" ] || continue
    name="$(basename "$f")"
    as_root install -m 0755 -o root -g root "$f" "$tree/.$name.fedora-new" \
      && as_root mv -f "$tree/.$name.fedora-new" "$tree/$name" \
      || warn "could not install the Fedora $name"
  done
  rm -rf "$stage"
}

# Upstream's bin/omarchy-pkg-* family (add, drop, missing, present, install,
# remove, aur-*) is a pacman/yay wrapper and fails on Fedora with "pacman:
# command not found". These commands are called by nearly every `omarchy
# install service|app|game|browser ...` flow (including the Tailscale service
# installer) and by the menu guards (`omarchy-pkg-present tailscale`). Replace
# the vendored copies with thin dnf/rpm wrappers that source
# fedora/scripts/lib/pkg.sh (same philosophy as the omarchy-update shim). The
# wrappers preserve the # omarchy:* metadata so the `omarchy` dispatcher still
# recognises the commands. The checkout path is embedded at install time;
# re-run install.sh if you move the checkout.
install_omarchy_pkg_shims() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  local tree=/usr/share/omarchy/bin
  [ -d "$tree" ] || { warn "no bin dir at $tree; skipping pkg shims"; return 0; }
  local pkg_lib="$OMARCHY_ROOT/fedora/scripts/lib/pkg.sh"
  [ -f "$pkg_lib" ] || { warn "no $pkg_lib; skipping pkg shims"; return 0; }

  log "== Installing omarchy-pkg-* shims (dnf/rpm backend) =="
  # shellcheck source=lib/generate.sh
  . "$OMARCHY_ROOT/fedora/scripts/lib/generate.sh"
  local stage f
  stage="$(mktemp -d)"
  omarchy_fedora_generate_pkg_shims "$stage" "$pkg_lib"
  for f in "$stage"/*; do
    [ -f "$f" ] || continue
    cmp -s "$f" "$tree/${f##*/}" && continue
    as_root install -m 0755 -o root -g root "$f" "$tree/${f##*/}"
  done
  rm -rf "$stage"
}

# Upstream's `version` file is stale (it reads 4.0.0.alpha even on the v4.0.2
# release tag), so derive the real version from the git refs: the latest v* tag
# plus the current quattro HEAD short sha. Written to /usr/share/omarchy/version
# so validate_install / omarchy update report a meaningful version.
install_omarchy_version() {
  [ "$COPY_OMARCHY" = 1 ] || return 0
  [ -d /usr/share/omarchy ] || return 0
  command -v git >/dev/null 2>&1 || return 0

  local sha tag ver
  sha="$(git ls-remote https://github.com/omacom/omarchy.git refs/heads/quattro 2>/dev/null | awk '{print $1}')"
  tag="$(git ls-remote --tags --refs https://github.com/omacom/omarchy.git 'v*' 2>/dev/null \
         | awk '{print $2}' | sed 's#refs/tags/##' | sort -V | tail -1)"
  if [ -n "$sha" ]; then
    ver="${tag:-quattro}-${sha:0:10}"
  elif [ -n "$tag" ]; then
    ver="$tag"
  else
    warn "could not resolve the Omarchy version; leaving the existing version file"
    return 0
  fi

  log "== Omarchy userspace version: $ver =="
  if (( EUID == 0 )); then
    printf '%s\n' "$ver" > /usr/share/omarchy/version
  else
    printf '%s\n' "$ver" | sudo tee /usr/share/omarchy/version >/dev/null
  fi
}

# Omarchy draws its bar/menu glyphs with whatever `monospace` resolves to
# (aliased to JetBrainsMono Nerd Font) plus a small bundled icon font (family
# "omarchy") for brand marks -- the logo, agent/app glyphs -- that Nerd Fonts
# doesn't carry, referenced by menu entries as "iconFont":"omarchy". Upstream
# ships the fontconfig alias and both fonts via pacman packages
# (omarchy-settings owns the icon font); Fedora has neither, so icon-family
# widgets -- including the bar's top-left Omarchy logo button -- render blank
# without this. Enable the alias and install whichever font is missing.
install_omarchy_fonts() {
  [ "$COPY_OMARCHY" = 1 ] || return 0

  local conf_src=/usr/share/omarchy/default/fontconfig/conf.avail/50-omarchy.conf
  if [ -f "$conf_src" ]; then
    log "== Enabling /etc/fonts/conf.d/50-omarchy.conf =="
    if (( EUID == 0 )); then
      ln -sf "$conf_src" /etc/fonts/conf.d/50-omarchy.conf
    else
      sudo ln -sf "$conf_src" /etc/fonts/conf.d/50-omarchy.conf
    fi
  else
    warn "no fontconfig alias shipped at $conf_src"
  fi

  local need_cache=0

  if fc-list : family 2>/dev/null | tr ',' '\n' | grep -Fx 'JetBrainsMono Nerd Font' >/dev/null; then
    log "== JetBrainsMono Nerd Font already present =="
  elif ! command -v curl >/dev/null 2>&1; then
    warn "curl not found; skipping Nerd Font install"
  elif ! command -v unzip >/dev/null 2>&1; then
    warn "unzip not found; skipping Nerd Font install"
  else
    # Fedora has no Nerd Font package; fetch the TTF set upstream uses.
    local tmp dest
    tmp="$(mktemp -d)"
    dest=/usr/share/fonts/jetbrainsmono-nerd
    if curl -fsSLo "$tmp/JetBrainsMono.zip" \
        https://github.com/ryanoasis/nerd-fonts/releases/download/v3.3.0/JetBrainsMono.zip; then
      if (( EUID == 0 )); then
        mkdir -p "$dest"
        unzip -q -o "$tmp/JetBrainsMono.zip" -d "$tmp/out" 2>/dev/null || true
        install -m 0644 "$tmp"/out/*.ttf "$dest/"
      else
        sudo mkdir -p "$dest"
        unzip -q -o "$tmp/JetBrainsMono.zip" -d "$tmp/out" 2>/dev/null || true
        sudo install -m 0644 "$tmp"/out/*.ttf "$dest/"
      fi
      need_cache=1
    else
      warn "failed to download JetBrainsMono Nerd Font"
    fi
    rm -rf "$tmp"
  fi

  # The icon font is already vendored in the Omarchy tree (no download needed).
  local icon_src=/usr/share/omarchy/default/fonts/omarchy/omarchy.ttf
  local icon_dest=/usr/share/fonts/omarchy/omarchy.ttf
  if [ ! -f "$icon_src" ]; then
    warn "no Omarchy icon font shipped at $icon_src"
  elif [ -f "$icon_dest" ] && cmp -s "$icon_src" "$icon_dest"; then
    log "== Omarchy icon font already installed =="
  else
    log "== Installing Omarchy icon font =="
    if (( EUID == 0 )); then
      mkdir -p /usr/share/fonts/omarchy
      install -m 0644 "$icon_src" "$icon_dest"
    else
      sudo mkdir -p /usr/share/fonts/omarchy
      sudo install -m 0644 "$icon_src" "$icon_dest"
    fi
    need_cache=1
  fi

  (( need_cache )) && { fc-cache -f >/dev/null 2>&1 || true; }

  fc-list : family 2>/dev/null | tr ',' '\n' | grep -Fx 'JetBrainsMono Nerd Font' >/dev/null \
    || warn "fontconfig still not resolving JetBrainsMono Nerd Font"
  fc-list : family 2>/dev/null | tr ',' '\n' | grep -Fx 'omarchy' >/dev/null \
    || warn "fontconfig still not resolving the Omarchy icon font"

  # Arch's ttf-jetbrains-mono-nerd owns /usr/share/fonts/TTF/, and Omarchy's Tiny
  # tools (launcher, status bar) draw with FreeType from that exact path:
  # /usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf. Fedora has no such
  # package and the Nerd Fonts release above lands in
  # /usr/share/fonts/jetbrainsmono-nerd, so link the path they open rather than
  # patching each tool.
  local nerd_regular=/usr/share/fonts/jetbrainsmono-nerd/JetBrainsMonoNerdFont-Regular.ttf
  local arch_nerd=/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf
  if [ ! -f "$nerd_regular" ]; then
    # fc-match answers with whatever fontconfig prefers, which can be another
    # family; list the family's own files and take the canonical Regular.
    nerd_regular="$(fc-list -f '%{file}\n' 'JetBrainsMono Nerd Font' 2>/dev/null \
      | grep -m1 '/JetBrainsMonoNerdFont-Regular\.ttf$' || true)"
  fi
  if [ -n "$nerd_regular" ] && [ -f "$nerd_regular" ] \
     && { [ ! -e "$arch_nerd" ] || [ -L "$arch_nerd" ]; }; then
    if (( EUID == 0 )); then
      mkdir -p "${arch_nerd%/*}"
      ln -sfn "$nerd_regular" "$arch_nerd"
    else
      sudo mkdir -p "${arch_nerd%/*}"
      sudo ln -sfn "$nerd_regular" "$arch_nerd"
    fi
    log "== Linked Arch's Nerd Font path for FreeType tools =="
  fi
}

# Omarchy's Plymouth theme: the wordmark, its themed unlock prompt and the
# shutdown icon, in place of Fedora's stock bgrt spinner. The theme's
# ModuleName is script, so plymouth-plugin-script is part of the base set;
# selecting it only writes /etc/plymouth/plymouthd.conf, and the initramfs
# rebuild at the end of the install carries it into the image.
install_omarchy_plymouth_theme() {
  [ "$COPY_OMARCHY" = 1 ] || return 0

  local src="$UPSTREAM/default/plymouth"
  local dest=/usr/share/plymouth/themes/omarchy
  if [ ! -f "$src/omarchy.plymouth" ]; then
    warn "no Omarchy Plymouth theme at $src; keeping Fedora's"
    return 0
  fi

  if [ -d "$dest" ] && diff -qr "$src" "$dest" >/dev/null 2>&1; then
    log "== Omarchy Plymouth theme already installed =="
  else
    log "== Installing the Omarchy Plymouth theme =="
    copy_system_tree "$src" "$dest"
    PLYMOUTH_THEME_CHANGED=1
  fi

  if ! command -v plymouth-set-default-theme >/dev/null 2>&1; then
    warn "plymouth-set-default-theme missing; the theme will not be selected"
    return 0
  fi
  local current
  current="$(plymouth-set-default-theme 2>/dev/null || true)"
  if [ "$current" != omarchy ]; then
    if (( EUID == 0 )); then
      plymouth-set-default-theme omarchy \
        || { warn "could not select the Omarchy Plymouth theme"; return 0; }
    else
      sudo plymouth-set-default-theme omarchy \
        || { warn "could not select the Omarchy Plymouth theme"; return 0; }
    fi
    PLYMOUTH_THEME_CHANGED=1
  fi
}

# The KMS modules to modprobe early, one per line, from the display devices
# under $1 (a sysfs root; /sys in production). Per machine, so only the drivers
# of the GPUs present are forced and no other driver's firmware is pulled into
# the image. NVIDIA's proprietary stack is listed when it owns the display;
# nouveau only when it owns it, never both.
omarchy_kms_modules_for() {
  local root="${1:-/sys}" dev class vendor drv
  local -a modules=()
  for dev in "$root"/bus/pci/devices/*; do
    [ -d "$dev" ] || continue
    read -r class <"$dev/class" 2>/dev/null || continue
    case "$class" in 0x03*) ;; *) continue ;; esac
    drv=""
    [ -L "$dev/driver" ] && drv=$(basename "$(readlink "$dev/driver")")
    case "$drv" in
      i915|xe|amdgpu|radeon|nouveau|bochs|qxl|vmwgfx|vkms)
        modules+=("$drv")
        ;;
      nvidia)
        modules+=(nvidia nvidia_modeset nvidia_drm)
        ;;
      virtio-pci)
        modules+=(virtio_gpu)
        ;;
      *)
        # Either no driver is bound yet or a firmware framebuffer owns it:
        # choose by the vendor, and prefer the proprietary stack when installed.
        read -r vendor <"$dev/vendor" 2>/dev/null || vendor=""
        case "$vendor" in
          0x8086) modules+=(i915) ;;
          0x1002) modules+=(amdgpu) ;;
          0x1af4) modules+=(virtio_gpu) ;;
          0x10de)
            if rpm -q akmod-nvidia >/dev/null 2>&1 || rpm -q kmod-nvidia >/dev/null 2>&1; then
              modules+=(nvidia nvidia_modeset nvidia_drm)
            else
              modules+=(nouveau)
            fi
            ;;
        esac
        ;;
    esac
  done
  printf '%s\n' "${modules[@]}" | awk 'NF && !seen[$0]++' | sort -u
}

# Write the per-machine early-KMS drop-in. Re-detected on every install and
# update, so a GPU swap corrects itself; the file is only rewritten when the
# driver set changes, which is what triggers the initramfs rebuild.
# Let an integrated AMD or Intel GPU map all of RAM but 8 GiB, as upstream's
# installer does (install/hardware/gpu-memory.sh): upstream's
# omarchy-apply-gpu-memory decides, and the overlay's omarchy-boot-cmdline
# applies the kernel parameter with grubby. First install only; existing
# machines get it from fedora/migrations/1797161747-gpu-memory.sh. Runs after
# the overlay and the omarchy-* commands are in /usr/share/omarchy/bin.
# Upstream's per-machine hardware fixes (install/hardware/all.sh), as its
# installer runs them once: the leaves fedora/mappings/upstream-hardware.conf
# marks run or first-install. Each checks for its own hardware. They install
# packages through the omarchy-pkg-* shims, so this runs after those.
install_hardware() {
  local install=/usr/share/omarchy/install sudo_cmd=() user
  [ -f "$install/hardware/all.sh" ] || return 0
  user="$(resolve_target_user)"
  (( EUID == 0 )) || sudo_cmd=(sudo)
  log "== Hardware-specific fixes =="
  "${sudo_cmd[@]}" bash "$OMARCHY_ROOT/fedora/scripts/lib/upstream-hardware.sh" \
    apply --user "$user" --first-install "$install" \
    || warn "a hardware fix failed (above); rerun them with: sudo bash $OMARCHY_ROOT/fedora/scripts/lib/upstream-hardware.sh apply --user $user"
}

install_omarchy_kms_drivers() {
  local conf=/etc/dracut.conf.d/60-omarchy-kms.conf
  local -a modules=()
  mapfile -t modules < <(omarchy_kms_modules_for /sys)

  local body
  body='# Generated per machine by install.sh from the display devices present: the
# KMS drivers modprobed before udev, so the display comes up in its native mode
# before the root mounts. Re-detected on every install and update; do not edit.
#
# NVIDIA early KMS also needs nvidia_drm.modeset=1.'
  if (( ${#modules[@]} > 0 )); then
    body+=$'\n\n'"force_drivers+=\" ${modules[*]} \""
  else
    body+=$'\n\n'"# No display device found; nothing to force."
  fi

  if [ -f "$conf" ] && [ "$(cat "$conf")" = "$body" ]; then
    return 0
  fi
  log "== Writing per-machine early KMS (${modules[*]:-none}) =="
  if (( EUID == 0 )); then
    printf '%s\n' "$body" >"$conf"
    chmod 0644 "$conf"
    chown root:root "$conf"
  else
    printf '%s\n' "$body" | sudo tee "$conf" >/dev/null
    sudo chmod 0644 "$conf"
    sudo chown root:root "$conf"
  fi
  DRACUT_CHANGED=1

  if printf '%s\n' "${modules[@]}" | grep -qx nvidia_drm \
     && [ -r /sys/module/nvidia_drm/parameters/modeset ]; then
    case "$(cat /sys/module/nvidia_drm/parameters/modeset)" in
      Y|1) ;;
      *) warn "nvidia_drm.modeset is off; NVIDIA early KMS needs nvidia_drm.modeset=1" ;;
    esac
  fi
}

# Installed kernels, oldest first, and one's initramfs, in either place Fedora
# keeps it. $1 of the first and $2 of the second: another root, for the tests.
_boot_kernels() {
  local dir
  for dir in "${1:-}"/lib/modules/*/; do
    if [ -e "$dir/modules.dep" ]; then basename "$dir"; fi
  done | sort -V
}
_boot_initramfs() {
  local f
  for f in "${2:-}/boot/initramfs-$1.img" "${2:-}"/boot/*/"$1"/initrd; do
    [ -f "$f" ] && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}

# MB that /boot must have free to rebuild every initramfs at $1 MB each. dracut
# writes the new image beside the old one before replacing it, and each kernel
# keeps what its image grew by.
_boot_rebuild_needs() {
  local new="$1" root="${2:-}" need="$1" kernel file old
  while IFS= read -r kernel; do
    file="$(_boot_initramfs "$kernel" "$root")" || continue
    old=$(( ($(stat -c %s "$file") + 1048575) / 1048576 ))
    (( new > old )) && need=$(( need + new - old ))
  done < <(_boot_kernels "$root")
  printf '%s\n' "$need"
}

_boot_free_mb() { df -Pm /boot | awk 'NR == 2 { print $4 }'; }

# The size in MB of an initramfs with today's config, from building one outside
# /boot.
_boot_measure_initramfs() {
  local kernel="$1" dir size
  dir="$(as_root mktemp -d /var/tmp/omarchy-initramfs.XXXXXX)" || return 1
  as_root dracut --force "$dir/image" "$kernel" >/dev/null 2>&1 \
    && size="$(as_root stat -c %s "$dir/image")" || size=""
  as_root rm -rf "$dir"
  [ -n "$size" ] && printf '%s\n' "$(( (size + 1048575) / 1048576 ))"
}

# A dracut config or Plymouth theme change should apply on the next boot, not at
# the next kernel upgrade: rebuild every installed kernel's initramfs, and only
# when one of those steps actually changed something, or an earlier rebuild did
# not finish. The early KMS drivers make the images larger (upstream loads
# NVIDIA's early too), and Fedora's /boot is a partition of its own, so check
# that they fit before starting rather than fill it halfway through.
regenerate_initramfs_if_needed() {
  [ "$DRACUT_CHANGED" = 1 ] || [ "$PLYMOUTH_THEME_CHANGED" = 1 ] || [ -e "$INITRAMFS_PENDING" ] || return 0
  if ! command -v dracut >/dev/null 2>&1; then
    warn "dracut missing; not rebuilding the initramfs"
    return 0
  fi
  as_root mkdir -p "${INITRAMFS_PENDING%/*}" && as_root touch "$INITRAMFS_PENDING"

  local free need kernel size=""
  free="$(_boot_free_mb)"
  kernel="$(_boot_kernels | tail -n 1)"
  # With 1 GB free, Fedora's three kernels fit whatever the size.
  if [ -n "$kernel" ] && [ "${free:-0}" -lt 1024 ]; then
    log "Checking that the new initramfs images fit in /boot (${free} MB free)"
    size="$(_boot_measure_initramfs "$kernel")" || size=""
  fi
  if [ -n "$size" ]; then
    need="$(_boot_rebuild_needs "$size")"
    if [ "$free" -lt "$need" ]; then
      boot_warning "/boot is too full: rebuilding the boot images needs ${need} MB and ${free} MB is free.
The old images are unchanged and still boot, but without Omarchy's boot splash
and early graphics. The next kernel update may not fit either."
      return 0
    fi
  fi

  log "== Rebuilding the initramfs (dracut) =="
  if as_root dracut --regenerate-all --force; then
    as_root rm -f "$INITRAMFS_PENDING"
  else
    boot_warning "Rebuilding the boot images failed, with $(_boot_free_mb) MB free in /boot.
To see why, run: sudo dracut --regenerate-all --force
Images it did not replace are unchanged and still boot."
  fi
}

boot_warning() {
  BOOT_WARNING="$1
To make room, see \"/boot is full\" in TROUBLESHOOTING.md
(https://github.com/whelanh/omarchy-fedora/blob/main/TROUBLESHOOTING.md).
'omarchy update' tries again."
  printf '%s\n' "$BOOT_WARNING" | as_root tee "$INITRAMFS_PENDING" >/dev/null
}

# ---------------------------------------------------------------------------
# Phase F - User configuration
# ---------------------------------------------------------------------------

configure_user() {
  local user
  user="$(resolve_target_user)"
  [ -n "$user" ] || { warn "no user to configure; skipping user files"; return 0; }
  id "$user" >/dev/null 2>&1 || { warn "user $user does not exist"; return 0; }
  local home
  home="$(getent passwd "$user" | cut -d: -f6)"

  log "== Configuring user files for $user =="
  local hd="$OMARCHY_ROOT/fedora/files/home"
  local as_user
  if (( EUID == 0 )); then as_user="runuser -u $user --"; else as_user="sudo -u $user"; fi
  if [ -d "$hd" ]; then
    $as_user cp -a -n "$hd"/. "$home/" 2>/dev/null || true
  fi

  # Seed the Omarchy user configs (~/.config) from the vendored upstream
  # config/ tree: hypr/hyprland.lua is what Hyprland 0.55+ loads by default
  # and it bootstraps the whole Omarchy desktop (binds, autostart, shell).
  # Without this seed the session entry would boot stock Hyprland instead.
  #
  # -n (--no-clobber) means we only place files the user does not already have,
  # so `omarchy update` (which re-runs `install.sh --update`) never overwrites
  # user edits such as the bar layout in ~/.config/omarchy/shell.json. This
  # mirrors upstream, where existing users resync individual files explicitly
  # via `omarchy refresh <config>` rather than having ~/.config clobbered.
  # New files shipped upstream still land on the user's system, and future
  # users get a full copy via /etc/skel below.
  local cfg_src="$UPSTREAM/config"
  local input_lua_seeded=0
  [ -e "$home/.config/hypr/input.lua" ] || input_lua_seeded=1
  if [ -d "$cfg_src" ]; then
    $as_user mkdir -p "$home/.config"
    $as_user cp -a -n "$cfg_src"/. "$home/.config/" 2>/dev/null || true
    # Seed /etc/skel so future users get the same desktop.
    if (( EUID == 0 )); then
      mkdir -p /etc/skel/.config
      cp -a -n --no-preserve=ownership,context "$cfg_src"/. /etc/skel/.config/ 2>/dev/null || true
      _root_own_path /etc/skel/.config
      _restorecon_path /etc/skel/.config
    else
      sudo mkdir -p /etc/skel/.config
      sudo cp -a -n --no-preserve=ownership,context "$cfg_src"/. /etc/skel/.config/ 2>/dev/null || true
      _root_own_path /etc/skel/.config
      _restorecon_path /etc/skel/.config
    fi
  else
    warn "no config tree at $cfg_src; user configs not seeded"
  fi

  # Compose Omarchy's launcher wrappers in ~/.local/share/applications, which is
  # what upstream's omarchy-provision-user does (omarchy-refresh-applications).
  # The port never ran it, so Omarchy's own launchers - omarchy-browser,
  # omarchy-terminal, omarchy-launch-editor, imv/mpv - were only present on
  # machines converted from an Arch install. They matter: the default dock pins
  # omarchy-browser and omarchy-terminal, and the menu's "install" rows launch
  # through them. Only missing launchers are copied, so a launcher the user
  # removed (or edited) is not resurrected or overwritten on every update.
  if [ "$COPY_OMARCHY" = 1 ] && [ -d /usr/share/omarchy/applications ]; then
    local launcher
    $as_user mkdir -p "$home/.local/share/applications"
    for launcher in /usr/share/omarchy/applications/*.desktop; do
      [ -f "$launcher" ] || continue
      [ -e "$home/.local/share/applications/$(basename "$launcher")" ] && continue
      $as_user cp "$launcher" "$home/.local/share/applications/"
    done
    $as_user update-desktop-database "$home/.local/share/applications" 2>/dev/null || true
  fi

  # Make Files (folio) the directory handler. Upstream ships
  # default/applications/mimeapps.list with inode/directory=folio.desktop and
  # installs it to /usr/share/applications/mimeapps.list, but on Fedora that
  # file belongs to shared-mime-info, so no association exists and any app that
  # merely lists MimeType=inode/directory (disktree) can win it. Same fix as
  # fedora/migrations/*-folio-replaces-nautilus.sh, applied at install time so
  # fresh installs never see the wrong handler.
  if [ -f /usr/share/applications/folio.desktop ] && command -v xdg-mime >/dev/null 2>&1; then
    if [ "$($as_user env HOME="$home" xdg-mime query default inode/directory 2>/dev/null || true)" != folio.desktop ]; then
      $as_user env HOME="$home" xdg-mime default folio.desktop inode/directory \
        && log "  made Files (folio) the default handler for directories"
    fi
  fi

  # Omaview is Omarchy's picture viewer and media player (upstream 9599f7661,
  # replacing imv and mpv). Upstream gets the associations from
  # default/applications/mimeapps.list installed to
  # /usr/share/applications/mimeapps.list, which on Fedora belongs to
  # shared-mime-info, so fill in the user's own associations instead. Only MIME
  # types with no handler are set: a viewer the user picked is left alone.
  # Existing machines are covered by fedora/migrations/*-omaview-replaces-imv.sh
  # (which also repoints associations that still name imv/mpv).
  if [ -f /usr/share/applications/omaview.desktop ] && command -v xdg-mime >/dev/null 2>&1; then
    local mime
    while IFS= read -r mime; do
      [ -n "$mime" ] || continue
      if [ -z "$($as_user env HOME="$home" xdg-mime query default "$mime" 2>/dev/null || true)" ]; then
        $as_user env HOME="$home" xdg-mime default omaview.desktop "$mime" || true
      fi
    done < <(sed -n 's/^MimeType=//p' /usr/share/applications/omaview.desktop | tr ';' '\n')
    log "  made Omaview the default handler for unset picture/video/audio types"
  fi

  # uwsm runs /etc/xdg/autostart entries for the Omarchy session through
  # systemd-xdg-autostart-generator. Most KDE Plasma entries are guarded with
  # OnlyShowIn=KDE or X-systemd-skip, but org.kde.xwaylandvideobridge is not:
  # it forces QT_QPA_PLATFORM=xcb and maps an invisible X11 helper window (so
  # X11 clients can offer screencast streams). On Plasma that window is hosted
  # by the Plasma tray; under Hyprland there is no XEmbed tray, so it surfaces
  # as an empty, unclosable black Xwayland window (reported as
  # "xorg-x11-server-Xwayland", not as the bridge). It is only useful on Plasma
  # -- Hyprland screencast goes through xdg-desktop-portal-hyprland -- so mask
  # its autostart with a user-level override (Hidden=true), which takes XDG
  # precedence over the /etc/xdg one. Gate on the KDE file so non-KDE bases are
  # untouched, and seed /etc/skel for future users.
  if [ "$COPY_OMARCHY" = 1 ] && [ -f /etc/xdg/autostart/org.kde.xwaylandvideobridge.desktop ]; then
    log "  masking KDE's xwaylandvideobridge autostart for the Omarchy session"
    $as_user mkdir -p "$home/.config/autostart"
    printf '[Desktop Entry]\nHidden=true\n' | $as_user tee "$home/.config/autostart/org.kde.xwaylandvideobridge.desktop" >/dev/null
    if (( EUID == 0 )); then
      mkdir -p /etc/skel/.config/autostart
      printf '[Desktop Entry]\nHidden=true\n' > /etc/skel/.config/autostart/org.kde.xwaylandvideobridge.desktop
    else
      sudo mkdir -p /etc/skel/.config/autostart
      printf '[Desktop Entry]\nHidden=true\n' | sudo tee /etc/skel/.config/autostart/org.kde.xwaylandvideobridge.desktop >/dev/null
    fi
  fi

  # Pre-fill the keyboard layout on a fresh seed. Upstream ships input.lua with
  # kb_layout fully commented out, so Hyprland falls back to its own built-in
  # "us" default -- but Fedora's installer (Anaconda) already asked for and set
  # a real layout system-wide (readable via `localectl status`), which
  # Hyprland never consults on its own. Without this, every fresh install with
  # a non-US keyboard boots into the wrong layout until the user manually
  # edits input.lua. Only touches a layout we just seeded this run, never an
  # existing (possibly already-customized) input.lua.
  if [ "$input_lua_seeded" = 1 ] && [ -f "$home/.config/hypr/input.lua" ] && command -v localectl >/dev/null 2>&1; then
    local x11_layout x11_variant x11_model
    x11_layout="$(localectl status 2>/dev/null | awk -F': ' '/X11 Layout/ {print $2}')"
    x11_variant="$(localectl status 2>/dev/null | awk -F': ' '/X11 Variant/ {print $2}')"
    x11_model="$(localectl status 2>/dev/null | awk -F': ' '/X11 Model/ {print $2}')"
    # localectl prints a placeholder for a field systemd-localed never had a
    # value for (e.g. a minimal install with only a VC keymap set, no X11
    # keymap configured at all -- common on the installs this script targets):
    # "n/a" in older systemd, "(unset)" in current Fedora's (262). Treat both
    # as unset: writing kb_layout = "(unset)" hands Hyprland an invalid xkb
    # layout ("Invalid keyboard layout passed"), and since this only runs once
    # on the fresh seed it would never self-heal.
    local f
    for f in x11_layout x11_variant x11_model; do
      case "${!f}" in
        n/a|"("*")") printf -v "$f" '%s' "" ;;
      esac
    done
    if [ -n "$x11_layout" ] && [ "$x11_layout" != "us" ]; then
      log "== Setting Hyprland keyboard layout to '$x11_layout' (from localectl) =="
      {
        printf -- '-- Auto-detected from the system keyboard layout (localectl) at install time.\n'
        printf -- '-- Edit or remove freely -- this only ran once, on first setup.\n'
        printf -- 'hl.config({\n  input = {\n    kb_layout = "%s",\n' "$x11_layout"
        [ -n "$x11_variant" ] && printf -- '    kb_variant = "%s",\n' "$x11_variant"
        [ -n "$x11_model" ] && printf -- '    kb_model = "%s",\n' "$x11_model"
        printf -- '  },\n})\n\n'
      } | $as_user tee "$home/.config/hypr/input.lua.new" >/dev/null
      $as_user bash -c 'cat "$1" >> "$2" && mv "$2" "$1"' _ "$home/.config/hypr/input.lua" "$home/.config/hypr/input.lua.new"
    fi
  fi

  # Seed Omarchy branding (screensaver + About ASCII art). Upstream ships
  # these two files via /etc/skel from the omarchy-settings package (see
  # docs/file-layout.md); the Fedora port has no equivalent package, so
  # nothing ever creates ~/.config/omarchy/branding/ here. Left unseeded,
  # the screensaver's `ttfx -i ~/.config/omarchy/branding/screensaver.txt`
  # has no file to read and fails with "error reading input file" the first
  # time it fires. The screensaver gets upstream's logo.txt, as upstream's
  # own reset (bin/omarchy-branding-screensaver) and upgrade do; the About
  # screen gets icon.txt. Only fills in files the user doesn't already have,
  # same -n semantics as the config seed above, and reseeds /etc/skel for
  # future users. A screensaver this installer once generated with
  # `omarchy-ascii omadora` (an old wordmark) is replaced with the logo; one
  # the user changed is left alone.
  local logo=/usr/share/omarchy/logo.txt icon=/usr/share/omarchy/icon.txt
  local old_wordmark=""
  command -v omarchy-ascii >/dev/null 2>&1 && old_wordmark="$(omarchy-ascii omadora 2>/dev/null)"
  _branding_is_old_wordmark() {
    [ -n "$old_wordmark" ] && [ -f "$1" ] && [ "$(cat "$1")" = "$old_wordmark" ]
  }
  local branding_dir="$home/.config/omarchy/branding"
  $as_user mkdir -p "$branding_dir"
  if [ -f "$logo" ] && { [ ! -e "$branding_dir/screensaver.txt" ] || _branding_is_old_wordmark "$branding_dir/screensaver.txt"; }; then
    $as_user tee "$branding_dir/screensaver.txt" >/dev/null < "$logo"
  fi
  if [ ! -e "$branding_dir/about.txt" ] && [ -f "$icon" ]; then
    $as_user tee "$branding_dir/about.txt" >/dev/null < "$icon"
  fi
  local skel_branding=/etc/skel/.config/omarchy/branding sudo_cmd=()
  (( EUID == 0 )) || sudo_cmd=(sudo)
  "${sudo_cmd[@]}" mkdir -p "$skel_branding"
  if [ -f "$logo" ] && { [ ! -e "$skel_branding/screensaver.txt" ] || _branding_is_old_wordmark "$skel_branding/screensaver.txt"; }; then
    "${sudo_cmd[@]}" cp "$logo" "$skel_branding/screensaver.txt"
  fi
  [ -e "$skel_branding/about.txt" ] || "${sudo_cmd[@]}" cp "$icon" "$skel_branding/about.txt" 2>/dev/null || true

  # Upstream migrations. A first install (no migration state yet) marks every
  # shipped migration done, as upstream's omarchy-provision-user
  # --first-install does: the tree it just installed is already current.
  # Otherwise (an update, or the installer re-run on an existing machine) only
  # the migrations Fedora skips (Arch packaging, boot tooling, hardware
  # support; see fedora/scripts/lib/upstream-migrations.sh) are marked, and
  # upstream's own omarchy-migrate runs the rest during `omarchy update`.
  local mig_dir="$home/.local/state/omarchy/migrations"
  if [ -d "$UPSTREAM/migrations" ]; then
    if [ "$UPDATE_MODE" = 1 ] || [ -d "$mig_dir" ]; then
      # shellcheck source=lib/upstream-migrations.sh
      . "$OMARCHY_ROOT/fedora/scripts/lib/upstream-migrations.sh"
      local skipped
      # shellcheck disable=SC2086 # $as_user is a command prefix
      skipped="$(omarchy_fedora_mark_skipped_upstream_migrations "$UPSTREAM/migrations" "$mig_dir" $as_user)" \
        || warn "could not record the upstream migrations Fedora skips"
      [ "${skipped:-0}" = 0 ] || log "Marked $skipped Arch-only upstream migration(s) as done (skipped on Fedora)"
    else
      $as_user mkdir -p "$mig_dir"
      local m
      for m in "$UPSTREAM/migrations"/*.sh; do
        [ -f "$m" ] || continue
        $as_user touch "$mig_dir/$(basename "$m")" 2>/dev/null || true
      done
    fi
  fi

  # Omarchy installs its coding-agent CLIs (opencode, codex, claude, ...) and a
  # few dev tools through mise at user setup, not as system packages. Do the
  # same here on a fresh install (fedora/scripts/lib/mise.sh runs the vendored
  # upstream install/user/mise.sh as the user). Updates advance these tools via
  # `mise upgrade` (update.sh); they are not re-installed on every update, so an
  # agent the user removed stays removed. Existing installs get them from the
  # mise-agents migration.
  if [ "$UPDATE_MODE" = 0 ] && [ "$COPY_OMARCHY" = 1 ]; then
    omarchy_fedora_install_mise_tools "$user" "$OMARCHY_ROOT"
  fi

  # Enable graphical session for the user.
  warn "User-level Omarchy config (shell, themes) will be provisioned on first login."
}

# ---------------------------------------------------------------------------
# Phase G - Validation
# ---------------------------------------------------------------------------

validate_install() {
  log "== Validating installation =="
  local -a required=(hyprland quickshell foot fzf git ripgrep gum git-delta)
  local missing=()
  for p in "${required[@]}"; do
    omarchy_pkg_is_installed "$p" || missing+=("$p")
  done
  if (( ${#missing[@]} > 0 )); then
    warn "validation: missing packages: ${missing[*]}"
  else
    log "validation: required packages present"
  fi
  if [ -s "$OMARCHY_FEDORA_MISSING_FILE" ]; then
    warn "Fedora cannot install these Omarchy packages yet; 'omarchy update' will keep trying: $(paste -sd' ' "$OMARCHY_FEDORA_MISSING_FILE")"
  fi

  # Validate the Omarchy CLI wiring: the omarchy-* commands should be on PATH
  # and OMARCHY_PATH should resolve to a real tree.
  if [ "$COPY_OMARCHY" = 1 ]; then
    if [ -x /usr/bin/omarchy ] || [ -L /usr/bin/omarchy ]; then
      log "validation: omarchy CLI is on PATH"
    else
      warn "validation: /usr/bin/omarchy not found (CLI wiring may be incomplete)"
    fi
    if [ -e /usr/share/omarchy/version ]; then
      local v
      v="$(cat /usr/share/omarchy/version 2>/dev/null || echo '?')"
      log "validation: Omarchy tree present (version $v)"
    fi
  fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

main() {
  log "Omarchy Quattro for Fedora installer"
  log "Upstream tree: $UPSTREAM"
  if [ "$CHECKOUT_UNDER_RPM" = 1 ]; then
    warn "The omarchy-fedora package is installed: this checkout leaves the Omarchy tree, commands and shims to it"
  elif [ "$PACKAGED" = 1 ]; then
    log "Running from the omarchy-fedora package: the Omarchy tree, commands and shims come from it"
  fi

  verify_prereqs
  [ "$DRY_RUN" = 1 ] && { log "dry-run complete (no changes made)"; exit 0; }

  if [ "$BOOTSTRAP_UPDATE" = 1 ]; then
    log "== Installing the update flow only (no package changes) =="
    [ "$PACKAGED" = 1 ] || install_omarchy_tree
    [ "$PACKAGED" = 1 ] || install_omarchy_update_overlay
    [ "$PACKAGED" = 1 ] || install_omarchy_bin
    [ "$PACKAGED" = 1 ] || install_omarchy_pkg_shims
    restorecon_paths
    log "== Update flow installed =="
    return 0
  fi

  # Before the first look at what an earlier run recorded.
  omarchy_fedora_open_state_dir || die "cannot read $OMARCHY_FEDORA_STATE_DIR, which says which login screen to keep"

  # Before anything that can fail: if a package step aborts this run, a plain
  # re-run must still know the login screen is to be kept (issue #196).
  record_keep_display_manager

  if [ "$UPDATE_MODE" = 1 ] && [ "$PACKAGED" = 1 ]; then
    # New packages arrive as the RPM's Recommends; dnf does not reinstall one
    # the user removed. Retired ones still have to go.
    log "== Removing packages retired from upstream Omarchy =="
    omarchy_fedora_prune_retired || warn "retired-package cleanup failed"
    # Except those setup could not install.
    omarchy_fedora_retry_missing || warn "could not retry the packages setup could not install"
  elif [ "$UPDATE_MODE" = 1 ]; then
    log "== Update mode: skipping repository setup (repos persist); backfilling packages =="
    backfill_packages
  else
    record_before_state
    install_repos
    install_packages
  fi
  install_systemd_units
  install_udev
  install_upstream_etc
  install_journald
  install_dracut
  install_omarchy_kms_drivers
  enable_services
  install_snapper
  install_grub_btrfs
  [ "$PACKAGED" = 1 ] || install_omarchy_tree
  install_greetd_login
  omarchy_fedora_install_app_icons
  install_omarchy_user_units
  install_omarchy_session
  install_omarchy_sddm_config
  install_omarchy_sddm_theme
  install_omarchy_sddm_chooser
  configure_sddm_login
  [ "$PACKAGED" = 1 ] || install_omarchy_update_overlay
  [ "$PACKAGED" = 1 ] || install_omarchy_bin
  install_omarchy_lock_pam
  [ "$PACKAGED" = 1 ] || install_omarchy_pkg_shims
  [ "$UPDATE_MODE" = 1 ] || install_hardware
  install_uwsm_app_shim
  install_omarchy_chromium_compat
  install_omarchy_fonts
  install_omarchy_plymouth_theme
  [ "$PACKAGED" = 1 ] || install_omarchy_version
  configure_user
  restorecon_paths
  regenerate_initramfs_if_needed
  # Again, for what this run added where sudo imposes a umask.
  omarchy_fedora_open_state_dir || true
  validate_install
  [ "$UPDATE_MODE" = 1 ] || record_setup_end

  if [ "$UPDATE_MODE" = 1 ]; then
    # omarchy update decides whether a reboot is needed (omarchy-update-restart).
    log "== Update of the Omarchy tree complete =="
    return 0
  fi

  log "== Installation complete =="
  echo
  printf '\033[1;32m Omarchy Quattro has been installed on Fedora.\033[0m\n'
  echo " Please REBOOT now to start:"
  echo "   sudo systemctl reboot"
  echo
  if [ -n "$KEPT_DM" ]; then
    echo " After reboot, pick the Omarchy session from your login screen's"
    echo " session menu ($KEPT_DM was kept as the display manager)."
  else
    echo " After reboot you will log straight into the Omarchy session (it is"
    echo " preselected at the login screen)."
  fi
  if [ -n "$BOOT_WARNING" ]; then
    echo
    local line
    while IFS= read -r line; do warn "$line"; done <<<"$BOOT_WARNING"
  fi
}

main "$@"
