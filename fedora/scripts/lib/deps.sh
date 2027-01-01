#!/bin/bash
# omarchy-fedora dependency install helper
# Installs Fedora repositories and packages needed for Omarchy Quattro.
#
# Order matters:
#   1. base system packages (fedora official)
#   2. enable COPR / rpmfusion repositories first (packages may depend on them)
#   3. desktop packages (many from COPR)
#   4. optional packages on request

# Guard against multiple sourcing
if [ -n "${OMARCHY_FEDORA_DEPS_LIB:-}" ]; then return 0 2>/dev/null || exit 0; fi
OMARCHY_FEDORA_DEPS_LIB=1

# Source the dnf abstraction library.
# shellcheck source=lib/pkg.sh
. "$(dirname "${BASH_SOURCE[0]}")/pkg.sh"

OMARCHY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
RESOLVE="$OMARCHY_ROOT/fedora/scripts/lib/resolve.py"
REPOS_YAML="$OMARCHY_ROOT/fedora/mappings/repositories.yaml"
PACKAGES_DIR="$OMARCHY_ROOT/fedora/packages"
RETIRED_FILE="$OMARCHY_ROOT/fedora/mappings/retired-packages.conf"
RETIRED_REPLACEMENTS_FILE="$OMARCHY_ROOT/fedora/mappings/retired-replacements.conf"

# ---------------------------------------------------------------------------
# Retired packages
# ---------------------------------------------------------------------------
# Packages Omarchy has dropped from its default set. We never install them and
# remove any that are already present (see omarchy_fedora_prune_retired),
# mirroring upstream's retired-package cleanup. This keeps `omarchy update`
# converging on upstream instead of only ever adding packages.

declare -A _OMARCHY_RETIRED=()
_OMARCHY_RETIRED_LOADED=""

_omarchy_retired_load() {
  [ -n "$_OMARCHY_RETIRED_LOADED" ] && return 0
  _OMARCHY_RETIRED_LOADED=1
  [ -r "$RETIRED_FILE" ] || return 0
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    line="${line//[[:space:]]/}"
    [ -n "$line" ] && _OMARCHY_RETIRED["$line"]=1
  done < "$RETIRED_FILE"
}

# True if the Fedora package name is retired from Omarchy's default set.
omarchy_fedora_is_retired() {
  _omarchy_retired_load
  [ -n "${_OMARCHY_RETIRED[$1]:-}" ]
}

# Retired packages that must not be pruned before their replacement exists
# (fedora/mappings/retired-replacements.conf). Removing nautilus while
# omarchy-folio is not installable yet would leave a user with no file manager,
# which is exactly what happens when a first-party RPM is still unpublished.
declare -A _OMARCHY_REPLACEMENT_OF=()
_OMARCHY_REPLACEMENTS_LOADED=""

_omarchy_retired_replacements_load() {
  [ -n "$_OMARCHY_REPLACEMENTS_LOADED" ] && return 0
  _OMARCHY_REPLACEMENTS_LOADED=1
  [ -r "$RETIRED_REPLACEMENTS_FILE" ] || return 0
  local line retired replacement
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%%#*}"
    read -r retired replacement <<<"$line" || continue
    [ -n "${retired:-}" ] && [ -n "${replacement:-}" ] || continue
    _OMARCHY_REPLACEMENT_OF["$retired"]="$replacement"
  done < "$RETIRED_REPLACEMENTS_FILE"
}

# True if a retired package may be removed now: either nothing replaces it, or
# its replacement is installed.
omarchy_fedora_retired_prunable() {
  _omarchy_retired_replacements_load
  local replacement="${_OMARCHY_REPLACEMENT_OF[$1]:-}"
  [ -z "$replacement" ] && return 0
  rpm -q "$replacement" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Repository management
# ---------------------------------------------------------------------------

# Enable dnf-plugins-core / copr plugin (idempotent).
omarchy_fedora_repo_tools() {
  if ! command -v dnf >/dev/null 2>&1; then
    echo "omarchy: dnf not found" >&2
    return 1
  fi
  if ! rpm -q dnf-plugins-core >/dev/null 2>&1; then
    _omarchy_dnf install -y 'dnf-command(copr)' >/dev/null \
      || _omarchy_dnf install -y dnf-plugins-core >/dev/null
  fi
}

# Enable the mandatory COPR repositories listed in repositories.yaml.
# nett00n/hyprland supplies the Hyprland ecosystem; atim/* supplies CLI tools
# (lazygit, lazydocker, starship) that are not packaged in official Fedora.
# lazydocker is no longer installed by default (upstream dropped it from the
# base set but keeps it on existing machines), so its repo stays enabled for
# installs that still have it and want updates.
omarchy_fedora_enable_coprs() {
  omarchy_fedora_repo_tools || return 1
  # Mandatory COPR repos
  for entry in nett00n/hyprland atim/lazygit atim/lazydocker atim/starship; do
    if ! omarchy_pkg_repo_enabled "copr:copr.fedorainfracloud.org:${entry//\//:}" \
       && ! omarchy_pkg_repo_enabled "${entry//\//:}"; then
      echo "omarchy: enabling COPR: $entry"
      omarchy_pkg_enable_repo copr "$entry" || return 1
    else
      echo "omarchy: COPR already enabled: $entry"
    fi
  done
}

# Enable optional COPR repos only when requested (the caller passes names).
omarchy_fedora_enable_optional_coprs() {
  local copr
  for copr in "$@"; do
    omarchy_pkg_enable_repo copr "$copr" || return 1
  done
}

# Fetch and enable an external RPM repo (a URL to a .repo file) via
# `dnf config-manager --add-repo`. Used for repos that are neither Fedora
# official nor COPR (currently: the upstream mise RPM repo). Idempotent.
omarchy_fedora_enable_external_repo() {
  local url="$1"
  local repo_name repo_file
  repo_name="$(basename "${url%%.repo*}")"
  repo_file="/etc/yum.repos.d/${repo_name}.repo"
  if [ -f "$repo_file" ]; then
    echo "omarchy: external repo already configured: $repo_name"
    return 0
  fi
  if ! command -v dnf >/dev/null 2>&1; then
    echo "omarchy: dnf not found" >&2
    return 1
  fi
  echo "omarchy: adding external repo: $url"
  # dnf5 (Fedora 41+) uses `config-manager addrepo --from-repofile`; dnf4 used
  # `config-manager --add-repo`. Detect which to run.
  if dnf --version 2>&1 | grep -q '^dnf5'; then
    _omarchy_dnf config-manager addrepo --from-repofile "$url" || return 1
  else
    _omarchy_dnf config-manager --add-repo "$url" || return 1
  fi
  # sanity: the fetched repo file must actually contain a baseurl, so we don't
  # silently add an empty/broken repo.
  if ! grep -q '^\s*baseurl\s*=' "$repo_file"; then
    echo "omarchy: fetched repo $repo_file has no baseurl; removing it" >&2
    rm -f "$repo_file"
    return 1
  fi
  return 0
}

# Enable RPM Fusion (free + nonfree) via official release RPMs. Idempotent.
omarchy_fedora_enable_rpmfusion() {
  local rel
  rel="$(rpm -E %fedora)"
  if ! rpm -q rpmfusion-free-release >/dev/null 2>&1; then
    echo "omarchy: enabling RPM Fusion free"
    _omarchy_dnf install -y \
      "https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-${rel}.noarch.rpm" \
      || return 1
  fi
  if ! rpm -q rpmfusion-nonfree-release >/dev/null 2>&1; then
    echo "omarchy: enabling RPM Fusion nonfree"
    _omarchy_dnf install -y \
      "https://download1.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${rel}.noarch.rpm" \
      || return 1
  fi
}

# ---------------------------------------------------------------------------
# Package installation
# ---------------------------------------------------------------------------

# Remove packages Omarchy has retired from its default set, if installed.
# Dependency-aware: a package another installed package still requires is left
# in place (rpm -e --test checks reverse dependencies). Batch first, like
# upstream, so co-dependent retired packages go together in one transaction.
# Set OMARCHY_FEDORA_NO_PRUNE=1 to skip.
omarchy_fedora_prune_retired() {
  _omarchy_retired_load
  (( ${#_OMARCHY_RETIRED[@]} > 0 )) || return 0
  if [ -n "${OMARCHY_FEDORA_NO_PRUNE:-}" ]; then
    echo "omarchy: retired-package cleanup disabled (OMARCHY_FEDORA_NO_PRUNE)"
    return 0
  fi

  local p
  local -a batch=()
  for p in "${!_OMARCHY_RETIRED[@]}"; do
    rpm -q "$p" >/dev/null 2>&1 || continue
    if ! omarchy_fedora_retired_prunable "$p"; then
      echo "omarchy: keeping '$p' for now (its replacement, ${_OMARCHY_REPLACEMENT_OF[$p]}, is not installed)" >&2
      continue
    fi
    batch+=("$p")
  done
  (( ${#batch[@]} > 0 )) || return 0

  echo "omarchy: removing retired packages: ${batch[*]}"
  if rpm -e --test "${batch[@]}" >/dev/null 2>&1; then
    _omarchy_dnf remove -y "${batch[@]}" \
      || { echo "omarchy: could not remove retired packages: ${batch[*]}" >&2; return 1; }
    return 0
  fi

  # Something in the batch is still required; fall back to per-package removal.
  local rc=0
  for p in "${batch[@]}"; do
    if rpm -e --test "$p" >/dev/null 2>&1; then
      _omarchy_dnf remove -y "$p" \
        || { echo "omarchy: could not remove retired '$p'" >&2; rc=1; }
    else
      echo "omarchy: leaving retired '$p' installed (still required by another package)" >&2
    fi
  done
  return $rc
}

# Some manifest entries have an equivalent package that *Conflicts* with the
# Fedora build instead of obsoleting it, so asking dnf for the manifest name
# fails the whole transaction on a machine that already chose the other. RPM
# Fusion's full FFmpeg (`ffmpeg`) is the case: it Conflicts with `ffmpeg-free`,
# and either one provides /usr/bin/ffmpeg. When the replacement is installed the
# entry is already satisfied - skip it instead of failing the backfill (the
# -free vs full choice is the user's; never force it either way).
_omarchy_manifest_replaced_by() {
  case "${1:-}" in
    ffmpeg-free) printf 'ffmpeg\n' ;;
    # Fedora 44 has only the versioned Node stream, so base.txt installs its
    # -bin packages for the unversioned node/npm. Fedora 45+ ships a `nodejs`
    # meta (with nodejs-npm) that Conflicts with those, so once it is installed
    # the entries are already satisfied - and forcing them fails the backfill.
    nodejs22-bin) printf 'nodejs\n' ;;
    nodejs22-npm-bin) printf 'nodejs-npm\n' ;;
  esac
}

# Upstream's `nodejs` is the unversioned node and npm. Where Fedora offers the
# `nodejs` meta (45 and later) that is what the port wants: it Provides
# nodejs-bin, and Conflicts with nodejs22-bin/nodejs22-npm-bin, which Fedora 44
# (no meta) needs for the same commands. Prefer the meta; switch a machine that
# already has the -bin packages in one transaction with --allowerasing; fall
# back to them where no meta exists.
omarchy_fedora_install_nodejs() {
  local have_meta=0
  if rpm -q nodejs >/dev/null 2>&1; then
    have_meta=1
  elif _omarchy_dnf -q repoquery --available --qf '%{name}' nodejs 2>/dev/null \
       | grep -qx nodejs; then
    have_meta=1
  fi

  if [ "$have_meta" = 0 ]; then
    omarchy_pkg_install nodejs22-bin nodejs22-npm-bin
    return
  fi

  # Nothing to do on the common path: no dnf call on every update.
  if rpm -q nodejs >/dev/null 2>&1 && rpm -q nodejs-npm >/dev/null 2>&1; then
    return 0
  fi

  if rpm -q nodejs22-bin >/dev/null 2>&1 || rpm -q nodejs22-npm-bin >/dev/null 2>&1; then
    echo "omarchy: moving node/npm to Fedora's nodejs meta (the -bin packages conflict with it)"
    _omarchy_dnf install -y --allowerasing nodejs nodejs-npm
  else
    omarchy_pkg_install nodejs nodejs-npm
  fi
}

# Install a category list file (fedora/packages/<name>.txt). Skips comments and
# any package Omarchy has retired.
omarchy_fedora_install_list() {
  local list="$1"
  shift
  local extra=("$@")
  if [ ! -f "$list" ]; then
    echo "omarchy: package list not found: $list" >&2
    return 2
  fi
  local pkgs=() line x repl
  while IFS= read -r line; do
    line="${line%%#*}"          # strip comments
    line="${line//[[:space:]]/}" # strip whitespace
    [ -n "$line" ] || continue
    omarchy_fedora_is_retired "$line" && continue
    repl="$(_omarchy_manifest_replaced_by "$line")"
    if [ -n "$repl" ] && rpm -q "$repl" >/dev/null 2>&1; then
      echo "omarchy: '$line' already provided by installed '$repl'"
      continue
    fi
    pkgs+=("$line")
  done < "$list"
  for x in "${extra[@]}"; do
    omarchy_fedora_is_retired "$x" && continue
    pkgs+=("$x")
  done
  if (( ${#pkgs[@]} > 0 )); then
    omarchy_pkg_install "${pkgs[@]}" || return 1
  fi
  return 0
}

# Install base system packages from the curated Fedora base manifest
# (fedora/packages/base.txt). base.txt is the authoritative install list; the
# resolver mapping (packages.yaml) is used for upstream-sync classification
# and is not the runtime install manifest.
omarchy_fedora_install_base() {
  # power-profiles-daemon provides ppd-service, which conflicts with tuned-ppd.
  # Several Fedora spins (e.g. Sway, Workstation) pre-install tuned/tuned-ppd,
  # so remove it first to avoid a hard transaction conflict.
  if rpm -q tuned-ppd >/dev/null 2>&1 || rpm -q tuned >/dev/null 2>&1; then
    echo "omarchy: removing tuned/tuned-ppd (conflicts with power-profiles-daemon)"
    omarchy_pkg_remove tuned-ppd tuned || true
  fi
  # Unversioned node/npm: the `nodejs` meta where Fedora has one, the versioned
  # stream's -bin packages on Fedora 44. Best-effort, like the rest of the
  # backfill: a failure here must not hold back the other base packages.
  omarchy_fedora_install_nodejs \
    || echo "omarchy: node/npm setup failed; keeping what is installed" >&2
  omarchy_fedora_install_list "$PACKAGES_DIR/base.txt" || return 1
}

# Install the Hyprland/Omarchy desktop packages.
# Requires COPR repos already enabled (omarchy_fedora_enable_coprs).
omarchy_fedora_install_desktop() {
  local -a desktop=()
  local -a copr_pkgs=()
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    omarchy_fedora_is_retired "$p" && continue
    copr_pkgs+=("$p")
  done < <(python3 "$RESOLVE" --copr nett00n/hyprland)
  while IFS= read -r line; do
    line="${line%%#*}"; line="${line//[[:space:]]/}"
    [ -n "$line" ] || continue
    omarchy_fedora_is_retired "$line" && continue
    desktop+=("$line")
  done < "$PACKAGES_DIR/desktop.txt"
  desktop+=("${copr_pkgs[@]}")
  omarchy_pkg_install "${desktop[@]}" || return 1
  return 0
}

# Install applications category.
omarchy_fedora_install_applications() {
  omarchy_fedora_install_list "$PACKAGES_DIR/applications.txt" || return 1
}

# Install the 44 default first-party Omarchy packages from the whelanh/omarchy
# COPR (aether, cliamp, disktree-bin, fantasi, flowtunes, gliff, herdr, hype,
# hyprland-preview-share-picker, maplemono-nf-cn-basic, monologue, omacalc,
# omacut, omapresent,
# omaview, omarchy-boot-secure, omarchy-dictation, omarchy-folio, omarchy-hyprland-titlebars,
# omarchy-local-ai,
# omarchy-screensaver, omarchy-speedtest, omarchy-splashd,
# omarchy-themes-backgrounds,
# omarchy-themes-intros,
# omarchy-themes-loops,
# omarchy-tiny-background, omarchy-tiny-launcher, omarchy-tiny-status, omarchy-voice,
# omarchy-voice-commands, omawrite,
# omasnap, owe, owe-lockfeed, omarchy-pi-coding-agent, plain, playwright-cli,
# signed, ssh-tpm-agent, superwhisper-bin, try, ttfx).
# cards and checkmate are retired: in 64c0b627c upstream replaced those desktop
# apps with games inside Game Vibes and dropped them from omarchy-base.packages,
# so their RPMs are gone and retired-packages.conf prunes them.
# omarchy-emacs, openai-codex-desktop, voxtype-bin and the coding agents
# (antigravity-cli, claude-code, openai-codex, opencode) are published in the
# same COPR but installed on demand; elsewhen, openai-codex-bin and tensaku retired
# upstream, pruned via retired-packages.conf.
# Requires the COPR enabled (install.sh does this in install_repos). They are
# `source: copr` in packages.yaml; resolve.py --copr whelanh/omarchy emits the
# exact set.
omarchy_fedora_install_firstparty() {
  local -a firstparty=()
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    omarchy_fedora_is_retired "$p" && continue
    firstparty+=("$p")
  done < <(python3 "$RESOLVE" --copr whelanh/omarchy)
  if (( ${#firstparty[@]} == 0 )); then
    echo "omarchy: no first-party packages resolved from whelanh/omarchy" >&2
    return 0
  fi
  # A first-party RPM that has not been published yet (build still queued, a
  # failed publish, or a COPR outage such as the Pulp migration) must not fail
  # the run: dnf would refuse the request and the user would get nothing.
  # Install what the enabled repo offers now; the next `omarchy update` (or the
  # first-party backfill) picks up the rest.
  #
  # Run through _omarchy_dnf (sudo) with --refresh so it reads the *root*
  # metadata cache -- the same one omarchy_pkg_update refreshed and the one the
  # install below will use. A plain non-sudo `dnf repoquery` reads the user's
  # own cache, which lags and made freshly-published packages look "not
  # published yet".
  local available
  available="$(_omarchy_dnf --refresh -q repoquery --available --qf '%{name}\n' "${firstparty[@]}" 2>/dev/null | sort -u || true)"
  # Nothing came back (repos disabled, metadata unavailable): let dnf try the
  # whole set rather than silently skipping every first-party package.
  if [ -z "$available" ]; then
    omarchy_pkg_install "${firstparty[@]}" || return 1
    return 0
  fi
  local -a installable=() unpublished=()
  for p in "${firstparty[@]}"; do
    if rpm -q "$p" >/dev/null 2>&1 || grep -qx "$p" <<<"$available"; then
      installable+=("$p")
    else
      unpublished+=("$p")
    fi
  done
  if (( ${#unpublished[@]} > 0 )); then
    echo "omarchy: not published in whelanh/omarchy yet, skipping: ${unpublished[*]}" >&2
  fi
  (( ${#installable[@]} > 0 )) || return 0
  omarchy_pkg_install "${installable[@]}" || return 1
  return 0
}

# Every package setup installs, one per line: the port's equivalent of upstream's
# set, and what the omarchy-fedora RPM recommends (fedora/rpm/omarchy-fedora/
# recommends.sh). Without package groups (@name). --no-firstparty leaves out
# the apps from whelanh/omarchy.
omarchy_fedora_package_set() {
  local list pkg
  {
    for list in base desktop applications; do
      sed -e 's/#.*//' -e 's/[[:space:]]//g' "$PACKAGES_DIR/$list.txt"
    done
    python3 "$RESOLVE" --copr nett00n/hyprland
    [ "${1:-}" = --no-firstparty ] || python3 "$RESOLVE" --copr whelanh/omarchy
  } | while IFS= read -r pkg; do
    case "$pkg" in ''|@*) continue ;; esac
    omarchy_fedora_is_retired "$pkg" && continue
    printf '%s\n' "$pkg"
  done | sort -u
}

# The desktop, its login screens and what validate_install requires: setup
# stops without one of these. Without any other package it goes on, because
# one that Fedora cannot install for a few days (a Qt update published before
# its rebuilds, say) must not leave the machine half set up.
OMARCHY_FEDORA_CORE="hyprland quickshell uwsm greetd sddm foot fzf git ripgrep gum git-delta"

# The packages of the set that setup could not install. Omarchy has them, so
# this is a gap to fill, not a choice: every update retries them and says which
# are still missing. An update from the RPM adds no other missing package, so
# one the user removed stays removed.
OMARCHY_FEDORA_MISSING_FILE="${OMARCHY_FEDORA_MISSING_FILE:-/var/lib/omarchy-fedora/missing-packages}"

# Of the names on stdin, those not installed (nor replaced, as Fedora 45's
# nodejs replaces nodejs22-bin) nor retired since.
_omarchy_fedora_not_installed() {
  local pkg repl
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    omarchy_fedora_is_retired "$pkg" && continue
    rpm -q "$pkg" >/dev/null 2>&1 && continue
    repl="$(_omarchy_manifest_replaced_by "$pkg")"
    [ -n "$repl" ] && rpm -q "$repl" >/dev/null 2>&1 && continue
    printf '%s\n' "$pkg"
  done
}

# Record the names on stdin as missing; with none, remove the record.
_omarchy_fedora_write_missing() {
  local missing
  local -a sudo_cmd=()
  (( EUID == 0 )) || sudo_cmd=(sudo)
  missing="$(cat)"
  if [ -n "$missing" ]; then
    "${sudo_cmd[@]}" mkdir -p "${OMARCHY_FEDORA_MISSING_FILE%/*}" || return 1
    printf '%s\n' "$missing" | "${sudo_cmd[@]}" tee "$OMARCHY_FEDORA_MISSING_FILE" >/dev/null
  elif [ -e "$OMARCHY_FEDORA_MISSING_FILE" ]; then
    "${sudo_cmd[@]}" rm -f "$OMARCHY_FEDORA_MISSING_FILE"
  fi
}

# After setup's package steps: record what is missing. Fails, naming them, when
# a core package is. Takes omarchy_fedora_package_set's option.
omarchy_fedora_record_missing() {
  local missing pkg
  local -a core=()
  missing="$(omarchy_fedora_package_set "$@" | _omarchy_fedora_not_installed)"
  _omarchy_fedora_write_missing <<<"$missing" || return 1
  for pkg in $OMARCHY_FEDORA_CORE; do
    grep -qxF -- "$pkg" <<<"$missing" && core+=("$pkg")
  done
  (( ${#core[@]} == 0 )) && return 0
  echo "omarchy: Omarchy cannot run without: ${core[*]}" >&2
  return 1
}

# Update: try again to install what is recorded as missing.
omarchy_fedora_retry_missing() {
  local -a pkgs=()
  [ -f "$OMARCHY_FEDORA_MISSING_FILE" ] || return 0
  mapfile -t pkgs < <(_omarchy_fedora_not_installed <"$OMARCHY_FEDORA_MISSING_FILE")
  (( ${#pkgs[@]} == 0 )) || omarchy_pkg_install "${pkgs[@]}" || true
  _omarchy_fedora_not_installed <"$OMARCHY_FEDORA_MISSING_FILE" | _omarchy_fedora_write_missing
}

# Install optional packages by category name (e.g. gaming, notes).
omarchy_fedora_install_optional() {
  local which="$1"; shift
  case "$which" in
    gaming)
      omarchy_fedora_enable_optional_coprs ferdiu/moonlight || return 1
      omarchy_pkg_install moonlight-qt || return 1
      ;;
    notes)
      omarchy_fedora_enable_optional_coprs kmf/Obsidian || return 1
      omarchy_pkg_install obsidian || return 1
      ;;
    asus)
      omarchy_fedora_enable_optional_coprs lukenukem/asus-linux || return 1
      omarchy_pkg_install asusctl || return 1
      ;;
    *)
      echo "omarchy: unknown optional group: $which" >&2
      return 2
      ;;
  esac
}
