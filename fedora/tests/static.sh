#!/bin/bash
#
# Omarchy Quattro for Fedora - static test suite
#
# These tests run WITHOUT a Fedora system (offline): they validate shell
# syntax, YAML parseability, resolver output, and mapping consistency.
# They are safe to run in CI and in any environment.
#
# Requires: bash, python3, PyYAML.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

PASS=0
FAIL=0

ok()   { printf '\033[32m  PASS\033[0m %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '\033[31m  FAIL\033[0m %s\n' "$1"; FAIL=$((FAIL+1)); }

t() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}

# Runs a command as an unprivileged user when the suite runs as root (the CI
# Fedora container), for tests of scripts that refuse root or ignore their
# test overrides under it, as they should on a real machine.
as_user() {
  if [ "$(id -u)" = 0 ] && command -v setpriv >/dev/null 2>&1; then
    setpriv --reuid=65534 --regid=65534 --clear-groups env HOME=/tmp "$@"
  else
    "$@"
  fi
}

echo "== Shell syntax =="
for f in fedora/scripts/bootstrap.sh fedora/scripts/install.sh \
         fedora/scripts/update.sh fedora/scripts/update-system-pkgs.sh \
         fedora/scripts/uninstall.sh fedora/overlay/bin/*; do
  t "bash -n $f" bash -n "$f"
done
for f in fedora/scripts/lib/*.sh; do
  t "bash -n $f" bash -n "$f"
done
for f in fedora/migrations/*.sh; do
  t "bash -n $f" bash -n "$f"
done

echo "== YAML mapping parses =="
t "packages.yaml parses" python3 -c "import yaml; d=yaml.safe_load(open('fedora/mappings/packages.yaml')); assert 'packages' in d"
t "repositories.yaml parses" python3 -c "import yaml; d=yaml.safe_load(open('fedora/mappings/repositories.yaml')); assert 'repositories' in d"
t "retired-replacements.conf parses as two columns" python3 -c "
for i, line in enumerate(open('fedora/mappings/retired-replacements.conf'), 1):
    line = line.split('#')[0].strip()
    if not line:
        continue
    cols = line.split()
    assert len(cols) == 2, ('bad row', i, sorted(cols))
"

echo "== Resolver =="
t "resolve --source fedora" python3 fedora/scripts/lib/resolve.py --source fedora
t "resolve --build stable" python3 fedora/scripts/lib/resolve.py --build

echo "== Mapping consistency: every upstream base package is classified =="
# Every package in omarchy-base.packages, in either tree (Edge's upstream/,
# Stable's upstream-stable/), must appear in packages.yaml.
while IFS= read -r pkg; do
  t "mapped: $pkg" python3 fedora/scripts/lib/resolve.py --package "$pkg"
done < <(cat upstream/install/omarchy-base.packages upstream-stable/install/omarchy-base.packages \
           | sed "s/#.*//; s/[[:space:]]//g; /^$/d" | sort -u)

echo "== Mapping consistency: fedora/substitute base packages are installed =="
# A base package classified 'fedora'/'substitute' must resolve to a Fedora
# package name that actually appears in an install manifest (base/desktop/
# applications). Otherwise it would silently never be installed - either the
# mapping points at a nonexistent package (e.g. 'dua' instead of 'dua-cli') or
# the manifest is missing the entry. Offline proxy for "in the enabled repos".
# Retired packages are the exception: they must NOT be installed (see the
# retired-packages tests), so skip them here. The same goes for packages we
# deliberately stop installing while keeping the mapping for existing machines
# ('kept_but_not_installed', e.g. xsetroot).
t "fedora/substitute base targets are in the install manifests" python3 -c "
import glob, yaml
installed = set()
for path in glob.glob('fedora/packages/*.txt'):
    for line in open(path):
        line = line.split('#')[0].strip()
        if line:
            installed.add(line)
retired = set()
for line in open('fedora/mappings/retired-packages.conf'):
    line = line.split('#')[0].strip()
    if line:
        retired.add(line)
packages = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
# Fedora targets we intentionally no longer install, but keep mapped (and keep
# on existing machines) because they are a manual fallback:
#   xsetroot - upstream dropped it with startup-cursor.lua; 'xsetroot
#   -cursor_name left_ptr' is the workaround for X11/XWayland apps that lose
#   the cursor (e.g. scid Community).
kept_but_not_installed = {'xsetroot'}
missing = []
for line in open('upstream/install/omarchy-base.packages').readlines() + open('upstream-stable/install/omarchy-base.packages').readlines():
    name = line.split('#')[0].strip()
    if not name:
        continue
    entry = packages.get(name)
    if entry and entry.get('source') in ('fedora', 'substitute') and entry.get('package'):
        if entry['package'] in retired or entry['package'] in kept_but_not_installed:
            continue
        if entry['package'] not in installed:
            missing.append((name, entry['package']))
assert not missing, 'mapped but not installed: %r' % sorted(set(missing))
"

echo "== Menu package translation map =="
# The SUPER+SPACE Install rows call omarchy-pkg-* with Arch/AUR names; the map
# (fedora/mappings/menu-packages.conf) translates them to Fedora strategies.
t "menu-packages.conf parses" python3 -c "
seen = {}
valid = {'fedora', 'copr', 'repo', 'rpm', 'flatpak', 'unavailable'}
for i, line in enumerate(open('fedora/mappings/menu-packages.conf'), 1):
    line = line.split('#')[0].strip()
    if not line:
        continue
    parts = line.split('|')
    assert len(parts) == 7, ('bad column count', i, line)
    name, src, pkgs, repo, cmd, desktop, fallback = parts
    assert name and ' ' not in name, ('bad name', i, line)
    assert src in valid, ('bad source', i, line)
    assert name not in seen, ('duplicate', name)
    seen[name] = src
    if src in ('fedora', 'copr', 'repo', 'rpm'):
        assert pkgs, ('missing package', name)
    if src == 'copr':
        assert repo and '/' in repo, ('missing copr repo', name)
    if src in ('repo', 'rpm'):
        assert repo.startswith('http'), ('missing url', name)
    if src == 'flatpak':
        assert pkgs and '.' in pkgs, ('bad flatpak app id', name)
    if fallback:
        assert '.' in fallback, ('bad fallback id', name)
assert seen, 'empty map'
print(len(seen), 'menu entries')
"
t "shim translates a Flathub app" bash -c '
  . fedora/scripts/lib/pkg.sh
  [[ "$(_omarchy_pkg_resolve signal-desktop)" == "flatpak|org.signal.Signal||signal-desktop|signal-desktop.desktop|" ]]
'
t "shim carries a native fallback" bash -c '
  . fedora/scripts/lib/pkg.sh
  [[ "$(_omarchy_pkg_resolve google-chrome)" == "rpm|google-chrome-stable|https://dl.google.com/linux/direct/google-chrome-stable_current_x86_64.rpm|google-chrome-stable|google-chrome.desktop|com.google.Chrome" ]]
'
t "shim translates a Fedora name mismatch" bash -c '
  . fedora/scripts/lib/pkg.sh
  [[ "$(_omarchy_pkg_resolve vim)" == "fedora|vim-enhanced||||" ]]
'
t "shim passes through unmapped names" bash -c '
  . fedora/scripts/lib/pkg.sh
  [[ "$(_omarchy_pkg_resolve tailscale)" == "fedora|tailscale||||" ]]
'
# A repo whose signing key is not imported yet (e.g. Tailscale's) makes dnf
# ask "Is this ok [y/N]". The picker hides dnf's stderr and fzf owns the
# terminal, so dnf must never read the terminal: otherwise it blocks on an
# invisible prompt and the picker sits at 0/0. The stub fails if dnf is not
# told --assumeno or if it can read the "y" piped into the picker.
t "package picker lists without letting dnf prompt" bash -c '
  . fedora/scripts/lib/pkg.sh
  dnf() { [[ " $* " == *" --assumeno "* ]] || return 1; read -r -t 1 _ && return 1; echo pkg-a; }
  fzf() { head -n1; }
  _omarchy_dnf() { echo "$*" > "$TMPDIR_PICK/installed"; }
  export TMPDIR_PICK=$(mktemp -d)
  echo y | omarchy_pkg_install_tui
  [[ $(cat "$TMPDIR_PICK/installed") == "install -y pkg-a" ]]
'
# If dnf fails to load a repo, the picker must say why instead of looking empty.
t "package picker surfaces dnf listing errors" bash -c '
  . fedora/scripts/lib/pkg.sh
  dnf() { echo "Failed to download metadata for repository trk" >&2; return 1; }
  fzf() { cat >/dev/null; }
  _omarchy_dnf() { :; }
  [[ "$(omarchy_pkg_install_tui 2>&1)" == *"repository trk"* ]]
'
# Upstream's bin/omarchy-agent-local installs its container packages on demand
# behind a hardcoded 'pkexec /usr/bin/pacman', which does not exist here. The
# NVIDIA toolkit cannot be installed from Fedora, so it must not be counted as
# missing: otherwise the panel's setup on an NVIDIA machine would report
# "Couldn't install podman crun nvidia-container-toolkit" (and prompt for a
# password) even with podman and crun already installed.
t "omarchy-pkg-missing ignores packages we cannot install" bash -c '
  . fedora/scripts/lib/pkg.sh
  ! omarchy_pkg_missing nvidia-container-toolkit
'
t "omarchy-pkg-missing still reports an absent installable package" bash -c '
  . fedora/scripts/lib/pkg.sh
  omarchy_pkg_missing omarchy-no-such-package-for-tests
'

# Upstream's omarchy-pkg-add-curated execs /usr/bin/pacman as root, and the
# Install menu runs it without a terminal (omarchy-install-progress).
t "omarchy-pkg-add-curated is a Fedora shim" bash -c '
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  . fedora/scripts/lib/generate.sh
  omarchy_fedora_generate_pkg_shims "$d" "$PWD/fedora/scripts/lib/pkg.sh"
  bash -n "$d/omarchy-pkg-add-curated" && ! grep -q pacman "$d/omarchy-pkg-add-curated" &&
    grep -q "^omarchy_pkg_add_curated " "$d/omarchy-pkg-add-curated"
'
t "menu installs without a terminal ask through pkexec, not sudo" bash -c '
  . fedora/scripts/lib/pkg.sh
  pkexec() { echo "pkexec $*"; }; sudo() { echo "sudo $*"; }
  (( EUID )) || exit 0
  for f in omarchy_pkg_add_curated omarchy_pkg_aur_add; do
    [[ "$($f omarchy-no-such-package-for-tests </dev/null 2>&1)" == "pkexec /usr/bin/omarchy-pkg-add omarchy-no-such-package-for-tests" ]] || exit 1
  done
'
t "omarchy-pkg-add-curated fails when Fedora has none of the packages" bash -c '
  . fedora/scripts/lib/pkg.sh
  pkexec() { :; }; sudo() { :; }
  ! omarchy_pkg_add_curated cursor-bin </dev/null 2>/dev/null
'

# omarchy-remove-app has no terminal and names its password dialog in
# OMARCHY_SUDO; nothing to remove must not ask for a password.
t "omarchy-pkg-drop asks through OMARCHY_SUDO, and only with something to remove" as_user bash -c '
  . fedora/scripts/lib/pkg.sh
  asker() { echo "asked $*"; return 126; }
  sudo() { echo "sudo $*"; }
  export OMARCHY_SUDO=asker
  omarchy_pkg_is_installed() { [ "$1" = here ]; }
  out=$(omarchy_pkg_drop gone here); rc=$?
  [ "$out" = "asked /usr/bin/omarchy-pkg-drop gone here" ] && [ "$rc" = 126 ] || exit 1
  out=$(omarchy_pkg_drop gone) && [ -z "$out" ]
'
t "screensaver shaders compile with the qsb of Fedora x86_64" bash -c '
  set -e
  out=$(mktemp -d); trap "rm -rf $out" EXIT
  python3 fedora/scripts/lib/overlay.py build --root /opt/omf --out "$out" 2>/dev/null
  grep -q " /usr/lib64/qt6/bin/qsb " "$out/omarchy-screensaver-run"
  ! grep -q "/usr/lib/qt6/" "$out/omarchy-screensaver-run"
  bash -n "$out/omarchy-screensaver-run"
  grep -qF "{desktop_packages[@]}\" </dev/null" "$out/omarchy-agent-account-add"
  bash -n "$out/omarchy-agent-account-add"
'

echo "== Retired packages =="
# Upstream drops packages over time; omarchy update must converge, not just add.
t "retired-packages.conf parses" python3 -c "
seen = set()
for i, line in enumerate(open('fedora/mappings/retired-packages.conf'), 1):
    line = line.split('#')[0].strip()
    if not line:
        continue
    assert ' ' not in line, ('space in name', i, line)
    assert line not in seen, ('duplicate', line)
    seen.add(line)
print(len(seen), 'retired packages')
"
t "retired lookup works" bash -c "
  . fedora/scripts/lib/deps.sh
  omarchy_fedora_is_retired clang && ! omarchy_fedora_is_retired bash
"
t "openai-codex-bin retired (spec gone, list + manifest)" python3 -c "
import os, yaml
assert not os.path.isdir('fedora/rpm/openai-codex-bin'), 'spec dir must be gone'
names = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
assert 'openai-codex-bin' in names, 'must be in retired-packages.conf'
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
assert 'openai-codex-bin' not in man, 'must not be in the RPM manifest'
assert 'openai-codex-desktop' in man, 'the ChatGPT desktop GUI must stay'
"
# A retired package listed in an install manifest is dead weight: the install
# paths skip it, so the entry only invites the next reader to think it ships.
# Keep the manifests honest instead of carrying tombstones.
t "retired packages are not listed in install manifests" python3 -c "
import glob
retired = {l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')}
retired.discard('')
bad = []
for path in glob.glob('fedora/packages/*.txt'):
    for n, line in enumerate(open(path), 1):
        pkg = line.split('#')[0].strip()
        if pkg in retired:
            bad.append((path, n, pkg))
assert not bad, 'retired packages still in manifests: %r' % bad
"
# check-updates.sh --packages suppresses rows accepted in this baseline; keep it
# parseable so a typo cannot silently disable the drift report.
t "package-audit-baseline.conf parses" python3 -c "
seen = set()
for i, line in enumerate(open('fedora/mappings/package-audit-baseline.conf'), 1):
    line = line.split('#')[0].strip()
    if not line:
        continue
    assert ' ' not in line, ('space in name', i, line)
    assert line not in seen, ('duplicate', line)
    seen.add(line)
print(len(seen), 'baseline entries')
"

echo "== First-party RPM scaffold: manifest + spec + build helper =="
# RPM Fusion's full ffmpeg *Conflicts* with Fedora's ffmpeg-free (no obsoletes),
# so a package that Requires ffmpeg-free is uninstallable on a machine that
# already replaced it - which is exactly what 'omarchy update' hit. Both builds
# provide /usr/bin/ffmpeg, so require the file and let either satisfy it.
t "first-party RPMs accept either FFmpeg build" python3 -c "
import glob, re
specs = sorted(glob.glob('fedora/rpm/*/*.spec'))
bad, checked = [], 0
for path in specs:
    s = open(path).read()
    if re.search(r'(?m)^Requires:\s+ffmpeg-free\s*$', s):
        bad.append(path)
    if '/usr/bin/ffmpeg' in s:
        checked += 1
        assert re.search(r'(?m)^Requires:\s+/usr/bin/ffmpeg\s*$', s), path
        if re.search(r'(?m)^BuildRequires:.*ffmpeg-free-devel', s):
            pass  # build-time only: COPR builds plain Fedora, where that exists
assert not bad, 'hard package dependency on ffmpeg-free: %r' % bad
assert checked == 9, ('expected the nine ffmpeg shell-out packages', checked)
"
# 0.7.1 requires fontconfig through pkg-config, which Fedora splits out of the
# base package into fontconfig-devel; the build failed in every chroot without
# it. It also added BUILD_TESTING, the switch upstream offers packagers, and
# promoted qt6-imageformats from an optdepend to a dependency.
t "folio has upstream 0.7.1's fontconfig build requirement" python3 -c "
spec = open('fedora/rpm/omarchy-folio/omarchy-folio.spec').read()
for line in ('BuildRequires:  fontconfig-devel',
             'Requires:       qt6-qtimageformats',
             '-DBUILD_TESTING=OFF'):
    assert line in spec, 'missing ' + line
"
# Arch's qt6-multimedia links FFmpeg directly, so its PKGBUILD needs no
# GStreamer plugins. Fedora builds the GStreamer backend, and the MP3s Flowtunes
# writes are decoded by gstreamer1-plugins-good (mpg123) with the audio sink
# there too, so the RPM must pull them in explicitly.
t "flowtunes requires Fedora's GStreamer MP3 and audio plugins" python3 -c "
spec = open('fedora/rpm/flowtunes/flowtunes.spec').read()
for line in ('Requires:       gstreamer1-plugins-base',
             'Requires:       gstreamer1-plugins-good',
             'Requires:       qt6-qtmultimedia',
             'Requires:       /usr/bin/ffmpeg',
             'BuildRequires:  qt6-qtshadertools-devel'):
    assert line in spec, 'missing ' + line
assert '--target %{name}' in spec, 'the tests are upstream CI: build only the app target'
"
# A base-manifest entry whose equivalent is installed must not be forced: dnf
# reports a hard conflict and the whole backfill fails (see the ffmpeg case
# above). omarchy_fedora_install_list skips those instead.
t "base manifest skips an entry replaced by an installed package" bash -c '
  . fedora/scripts/lib/deps.sh
  [ "$(_omarchy_manifest_replaced_by ffmpeg-free)" = ffmpeg ]
  [ "$(_omarchy_manifest_replaced_by nodejs22-bin)" = nodejs ]
  [ "$(_omarchy_manifest_replaced_by nodejs22-npm-bin)" = nodejs-npm ]
  [ -z "$(_omarchy_manifest_replaced_by bash)" ]
  # Pretend the replacement is installed: the test must not depend on what
  # this machine (or the CI container) happens to have.
  rpm() { return 0; }
  f="$(mktemp)"
  printf "%s\n" ffmpeg-free bash > "$f"
  out="$(omarchy_pkg_install() { echo "install:$*"; }; omarchy_fedora_install_list "$f" 2>&1)"
  rm -f "$f"
  [[ "$out" == *"install:bash"* ]]
  [[ "$out" != *"install:ffmpeg-free"* ]]
  [[ "$out" == *"already provided by installed"* ]]
'

# Fedora 45+ ships a nodejs meta that Conflicts with the versioned stream's
# -bin packages; Fedora 44 has only the stream. The installer must pick by what
# the repository offers, and swap a machine still on the -bin pair in one
# transaction so node/npm never disappear.
t "node/npm follow Fedora's nodejs meta where the repository has it" bash -c '
  . fedora/scripts/lib/deps.sh
  calls=""
  omarchy_pkg_install() { calls="install:$*"; }

  # 45, fresh: the meta is in the repository, nothing installed yet
  rpm() { return 1; }
  _omarchy_dnf() { echo nodejs; }
  calls=""
  omarchy_fedora_install_nodejs
  [ "$calls" = "install:nodejs nodejs-npm" ] || { echo "meta: $calls" >&2; exit 1; }

  # 45, previously on the -bin pair (so the meta is not installed): one
  # --allowerasing transaction swaps it
  rpm() { case "$*" in *nodejs22-bin*) return 0 ;; esac; return 1; }
  calls=""
  _omarchy_dnf() { case "$*" in *repoquery*) echo nodejs ;; *) calls="dnf:$*" ;; esac; }
  omarchy_fedora_install_nodejs
  [ "$calls" = "dnf:install -y --allowerasing nodejs nodejs-npm" ] || { echo "swap: $calls" >&2; exit 1; }

  # 44, no meta: the versioned stream provides the unversioned commands
  rpm() { return 1; }
  _omarchy_dnf() { return 0; }
  calls=""
  omarchy_fedora_install_nodejs
  [ "$calls" = "install:nodejs22-bin nodejs22-npm-bin" ] || { echo "44: $calls" >&2; exit 1; }
'

t "fedora/rpm/manifest.yaml parses" python3 -c "
import glob, os, yaml
d = yaml.safe_load(open('fedora/rpm/manifest.yaml'))
assert 'packages' in d
for name, p in d['packages'].items():
    for k in ('repo','language','build','binary','license','status'):
        assert k in p, (name, k)
    assert os.path.isfile(f'fedora/rpm/{name}/{name}.spec'), f'missing spec {name}'
# omarchy-fedora is the payload (docs/CHANNELS_DESIGN.md), not a first-party
# app: its own workflow builds it from this repository.
specs = sorted(os.path.basename(os.path.dirname(s)) for s in glob.glob('fedora/rpm/*/*.spec'))
orphans = [s for s in specs if s not in d['packages'] and s != 'omarchy-fedora']
assert not orphans, f'specs without a manifest entry: {orphans}'
"
# Every manifest package must have a matching <pkg>/<pkg>.spec.
t "COMPATIBILITY.md first-party versions match the manifest" python3 -c "
import re, yaml
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
alias = {'try (tobi-try)': 'tobi-try'}
bad = []
for line in open('COMPATIBILITY.md'):
    m = re.match(r'\|\s*([^|]+?)\s*\|\s*v?([0-9][^|\s]*)\s*\|', line)
    if not m:
        continue
    name = m.group(1).strip()
    key = alias.get(name, name)
    if key in man and str(man[key].get('version')) != m.group(2).strip():
        bad.append((name, m.group(2).strip(), man[key].get('version')))
assert not bad, 'doc versions drifted from manifest.yaml: %r' % (bad,)
"
t "build-rpm.sh bash -n" bash -n fedora/rpm/build-rpm.sh
t "build-in-container.sh bash -n" bash -n fedora/rpm/build-in-container.sh
t "verify-in-containers.sh bash -n" bash -n fedora/rpm/verify-in-containers.sh
t "auto-update.sh --verify builds in containers, not on the host" \
  grep -qx 'CONTAINER_BUILD="$RPM_DIR/verify-in-containers.sh"' fedora/rpm/copr/auto-update.sh
t "build-rpm-in-ci.sh bash -n" bash -n fedora/rpm/build-rpm-in-ci.sh
t "install-rpms.sh bash -n" bash -n fedora/rpm/install-rpms.sh
t "vendor-rust.sh bash -n" bash -n fedora/rpm/vendor-rust.sh
t "copr/create-project.sh bash -n" bash -n fedora/rpm/copr/create-project.sh
t "copr/submit-builds.sh bash -n" bash -n fedora/rpm/copr/submit-builds.sh
t "copr/check-updates.sh bash -n" bash -n fedora/rpm/copr/check-updates.sh
t "copr/delete-retired.sh bash -n" bash -n fedora/rpm/copr/delete-retired.sh
# list-packages JSON is an array of objects; the presence check must compare the
# "name" field. A bare 'name in list' compares against the dicts and is never
# true, so every delete is silently skipped as "already absent".
t "copr/delete-retired.sh checks the package name field" python3 -c "
s = open('fedora/rpm/copr/delete-retired.sh').read()
assert 'any(p.get(\"name\")==sys.argv[1]' in s, 'presence check must compare the name field'
assert 'sys.argv[1] in json.load(sys.stdin)' not in s, 'broken bare-membership test'
"
# The COPR keeps retired packages until explicitly deleted; retired-packages.conf
# drives delete-retired.sh. Guard that the packages we retired are listed.
t "copr/retired-packages.conf lists retired COPR packages" python3 -c "
names = [l.split('#')[0].strip() for l in open('fedora/rpm/copr/retired-packages.conf') if l.split('#')[0].strip()]
assert 'elsewhen' in names, 'elsewhen must be listed for COPR deletion'
assert 'openai-codex-bin' in names, 'openai-codex-bin must be listed for COPR deletion'
assert 'tensaku' in names, 'tensaku must be listed for COPR deletion'
assert 'folio' in names, 'the old folio COPR package must be deleted (renamed to omarchy-folio)'
assert 'pi-coding-agent' in names, 'the old pi-coding-agent COPR package must be deleted (renamed to omarchy-pi-coding-agent)'
"
# A backtick inside a double-quoted 'python3 -c "..."' body is a shell command
# substitution, not text: bash runs a program named after the word. That made
# the check above execute /usr/bin/folio (installed from our own COPR) and hang
# the whole suite. Comment lines inside those bodies count too, so this file
# uses apostrophes instead of backticks everywhere; keep it that way.
t "static.sh contains no shell backticks" python3 -c "
bt = chr(96)
bad = [i for i, line in enumerate(open('fedora/tests/static.sh'), 1) if bt in line]
assert not bad, 'a backtick runs as a command (even in a comment inside a quoted body): %s' % bad
"
# auto-update.sh can prune those packages from the COPR as part of its run.
t "auto-update.sh supports --prune-retired" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert '--prune-retired' in s, 'flag missing'
assert 'delete-retired.sh' in s, 'prune must call delete-retired.sh'
"
# A package can be pinned at its packaged version with 'hold:' while upstream's
# new release needs a dependency we cannot get yet (titlebars 0.3.0 needs
# Hyprland 0.57 headers; nett00n/hyprland still ships 0.56.2). Both the updater
# and the drift report must honour it, otherwise every run re-bumps the package
# and the COPR build fails again.
t "manifest holds carry a reason" python3 -c "
import yaml
d = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for n, p in d.items():
    if 'hold' in p:
        assert isinstance(p['hold'], str) and p['hold'].strip(), n
"
t "auto-update.sh skips held packages" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert 'if name in held' in s, 'updater must skip hold: packages'
"
# Vendor packages with no GitHub release (openai-codex-desktop) are tracked via
# 'omarchy_pkg:', reading pkgver= from omacom/omarchy-pkgs. Guard the mechanism
# so a future edit can't silently drop them back to (manual)/(unknown).
t "omarchy_pkg packages track the omacom/omarchy-pkgs pkgver" python3 -c "
import yaml
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
assert man['openai-codex-desktop'].get('omarchy_pkg') == 'openai-codex-desktop', 'omarchy_pkg missing'
s = open('fedora/rpm/copr/auto-update.sh').read()
assert 'def latest_pkgbuild' in s and 'pkgver=' in s, 'auto-update.sh must read pkgver='
c = open('fedora/rpm/copr/check-updates.sh').read()
assert 'latest_pkgbuild' in c and 'omarchy_pkg' in c, 'check-updates.sh must track omarchy_pkg'
"
# A run with nothing to bump used to print only \"all verified packages current\",
# which reads as if the checklist had been skipped. Every verified package now
# gets a row (ok / BUMP / HELD / SKIPPED / (unknown) / (manual)), so it is
# visible that omasnap, omawrite, ... were checked and why any was left alone.
t "auto-update.sh plans every verified package, not just the bumps" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert 'rows = []' in s and 'rows.append' in s, 'checklist rows missing'
assert 'for name, oldver, tag, status in rows' in s, 'the plan table must iterate every row'
assert '\"ok\"' in s, 'current packages need an ok row'
assert '(manual)' in s, 'vendor-URL packages must appear in the checklist'
assert '(no releases or tags)' in s, 'a repo with neither must show up instead of vanishing'
assert s.index('for name, oldver, tag, status in rows') < s.index('package(s) to bump'), \
    'the table must print before the summary'
"
# A run that exhausts GitHub's unauthenticated 60 requests/hour used to print
# \"?\" for every package after the cutoff, which reads as \"no update check ran\".
# Reuse the gh CLI login and abort loudly on a failed request instead.
t "auto-update.sh authenticates via gh and fails loudly on API errors" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert 'gh auth token' in s, 'must reuse the gh CLI token when the env has none'
assert 'class ApiError' in s and 'except ApiError' in s, 'API errors must be distinguishable'
assert 'GitHub API request failed' in s, 'a failed lookup must be explained'
assert 'could not check' in s and 'sys.exit(2)' in s, 'must abort instead of reporting unknown'
"
# COMPATIBILITY.md's version table is enforced against manifest.yaml by this
# suite; the bump writer must update it in the same write-once step, or every
# auto-update commit lands with a red static job (owe 0.2.20, titlebars 0.6.0).
t "auto-update.sh syncs COMPATIBILITY.md with bumped versions" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert 'COMPATIBILITY.md' in s, 'must update the doc table'
assert 'update_compat_version' in s, 'must rewrite the version rows'
assert 'compat_path' in s, 'must read/write the doc path'
assert 'COMPATIBILITY.md row for' in s, 'must warn when a bumped package has no row'
assert 'try (tobi-try)' in s, 'must handle the try row alias'
"
t "check-updates.sh reports API failures instead of (unknown)" python3 -c "
s = open('fedora/rpm/copr/check-updates.sh').read()
assert 'gh auth token' in s, 'must reuse the gh CLI token when the env has none'
assert 'class ApiError' in s and 'GitHub API request failed' in s, \
    'a 403/rate limit must not read as a package with no newer version'
"
t "check-updates.sh marks held packages HELD" python3 -c "
s = open('fedora/rpm/copr/check-updates.sh').read()
assert 'HELD' in s and 'hold' in s, 'drift report must mark holds'
"
# Without a token the report hits GitHub's 60 req/hour unauthenticated limit
# (~2 per upstream repo) and prints (unknown) for everything.
t "check-updates.sh honours GITHUB_TOKEN" python3 -c "
s = open('fedora/rpm/copr/check-updates.sh').read()
assert 'GITHUB_TOKEN' in s and 'Authorization' in s, 'token support missing'
"
# Native plugins are tied to their trigger's headers, not their own version:
# titlebars 0.3.0-1 loaded against hyprland 0.57.0-4's headers, then failed with
# a "Version mismatch" once 0.57.0-5 moved aquamarine 0.16 / hyprgraphics 0.6.
# Keep the rebuild_on metadata and the check that acts on it.
t "manifest rebuild_on entries are well formed" python3 -c "
import yaml
d = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for n, p in d.items():
    if 'rebuild_on' not in p:
        continue
    trig = p['rebuild_on']
    assert isinstance(trig, list) and trig, n
    for t in trig:
        assert isinstance(t, dict), n
        if 'fedora' in t:
            assert t['fedora'] and set(t) == {'fedora'}, n
            continue
        assert t.get('copr', '').count('/') == 1, n
        assert t.get('package'), n
        assert set(t) <= {'copr', 'package', 'gate'}, n
    assert any(not (isinstance(t, dict) and t.get('gate')) for t in trig), n + ': only gates'
"
# Apps linking Qt's private API (Qt_6.N_PRIVATE_API) block Fedora's next Qt
# update until rebuilt, and so does nett00n's quickshell. Rebuilding ours first
# let dnf downgrade quickshell to Fedora's old snapshot (Qt 6.12.1, Dec 2026),
# so they rebuild only once Qt and quickshell have both moved.
t "Qt private-API apps rebuild for Qt only after quickshell" python3 -c "
import yaml
d = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for n in ('omarchy-folio', 'qtengine'):
    trig = d[n].get('rebuild_on') or []
    assert {'fedora': 'qt6-qtbase'} in trig, n
    assert {'fedora': 'qt6-qtdeclarative'} in trig, n
    assert {'copr': 'whelanh/omarchy', 'package': 'quickshell', 'gate': True} in trig, n
"
# A plain dnf upgrade downgrades a package to satisfy the rest: with folio
# rebuilt for Qt 6.12, it swapped nett00n's quickshell 0.3.2 for Fedora's
# 0.2.1 snapshot, which cannot load the Omarchy shell. Hold instead.
t "omarchy_pkg_upgrade never downgrades to resolve an upgrade" python3 -c "
import re
s = open('fedora/scripts/lib/pkg.sh').read()
body = s[s.index('omarchy_pkg_upgrade() {'):]
body = body[:body.index('\\n}')]
calls = re.findall(r'upgrade -y.*', body)
assert len(calls) == 3, calls
assert all('allow_downgrade=False' in c for c in calls), calls
"
# Nor does an install: dnf rolled Qt back to 6.10 to install an old fcitx5-qt,
# and qtengine then had no Qt it could use.
t "omarchy_pkg_install never downgrades to install a package" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  . fedora/scripts/lib/pkg.sh
  _omarchy_dnf() { echo "$*" >>"$d/calls"; }
  omarchy_pkg_enable_repo() { :; }
  dnf() { echo dnf5; }
  for src in fedora copr repo; do _omarchy_pkg_native_install "$src" foo some/repo; done
  [ "$(grep -c "^install " "$d/calls")" = 3 ] || exit 1
  ! grep "^install " "$d/calls" | grep -v "allow_downgrade=False"
'
# A package Fedora cannot install today must neither stop setup nor stay
# missing: it is recorded and every update retries it until it is there.
t "setup records packages it cannot install, updates fill the gap" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  export OMARCHY_FEDORA_MISSING_FILE="$d/state/missing"
  . fedora/scripts/lib/deps.sh
  sudo() { "$@"; }
  rpm() { local p="${@: -1}"; echo "$p" >>"$d/asked"; ! grep -qxF -- "$p" "$d/broken"; }
  omarchy_pkg_install() { echo "$*" >>"$d/installs"; }
  : >"$d/broken"; : >"$d/installs"
  omarchy_fedora_retry_missing && [ ! -s "$d/installs" ] || exit 1      # no record: nothing retried
  omarchy_fedora_record_missing && [ ! -e "$OMARCHY_FEDORA_MISSING_FILE" ] || exit 1
  printf "%s\n" fcitx5-qt omasnap >"$d/broken"
  omarchy_fedora_record_missing || exit 1                              # not core: setup goes on
  [ "$(paste -sd" " "$OMARCHY_FEDORA_MISSING_FILE")" = "fcitx5-qt omasnap" ] || exit 1
  omarchy_fedora_record_missing --no-firstparty && [ "$(cat "$OMARCHY_FEDORA_MISSING_FILE")" = fcitx5-qt ] || exit 1
  omarchy_fedora_retry_missing && [ "$(cat "$d/installs")" = fcitx5-qt ] || exit 1
  [ "$(cat "$OMARCHY_FEDORA_MISSING_FILE")" = fcitx5-qt ] || exit 1      # still broken: kept
  : >"$d/broken"; omarchy_fedora_retry_missing && [ ! -e "$OMARCHY_FEDORA_MISSING_FILE" ] || exit 1
  for c in $OMARCHY_FEDORA_CORE; do                                    # core: named, and fatal
    omarchy_fedora_package_set | grep -qxF "$c" || exit 1
    echo "$c" >"$d/broken"; ! omarchy_fedora_record_missing 2>"$d/err" && grep -q "without: $c$" "$d/err" || exit 1
  done
'
t "titlebars declares its hyprland rebuild trigger" python3 -c "
import yaml
p = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']['omarchy-hyprland-titlebars']
assert p.get('rebuild_on') == [{'copr': 'nett00n/hyprland', 'package': 'hyprland'}]
"
t "check-updates.sh supports --rebuilds" python3 -c "
s = open('fedora/rpm/copr/check-updates.sh').read()
assert '--rebuilds' in s and 'rebuild_on' in s and '--porcelain' in s
"
t "auto-update.sh rebuilds rebuild_on dependents" python3 -c "
s = open('fedora/rpm/copr/auto-update.sh').read()
assert '--no-rebuilds' in s and '--rebuilds' in s, 'rebuild wiring missing'
assert 'Automatic rebuild against' in s, 'rebuild changelog entry missing'
"
for pkg in $(python3 -c "
import yaml; d=yaml.safe_load(open('fedora/rpm/manifest.yaml'))
print(' '.join(sorted(d['packages'].keys())))
"); do
  t "spec: $pkg" test -f "fedora/rpm/$pkg/$pkg.spec"
  # every spec must declare Name equal to the dir name and a valid changelog
  t "spec name/date: $pkg" python3 -c "
import re
spec = open('fedora/rpm/$pkg/$pkg.spec').read()
assert re.search(r'^Name:\\s+\\S+', spec, re.M), 'missing Name'
assert re.search(r'^\\* [A-Z][a-z]{2} [A-Z][a-z]{2} [0-9]{2} [0-9]{4} whelanh', spec, re.M), 'bad changelog date'
"
  # every manifest version must match its spec's Version:. Nothing auto-syncs
  # manifest.yaml, so a bumped spec with a stale manifest otherwise drifts
  # silently (check-updates.sh would keep reporting the package OUTDATED).
  t "manifest/spec version: $pkg" python3 -c "
import re, yaml
name = '$pkg'
spec = open('fedora/rpm/$pkg/$pkg.spec').read()
m = re.search(r'^Version:\\s*(\\S+)', spec, re.M)
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages'][name].get('version')
assert m and str(m.group(1)) == str(man), 'drift'
"

  # The newest %changelog entry has to name the release being built, otherwise
  # a hand-edited Release: (or a changelog entry written without bumping it)
  # ships an NEVRA and a changelog that disagree. omasnap 1.26.2 was packaged
  # as -1 for a week while its top entry said -2: the fix never reached the
  # COPR because the version had not moved and the release number was never
  # raised, so the failed build was the only thing anyone saw.
  t "spec changelog matches Version-Release: $pkg" python3 -c "
import re
spec = open('fedora/rpm/$pkg/$pkg.spec').read()
ver = re.search(r'(?m)^Version:\\s*(\\S+)', spec).group(1)
rel = re.search(r'(?m)^Release:\\s*(\\S+)', spec).group(1).split('%')[0]
entry = re.search(r'(?m)^\\*\\s+\\w+\\s+\\w+\\s+\\d+\\s+\\d+\\s+.+?\\s+-\\s+(\\S+)\\s*$', spec)
assert entry, 'no %changelog entry'
assert entry.group(1) == ver + '-' + rel, (
    'top changelog entry is %s but the spec builds %s-%s' % (entry.group(1), ver, rel))
"
done

# playwright-cli vendors npm dependencies at the exact version its package.json
# pins; a bump of Version alone would package a mismatched pair.
t "npm_pin.py moves a pinned npm dependency with its package, and never guesses" python3 -B -c "
import re, sys, yaml
sys.path.insert(0, 'fedora/rpm/copr')
import npm_pin
pkgs = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
pin = pkgs['playwright-cli']['npm_pin']
get = lambda deps: (lambda url: {'dependencies': deps})
new = '1.67.0-alpha-2026-12-17'
assert npm_pin.resolve(pin, '9.9.9', get({'playwright': new, 'playwright-core': new})) == new
for deps in ({'playwright': new}, {'playwright': new, 'playwright-core': '1.0.0'},
             {'playwright': '^1.2.3', 'playwright-core': '^1.2.3'},
             {'playwright': new, 'playwright-core': new, 'other': new}):
    try:
        npm_pin.resolve(pin, '9.9.9', get(deps))
    except npm_pin.PinError:
        continue
    raise SystemExit('accepted ' + str(deps))
spec = open('fedora/rpm/playwright-cli/playwright-cli.spec').read()
assert '%global pwver   9.9.9-x' in npm_pin.set_macro(spec, pin['macro'], '9.9.9-x')
"

echo "== auto-update repairs a Release: that lags the changelog (spec_release.py) =="
# The rule auto-update.sh applies before submitting: if the newest %changelog
# entry names the same Version with a higher Release, the entry already
# describes the work, so Release: is raised to match. Anything else is reported
# rather than guessed. Exercised directly so the repair path is covered without
# a network call or a real COPR submission.
t "spec_release.py reconciles Release: with the newest changelog entry" python3 -c "
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('spec_release', 'fedora/rpm/copr/spec_release.py')
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
base = ('Name: demo\\nVersion: 1.2.3\\nRelease: 1%{?dist}\\n%changelog\\n'
        '* Fri Nov 20 2026 A B <a@b> - 1.2.3-2\\n- fix the packaging\\n')
assert m.analyze(base)['state'] == 'repair', m.analyze(base)
fixed, info = m.fix_text(base)
assert 'Release: 2%{?dist}' in fixed, fixed
assert m.analyze(fixed)['state'] == 'ok'
assert m.analyze(base.replace('Release: 1', 'Release: 2'))['state'] == 'ok'
stale = base.replace('Release: 1', 'Release: 3')
assert m.analyze(stale)['state'] == 'stale', m.analyze(stale)
try:
    m.fix_text(stale)
    raise SystemExit('a stale changelog must not be auto-repaired')
except ValueError:
    pass
"
t "auto-update.sh repairs and resubmits Release: lagging the changelog" bash -c '
  grep -q "import spec_release" fedora/rpm/copr/auto-update.sh
  grep -q "REPAIR_PLAN" fedora/rpm/copr/auto-update.sh
  grep -q "spec_release.fix_text" fedora/rpm/copr/auto-update.sh
'

t "screensaver branding is upstream's logo.txt, and the old omadora wordmark is replaced" python3 -c "
src = open('fedora/scripts/install.sh').read()
body = src[src.index('# Seed Omarchy branding'):src.index('# Upstream migrations. A first install')]
assert 'logo=/usr/share/omarchy/logo.txt' in body
assert 'omarchy-ascii omadora |' not in body and 'omarchy-ascii omadora >' not in body
assert '_branding_is_old_wordmark' in body
"
echo "== RPM payload tree (fedora/scripts/build-tree.sh) =="
t "build-tree assembles the RPM payload with the package paths, not the build directory" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  PATH="$PWD/fedora/tests/stubs:$PATH" bash fedora/scripts/build-tree.sh --destdir "$d" --version 4.6.1-test >/dev/null
  t=$d/usr/share/omarchy; r=$d/usr/share/omarchy-fedora
  # The overlay and shims are applied, pointing at the installed layer.
  grep -q "/usr/share/omarchy-fedora/fedora/scripts/update-system-pkgs.sh" "$t/bin/omarchy-update-system-pkgs"
  grep -q "\. \"/usr/share/omarchy-fedora/fedora/scripts/lib/pkg.sh\"" "$t/bin/omarchy-pkg-add"
  ! grep -rqF "$PWD" "$t" "$r" "$d/etc"
  ! grep -rqF "@OMARCHY_FEDORA_ROOT@" "$t/bin"
  [ "$(cat "$t/version")" = 4.6.1-test ]
  [ ! -e "$t/.github" ]
  # Commands on PATH are absolute links into the tree.
  [ "$(readlink "$d/usr/bin/omarchy-update")" = ../share/omarchy/bin/omarchy-update ]
  [ "$(find "$d/usr/bin" -type l | wc -l)" = "$(find "$t/bin" -maxdepth 1 -name "omarchy*" | wc -l)" ]
  # The Fedora layer, without the build-only parts; upstream resolves to the tree.
  [ -f "$r/fedora/scripts/update-system-pkgs.sh" ] && [ -f "$r/fedora/mappings/packages.yaml" ]
  [ ! -e "$r/fedora/tests" ] && [ ! -e "$r/fedora/rpm" ]
  [ "$(readlink "$r/upstream")" = ../omarchy ]
  # A marker per shipped migration for accounts created later.
  [ "$(ls "$d/etc/skel/.local/state/omarchy/migrations" | wc -l)" = "$(ls upstream/migrations/*.sh | wc -l)" ]
'
t "make-srpm fills the Edge spec: snapshot version, upstream commit, Recommends" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  OMARCHY_FEDORA_TAG=v4.6.1 OMARCHY_FEDORA_SPEC_ONLY=1 bash fedora/rpm/omarchy-fedora/make-srpm.sh edge "$d" >/dev/null
  s=$d/omarchy-fedora.spec
  grep -qE "^Version: +4\.6\.1\^[0-9]{12}git[0-9a-f]{8}$" "$s"
  grep -qE "^Release: +1%\{\?dist\}$" "$s"
  # The upstream commit comes from the subtree squash commit, which a shallow
  # clone (CI) does not have; COPR and the payload-rpm job use full clones.
  if [ "$(git rev-parse --is-shallow-repository)" = true ]; then
    grep -qE "^%global omarchy_version v4\.6\.1(-[0-9a-f]{10})?$" "$s"
  else
    grep -qE "^%global omarchy_version v4\.6\.1-[0-9a-f]{10}$" "$s"
  fi
  grep -q "^%global channel edge$" "$s" && grep -q "^%global upstream_dir upstream$" "$s"
  ! grep -v "^#" "$s" | grep -v "noreply@" | grep -q "@[A-Z_]*@"
  [ "$(grep -c "^Recommends:" "$s")" -gt 100 ]
  ! grep -qE "^Recommends: +@" "$s"
  # Recommends are the install set: a retired package is never recommended.
  . fedora/scripts/lib/deps.sh
  for p in $(sed -n "s/^Recommends: *//p" "$s"); do ! omarchy_fedora_is_retired "$p" || { echo "$p is retired"; exit 1; }; done
  # The COPR Makefile picks the channel from the spec name.
  [ "$(readlink fedora/rpm/omarchy-fedora/omarchy-fedora-edge.spec)" = omarchy-fedora.spec ]
  grep -q "filter omarchy-fedora.spec" .copr/Makefile
'
# Fedora rpmbuild clamps every file's mtime to SOURCE_DATE_EPOCH, taken from
# the newest changelog entry. With this spec's single frozen entry every
# release would ship the same mtimes and mtime-keyed caches would keep old
# code: Quickshell's ~/.cache/quickshell/qmlcache did, running the previous
# release's compiled Model.js after Elsewhen changed. The tarball is
# git archive output, so its file mtimes are HEAD's commit time; the spec
# must let them through.
t "payload spec does not clamp mtimes to the changelog SOURCE_DATE_EPOCH" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  OMARCHY_FEDORA_TAG=v4.6.1 OMARCHY_FEDORA_SPEC_ONLY=1 bash fedora/rpm/omarchy-fedora/make-srpm.sh edge "$d" >/dev/null
  s=$d/omarchy-fedora.spec
  grep -qx "%global source_date_epoch_from_changelog 0" "$s"
  grep -qx "%global clamp_mtime_to_source_date_epoch 0" "$s"
'
# The payload owns /usr/bin/omarchy-* for every upstream command; a COPR app
# that ships one of those names would conflict with it.
t "no first-party RPM installs a /usr/bin name the payload owns" bash -c '
  for n in $(ls fedora/rpm/*/*.spec | grep -v /omarchy-fedora/ | xargs grep -ho "%{_bindir}/omarchy[a-zA-Z0-9_-]*" | sed "s|.*/||" | sort -u); do
    [ ! -e "upstream/bin/$n" ] && [ ! -e "upstream-stable/bin/$n" ] || { echo "$n is both upstream and in a COPR spec"; exit 1; }
  done
'
# --upstream selects the tree for everything: the copy and the overlay built
# from it (Stable packages upstream-stable/ with the same Fedora layer).
t "build-tree builds the overlay from the --upstream tree it packages" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  mkdir -p "$d/up/bin" "$d/up/migrations"
  { cat upstream/bin/omarchy-update; echo "# selected-tree-marker"; } > "$d/up/bin/omarchy-update"
  PATH="$PWD/fedora/tests/stubs:$PATH" bash fedora/scripts/build-tree.sh --destdir "$d/root" --upstream "$d/up" >/dev/null
  grep -q "selected-tree-marker" "$d/root/usr/share/omarchy/bin/omarchy-update"
  grep -q "generated from upstream bin/omarchy-update" "$d/root/usr/share/omarchy/bin/omarchy-update"
  [ ! -e "$d/root/usr/share/omarchy/bin/omarchy-update-system-pkgs" ]
'
# Phase 2, stage 3: Stable packages upstream-stable/, the latest release tag,
# with the same Fedora layer.
t "upstream-stable/ is a subtree at the release tag it records" bash -c '
  set -e
  grep -qxE "v[0-9]+(\.[0-9]+)+" upstream-stable/.omarchy-fedora-tag
  [ -d upstream-stable/bin ] && [ -f upstream-stable/bin/omarchy-update ]
  if [ "$(git rev-parse --is-shallow-repository)" = false ]; then
    git log -1 --format=%B --grep="git-subtree-dir: upstream-stable\$" | grep -qE "^git-subtree-split: [0-9a-f]{40}$"
  fi
'
t "build-tree compiles upstream/cmd, lowering a go line newer than the installed Go" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  . fedora/scripts/lib/go-cores.sh
  export PATH="$PWD/fedora/tests/stubs:$PATH"
  mkdir -p "$d/up/cmd/omarchy-x" "$d/bin"
  printf "module omarchy-x\n\ngo 1.27\n" > "$d/up/cmd/omarchy-x/go.mod"
  printf "#!/bin/bash\nexec omarchy-x-core set \"\$@\"\n" > "$d/bin/omarchy-x-set"
  [ "$(omarchy_fedora_missing_go_cores "$d/bin")" = omarchy-x-core ]
  STUB_GO_MINOR=26 omarchy_fedora_build_go_cores "$d/up" "$d/bin"
  grep -qx "# go 1.26.0" "$d/bin/omarchy-x-core"
  [ -z "$(omarchy_fedora_missing_go_cores "$d/bin")" ]
  STUB_GO_MINOR=28 omarchy_fedora_build_go_cores "$d/up" "$d/bin"
  grep -qx "# go 1.27" "$d/bin/omarchy-x-core"
  grep -qx "go 1.27" "$d/up/cmd/omarchy-x/go.mod"
'
t "a Go program with outside modules builds from the vendored copy, and not without it" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  . fedora/scripts/lib/go-cores.sh
  export PATH="$PWD/fedora/tests/stubs:$PATH" STUB_GO_MODULES=1
  mkdir -p "$d/up/cmd/omarchy-x" "$d/up/cmd/omarchy-y"
  printf "module omarchy-x\n\ngo 1.26\n\nrequire example.org/m v1.0.0\n" > "$d/up/cmd/omarchy-x/go.mod"
  printf "module omarchy-y\n\ngo 1.26\n" > "$d/up/cmd/omarchy-y/go.mod"
  ! omarchy_fedora_build_go_cores "$d/up" "$d/bin" 2>/dev/null
  omarchy_fedora_vendor_go_cores "$d/up" "$d/vendor"
  [ -f "$d/vendor/omarchy-x/vendor/modules.txt" ] && [ ! -e "$d/vendor/omarchy-y" ]
  omarchy_fedora_build_go_cores "$d/up" "$d/bin" "$d/vendor"
  [ -x "$d/bin/omarchy-x-core" ] && [ -x "$d/bin/omarchy-y-core" ]
  [ ! -e "$d/up/cmd/omarchy-x/vendor" ]
  # The RPM: fetched into the SRPM, used by the offline build.
  grep -q "^omarchy_fedora_vendor_go_cores " fedora/rpm/omarchy-fedora/make-srpm.sh
  grep -q "OMARCHY_GO_VENDOR=\"\$PWD/go-vendor\" bash fedora/scripts/build-tree.sh" fedora/rpm/omarchy-fedora/omarchy-fedora.spec
'
t "the agent desktop starts accessibility from where Fedora keeps it" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  . fedora/scripts/lib/go-cores.sh
  export PATH="$PWD/fedora/tests/stubs:$PATH"
  cp -r upstream/default/computer "$d/computer"
  omarchy_fedora_fix_arch_paths "$d/computer"
  grep -q "exec /usr/libexec/at-spi-bus-launcher" "$d/computer/dbus/org.a11y.Bus.service"
  _omarchy_fedora_stage_go_core upstream/cmd/omarchy-computer "$d/src"
  grep -q "/usr/libexec/at-spi2-registryd" "$d/src/desktop.go"
  ! grep -rqE "/usr/lib/at-spi" "$d"
  # Both ways in: the package and a checkout.
  grep -q "^omarchy_fedora_fix_arch_paths " fedora/scripts/build-tree.sh
  grep -q "omarchy_fedora_fix_arch_paths .* \"\$dest/default\"" fedora/scripts/install.sh
'
t "a person without sudo rights can be deleted or made standard" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  python3 fedora/scripts/lib/overlay.py build --root /opt/omf --out "$d" 2>/dev/null
  bash -n "$d/omarchy-user-helper"
  # As sudo 1.9.17 answers: no rights, and exit code 0.
  sudo() { echo "User kid is not allowed to run sudo on box."; }
  eval "$(sed -n "/^sudo_grants() {/,/^}/p" "$d/omarchy-user-helper")"
  out=$(sudo_grants kid); [ -z "$out" ]
  sudo() { printf "User kid may run the following commands on box:\n    (ALL) ALL\n"; }
  [ "$(sudo_grants kid)" = "    (ALL) ALL" ]
  sudo() { echo "sudo: a password is required"; return 1; }
  ! sudo_grants kid
'
t "every core a command wraps has its source in upstream/cmd" bash -c '
  for tree in upstream upstream-stable; do
    for core in $(grep -hoE "^exec omarchy-[a-z0-9-]+-core\b" "$tree"/bin/omarchy-* | sed "s/^exec //" | sort -u); do
      [ -f "$tree/cmd/${core%-core}/go.mod" ] || { echo "$tree: $core"; exit 1; }
    done
  done
'
t "build-tree packages upstream-stable/ with the Fedora layer" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  PATH="$PWD/fedora/tests/stubs:$PATH" bash fedora/scripts/build-tree.sh --destdir "$d" --upstream upstream-stable --version v4.6.1-test >/dev/null
  t=$d/usr/share/omarchy
  cmp -s upstream-stable/bin/omarchy-menu "$t/bin/omarchy-menu"
  grep -q "/usr/share/omarchy-fedora/fedora/scripts/update-system-pkgs.sh" "$t/bin/omarchy-update-system-pkgs"
  [ ! -e "$t/.omarchy-fedora-tag" ]
  for f in "$t"/bin/*fingerprint*; do ! grep -v "^ *#" "$f" | grep -qE "pacman -(S|Qqo)\b"; done
  [ "$(ls "$d/etc/skel/.local/state/omarchy/migrations" | wc -l)" = "$(ls upstream-stable/migrations/*.sh | wc -l)" ]
'
t "make-srpm fills the Stable spec: release version, revision, the Stable tree" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  OMARCHY_FEDORA_SPEC_ONLY=1 bash fedora/rpm/omarchy-fedora/make-srpm.sh stable "$d" >/dev/null
  s=$d/omarchy-fedora.spec
  tag=$(cat upstream-stable/.omarchy-fedora-tag)
  grep -qx "Version: *${tag#v}" "$s"
  grep -qE "^Release: +[0-9]+%\{\?dist\}$" "$s"
  grep -q "^%global channel stable$" "$s" && grep -q "^%global upstream_dir upstream-stable$" "$s"
  ! grep -v "^#" "$s" | grep -v "noreply@" | grep -q "@[A-Z_]*@"
  # Each SRPM carries only its own tree.
  grep -q "\":(exclude)\$other_dir\"" fedora/rpm/omarchy-fedora/make-srpm.sh
'
t "upstream-stable migrations all get a decision" bash -c '
  set -e
  out=$(bash fedora/scripts/lib/upstream-migrations.sh report upstream-stable/migrations/*.sh)
  [ "$(grep -cE "^(run|skip|review) " <<<"$out")" = "$(ls upstream-stable/migrations/*.sh | wc -l)" ]
'
# Phase 2, stage 1c: install.sh and the update step run from the RPM.
t "omarchy-fedora-setup runs the packaged install.sh, which skips what the RPM owns" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  PATH="$PWD/fedora/tests/stubs:$PATH" bash fedora/scripts/build-tree.sh --destdir "$d/root" --root "$d/layer" >/dev/null
  L="$d/root$d/layer"
  [ -f "$L/packaged" ] && [ -x "$d/root/usr/bin/omarchy-fedora-setup" ]
  grep -q "^exec bash $d/layer/fedora/scripts/install.sh \"\$@\"$" "$d/root/usr/bin/omarchy-fedora-setup"
  # install.sh refuses anything but Fedora, so the dry run is skipped on
  # the Ubuntu CI runner; the payload-rpm job builds on Fedora.
  # It also needs systemd, which a CI container lacks.
  if grep -q "^ID=fedora" /etc/os-release 2>/dev/null && command -v systemctl >/dev/null; then
    out=$(bash "$L/fedora/scripts/install.sh" --dry-run 2>&1)
    grep -q "Running from the omarchy-fedora package" <<<"$out"
    grep -q "dry-run complete" <<<"$out"
  fi
  # Every call in main to a step the RPM owns is skipped when packaged.
  ! sed -n "/^main() {/,/^}/p" fedora/scripts/install.sh \
    | grep -E "^ *install_omarchy_(tree|update_overlay|bin|pkg_shims|version)\b"
  [ "$(sed -n "/^main() {/,/^}/p" fedora/scripts/install.sh | grep -c "PACKAGED\" = 1 \] || install_omarchy_")" = 9 ]
'
# dnf upgrade replaces the layer while the update runs from it: the update
# finishes with the new copy, and never downloads a tree over the RPM's.
t "the packaged update re-executes after dnf upgrades the payload" as_user bash fedora/tests/packaged-update.sh
t "copr-edge and copr-stable publish their channel's spec, after building it, on changes to its inputs" python3 -c "
import os, yaml
pub = yaml.safe_load(open('.github/workflows/copr-publish.yml'))
steps = [s.get('name', '') for s in pub['jobs']['publish']['steps']]
assert steps.index('Build the SRPM and RPM (as COPR will)') < steps.index('Submit the build')
for wf, pkg, tree, other, exclude in (('copr-edge', 'omarchy-fedora-edge', 'upstream/**', 'upstream-stable/**', None),
                                      ('copr-stable', 'omarchy-fedora', 'upstream-stable/**', 'upstream/**', 'rawhide')):
    w = yaml.safe_load(open('.github/workflows/%s.yml' % wf))
    job = w['jobs']['publish']
    assert job['uses'] == './.github/workflows/copr-publish.yml' and job['secrets'] == 'inherit', wf
    spec = job['with']['spec']
    assert job['with']['package'] == pkg, wf
    assert os.path.isfile(spec) and os.path.basename(spec) == pkg + '.spec', spec
    assert job['with'].get('exclude_chroots') == exclude, wf
    paths = w[True]['push']['paths']  # YAML reads the key on as True
    for p in (tree, 'fedora/**', 'fedora/rpm/omarchy-fedora/**', '.copr/**', '.github/workflows/copr-publish.yml'):
        assert p in paths, (wf, p)
    assert other not in paths, (wf, other)
    assert paths.index('!fedora/rpm/**') < paths.index('fedora/rpm/omarchy-fedora/**')
"
t "the nightly app updates publish only what built, and only that job has the COPR token" python3 -c "
import yaml
w = yaml.safe_load(open('.github/workflows/copr-app-updates.yml'))
jobs = w['jobs']
assert jobs['publish']['needs'] == ['plan', 'build'] and 'if' not in jobs['publish']
assert [n for n, j in jobs.items() if 'secrets.' in str(j)] == ['publish']
assert w['permissions'] == {'contents': 'read'}
assert [n for n, j in jobs.items() if j.get('permissions', {}).get('contents') == 'write'] == ['publish']
assert 'auto-update.sh --yes --bump-only' in str(jobs['plan'])
"
t "upstream-stable-sync pulls only a newer non-rc release, and records it" python3 -c "
import yaml
w = yaml.safe_load(open('.github/workflows/upstream-stable-sync.yml'))
run = '\\n'.join(s.get('run', '') for s in w['jobs']['sync']['steps'])
assert \"grep -v -- '-rc'\" in run and 'sort -V' in run
assert 'git subtree pull --prefix upstream-stable --squash upstream' in run
assert 'upstream-stable/.omarchy-fedora-tag' in run
assert 'bash fedora/tests/static.sh' in run
pr = [s for s in w['jobs']['sync']['steps'] if s.get('uses', '').startswith('peter-evans/create-pull-request')][0]
assert pr['with']['draft'] is True and pr['with']['branch'] == 'upstream-stable-sync'
"
# Phase 2, stage 2: the switch-over from the checkout to the RPM.
t "switch-to-rpm installs the RPM, then removes only unowned files (or defers, changing nothing)" bash fedora/tests/switch-to-rpm.sh
# Phase 2, stage 4: the channel is the installed payload package.
t "channel commands: stable/edge from the installed package, a switch is one dnf swap then update" bash fedora/tests/channel.sh
t "a checkout's install.sh leaves the RPM's files alone once the RPM is installed" bash -c '
  set -e
  grep -q "rpm -q --whatprovides omarchy-fedora-payload" fedora/scripts/install.sh
  sed -n "/^CHECKOUT_UNDER_RPM=0/,/^fi/p" fedora/scripts/install.sh | grep -q "PACKAGED=1"
'
# Dependencies of upstream's own packages (PKGBUILD depends=()) must be mapped
# too; checked offline here against a fixture in upstream's formatting.
t "check-upstream-deps.sh flags an unmapped PKGBUILD dependency, and only that" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  out=$(bash fedora/scripts/check-upstream-deps.sh fedora/tests/fixtures/upstream-deps.PKGBUILD) && exit 1
  [ "$(grep -c "^Unmapped" <<<"$out")" = 1 ] && grep -q ": not-a-real-pkg " <<<"$out"
  grep -v not-a-real-pkg fedora/tests/fixtures/upstream-deps.PKGBUILD > "$d/omarchy.PKGBUILD"
  bash fedora/scripts/check-upstream-deps.sh "$d/omarchy.PKGBUILD" >/dev/null
'
t "check-upstream-deps.sh --list prints the bare depends, which the drift check counts as upstream's" bash -c '
  set -e
  [ "$(bash fedora/scripts/check-upstream-deps.sh --list fedora/tests/fixtures/upstream-deps.PKGBUILD | tr "\n" " ")" = "gum jq not-a-real-pkg omarchy-settings omarchy-speedtest " ]
  grep -q "check-upstream-deps.sh\" --list" fedora/rpm/copr/check-updates.sh
  grep -q "^upstream |= upstream_deps" fedora/rpm/copr/check-updates.sh
'
t "install.sh and build-tree share the shim generators" bash -c '
  set -e
  grep -q "omarchy_fedora_generate_pkg_shims" fedora/scripts/install.sh
  grep -q "omarchy_fedora_generate_pkg_shims" fedora/scripts/build-tree.sh
'

echo "== omarchy-screensaver binary path =="
# Omarchy's bin/omarchy-launch-screensaver execs the literal path
# /usr/lib/omarchy-screensaver/omarchy-screensaver. Arch has no libexec split, so
# upstream packages it under /usr/lib; Fedora's %{_libexecdir} is /usr/libexec,
# and 1.3.1-1 shipped the binary there, where the launcher never looks. Guard
# the destination (and cross-check the launcher once the vendored tree has it).
t "screensaver installs outside %{_libexecdir}" python3 -c "
import re
spec = open('fedora/rpm/omarchy-screensaver/omarchy-screensaver.spec').read()
body = spec.split('%install', 1)[1].split('%changelog')[0]
# comments may mention the macro freely; only real directives count
code = '\n'.join(l for l in body.splitlines() if not l.lstrip().startswith('#'))
dest = '%{_prefix}/lib/omarchy-screensaver/omarchy-screensaver'
assert '%{_libexecdir}' not in code, 'libexecdir is /usr/libexec on Fedora; launcher execs /usr/lib/...'
assert code.count(dest) >= 2, 'install + %files must both use ' + dest
try:
    launcher = open('upstream/bin/omarchy-launch-screensaver').read()
except FileNotFoundError:
    launcher = ''
# cross-check once the vendored tree carries upstream's exec-style launcher
for m in re.finditer(r'^exec (/\S+)', launcher, re.M):
    assert m.group(1) == '/usr/lib/omarchy-screensaver/omarchy-screensaver', m.group(1)
"
echo "== Elsewhen retired upstream (in-tree omarchy.elsewhen) =="
# Upstream moved Elsewhen in-tree as omarchy.elsewhen and drops the separate
# package (upstream/migrations/1790528634.sh). The Fedora elsewhen RPM installed
# the old out-of-tree plugin and duplicated the world clock on fresh installs.
# Guard the retirement: retired-packages.conf prunes it, packages.yaml marks it,
# the old placing migration is gone, and the retire migration renames/dedups.
t "elsewhen retired in retired-packages.conf" python3 -c "
names = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
assert 'elsewhen' in names, 'elsewhen must be retired'
"
t "elsewhen marked RETIRED in packages.yaml" python3 -c "
import yaml
n = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['elsewhen'].get('note','')
assert 'RETIRED' in n, 'elsewhen note must mark RETIRED'
"
t "old elsewhen placing migration removed" bash -c "! ls fedora/migrations/*-elsewhen-plugin.sh >/dev/null 2>&1"
t "elsewhen retire migration renames and dedups" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-elsewhen-retire.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'omacom.elsewhen' in mig and 'omarchy.elsewhen' in mig, 'must rename old id to new'
assert 'dedup' in mig, 'must deduplicate double entries'
assert 'rpm -q elsewhen' in mig, 'must drop the retired RPM'
assert 'omacom-elsewhen' in mig, 'must clean the old cache dir'
assert '.config/omarchy/plugins/omacom.elsewhen' in mig, 'must clean the dev-checkout symlink'
"

# Nix creates 32 build accounts with uids from 30001, and every migration that
# listed users by uid worked through them as people.
t "accounts without a login shell are not people; every step uses one list" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  export OMARCHY_FEDORA_PASSWD="$d/passwd"
  printf "%s\n" root:x:0:0::/root:/bin/bash nixbld1:x:30001:30000::/var/empty:/sbin/nologin \
    svc:x:1500:1500::/srv:/usr/bin/false ann:x:1000:1000::/home/ann:/bin/bash \
    bob:x:1001:1001::/home/bob:/usr/bin/zsh nobody:x:65534:65534::/:/sbin/nologin \
    old:x:1002:1002::/home/old: >"$OMARCHY_FEDORA_PASSWD"
  . fedora/scripts/lib/users.sh
  unset SUDO_USER; [ "$(omarchy_fedora_human_users)" = "ann bob old" ] || exit 1   # no shell field: /bin/sh
  [ "$(omarchy_fedora_first_user)" = ann ] || exit 1
  SUDO_USER=root; [ "$(omarchy_fedora_first_user)" = ann ] || exit 1
  SUDO_USER=bob; [ "$(omarchy_fedora_human_users)" = "bob ann old" ] || exit 1
  SUDO_USER=corp; [ "$(omarchy_fedora_first_user)" = corp ] || exit 1               # a domain account
  unset SUDO_USER; : >"$OMARCHY_FEDORA_PASSWD"; [ -z "$(omarchy_fedora_human_users)" ] || exit 1
  ! grep -rnE "\b60000\b|< */etc/passwd" fedora/migrations fedora/scripts --include="*.sh" \
    | grep -vE "scripts/lib/users.sh:|:[0-9]+:#"
'

echo "== Papers replaces Evince (upstream migrations/1794165002.sh) =="
# Upstream swaps its document viewer: papers joins the base set, evince is
# dropped and personal mimeapps entries are repointed. The Fedora port never
# runs the pacman migration, so the package set follows applications.txt +
# retired-packages.conf and the per-user rewrite lives in fedora/migrations/.
t "papers mapped to the Fedora package and installed" python3 -c "
import glob, yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['papers']
assert entry.get('source') == 'fedora' and entry.get('package') == 'papers', entry
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'papers' in lists, 'papers must be in an install manifest'
"
t "evince retired, not installed" python3 -c "
import glob
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
assert 'evince' in retired, 'evince must be retired'
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'evince' not in lists, 'evince must not be in an install manifest'
"
t "papers-replaces-evince migration repoints per-user mimeapps" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-papers-replaces-evince.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'org.gnome.Papers.desktop' in mig and 'Evince' in mig, 'must repoint the Evince desktop id at Papers'
assert 'mimeapps.list' in mig, 'must rewrite per-user mimeapps.list'
assert 'runuser' in mig, 'must edit user files as the user'
assert 'rpm -e --test' in mig, 'evince removal must be dependency-aware'
assert 'OMARCHY_FEDORA_NO_PRUNE' in mig, 'must honour the prune opt-out'
"
t "dua-cli and usbguard retired upstream" python3 -c "
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
for p in ('dua-cli', 'usbguard'):
    assert p in retired, p + ' must be retired'
"

echo "== Qt apps are themed by qtengine (upstream migrations/1792902457.sh) =="
# Upstream switched QT_QPA_PLATFORMTHEME from gtk3 to qtengine and dropped
# xorg-xsetroot with its startup-cursor.lua. qtengine is AUR-only, so the
# Fedora port packages it first-party instead of enabling a third-party COPR
# (celestelove/caelestia has no rawhide chroot).
t "qtengine mapped and packaged first-party (installed via resolve --copr)" python3 -c "
import subprocess, yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['qtengine']
assert entry.get('source') == 'copr', entry
assert entry.get('repository') == 'whelanh/omarchy', entry
assert entry.get('rpm') == 'fedora/rpm/qtengine/qtengine.spec', entry
# First-party packages with an upstream base entry are installed by
# omarchy_fedora_install_firstparty (resolve.py --copr), not from a *.txt list.
resolved = subprocess.check_output(
    ['python3', 'fedora/scripts/lib/resolve.py', '--copr', 'whelanh/omarchy'],
    text=True).split()
assert 'qtengine' in resolved, 'qtengine must resolve from the whelanh/omarchy COPR'
manifest = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']['qtengine']
assert manifest['status'] == 'verified', manifest
assert manifest['version'] == '0.2.4', manifest
"
t "qtengine spec installs into Qt's plugin dir, Qt6 only" python3 -c "
spec = open('fedora/rpm/qtengine/qtengine.spec').read()
assert 'BUILD_QT5=OFF' in spec, 'must not build the unused Qt5 theme'
assert '_libdir}/qt6/plugins' in spec, \"must install into qtpaths6 --query QT_INSTALL_PLUGINS\"
assert 'kf6-kcolorscheme-devel' in spec, 'upstream requires KF6 color scheme'
"
t "qtengine migration refreshes the theme per user" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-qtengine-qt-theming.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'omarchy-theme-refresh' in mig, 'must render the new qtengine.colors template'
assert 'runuser' in mig, 'must render as the user, never as root'
assert 'qtengine/config.json' in mig, 'must seed the config when missing'
"
# sudo drops OMARCHY_PATH, and without it these commands find no theme or shell.
t "migrations give theme and shell commands OMARCHY_PATH" python3 -c "
import glob, re
seen = 0
for f in glob.glob('fedora/migrations/*.sh'):
    code = re.sub(r'(?m)^\s*#.*$', '', open(f).read()).replace('\\\\\n', ' ')
    for line in code.splitlines():
        if 'runuser' in line and re.search(r'omarchy-(theme-|shell\b)', line):
            seen += 1
            assert 'OMARCHY_PATH=' in line, f + ': ' + line.strip()
assert seen >= 2, seen
"
t "xsetroot no longer installed but kept for existing machines" python3 -c "
import glob
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'xsetroot' not in lists, 'xsetroot must not be installed (startup-cursor.lua is gone)'
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
assert 'xsetroot' not in retired, 'must not prune the X11 cursor fallback from existing machines'
"
t "hardware-gated AUR packages mapped unavailable" python3 -c "
import yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
for name in ('ath12k-board-fallback', 'asus-proart-pz13-audio',
             'acer-aspire-16-ai-audio', 'microsoft-surface-laptop-8-support'):
    entry = pkgs[name]
    assert entry.get('source') == 'unavailable', entry
    assert entry.get('package') is None, entry
"

t "cmake mapped to Fedora and installed (omarchy-app builds with CMake)" python3 -c "
import glob, yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['cmake']
assert entry.get('source') == 'fedora' and entry.get('package') == 'cmake', entry
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'cmake' in lists, 'cmake must be in an install manifest'
"
t "google-chrome substitutes Fedora chromium; real Chrome stays an Install row" python3 -c "
import glob, yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['google-chrome']
assert entry.get('source') == 'substitute', entry
assert entry.get('package') == 'chromium', entry
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'chromium' in lists, 'chromium is the browser for the google-chrome role'
# the on-demand path must stay: Google only ships Chrome from its own RPM
menu = open('fedora/mappings/menu-packages.conf').read()
assert 'google-chrome|rpm|google-chrome-stable' in menu, 'Install row for real Chrome required'
"
t "yaru-icon-theme retired with upstream's switch to Adwaita" python3 -c "
import glob
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
assert 'yaru-icon-theme' in retired, 'upstream dropped Yaru (ccff66882); must not be installed'
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'yaru-icon-theme' not in lists, 'yaru-icon-theme must not be installed any more'
"

t "omarchy-pkg-* accept a package that provides the name, as pacman does" bash -c '
  . fedora/scripts/lib/pkg.sh
  rpm() { [ "$*" = "-q --whatprovides nodejs" ]; }        # Fedora 44: nodejs22 provides it
  _omarchy_dnf() { echo "dnf $*" >&2; exit 1; }
  omarchy_pkg_present nodejs && ! omarchy_pkg_missing nodejs || exit 1
  omarchy_pkg_add nodejs || exit 1                       # nothing to install
  omarchy_pkg_missing nodejs absent-package
'

echo "== Folio replaces Nautilus; Plain is the config editor (upstream migrations/1794330979.sh) =="
# Upstream added folio (first-party file manager), plain (first-party editor for
# config files) and xdg-user-dirs to omarchy-base.packages, and dropped
# moonlight-qt, nautilus, nautilus-python and sushi.
t "folio and plain are first-party and default-installed" python3 -c "
import subprocess, yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
# 'folio' is the upstream/Arch name; the RPM is omarchy-folio because Fedora's
# own 'folio' is an unrelated note-taking app (see the spec header).
for arch, rpm in (('folio', 'omarchy-folio'), ('plain', 'plain')):
    entry = pkgs[arch]
    assert entry.get('source') == 'copr', entry
    assert entry.get('repository') == 'whelanh/omarchy', entry
    assert entry.get('package') == rpm, entry
    assert entry.get('rpm') == 'fedora/rpm/%s/%s.spec' % (rpm, rpm), entry
resolved = subprocess.check_output(
    ['python3', 'fedora/scripts/lib/resolve.py', '--copr', 'whelanh/omarchy'],
    text=True).split()
for rpm in ('omarchy-folio', 'plain'):
    assert rpm in resolved, rpm + ' must be in the default first-party set'
manifest = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for rpm in ('omarchy-folio', 'plain'):
    assert manifest[rpm]['status'] == 'verified', manifest[rpm]
# Versions are checked against each spec's Version: by the generic
# 'manifest/spec version: <pkg>' test, so do not pin them here.
"
t "xdg-user-dirs mapped to Fedora and installed" python3 -c "
import glob, yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['xdg-user-dirs']
assert entry.get('source') == 'fedora' and entry.get('package') == 'xdg-user-dirs', entry
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'xdg-user-dirs' in lists, 'xdg-user-dirs must be in an install manifest'
"
t "nautilus, nautilus-python and sushi retired, not installed" python3 -c "
import glob
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
for p in ('nautilus', 'nautilus-python', 'sushi'):
    assert p in retired, p + ' must be retired (upstream replaced it with folio)'
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
for p in ('nautilus', 'nautilus-python', 'sushi'):
    assert p not in lists, p + ' must not be installed'
"
t "moonlight-qt stays an opt-in extra with a baseline row" python3 -c "
import glob
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
assert 'moonlight-qt' in lists, 'moonlight-qt stays in optional.txt'
baseline = [l.split('#')[0].strip() for l in open('fedora/mappings/package-audit-baseline.conf')]
assert 'moonlight-qt' in baseline, 'stale mapping needs a baseline row'
"
t "folio-replaces-nautilus migration rewrites per-user state as the user" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-folio-replaces-nautilus.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'folio.desktop' in mig, 'must repoint Nautilus mime associations at folio'
assert 'org\\.gnome\\.Nautilus' in mig, 'must rewrite personal mimeapps + dock pins'
assert 'runuser' in mig, 'must rewrite files as the user, never as root'
assert 'nautilus-python' in mig and 'sushi' in mig, 'must prune the Nautilus family'
# update.sh writes the one-shot marker only on exit 0, so a deferral must not
# look like success: otherwise a machine that updates before the folio RPM is
# available records the migration as done and never rewrites its mimeapps.
assert 'exit 75' in mig, 'must defer (EX_TEMPFAIL, no marker) until folio is installed'
# The marker is named after the file, so a corrected migration must be re-dated
# or machines that recorded the *broken* run (Fedora's 'folio' satisfied the old
# 'rpm -q folio' guard) never run the fix.
assert migs[0].split('/')[-1].split('-')[0] > '1794412800', \
    'must be re-dated past the broken run for machines that already marked it done'
"
t "Files is the directory handler (Fedora cannot ship the packaged mimeapps)" python3 -c "
import glob
mig = open(glob.glob('fedora/migrations/*-folio-replaces-nautilus.sh')[0]).read()
assert 'xdg-mime default folio.desktop inode/directory' in mig, \
    '/usr/share/applications/mimeapps.list is shared-mime-info on Fedora: set it per user'
inst = open('fedora/scripts/install.sh').read()
assert 'xdg-mime default folio.desktop inode/directory' in inst, \
    'fresh installs must get the association without waiting for the migration'
"
echo "== Omaview replaces imv and mpv (upstream 9599f7661) =="
# Upstream made Omaview the picture viewer and media player, replacing imv and
# mpv in omarchy-base.packages. It is first-party (no Fedora package), so the
# COPR has to carry it or the nightly sync's mapped: omaview check fails.
t "omaview is first-party and default-installed" python3 -c "
import subprocess, yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
entry = pkgs['omaview']
assert entry.get('source') == 'copr', entry
assert entry.get('repository') == 'whelanh/omarchy', entry
assert entry.get('package') == 'omaview', entry
assert entry.get('rpm') == 'fedora/rpm/omaview/omaview.spec', entry
resolved = subprocess.check_output(
    ['python3', 'fedora/scripts/lib/resolve.py', '--copr', 'whelanh/omarchy'],
    text=True).split()
assert 'omaview' in resolved, 'omaview must be in the default first-party set'
manifest = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']['omaview']
assert manifest['status'] == 'verified', manifest
"
t "imv and mpv-mpris retired; mpv stays for owe" python3 -c "
import glob, re
retired = [l.split('#')[0].strip() for l in open('fedora/mappings/retired-packages.conf')]
for p in ('imv', 'mpv-mpris'):
    assert p in retired, p + ' must be retired (upstream replaced it with omaview)'
assert 'mpv' not in retired, 'mpv stays: owe plays video wallpapers through it'
lists = [l.split('#')[0].strip() for p in glob.glob('fedora/packages/*.txt') for l in open(p)]
for p in ('imv', 'mpv-mpris'):
    assert p not in lists, p + ' must not be in an install manifest'
assert 'mpv' in lists, 'mpv stays installed: owe plays video wallpapers through it'
pairs = [l.split() for l in open('fedora/mappings/retired-replacements.conf')
         if l.split('#')[0].strip()]
assert ['imv', 'omaview'] in pairs, 'imv must wait for omaview before it is pruned'
owe = open('fedora/rpm/owe/owe.spec').read()
assert re.search(r'(?m)^Requires:\s+mpv\s*$', owe), 'owe must keep Requires: mpv'
baseline = [l.split('#')[0].strip() for l in open('fedora/mappings/package-audit-baseline.conf')]
assert 'mpv' in baseline, 'mpv is a stale mapping now: upstream dropped it from base'
"
t "omaview migration repoints per-user state as the user" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-omaview-replaces-imv.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
for needle in ('imv.desktop', 'mpv.desktop', 'omaview.desktop', 'sha256sum',
               'runuser', 'xdg-mime'):
    assert needle in mig, 'migration must handle ' + needle
assert 'exit 75' in mig, 'must defer (EX_TEMPFAIL, no marker) until omaview is installed'
install = open('fedora/scripts/install.sh').read()
assert 'xdg-mime default omaview.desktop' in install, \
    'fresh installs must get the associations without waiting for the migration'
"
t "Snapdragon Surface addresses are unavailable on x86_64" python3 -c "
import yaml
entry = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']['microsoft-surface-snapdragon-addresses']
assert entry.get('source') == 'unavailable', entry
assert entry.get('package') is None, entry
"
echo "== Cards and Checkmate retired into Game Vibes (upstream 64c0b627c) =="
# Upstream added its own Klondike solitaire and 3D chess to
# omarchy-base.packages in fad23cf81/3489996a2, then replaced both desktop apps
# with single-page games in Game Vibes (default/games/vibes/cards|checkmate) and
# dropped them from the base list. The port retired the RPMs with it: nothing
# builds, updates or publishes them any more, and delete-retired.sh removes the
# COPR copies. The browser versions ride in the vendored tree and need no
# package.
t "cards and checkmate are retired from the COPR" python3 -c "
import subprocess, yaml
from pathlib import Path
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for name in ('cards', 'checkmate'):
    assert name not in pkgs, name + ' must not be mapped any more'
    assert name not in man, name + ' must not be in the manifest any more'
    assert not Path('fedora/rpm', name).exists(), name + ' spec must be gone'
    for conf in ('fedora/mappings/retired-packages.conf',
                 'fedora/rpm/copr/retired-packages.conf'):
        names = {l.split('#')[0].strip() for l in open(conf)}
        assert name in names, '%s missing from %s' % (name, conf)
resolved = subprocess.check_output(
    ['python3', 'fedora/scripts/lib/resolve.py', '--copr', 'whelanh/omarchy'],
    text=True).split()
for rpm in ('cards', 'checkmate'):
    assert rpm not in resolved, rpm + ' must not be backfilled'
"
t "Game Vibes ships the cards and checkmate web pages" python3 -c "
from pathlib import Path
for game in ('cards', 'checkmate'):
    page = Path('upstream/default/games/vibes') / game / 'index.html'
    assert page.is_file(), page
launcher = Path('upstream/applications/Game Vibes.desktop').read_text()
assert 'Exec=omarchy-games-vibes-launch' in launcher, launcher
"
echo "== Pi ships as a package, not a mise tool (upstream 19736) =="
# Upstream moved Pi out of its mise declarations into omarchy-base.packages as
# pi-coding-agent. The RPM is a repack of a Bun standalone executable with the
# JavaScript appended: stripping rewrites it into something Bun cannot start,
# which is why Fedora's brp-strip has to be pointed away from it, and why the
# release tarball is used as-is instead of building anything.
t "pi-coding-agent repacks the Bun release without stripping it" python3 -c "
spec = open('fedora/rpm/omarchy-pi-coding-agent/omarchy-pi-coding-agent.spec').read()
for line in ('%global __strip /bin/true',
             'PI_SKIP_VERSION_CHECK=1',
             'pi-linux-x64.tar.gz',
             'BuildArch:      x86_64',
             '%{_libdir}/pi-coding-agent'):
    assert line in spec, 'missing ' + line
"
t "pi-coding-agent resolves from the COPR and its mise cleanup exists" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-pi-coding-agent
  ls fedora/migrations/*-pi-coding-agent.sh >/dev/null
'
t "the Pi RPM is omarchy-pi-coding-agent, never the Fedora-owned name" python3 -c "
import yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
e = pkgs['pi-coding-agent']
assert e.get('package') == 'omarchy-pi-coding-agent', e
assert e.get('rpm') == 'fedora/rpm/omarchy-pi-coding-agent/omarchy-pi-coding-agent.spec', e
"
echo "== kmscon, the Noto variable CJK fonts (upstream c1e355393, 8b8d0942a) =="
# Fedora ships kmscon, but its pango font engine is a separate subpackage and
# upstream's setup script asks for --font-engine=pango. Upstream's Noto CJK
# package carries three families; Fedora ships them as three packages, and
# kmscon draws CJK in the Mono one.
t "kmscon and its pango engine are installed" python3 -c "
import yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
entry = pkgs['kmscon']
assert entry.get('source') == 'fedora' and entry.get('package') == 'kmscon', entry
base = {l.split('#')[0].strip() for l in open('fedora/packages/base.txt')}
for name in ('kmscon', 'kmscon-pango'):
    assert name in base, name
"
t "noto CJK uses the variable builds" python3 -c "
import yaml
pkgs = yaml.safe_load(open('fedora/mappings/packages.yaml'))['packages']
assert pkgs['noto-fonts-cjk']['source'] == 'drop', pkgs['noto-fonts-cjk']
entry = pkgs['noto-fonts-cjk-vf']
assert entry.get('package') == 'google-noto-sans-cjk-vf-fonts', entry
base = {l.split('#')[0].strip() for l in open('fedora/packages/base.txt')}
for name in ('google-noto-sans-cjk-vf-fonts',
             'google-noto-sans-mono-cjk-vf-fonts',
             'google-noto-serif-cjk-vf-fonts'):
    assert name in base, name
"

echo "== Maple Mono NF CN is packaged first-party (upstream 81a9b7763) =="
# No Fedora package and no COPR carries the family (Repology lists only Gentoo
# GURU and Liguros), and upstream's cn region names it, so the COPR repacks the
# four styles Omarchy installs from the upstream release archive.
t "maplemono-nf-cn-basic repacks the CN font" python3 -c "
spec = open('fedora/rpm/maplemono-nf-cn-basic/maplemono-nf-cn-basic.spec').read()
for line in ('License:        OFL-1.1',
             'BuildArch:      noarch',
             'MapleMono-NF-CN.zip',
             'for style in Regular Bold Italic BoldItalic',
             '%{_datadir}/fonts/maplemono-nf-cn/'):
    assert line in spec, 'missing ' + line
assert '%{url}/releases/download/v%{version}' in spec, 'must follow the upstream release tag'
"
t "maplemono-nf-cn-basic resolves from the COPR" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx maplemono-nf-cn-basic
'

echo "== omarchy-tiny-background packages Tiny's Wayland background (upstream 2847263b5) =="
# Tiny is Hyprland alone; its background is a single C file built with make
# against the Wayland client and the layer-shell/viewporter/xdg-shell XML.
t "omarchy-tiny-background builds one Wayland client with make" python3 -c "
spec = open('fedora/rpm/omarchy-tiny-background/omarchy-tiny-background.spec').read()
for line in ('BuildRequires:  wayland-devel',
             'BuildRequires:  wayland-protocols-devel',
             '%make_build',
             '%make_install PREFIX=%{_prefix}',
             '%{_bindir}/omarchy-tiny-background'):
    assert line in spec, 'missing ' + line
assert '%{url}/archive/refs/tags/v%{version}.tar.gz' in spec, 'must follow the upstream release tag'
"
t "omarchy-tiny-background resolves from the COPR" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-tiny-background
'

echo "== the rest of Tiny: launcher and status bar (upstream 39809aa71, b05efe039) =="
t "omarchy-tiny-launcher builds one Wayland client with make" python3 -c "
spec = open('fedora/rpm/omarchy-tiny-launcher/omarchy-tiny-launcher.spec').read()
for line in ('BuildRequires:  pixman-devel',
             'BuildRequires:  freetype-devel',
             'BuildRequires:  libxkbcommon-devel',
             '%make_build',
             '%{_bindir}/omarchy-tiny-launcher'):
    assert line in spec, 'missing ' + line
assert '%{url}/archive/refs/tags/v%{version}.tar.gz' in spec, 'must follow the upstream release tag'
"
t "submit-builds.sh takes each SRPM once when one name starts with another" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  mkdir -p "$d/rpm/copr" "$d/bin" "$d/home"
  cp fedora/rpm/copr/submit-builds.sh "$d/rpm/copr/"; cp fedora/rpm/vendor-rust.sh "$d/rpm/"
  # The directory and the RPM name can differ, as for tobi-try (try).
  for p in foo-models:foo-models foo:foo dir-bar:bar; do
    mkdir "$d/rpm/${p%%:*}"
    printf "Name: %s\nVersion: 1.2\n" "${p#*:}" > "$d/rpm/${p%%:*}/${p%%:*}.spec"
  done
  # Stands in for rpmbuild -bs: writes <topdir>/SRPMS/<name>-1.2-1.src.rpm.
  cat > "$d/bin/rpmbuild" <<"STUB"
#!/bin/bash
top=${2#_topdir }; name=$(sed -n "s/^Name: //p" "${!#}")
touch "$top/SRPMS/$name-1.2-1.src.rpm"
STUB
  chmod +x "$d/bin/rpmbuild"
  got=$(HOME="$d/home" PATH="$d/bin:$PATH" bash "$d/rpm/copr/submit-builds.sh" --srpms-only foo-models foo dir-bar |
    sed -n "s/^   .*SRPMS\///p" | tr "\n" " ")
  [ "$got" = "foo-models-1.2-1.src.rpm foo-1.2-1.src.rpm bar-1.2-1.src.rpm " ] || { echo "$got"; exit 1; }
'
t "omarchy-dictation: default, private libraries, models versioned apart" bash -c '
  set -e
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-dictation
  ! python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-dictation-npu
  s=fedora/rpm/omarchy-dictation/omarchy-dictation.spec
  grep -q "^Requires: *omarchy-dictation-models$" $s
  # Omi loads the library and its models from these paths (hearing.py).
  grep -q "^%package -n omarchy-speech$" $s
  grep -q "^%global privlib %{_prefix}/lib/omarchy-speech$" $s
  grep -q "omarchy-speech/silero-vad.gguf" fedora/rpm/omarchy-dictation-models/omarchy-dictation-models.spec
  grep -q "DGGML_NATIVE=OFF" $s && grep -q "make CFLAGS=\"%{optflags}\"" $s
  grep -q "__provides_exclude_from ^%{privlib}/" $s
  # A bare repository URL would bump 480 MB of unchanged models on every release.
  python3 - <<PY
import yaml
m = yaml.safe_load(open("fedora/rpm/manifest.yaml"))["packages"]
for n in ("omarchy-dictation-models", "omarchy-dictation-npu"):
    assert m[n]["omarchy_pkg"] == n and m[n]["repo"].endswith("/releases"), m[n]
PY
'
t "omarchy-voice: default, for any x86_64 processor, follows the PKGBUILD" bash -c '
  set -e
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-voice
  s=fedora/rpm/omarchy-voice/omarchy-voice.spec
  grep -q "^Requires: *omarchy-speech$" $s
  grep -q "^rm .cargo/config.toml$" $s && grep -q "for cpu in x86-64 x86-64-v3; do" $s
  grep -q "glibc-hwcaps/x86-64-v3/libptts.so" $s
  python3 -c "
import yaml
m = yaml.safe_load(open(\"fedora/rpm/manifest.yaml\"))[\"packages\"][\"omarchy-voice\"]
assert m[\"omarchy_pkg\"] == \"omarchy-voice\" and m[\"repo\"].endswith(\"/releases\"), m"
'
t "omarchy-voice-commands: default, where Omi looks, with llama-server" bash -c '
  set -e
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-voice-commands
  s=fedora/rpm/omarchy-voice-commands/omarchy-voice-commands.spec
  grep -q "^Requires: *llama-cpp$" $s
  grep -qF "%{_datadir}/%{name}/commands.gguf" $s
'
t "omarchy-tiny-status builds one Wayland client with make" python3 -c "
spec = open('fedora/rpm/omarchy-tiny-status/omarchy-tiny-status.spec').read()
for line in ('BuildRequires:  pixman-devel',
             'BuildRequires:  freetype-devel',
             '%make_build',
             '%{_bindir}/omarchy-tiny-status'):
    assert line in spec, 'missing ' + line
assert 'libxkbcommon-devel' not in spec, 'the status bar reads no keys'
"
# Both tools open Arch's /usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf
# with FreeType. Fedora has no Nerd Font package, so install.sh links that path
# to the Nerd Fonts release it installs.
t "the Tiny tools' Arch font path is linked on Fedora" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert '/usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf' in src, 'missing the compatibility path'
assert 'jetbrainsmono-nerd/JetBrainsMonoNerdFont-Regular.ttf' in src, 'must link to where the Nerd Fonts release lands'
assert '/usr/share/fonts/omarchy/omarchy.ttf' in src, 'the logo font must still be installed'
"
t "omarchy-tiny-launcher and omarchy-tiny-status resolve from the COPR" bash -c '
  for p in omarchy-tiny-launcher omarchy-tiny-status; do
    python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx "$p"
  done
'

echo "== omarchy-splashd packages the native boot splash (upstream cbc96b066) =="
# Upstream's initramfs scripts call /usr/lib/omarchy-splash/omarchy-splashd by
# that literal path, so the RPM must not move it under %{_libdir}. The port's
# dracut initramfs has no equivalent hook yet; Plymouth still draws the splash.
t "omarchy-splashd builds the native DRM splash off PATH" python3 -c "
spec = open('fedora/rpm/omarchy-splashd/omarchy-splashd.spec').read()
for line in ('BuildRequires:  libdrm-devel',
             'BuildRequires:  libinput-devel',
             'BuildRequires:  systemd-devel',
             '%make_build',
             '%{_prefix}/lib/omarchy-splash/omarchy-splashd'):
    assert line in spec, 'missing ' + line
assert '%{_libdir}/omarchy-splash' not in spec, 'upstream scripts use /usr/lib/omarchy-splash literally'
assert '%{url}/archive/refs/tags/v%{version}.tar.gz' in spec, 'must follow the upstream release tag'
"
t "omarchy-splashd resolves from the COPR" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-splashd
'

echo "== ssh-tpm-agent ships the TPM SSH agent and its units =="
# Upstream added ssh-tpm-agent to omarchy-base.packages; Fedora does not package
# it. omarchy-security-ssh-agent enables ssh-tpm-agent.socket, writes a drop-in
# that execs /usr/bin/ssh-tpm-agent, and omarchy-security-ssh-key runs
# ssh-tpm-keygen and ssh-tpm-add, so the RPM must ship all of those. Arch's
# make install renders {{.GoBinary}} in the user service; the spec must too.
t "ssh-tpm-agent ships the binaries and user units Omarchy calls" python3 -c "
spec = open('fedora/rpm/ssh-tpm-agent/ssh-tpm-agent.spec').read()
for line in ('%{_bindir}/ssh-tpm-agent\n',
             '%{_bindir}/ssh-tpm-add\n',
             '%{_bindir}/ssh-tpm-keygen\n',
             '%{_userunitdir}/ssh-tpm-agent.service',
             '%{_userunitdir}/ssh-tpm-agent.socket',
             's|{{.GoBinary}}|%{_bindir}/ssh-tpm-agent|g',
             'Requires:       openssh-clients'):
    assert line in spec, 'missing ' + line
assert '%systemd_user_post' not in spec, 'omarchy-security-ssh-agent enables the socket per user, on TPM computers only'
assert '%{url}/releases/download/v%{version}/' in spec, 'must follow the upstream release tag'
"
t "ssh-tpm-agent resolves from the COPR" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx ssh-tpm-agent
'

# Upstream replaced the Python udiskie automounter with bin/omarchy-drive-automount
# (fd25d608b), which needs udisks2 explicitly. udiskie is pruned; udisks2 stays.
t "udiskie is retired in favour of the UDisks2 automounter" bash -c '
  grep -qx udiskie fedora/mappings/retired-packages.conf
  ! grep -qx udiskie fedora/packages/base.txt
  grep -qx udisks2 fedora/packages/base.txt
'

echo "== omarchy-boot-secure is repacked, not built (upstream 66392e2e3) =="
# Its module declares go 1.27 and Fedora 44 still ships Go 1.26, so building it
# from source would fail in that chroot; it ships upstream's static release.
t "omarchy-boot-secure repacks the static Go release" python3 -c "
spec = open('fedora/rpm/omarchy-boot-secure/omarchy-boot-secure.spec').read()
for line in ('BuildArch:      x86_64',
             'omarchy-boot-secure_%{version}_linux_amd64.tar.gz',
             'Requires:       sbsigntools',
             '%{_bindir}/omarchy-boot-secure'):
    assert line in spec, 'missing ' + line
assert 'BuildRequires:  golang' not in spec, 'a source build would fail on Fedora 44 (Go 1.26)'
"
t "omarchy-boot-secure resolves from the COPR" bash -c '
  python3 fedora/scripts/lib/resolve.py --copr whelanh/omarchy | grep -qx omarchy-boot-secure
'

# Upstream 00147cf6d (#18667, 2026-11-12) changed the *default* dock pins without
# a migration, so installs that copied the old list into ~/.config keep it. The
# port's 'cp -a -n' seeding freezes it at install time, which is why a machine
# installed before that commit pins foot/X/YouTube and never hype/monologue.
t "dock pins migration hands a legacy default back to upstream's defaults" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-dock-pins-follow-defaults.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'dock-pins.py' in mig, 'must use the checked-in helper'
assert 'runuser' in mig, 'the dock lives in \$HOME: never rewrite it as root'
assert 'reloadConfig' in mig, 'a running shell should pick the change up'
assert 'command -v python3' in mig, 'must degrade when python3 is missing'
assert migs[0].split('/')[-1] > '1794412800', 'must run after the folio rewrite'
"
t "dock-pins.py only touches an exact legacy default" python3 -c "
import json, os, subprocess, tempfile
helper = 'fedora/scripts/lib/dock-pins.py'
legacy = ['folio', 'foot', 'omacalc', 'omawrite', 'X', 'YouTube']
current = ['folio', 'omarchy-browser', 'omarchy-terminal', 'omacalc', 'omawrite', 'hype', 'monologue', 'cliamp']
with tempfile.TemporaryDirectory() as d:
    def write(name, pins):
        p = os.path.join(d, name + '.json')
        dock = {'position': 'bottom'}
        if pins is not None:
            dock['pinned'] = pins
        json.dump({'version': 1, 'dock': dock}, open(p, 'w'))
        return p

    def run(mode, path):
        return subprocess.run(['python3', helper, mode, path],
                              capture_output=True).returncode

    # The exact pre-#18667 default is dropped to the packaged default, and the
    # rest of the dock config survives.
    p = write('legacy', legacy)
    assert run('--check', p) == 0
    assert run('--fix', p) == 0
    dock = json.load(open(p))['dock']
    assert 'pinned' not in dock, 'legacy default must fall back to the packaged pins'
    assert dock['position'] == 'bottom', 'the rest of the dock config must survive'

    # Anything the user chose - including the current default - is left alone.
    for name, pins in (('current', current), ('custom', ['folio', 'foot']), ('none', None)):
        p = write(name, pins)
        assert run('--check', p) == 1, name
        before = open(p).read()
        assert run('--fix', p) == 1, name
        assert open(p).read() == before, name + ' must not be rewritten'

    # Reordered legacy pins are a user choice: the dock order is editable.
    p = write('reordered', list(reversed(legacy)))
    assert run('--check', p) == 1, 'a reordered dock must be left alone'
"
# The new default pins name Omarchy's own launcher wrappers, which live in
# upstream/applications/ and are composed into ~/.local/share/applications by
# upstream's omarchy-provision-user. The port never ran that, so on Fedora the
# dock would pin launchers that do not exist (and the app grid loses them too).
t "the default dock's launchers are composed on Fedora" python3 -c "
import json, os
pins = json.load(open('upstream/config/omarchy/shell.json'))['dock']['pinned']
for id in ('omarchy-browser', 'omarchy-terminal'):
    assert id in pins, 'default dock should pin ' + id
    assert os.path.exists('upstream/applications/%s.desktop' % id), id + ' launcher'
inst = open('fedora/scripts/install.sh').read()
assert '/usr/share/omarchy/applications/*.desktop' in inst, \
    'install.sh must compose the launchers into ~/.local/share/applications'
assert 'update-desktop-database' in inst, 'and rebuild the desktop database'
# Missing-only: an update must not resurrect a launcher the user removed.
assert 'basename \"\$launcher\"' in inst and '&& continue' in inst, \
    'only copy launchers that are absent'
"
t "retirements with a replacement wait for it (nautilus until folio)" python3 -c "
import glob, subprocess
conf = 'fedora/mappings/retired-replacements.conf'
rows = {}
for line in open(conf):
    line = line.split('#')[0].split()
    if len(line) == 2:
        rows[line[0]] = line[1]
for old in ('nautilus', 'nautilus-python', 'sushi'):
    assert rows.get(old) == 'omarchy-folio', (old, rows)
    assert old in open('fedora/mappings/retired-packages.conf').read(), old
# the guard must be wired into the pruner, not just documented
deps = open('fedora/scripts/lib/deps.sh').read()
assert 'retired-replacements.conf' in deps, 'prune must read the replacement map'
assert 'omarchy_fedora_retired_prunable' in deps, 'prune must consult the guard'
"
t "update-system-pkgs.sh treats EX_TEMPFAIL as deferred, not failed" python3 -c "
u = open('fedora/scripts/update-system-pkgs.sh').read()
assert '75)' in u, 'migration runner must special-case exit 75'
assert 'deferred' in u, 'deferral must be reported distinctly from failure'
# a failed migration must still write no marker
assert '/var/lib/omarchy-fedora/migrations' in u, 'marker state dir'
"
t "first-party install skips RPMs the COPR has not published yet" python3 -c "
d = open('fedora/scripts/lib/deps.sh').read()
assert 'repoquery --available' in d, 'must ask the repos what actually exists'
assert 'not published in whelanh/omarchy yet' in d, 'must warn instead of failing'
"
t "folio and plain specs are Qt6 CMake builds that ship the desktop bits" python3 -c "
for rpm, app in (('omarchy-folio', 'folio'), ('plain', 'plain')):
    spec = open('fedora/rpm/%s/%s.spec' % (rpm, rpm)).read()
    # ./bin/build or a direct -Dtarget-style app build: folio 0.5.0's tests do not
    # compile on Qt 6.11, so that spec builds the app target only.
    assert './bin/build' in spec or '--target %s' % app in spec, \
        rpm + ' must build the app (it is CMake either way)'
    assert 'BuildRequires:  cmake' in spec, rpm + ' builds with CMake'
    assert 'qt6-qtdeclarative-devel' in spec, rpm + ' needs Qt Quick headers'
    # upstream has shipped these under pkgbuild/ and, for folio 0.4.0, share/
    dirs = [d for d in ('pkgbuild', 'share') if '%s/%s.svg' % (d, app) in spec]
    assert len(dirs) == 1, app + ' must ship its icon from exactly one in-tree dir'
    d = dirs[0]
    assert '%s/%s.desktop' % (d, app) in spec, app + ' must ship its desktop entry'
    assert '/usr/bin/%s' % app in spec or '%%{_bindir}/%s' % app in spec, app + ' binary'
assert 'glib2-devel' in open('fedora/rpm/omarchy-folio/omarchy-folio.spec').read(), 'folio links gio'
"

t "omasnap packages the icon upstream installs" python3 -c "
spec = open('fedora/rpm/omasnap/omasnap.spec').read()
files = spec.split('%files', 1)[1].split('%changelog', 1)[0]
# %cmake_install is opaque: upstream 1.26.2 started installing an SVG and the
# container build failed on an unpackaged file. Keep the desktop bits in %files.
assert '%{_datadir}/applications/omasnap.desktop' in files
assert '%{_datadir}/icons/hicolor/scalable/apps/omasnap.svg' in files
"
t "first-party specs declare the build tool they invoke" python3 -c "
import glob, os, yaml
man = yaml.safe_load(open('fedora/rpm/manifest.yaml'))['packages']
for spec in glob.glob('fedora/rpm/*/*.spec'):
    s = open(spec).read()
    if './bin/build' not in s:
        continue
    name = os.path.basename(os.path.dirname(spec))
    # Upstream apps have mostly moved from qmake6 to CMake while keeping the
    # same ./bin/build entry point, so BuildRequires must name the tool.
    if man[name].get('build') == 'cmake':
        assert 'BuildRequires:  cmake' in s, name + ' builds through CMake via ./bin/build'
"
t "folio installs upstream 0.5.0's share/ assets, portal backend and plugins" python3 -c "
s = open('fedora/rpm/omarchy-folio/omarchy-folio.spec').read()
install = s.split('%install', 1)[1].split('%files', 1)[0]
assert 'pkgbuild/' not in install, 'folio 0.4.0 moved its desktop entry and icon to share/'
assert 'share/folio.svg' in install and 'share/folio.desktop' in install
# 0.5.0 added the xdg-desktop-portal FileChooser backend: Open and Save dialogs
# of other apps go through it, and D-Bus starts 'folio chooser' on demand.
for f in ('share/folio.portal',
          'share/org.freedesktop.impl.portal.desktop.folio.service',
          'share/folio-chooser.desktop'):
    assert f in install, 'the 0.5.0 portal backend needs ' + f
files = s.split('%files', 1)[1].split('%changelog', 1)[0]
assert '%{_datadir}/xdg-desktop-portal/portals/folio.portal' in files
assert '%{_datadir}/dbus-1/services/org.freedesktop.impl.portal.desktop.folio.service' in files
# The bundled plugins (Tailscale, Dropbox, LocalSend) keep their executable bits.
assert 'cp -a plugins/.' in install and '%{_datadir}/folio' in files, 'the 0.5.0 plugins must be packaged'
assert 'bsdtar' in s, 'folio makes archives by exec-ing bsdtar'
"
t "folio builds the app target, not upstream's tests (Qt 6.11 lacks the overload)" python3 -c "
s = open('fedora/rpm/omarchy-folio/omarchy-folio.spec').read()
build = s.split('%build', 1)[1].split('%install', 1)[0]
assert './bin/build' not in build, 'bin/build compiles folio_tests too, which 0.5.0 cannot on Qt 6.11'
assert '--target folio' in build, 'build only the app target'
"
t "folio file-chooser migration points the portal at Files, per user" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-folio-file-chooser.sh')
assert len(migs) == 1, migs
mig = open(migs[0]).read()
assert 'org.freedesktop.impl.portal.FileChooser=folio;gtk' in mig, 'must prefer Files, falling back to gtk'
assert 'hyprland-portals.conf' in mig, 'must edit the portal config Omarchy seeds'
assert 'runuser' in mig, 'the portal config lives in each user s HOME'
assert 'exit 75' in mig, 'before the 0.5.0 RPM the preference would point at nothing'
assert 'portals.conf' in mig, 'a user own portals.conf outranks this file'
# Fresh installs need no migration: install.sh seeds ~/.config from the
# upstream config tree, which ships the same preference.
cfg = open('upstream/config/xdg-desktop-portal/hyprland-portals.conf').read()
assert 'org.freedesktop.impl.portal.FileChooser=folio;gtk' in cfg, \
    'upstream config must carry the preference for fresh installs'
"
t "install.sh seeds the upstream config tree including the portal preference" python3 -c "
s = open('fedora/scripts/install.sh').read()
assert 'cp -a -n ' in s and 'config/' in s, 'the upstream config tree seeds ~/.config'
"
# Fedora ships its own unrelated 'folio' (Toolstack's note-taking app, 26.x).
# An RPM named 'folio' loses dnf's version comparison and silently installs the
# wrong app, so the package name carries the omarchy- prefix while the files keep
# upstream's names (bin/omarchy-launch-files runs 'folio'; mimeapps points at
# folio.desktop). Obsoletes must be version-bounded or we would hijack it.
t "the file manager RPM is omarchy-folio, never the Fedora-owned name folio" python3 -c "
s = open('fedora/rpm/omarchy-folio/omarchy-folio.spec').read()
assert 'Name:           omarchy-folio' in s, 'RPM must not be named folio (Fedora owns it)'
assert 'Obsoletes:      folio < 1' in s, 'only replace our own old 0.4.0 build, not Fedora 26.x'
assert '%autosetup -n folio-%{version}' in s, 'the upstream tarball unpacks as folio-<version>'
files = s.split('%files', 1)[1].split('%changelog', 1)[0]
assert '%{_bindir}/folio' in files, 'file names stay as upstream ships them'
assert '%{_datadir}/applications/folio.desktop' in files, 'mimeapps points at folio.desktop'
import os
assert not os.path.exists('fedora/rpm/folio'), 'the old folio/ spec dir must be gone'
"
t "CI refuses to build a first-party RPM whose name Fedora already owns" python3 -c "
s = open('fedora/rpm/build-rpm-in-ci.sh').read()
assert 'repoquery --available' in s, 'must ask what the official repos provide'
assert \"!~ /copr/\" in s, 'COPR repoids are ours; only official repos count'
assert 'rename the RPM' in s, 'must fail loudly instead of publishing a shadowing name'
"

echo "== Installer SELinux + update-window hygiene =="
# 'cp -a' carries the checkout's user_home_t label onto system paths, which
# confines readers like sddm (xdm_t) and udevd (udev_t) out. install.sh must
# relabel what it copies, and the tree copy must skip unchanged files so a
# no-op update does not make Hyprland reload (and read a file mid-write).
t "install.sh relabels copied system paths" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'restorecon_paths()' in src, 'missing restorecon_paths helper'
assert 'restorecon -R' in src, 'restorecon_paths must call restorecon'
assert src.count('restorecon_paths') >= 2, 'restorecon_paths must be defined and called'
"
# cp -a "$src"/. "$dest"/ also copies the source directory's own owner and
# label onto $dest: from a home checkout this made /etc/systemd/system owned by
# the desktop user and user_home_t, so PID 1 could not read the new drop-ins and
# the display-manager switch failed before the old end-of-install relabel ran.
t "system copies root-own and relabel before systemctl switches the DM" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'cp -a \"\$src\"/. /etc/systemd/system/' not in src, 'units must not copy source dir metadata onto /etc/systemd/system'
i = src.index('copy_system_tree() {')
helper = src[i:src.index('\n}', i)]
for needle in ('--no-preserve=ownership,context', '_root_own_path', '_restorecon_path'):
    assert needle in helper, needle
assert helper.index('_root_own_path') < helper.index('_restorecon_path'), 'root-own and relabel before returning'
assert 'entries=(\"\$src\"/*)' in helper, 'copy child entries, not the source directory itself'
own = src.index('_root_own_path() {')
own = src[own:src.index('\n}', own)]
assert 'find ' in own and 'chown --no-dereference root:root' in own, 'only chown entries not already root-owned'
units = src[src.index('install_systemd_units() {'):src.index('_systemctl_daemon_reload() {')]
assert 'copy_system_tree \"\$src\" /etc/systemd/system' in units
assert units.index('copy_system_tree') < units.index('_systemctl_daemon_reload'), 'must relabel before daemon-reload'
cp = src[src.index('cp_system_files() {'):src.index('_reload_udev() {')]
assert 'copy_system_tree \"\$1\" \"\$2\"' in cp, 'udev/dracut copies must use the safe helper'
chooser = open('fedora/scripts/enable-session-chooser.sh').read()
assert 'cp -a --no-preserve=ownership,context \"\$stock_src\"/. \"\$stock_dir\"/' not in chooser, 'chooser must not copy source dir metadata onto theme'
assert 'copy_system_tree \"\$stock_src\" \"\$stock_dir\"' in chooser, 'chooser must use the safe tree copy'
assert chooser.index('restore_root_path /etc/systemd/system') < chooser.index('systemctl enable --force sddm.service'), 'chooser must heal the unit tree before switching'
"
t "restorecon_paths heals root ownership as well as labels, including /etc/skel" python3 -c "
src = open('fedora/scripts/install.sh').read()
fn = src[src.index('restorecon_paths() {'):]
fn = fn[:fn.index('\n}')]
assert '_root_own_path' in fn, 'must repair user-owned system trees'
assert '_restorecon_path' in fn, 'must relabel system trees'
assert '/etc/skel/.config' in fn, 'must repair the seeded skel config'
"
t "tree copy skips unchanged files (no per-update reload)" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'cp -au --remove-destination \"\$UPSTREAM\"/*' in src, 'install_omarchy_tree must use cp -au'
"
# omarchy update runs install.sh from inside /usr/share/omarchy/bin/omarchy-update;
# rewriting that file in place would corrupt the running update (bash reads
# scripts as it goes), so changed files must be replaced, not overwritten.
t "tree copy replaces changed files instead of rewriting them in place" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert src.count('cp -au --remove-destination') == 2, 'both the root and sudo copies'
"

echo "== Installer preselects the Omarchy SDDM session =="
# Upstream's Omarchy greeter theme has no session picker and reads the username
# from /var/lib/sddm/state.conf; without seeding [Last] a converted machine logs
# back into its previous session (Sway/GNOME). Guard the default-session seed and
# its call from main().
t "install.sh seeds /var/lib/sddm/state.conf for Omarchy" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'configure_sddm_login()' in src, 'missing configure_sddm_login helper'
assert '/var/lib/sddm' in src, 'must write SDDM state under /var/lib/sddm'
assert 'Session=omarchy.desktop' in src, 'must preselect the omarchy session'
assert 'User=%s' in src, 'must preselect the target user'
assert src.count('configure_sddm_login') >= 2, 'configure_sddm_login must be defined and called'
"

echo "== Fingerprint setup installs Fedora packages through dnf =="
# Upstream's fingerprint setup (terminal) and the root helper the desktop panel
# runs both install libfprint-git/fprintd with raw pacman. The overlay rewrites
# them onto the omarchy-pkg-add shim, with Fedora's names, including the
# separate fprintd-pam package that ships pam_fprintd.so.
t "overlay rewrites both fingerprint package steps for Fedora" bash -c '
  set -e
  out=$(mktemp -d); trap "rm -rf $out" EXIT
  python3 fedora/scripts/lib/overlay.py build --root /opt/omf --out "$out" 2>/dev/null
  for f in omarchy-security-fingerprint omarchy-setup-security-fingerprint-enroll; do
    ! grep -v "^ *#" "$out/$f" | grep -qE "pacman|libfprint-git fprintd"
    grep -q "omarchy-pkg-add \"\${packages\[@\]}\"" "$out/$f"
    grep -q "packages=(libfprint fprintd fprintd-pam usbutils)" "$out/$f"
    grep -q "rpm -qf --qf .%{NAME}.n. /usr/lib64/libfprint-2.so.2" "$out/$f"
    bash -n "$out/$f"
  done
  grep -q "omarchy-pkg-drop fprintd-pam$" "$out/omarchy-security-fingerprint"
'
t "overlay check covers every vendored tree, and a rewrite one tree still needs stays" python3 -B -c "
import importlib.util, os, shutil, tempfile
s = importlib.util.spec_from_file_location('o', 'fedora/scripts/lib/overlay.py'); o = importlib.util.module_from_spec(s); s.loader.exec_module(o)
d = tempfile.mkdtemp()
try:
    a, b = os.path.join(d, 'a', 'bin'), os.path.join(d, 'b', 'bin')
    shutil.copytree('upstream/bin', a)
    shutil.copytree('upstream-stable/bin', b)
    # Each tree has fingerprint scripts the other lacks; together they are fine.
    assert o.problems([a, b]) == [], o.problems([a, b])
    assert any('omarchy-setup-security-fingerprint: upstream removed' in p for p in o.problems([a]))
    assert any('omarchy-security-fingerprint: upstream removed' in p for p in o.problems([b]))
    # Pacman added in one tree is reported, labelled with that tree.
    with open(os.path.join(b, 'omarchy-setup-security-fingerprint-enroll'), 'a') as f:
        f.write('pacman -Syu\n')
    assert any(p.startswith('[b] omarchy-setup-security-fingerprint-enroll') for p in o.problems([a, b])), o.problems([a, b])
finally:
    shutil.rmtree(d)
"

echo "== Installer masks KDE's xwaylandvideobridge autostart =="
# On a KDE base, org.kde.xwaylandvideobridge autostarts under Hyprland (its
# .desktop lacks OnlyShowIn=KDE) and paints an unclosable black Xwayland window.
# install.sh must mask it with a user-level Hidden=true override.
t "install.sh masks xwaylandvideobridge autostart" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'org.kde.xwaylandvideobridge.desktop' in src, 'must name the leaking autostart entry'
assert '/etc/xdg/autostart/org.kde.xwaylandvideobridge.desktop' in src, 'must gate on the KDE-provided file'
assert '.config/autostart/org.kde.xwaylandvideobridge.desktop' in src, 'must write the user override'
assert 'Hidden=true' in src, 'override must set Hidden=true'
"

echo "== omarchy-fedora-uninstall puts the machine back =="
# The first setup records the machine before it changes anything; the
# uninstall removes only what Omarchy added and keeps what the user had or
# installed since (fedora/scripts/lib/before.sh).
t "uninstall record: before = installed minus the payload transaction, added = the rest minus later user installs" \
  bash fedora/tests/uninstall-record.sh
t "setup records before its first change and marks its end; the package ships omarchy-fedora-uninstall" bash -c '
  set -e
  main=$(sed -n "/^main() {/,/^}/p" fedora/scripts/install.sh)
  grep -A1 "^    record_before_state$" <<<"$main" | grep -q "^    install_repos$"
  grep -q "record_setup_end" <<<"$main"
  grep -q "omarchy-fedora-uninstall" fedora/scripts/build-tree.sh
  grep -q "exec bash \$root/fedora/scripts/uninstall.sh" fedora/scripts/build-tree.sh
  grep -q "omarchy_fedora_added_packages" fedora/scripts/uninstall.sh
  grep -q "systemctl enable --force \"\$target_dm\"" fedora/scripts/uninstall.sh
'

echo "== Installer ships the snapper GUI =="
# The README's rollback path promises btrfs-assistant (Fedora 2.2): the GUI for
# browsing, diffing and restoring the snapshots snapper takes. It must actually
# be installed, from the btrfs-gated snapper step, and never break the install.
t "install_snapper installs btrfs-assistant" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'btrfs-assistant' in src, 'snapper step must install the GUI'
assert src.count('btrfs-assistant') >= 3, 'must check, log and install it'
assert 'btrfs-assistant install failed (snapshots still work via snapper)' in src, \
    'a GUI failure must not abort the snapshot setup'
"
t "mapped: btrfs-assistant" python3 fedora/scripts/lib/resolve.py --package btrfs-assistant

echo "== Upstream's etc/ (omarchy-settings) is installed, minus reviewed exceptions =="
# Arch installs upstream/etc whole through omarchy-settings; install.sh does the
# same for every file fedora/mappings/upstream-etc.conf marks "install"
# (docs/UPSTREAM_ETC_AUDIT.md). A file upstream adds must get a verdict in the
# upstream-sync PR, the way a new base package needs a mapping.
t "every upstream etc/ file has a verdict, and every verdict a file" \
  bash fedora/scripts/lib/upstream-etc.sh check
t "install.sh installs upstream's etc/ on install and on update" bash -c '
  set -e
  main=$(sed -n "/^main() {/,/^}/p" fedora/scripts/install.sh)
  grep -qx "  install_upstream_etc" <<<"$main"
  fn=$(sed -n "/^install_upstream_etc() {/,/^}/p" fedora/scripts/install.sh)
  grep -qF "omarchy_fedora_upstream_etc_install \"\$UPSTREAM/etc\"" <<<"$fn"
  ! grep -qE "^(install_sysctl|install_omarchy_sudoers|install_omarchy_profile)\(\)" fedora/scripts/install.sh
  ! [ -e fedora/system/sysctl ]
  grep -qF "/var/lib/omarchy-fedora/upstream-etc.list" fedora/scripts/uninstall.sh
'
# The port keeps more journal than upstream's 100M, which deleted the logs a
# login-screen diagnosis needed; nothing may vacuum it back to 100M.
t "the journal keeps more than upstream's 100M, and nothing vacuums it back" bash -c '
  . fedora/scripts/lib/upstream-etc.sh
  [ "$(omarchy_fedora_upstream_etc_verdict systemd/journald.conf.d/10-omarchy.conf)" = port ]
  f=fedora/system/journald/10-omarchy-fedora.conf
  mb=$(sed -n "s/^SystemMaxUse=\([0-9]*\)M$/\1/p" "$f"); [ "${mb:-0}" -gt 100 ]
  grep -q "^RuntimeMaxUse=" "$f"
  grep -q "^  install_journald$" fedora/scripts/install.sh
  grep -q "10-omarchy-fedora.conf" fedora/scripts/uninstall.sh
  . fedora/scripts/lib/upstream-migrations.sh
  for m in $(grep -l "vacuum-size" upstream/migrations/*.sh); do
    [ "$(omarchy_fedora_upstream_migration_decision "$m")" = skip ] || { echo "$m vacuums the journal and runs"; exit 1; }
  done
'
# Hybrid-graphics laptops: the greeter's Hyprland sometimes asked for the AMD
# card while another program still held it (EBUSY), ran on the NVIDIA card
# with no screen, and the login screen never appeared. Both display managers
# wait for the display GPUs first, and the wait never blocks the login.
t "both display managers wait for the display GPUs, without blocking login" bash -c '
  h=fedora/overlay/helpers/omarchy-fedora-wait-display-gpu
  [ -x "$h" ]
  python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "$h"
  for dm in sddm greetd; do
    f=fedora/system/systemd/$dm.service.d/15-omarchy-fedora-wait-display-gpu.conf
    grep -qx "ExecStartPre=-/usr/bin/omarchy-fedora-wait-display-gpu" "$f"
    grep -qF "$dm.service.d/15-omarchy-fedora-wait-display-gpu.conf" fedora/scripts/uninstall.sh
  done
  grep -q "^  install_systemd_units$" fedora/scripts/install.sh
  sed -n "/^restorecon_paths() {/,/^}/p" fedora/scripts/install.sh | grep -q "/etc/systemd/system$"
'
t "wait-display-gpu picks connected cards, names holders, and never hangs" bash -c '
  h=$PWD/fedora/overlay/helpers/omarchy-fedora-wait-display-gpu
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  mkdir -p $d/sys/card0-eDP-2 $d/sys/card1-eDP-1 $d/sys/card1-DP-1 $d/sys/card0 $d/sys/card1 $d/dev $d/proc/42/fd
  echo disconnected >$d/sys/card0-eDP-2/status
  echo disconnected >$d/sys/card1-DP-1/status
  export OMARCHY_WAIT_GPU_SYSFS=$d/sys OMARCHY_WAIT_GPU_DEV=$d/dev OMARCHY_WAIT_GPU_PROC=$d/proc OMARCHY_WAIT_GPU_TIMEOUT=0.2
  echo disconnected >$d/sys/card1-eDP-1/status
  out=$("$h"); grep -q "nothing to wait for" <<<"$out"
  echo connected >$d/sys/card1-eDP-1/status
  : >$d/dev/card1
  out=$("$h"); grep -q "^wait-display-gpu: card1 (?): cannot check" <<<"$out"
  ! grep -q card0 <<<"$out"
  ln -s $d/dev/card1 $d/proc/42/fd/7; echo plymouthd >$d/proc/42/comm
  [ "$(PYTHONDONTWRITEBYTECODE=1 python3 -c "
import importlib.machinery, importlib.util, sys
l = importlib.machinery.SourceFileLoader(\"w\", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader(\"w\", l)); l.exec_module(m)
print(m.holders(\"card1\"))" "$h")" = "[\x27plymouthd[42]\x27]" ]
  rm $d/dev/card1; "$h" >/dev/null
'
# The card tested free 20 ms before the greeter was refused it (EBUSY), so a
# single free reading is not enough: the card must stay free for a window.
t "wait-display-gpu needs a stable free window and gives up at the timeout" bash -c '
  h=$PWD/fedora/overlay/helpers/omarchy-fedora-wait-display-gpu
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  mkdir -p $d/sys/card1-eDP-1 $d/sys/card1
  echo connected >$d/sys/card1-eDP-1/status
  export OMARCHY_WAIT_GPU_SYSFS=$d/sys
  out=$(python3 -IB - "$h" <<PY
import importlib.machinery, importlib.util, sys, time
l = importlib.machinery.SourceFileLoader("w", sys.argv[1])
m = importlib.util.module_from_spec(importlib.util.spec_from_loader("w", l)); l.exec_module(m)
m.STABLE, m.TIMEOUT = 0.3, 2
calls = []
def fake(card):
    calls.append(time.monotonic())
    return False if len(calls) == 4 else True  # busy once mid-window
m.free = fake
m.holders = lambda c: ["plymouthd[1]"]
t0 = time.monotonic(); m.main()
assert time.monotonic() - t0 >= 0.3 + 0.05 * 3
m.free = lambda c: False; m.TIMEOUT = 0.3
t0 = time.monotonic(); m.main(); assert time.monotonic() - t0 < 1
PY
)
  grep -q "was taken again" <<<"$out"
  grep -q "display GPUs free: card1 (?) (stable 300 ms" <<<"$out"
  grep -q "not stably free after 0.3 s, held by plymouthd" <<<"$out"
'
t "Arch-only and Fedora-breaking etc/ files are not installed" bash -c '
  . fedora/scripts/lib/upstream-etc.sh
  for f in mkinitcpio.conf.d/omarchy_hooks.conf limine-entry-tool.d/omarchy-defaults.conf \
           nsswitch.conf cups/cups-files.conf systemd/system/ufw.service \
           systemd/system/plymouth-poweroff.service \
           NetworkManager/dispatcher.d/90-omarchy-resync-time pam.d/omarchy-login \
           systemd/journald.conf.d/10-omarchy.conf; do
    v=$(omarchy_fedora_upstream_etc_verdict "$f")
    [ "$v" != install ] || { echo "$f must not be installed as written"; exit 1; }
  done
  for f in xkb/rules/evdev xkb/symbols/omarchy sysctl.d/99-omarchy-sysctl.conf \
           udev/rules.d/71-omarchy-accel-uaccess.rules sudoers.d/omarchy-theme-browser \
           profile.d/omarchy.sh systemd/user/app-models.slice; do
    v=$(omarchy_fedora_upstream_etc_verdict "$f")
    [ "$v" = install ] || { echo "$f should be installed, is $v"; exit 1; }
  done
'
# logind ignores the power key once upstream's drop-in is in; the desktop binds
# it to the power menu, and the SDDM greeter must bind it too, or the power
# button does nothing at the login screen (seen on a real machine).
t "the power key works at the login screen when logind ignores it" bash -c '
  . fedora/scripts/lib/upstream-etc.sh
  [ "$(omarchy_fedora_upstream_etc_verdict systemd/logind.conf.d/10-ignore-power-button.conf)" = install ] || exit 0
  grep -qE "^hl\.bind\(\"XF86PowerOff\", hl\.dsp\.exec_cmd\(\"systemctl poweroff\"\), \{ locked = true \}\)" fedora/sddm/hyprland.lua
  grep -q "XF86PowerOff" upstream/default/hypr/bindings/utilities.lua
'
t "upstream etc/ installs with package modes, is idempotent, and drops removed files" bash -c '
  set -e
  root=$(mktemp -d); trap "rm -rf \"\$root\"" EXIT
  src=$(mktemp -d); trap "rm -rf \"\$root\" \"\$src\"" EXIT
  cp -a upstream/etc/. "$src/"
  export OMARCHY_FEDORA_ETC_ROOT="$root"
  . fedora/scripts/lib/upstream-etc.sh
  omarchy_fedora_upstream_etc_install "$src" >/dev/null
  [ -f "$root/etc/xkb/symbols/omarchy" ]
  [ -f "$root/etc/sysctl.d/99-omarchy-desktop.conf" ]
  [ ! -e "$root/etc/nsswitch.conf" ] && [ ! -e "$root/etc/mkinitcpio.conf.d" ]
  [ "$(stat -c %a "$root/etc/NetworkManager/dispatcher.d/90-omarchy-wifi-powersave")" = 755 ]
  if command -v visudo >/dev/null 2>&1; then
    [ "$(stat -c %a "$root/etc/sudoers.d/omarchy-sudo-timeout")" = 440 ]
  fi
  # sudo ignores a rule for a user that does not exist: Arch has greeter, Fedora greetd.
  if [ -e "$src/sudoers.d/omarchy-login" ] && command -v visudo >/dev/null 2>&1; then
    grep -q "^greetd ALL=" "$root/etc/sudoers.d/omarchy-login"
    ! grep -q "^greeter" "$root/etc/sudoers.d/omarchy-login"
  fi
  [ -z "$(omarchy_fedora_upstream_etc_install "$src")" ]
  rm "$src/sysctl.d/99-omarchy-nmi-watchdog.conf"
  out=$(omarchy_fedora_upstream_etc_install "$src")
  grep -qF "removed /etc/sysctl.d/99-omarchy-nmi-watchdog.conf" <<<"$out"
  [ ! -e "$root/etc/sysctl.d/99-omarchy-nmi-watchdog.conf" ]
'

echo "== Updater detects orphaned snapper metadata =="
# A subvolume removed without its info.xml leaves snapper logging
# "snapshot check failed. not adding snapshot N" forever. The updater must name
# those leftovers and print the cleanup command (but never delete them itself).
t "snapshot orphan detector" bash -c '
  source fedora/scripts/lib/snapshot.sh
  tmp="$(mktemp -d)"
  trap "rm -rf \"$tmp\"" EXIT
  mkdir -p "$tmp/115" "$tmp/116" "$tmp/117" "$tmp/118"
  : >"$tmp/115/info.xml"                              # snapshot entry missing
  : >"$tmp/116/info.xml"; : >"$tmp/116/snapshot"      # plain file, not a subvolume
  : >"$tmp/117/info.xml"                              # snapshot entry missing
  : >"$tmp/118/snapshot"                              # no info.xml: not snapper metadata
  out="$(omarchy_snapshot_orphans "$tmp")"
  [ "$out" = "115
116
117" ]
'
# Upstream's omarchy-snapshot now takes the pre-update snapshot; the Fedora
# prune step (which runs just before it) reports orphaned metadata.
t "update reports orphan snapshot metadata before the snapshot" python3 -c "
src = open('fedora/overlay/bin/omarchy-update-pkg-prune').read()
assert 'lib/snapshot.sh' in src, 'must source the detector'
assert 'omarchy_snapshot_orphans' in src, 'must call the detector'
assert 'snapper has orphaned snapshot metadata' in src, 'must explain the finding'
assert 'sudo rm -rf' in src, 'must print the cleanup command'
assert 'snapshot check failed' in src, 'must name the warning it explains'
"

echo "== Installer's grub-btrfs guard works without root =="
# 'omarchy update' runs install.sh as the desktop user, escalating per command,
# so the old guard ('[ ! -e /boot/grub2/grub.cfg ]') hit EACCES on /boot/grub2
# (mode 0700) and reported "no GRUB configuration found" on machines that boot
# GRUB fine. The guard must probe paths any user can stat.
t "grub-btrfs guard does not test root-only GRUB configs alone" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert '_grub_is_bootloader()' in src, 'missing _grub_is_bootloader helper'
assert src.count('_grub_is_bootloader') >= 2, 'helper must be defined and called'
assert '[ ! -e /boot/grub2/grub.cfg ] && [ ! -e /boot/grub/grub.cfg ]' not in src, \
    'root-only probe misreads EACCES as \"no GRUB\" for an unprivileged update'
assert '/etc/default/grub' in src, 'must fall back to a stat any user can do'
assert 'no GRUB configuration found' not in src, 'message must describe the real reason'
"

echo "== Installer takes over the display manager (GDM / PLM bases) =="
# On Fedora Workstation GDM owns display-manager.service, and on Fedora 44+
# KDE Plasma Login Manager (plasmalogin.service) owns it, so a plain
# 'systemctl enable' fails and the Omarchy greeter never appears. install.sh
# must disable the other DMs first and force-enable the selected one (greetd by
# default, SDDM for the session chooser).
t "install.sh disables competing DMs before enabling the selected DM" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert '_enable_display_manager()' in src, 'missing _enable_display_manager helper'
assert 'gdm.service' in src and '_systemctl_disable' in src, 'must disable GDM'
assert 'plasmalogin.service' in src, 'must disable Plasma Login Manager (F44+ KDE default)'
assert 'enable --force' in src, 'DM enable must use --force to replace the alias'
assert src.count('_enable_display_manager') >= 2, '_enable_display_manager must be defined and called'
assert 'display-manager.service' in src, 'must account for the display-manager alias'
"

echo "== A fresh install upgrades what Fedora supplied before the COPRs =="
# "dnf install omarchy-fedora" runs with only whelanh/omarchy enabled, so a
# Recommends that Fedora also ships comes from Fedora (quickshell 0.2.1, which
# rejects the shell's pragma: no bar until the first update). Setup must
# upgrade those to the COPR builds before it installs the rest.
t "upgrade_from_coprs upgrades exactly what a COPR offers newer, first in install_packages" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  log() { :; }
  _omarchy_dnf() { echo "$*" >>"$d/calls"; case "$*" in *repoquery*) printf "%s\n" $UPGRADES;; esac; }
  eval "$(sed -n "/^upgrade_from_coprs() {/,/^}/p" fedora/scripts/install.sh)"
  UPGRADES="quickshell gtk4-layer-shell quickshell" upgrade_from_coprs
  grep -q -- "--upgrades .*--repo copr:\*" "$d/calls" || exit 1
  grep -qx "upgrade -y gtk4-layer-shell quickshell" "$d/calls" || exit 1
  : >"$d/calls"; UPGRADES="" upgrade_from_coprs
  ! grep -q "^upgrade" "$d/calls" || exit 1
  sed -n "/^install_packages() {/,/^}/p" fedora/scripts/install.sh | sed -n 3p | grep -q "^  upgrade_from_coprs "
'

echo "== --keep-display-manager opts out of the takeover =="
# GNOME's lock screen only exists under GDM, so a converted GNOME machine that
# keeps its old session must be able to keep GDM across installs and updates.
t "keep_display_manager: explicit flag wins, otherwise the marker" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  eval "$(sed -n "/^keep_display_manager() {/,/^}/p" fedora/scripts/install.sh)"
  KEEP_DM_MARKER="$d/marker"
  KEEP_DISPLAY_MANAGER_EXPLICIT=0; KEEP_DISPLAY_MANAGER=0
  ! keep_display_manager || exit 1          # default: take over
  touch "$d/marker"; keep_display_manager || exit 1   # marker: keep (update or re-run)
  KEEP_DISPLAY_MANAGER_EXPLICIT=1
  ! keep_display_manager || exit 1          # --no-keep-display-manager beats the marker
  rm "$d/marker"; KEEP_DISPLAY_MANAGER=1
  keep_display_manager                      # --keep-display-manager without a marker
'
# Runs the real main() with every other step a no-op and the package step
# failing: the choice must already be on disk, or a plain re-run takes over.
t "the keep-DM choice survives a setup that fails in the package step" bash -c '
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  for f in main record_keep_display_manager; do
    eval "$(sed -n "/^$f() {/,/^}/p" fedora/scripts/install.sh)"
  done
  command_not_found_handle() { :; }
  as_root() { "$@"; }
  install_packages() { exit 1; }
  UPSTREAM=x CHECKOUT_UNDER_RPM=0 DRY_RUN=0 BOOTSTRAP_UPDATE=0 UPDATE_MODE=0
  KEEP_DM_MARKER="$d/state/keep-display-manager" KEEP_DISPLAY_MANAGER_EXPLICIT=1
  for PACKAGED in 0 1; do
    KEEP_DISPLAY_MANAGER=1; ! (main) >/dev/null 2>&1 || exit 1
    [ -f "$KEEP_DM_MARKER" ] || exit 1
    KEEP_DISPLAY_MANAGER=0; ! (main) >/dev/null 2>&1 || exit 1
    [ ! -e "$KEEP_DM_MARKER" ] || exit 1
  done
'
t "every DM switch honours --keep-display-manager" python3 -c "
import glob
src = open('fedora/scripts/install.sh').read()
assert '--keep-display-manager)' in src and '--no-keep-display-manager)' in src, 'missing flags'
assert '/var/lib/omarchy-fedora/keep-display-manager' in src, 'choice must persist for omarchy update'
svc = src[src.index('enable_services() {'):src.index('_systemctl_enable() {')]
assert 'if ! keep_display_manager; then' in svc, 'enable_services must gate the takeover'
greetd = src[src.index('install_greetd_login() {'):]
assert 'TAKEOVER_DM' in greetd, 'greetd setup must follow what this run enabled, not the alias'
assert 'KEPT_DM' in src[src.index('if [ -n \"\$KEPT_DM\" ]'):], 'the closing message must use the real outcome'
m = open(glob.glob('fedora/migrations/*-greetd-login.sh')[0]).read()
assert '/var/lib/omarchy-fedora/keep-display-manager' in m, 'greetd migration must leave a kept DM alone'
u = open('fedora/scripts/uninstall.sh').read()
assert '*/greetd.service|*/sddm.service)' in u, 'uninstall must only drop an alias it owns'
c = open('fedora/scripts/enable-session-chooser.sh').read()
gate = c.index('keep_dm_marker\" ]')
assert gate < c.index('enable --force sddm.service'), 'chooser migration must check a kept DM before switching to SDDM'
assert '--no-keep-display-manager)' in c, 'chooser migration needs an explicit override'
assert 'switch to SDDM' in svc, 'install.sh must warn when the chooser cannot show under a kept DM'
"
# A failed chooser run must not erase the keep choice while leaving another
# display manager in charge: the marker is removed only once SDDM is enabled.
t "the chooser clears a kept-DM override only after SDDM is enabled" bash -c '
  en=$(grep -n "systemctl enable --force sddm.service" fedora/scripts/enable-session-chooser.sh | cut -d: -f1)
  rm=$(grep -n "rm -f \"\$keep_dm_marker\"" fedora/scripts/enable-session-chooser.sh | cut -d: -f1)
  [ -n "$en" ] && [ -n "$rm" ] && [ "$rm" -gt "$en" ]
'
# --no-keep-display-manager clears the marker even when SDDM already owns the
# alias; the old outer condition skipped that whole branch on SDDM.
t "--no-keep-display-manager clears the marker independently" python3 -c "
c = open('fedora/scripts/enable-session-chooser.sh').read()
assert 'replace_kept_dm=1' in c, 'the override must be recorded separately from current_dm'
i = c.index('if [ \"\$REPLACE_KEPT_DM\" = 1 ]; then')
j = c.index('elif [ -f \"\$keep_dm_marker\" ]')
assert i < j, 'the explicit override must be handled before the refusal'
"

echo "== Opt-in omarchy-plus session chooser (converted machines) =="
# Stock upstream greeter has no session/user picker; converted Fedora machines
# lose their KDE/Sway choice. The opt-in plus theme installs alongside stock
# (never modifies it), symlinks artwork so recolors track, and selects itself
# with a zz- drop-in that sorts after 10-theme/99-omarchy-login. Default stays
# pure stock; update mode re-asserts the last-installed state via marker.
t "chooser flag parsing" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert '--with-session-chooser' in src, 'missing opt-in flag'
assert '--without-session-chooser' in src, 'missing revert flag'
assert 'SESSION_CHOOSER_EXPLICIT' in src, 'must track explicit flag for update mode'
"
t "chooser installs alongside stock, never overwrites" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'install_omarchy_sddm_chooser()' in src, 'missing chooser helper'
assert src.count('install_omarchy_sddm_chooser') >= 2, 'chooser must be defined and called'
assert 'themes/omarchy-plus' in src, 'must install as separate omarchy-plus theme'
assert 'zz-omarchy-plus.conf' in src, 'must select via zz- drop-in (sorts last)'
assert 'Current=omarchy-plus' in src, 'drop-in must set Current=omarchy-plus'
assert 'ln -sfn' in src, 'artwork must be symlinked, not copied'
assert '/var/lib/omarchy-fedora/session-chooser' in src, 'update mode must re-assert via marker'
"
t "chooser QML has session + username choice, SDDM 0.21-safe" python3 -c "
qml = open('fedora/sddm-omarchy-plus/Main.qml').read()
assert 'sessionPicker' in qml and 'username' in qml, 'must add a session picker + username field'
assert 'Qt.UserRole + 4' in qml, 'session lookup must use UserRole+4 (DisplayRole is broken on SDDM 0.21)'
assert 'sessionModel' in qml and 'model.name' in qml, 'session list must be driven by sessionModel'
assert 'sddm.login(username.text' in qml, 'login must use the chosen user + session'
assert 'import QtQuick.Controls' not in qml, 'must not require QtQuick.Controls (greeter may not load it)'
assert 'import QtQuick 2.0' in qml and 'import SddmComponents 2.0' in qml, 'must keep the stock imports'
assert 'sessionProbe' in qml, 'need the model probe so the label re-binds when SDDM populates it'
"
t "chooser revert path" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'rm -f' in src and 'zz-omarchy-plus.conf' in src, 'must remove drop-in when disabled'
u = open('fedora/scripts/uninstall.sh').read()
assert 'themes/omarchy-plus' in u and 'zz-omarchy-plus.conf' in u, 'uninstall must clean the plus theme'
"

echo "== Opt-in session chooser migration for existing installs =="
# install.sh --with-session-chooser only helps fresh installs; older ones opt in
# with fedora/scripts/enable-session-chooser.sh. It must publish the SAME
# canonical theme (never a hand-installed copy), select it, set the marker, and
# disable the leftover SDDM autologin -- which bypasses the greeter, so the
# chooser would be unreachable at boot. It must NOT be a fedora/migrations/
# entry, since those run automatically on every update and opting in is a
# user decision.
t "enable-session-chooser.sh syntax" bash -n fedora/scripts/enable-session-chooser.sh
t "chooser migration: canonical theme + marker + disable autologin" python3 -c "
src = open('fedora/scripts/enable-session-chooser.sh').read()
assert 'fedora/sddm-omarchy-plus' in src, 'must install from the owned theme source'
assert 'themes/omarchy-plus' in src, 'must target themes/omarchy-plus'
assert 'zz-omarchy-plus.conf' in src, 'must select via the zz- drop-in'
assert '/var/lib/omarchy-fedora/session-chooser' in src, 'must set the marker update mode reads'
assert 'autologin.conf' in src and '/etc/sddm.conf' in src, 'must disable leftover autologin'
assert 'ln -sfn' in src, 'artwork must be symlinked, not copied'
"
t "chooser migration is opt-in (not an automatic migration)" bash -c "! ls fedora/migrations/*session-chooser*.sh >/dev/null 2>&1"
t "chooser switches the display manager back to SDDM" python3 -c "
src = open('fedora/scripts/enable-session-chooser.sh').read()
assert 'enable --force sddm.service' in src, 'must take the display-manager alias back'
assert 'disable greetd.service' in src, 'must stop greetd starting'
"
t "chooser migration documented in the theme README" python3 -c "
src = open('fedora/sddm-omarchy-plus/README.md').read()
assert 'enable-session-chooser.sh' in src, 'README must document the migration'
"

echo "== Login stack: greetd by default, SDDM only for the session chooser =="
# Upstream 1795834060 replaced SDDM with greetd + the Omarchy login screen.
# The port defaults to greetd, keeps the opt-in omarchy-plus SDDM chooser, and
# keeps Fedora's Plymouth: the upstream splash is an mkinitcpio hook, which
# dracut cannot use.
t "install.sh defaults to greetd and installs the login screen" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'selected_display_manager()' in src, 'missing selected_display_manager helper'
assert 'greetd.service' in src and 'sddm.service' in src, 'both display managers must be handled'
assert 'install_greetd_login()' in src, 'missing greetd setup helper'
assert src.count('install_greetd_login') >= 2, 'greetd setup must be defined and called'
assert '/etc/pam.d/omarchy-login' in src, 'must install the session PAM service'
assert 'omarchy-system-login' in src, 'must write greetd config via upstream'
assert 'user = \"greeter\"' in src and 'user = \"greetd\"' in src, 'must point the greeter at Fedora greetd user'
"
t "greetd migration yields to the session chooser and switches the DM" python3 -c "
import glob
m = glob.glob('fedora/migrations/*-greetd-login.sh')
assert len(m) == 1, m
s = open(m[0]).read()
assert '/var/lib/omarchy-fedora/session-chooser' in s, 'must leave SDDM when the chooser is enabled'
assert 'omarchy-system-login' in s, 'must carry SDDM state into greetd'
assert 'enable --force greetd.service' in s and 'disable sddm.service' in s, 'must switch the display manager'
"
t "boot splash stays Plymouth (upstream splash is mkinitcpio-only)" python3 -c "
d = open('fedora/system/dracut/50-omarchy.conf').read()
assert 'plymouth' in d, 'Plymouth must stay the initramfs splash'
"

# Upstream removed SDDM's theme and config with d0190471d. The port's opt-in
# session chooser still needs them, so they live in fedora/sddm and both the
# installer and the chooser script prefer that copy.
t "the SDDM assets the session chooser needs are vendored" python3 -c "
import re
from pathlib import Path
root = Path('fedora/sddm')
for rel in ('hyprland.lua', 'sddm.conf.d/10-theme.conf', 'sddm.conf.d/10-wayland.conf',
            'omarchy/Main.qml', 'omarchy/metadata.desktop', 'omarchy/theme.conf'):
    assert (root / rel).is_file(), rel
# Every image the plus theme draws must exist in the vendored stock theme.
plus = Path('fedora/sddm-omarchy-plus/Main.qml').read_text()
for img in sorted(set(re.findall(r'source: \"([a-z-]+\.png)\"', plus))):
    assert (root / 'omarchy' / img).is_file(), img
src = open('fedora/scripts/install.sh').read()
assert 'fedora/sddm/omarchy' in src and 'fedora/sddm/hyprland.lua' in src
chooser = open('fedora/scripts/enable-session-chooser.sh').read()
assert 'fedora/sddm/omarchy' in chooser and 'fedora/sddm/hyprland.lua' in chooser
"

# Upstream's own look on Fedora's splash: the theme is a Plymouth script theme,
# installed from the vendored tree and selected, with the script plugin in the
# base set. The initramfs is rebuilt when the theme or dracut config changed.
t "install.sh installs and selects Omarchy's Plymouth theme" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert '/default/plymouth' in src, 'theme comes from the vendored tree'
assert '/usr/share/plymouth/themes/omarchy' in src, 'theme destination'
assert 'plymouth-set-default-theme' in src, 'must select the theme'
assert 'install_omarchy_plymouth_theme()' in src and src.count('install_omarchy_plymouth_theme') >= 2, 'must define and call it'
assert 'regenerate_initramfs_if_needed()' in src and src.count('regenerate_initramfs_if_needed') >= 2, 'must rebuild when changed'
assert 'dracut --regenerate-all --force' in src, 'theme must reach the image'
"
t "the Plymouth script plugin is a base package" bash -c '
  grep -qx plymouth-plugin-script fedora/packages/base.txt
'
# Early KMS is per machine: the installer writes 60-omarchy-kms.conf with only
# the KMS drivers of the GPU(s) present, so no other driver's firmware is pulled
# into the image and NVIDIA's proprietary stack is handled without forcing
# nouveau alongside it.
t "early KMS is generated per machine, not static" python3 -c "
conf = open('fedora/system/dracut/50-omarchy.conf').read()
assert 'force_drivers' not in conf, 'the driver list is per machine now'
assert '60-omarchy-kms.conf' in conf, 'must point at the generated drop-in'
assert 'plymouth' in conf, 'Plymouth must stay the initramfs splash'
src = open('fedora/scripts/install.sh').read()
assert 'omarchy_kms_modules_for()' in src
assert 'install_omarchy_kms_drivers()' in src and src.count('install_omarchy_kms_drivers') >= 2
assert '/etc/dracut.conf.d/60-omarchy-kms.conf' in src
"
# omarchy update reads the state directory as the user. On a machine whose root
# has umask 0077 it saw no keep-display-manager and replaced GDM (issue #210).
t "the state directory is readable whatever the umask" bash -c '
  set -euo pipefail
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  export OMARCHY_FEDORA_STATE_DIR=$d/state
  sudo() { echo "$*" >>$d/sudo; ( umask 077; "$@" ); }
  . fedora/scripts/lib/state.sh
  mode() { stat -c %a "$d/state${1:-}"; }
  umask 077
  omarchy_fedora_open_state_dir; [ "$(mode)" = 755 ] || exit 1    # created
  mkdir $d/state/migrations $d/state/before; echo keep >$d/state/keep-display-manager
  chmod 0700 $d/state
  omarchy_fedora_open_state_dir                                   # repaired
  [ "$(mode) $(mode /migrations) $(mode /keep-display-manager) $(mode /before)" = "755 755 644 700" ] || exit 1
  rm -f $d/sudo; omarchy_fedora_open_state_dir; [ ! -e $d/sudo ]  # nothing to do, no sudo
'
t "setup and update open the state directory before reading it" python3 -c "
main = open('fedora/scripts/install.sh').read().split('main() {')[1]
assert 0 < main.index('omarchy_fedora_open_state_dir || die') < main.index('record_keep_display_manager')
upd = open('fedora/scripts/update-system-pkgs.sh').read()
body = upd.split('omarchy_fedora_migrate() {')[1]
assert body.index('omarchy_fedora_open_state_dir') < body.index('for file in')
for f in ('install', 'update-system-pkgs', 'enable-session-chooser'):
    assert '\numask 022\n' in open('fedora/scripts/' + f + '.sh').read(), f
"
t "files an earlier setup left private are opened, and only those" bash -c '
  set -euo pipefail
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  ( umask 077; mkdir -p $d/usr/bin $d/usr/share/fonts/omarchy $d/etc/pam.d
    touch $d/usr/bin/uwsm-app $d/usr/bin/other $d/usr/share/fonts/omarchy/a.ttf $d/etc/pam.d/omarchy-lock-password )
  chmod 0700 $d/usr/bin/uwsm-app
  OMARCHY_FEDORA_READABLE_ROOT=$d bash fedora/migrations/*-readable-system-files.sh
  got=$(cd $d && stat -c %a usr/bin/uwsm-app usr/bin/other usr/share/fonts/omarchy usr/share/fonts/omarchy/a.ttf etc/pam.d/omarchy-lock-password | paste -sd" ")
  [ "$got" = "755 600 755 644 644" ]
'
# The images grow, and a full /boot made dracut fail inside a setup that
# reported success; with its config in place, no later run tried again.
t "the initramfs rebuild checks /boot, warns last and is retried" bash -c '
  set -euo pipefail                                               # as install.sh runs
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  for f in _boot_kernels _boot_initramfs _boot_rebuild_needs regenerate_initramfs_if_needed boot_warning; do
    eval "$(sed -n "/^$f() {/,/^}/p" fedora/scripts/install.sh)"
  done
  for k in 7.3.9 7.3.10; do mkdir -p $d/lib/modules/$k; touch $d/lib/modules/$k/modules.dep; done
  mkdir -p $d/boot/abc/7.3.10 $d/lib/modules/zz-leftover
  truncate -s 159M $d/boot/initramfs-7.3.9.img; truncate -s 159M $d/boot/abc/7.3.10/initrd   # both layouts
  [ "$(_boot_kernels $d | paste -sd" ")" = "7.3.9 7.3.10" ] || exit 1
  [ "$(_boot_rebuild_needs 231 $d)" = 375 ] || exit 1             # 231, and 72 more for each kernel
  [ "$(_boot_rebuild_needs 100 $d)" = 100 ] || exit 1             # smaller images free nothing to count on
  log() { :; }; warn() { echo "$*" >>$d/warned; }; as_root() { "$@"; }
  dracut() { echo "$*" >>$d/dracut; return $RC; }
  _boot_kernels() { echo 7.3.10; }; _boot_free_mb() { echo $FREE; }
  _boot_measure_initramfs() { echo 231; }; _boot_rebuild_needs() { echo 375; }
  INITRAMFS_PENDING=$d/state/pending DRACUT_CHANGED=1 PLYMOUTH_THEME_CHANGED=0 RC=0
  go() { BOOT_WARNING=""; rm -f $d/dracut $d/warned; regenerate_initramfs_if_needed
    # what the last step of omarchy update prints
    OMARCHY_FEDORA_INITRAMFS_PENDING=$INITRAMFS_PENDING bash fedora/overlay/bin/omarchy-update-boot 2>$d/warned; }
  FREE=374; go                                                    # does not fit: untouched, said, owed
  [ ! -e $d/dracut ] && grep -q "needs 375 MB and 374 MB is free" $d/warned && [ -e $INITRAMFS_PENDING ] || exit 1
  DRACUT_CHANGED=0; FREE=375; RC=1; go                            # config unchanged: tried again; it fails
  [ -e $d/dracut ] && grep -q failed $d/warned && [ -e $INITRAMFS_PENDING ] || exit 1
  RC=0; go; [ -e $d/dracut ] && [ ! -s $d/warned ] && [ ! -e $INITRAMFS_PENDING ] || exit 1
  go; [ ! -e $d/dracut ] || exit 1                                # nothing owed
'
t "early KMS follows the GPUs actually present" bash -c '
  eval "$(sed -n "/^omarchy_kms_modules_for() {/,/^}/p" fedora/scripts/install.sh)"
  d=$(mktemp -d); trap "rm -rf \"$d\"" EXIT
  mkfake() {
    local id=$1 class=$2 drv=$3 vendor=$4 dev="$d/bus/pci/devices/$1"
    mkdir -p "$dev"
    printf "%s\n" "$class" >"$dev/class"
    printf "%s\n" "$vendor" >"$dev/vendor"
    if [ -n "$drv" ]; then
      mkdir -p "$d/bus/pci/drivers/$drv"
      ln -s "$d/bus/pci/drivers/$drv" "$dev/driver"
    fi
  }

  # Bound drivers win; a non-display device is ignored; NVIDIA brings its KMS trio.
  mkfake 0000:00:02.0 0x030000 amdgpu 0x1002
  mkfake 0000:01:00.0 0x030000 nvidia 0x10de
  mkfake 0000:00:1f.0 0x060100 "" 0x8086
  got=$(omarchy_kms_modules_for "$d" | tr "\n" " ")
  [ "$got" = "amdgpu nvidia nvidia_drm nvidia_modeset " ] || { echo "bound: $got"; exit 1; }

  # Nothing bound yet: fall back to the vendor; without the proprietary stack
  # NVIDIA gets nouveau, never both.
  rm -rf "$d"/*
  rpm() { return 1; }
  mkfake 0000:00:02.0 0x030000 "" 0x8086
  mkfake 0000:01:00.0 0x030002 "" 0x10de
  got=$(omarchy_kms_modules_for "$d" | tr "\n" " ")
  [ "$got" = "i915 nouveau " ] || { echo "fallback: $got"; exit 1; }

  # A virtio GPU under its PCI transport.
  rm -rf "$d"/*
  mkfake 0000:03:00.0 0x030000 virtio-pci 0x1af4
  [ "$(omarchy_kms_modules_for "$d")" = virtio_gpu ] || { echo "virtio: $(omarchy_kms_modules_for "$d")"; exit 1; }
'

echo "== Userspace update: squashed subtree + opt-in live pull =="
# upstream/ is a --squash subtree, so a plain 'git subtree pull' fails with
# "refusing to merge unrelated histories"; it also needs the separate
# git-subtree package. update.sh must use --squash, gate the live pull behind
# OMARCHY_FEDORA_UPDATE_UPSTREAM=1, and check for git-subtree.
t "update-system-pkgs.sh pulls the subtree with --squash" python3 -c "
src = open('fedora/scripts/update-system-pkgs.sh').read()
assert 'git subtree pull --prefix upstream --squash upstream quattro' in src, 'live pull must use --squash'
assert 'git subtree --help' in src, 'must check git-subtree availability'
assert 'OMARCHY_FEDORA_UPDATE_UPSTREAM:-0' in src, 'live pull must be opt-in'
"

echo "== omarchy update is upstream's omarchy-update with a Fedora overlay =="
# Fedora boots GRUB/BLS, which upstream's omarchy-boot-cmdline never reached:
# the overlay applies the system's groups with grubby, refuses when booted into
# a snapshot (/boot is outside the snapshots), and leaves scratch dirs alone.
t "omarchy-boot-cmdline applies groups with grubby (fake grubby)" bash fedora/tests/boot-cmdline.sh
# The GPU memory cap: upstream's migrations run now that omarchy-boot-cmdline
# reaches GRUB; machines that skipped them get the Fedora migration, new
# installs get it from install_hardware (gpu-memory.sh), and a snapshot boot
# defers (75).
# Upstream's hardware leaves (install/hardware/all.sh): every one that is not
# aarch64 has a verdict in upstream-hardware.conf, in both vendored trees, and
# no line names a leaf neither tree has. The runner keeps all.sh's order, skips
# aarch64 leaves and skip lines, and runs first-install ones only when asked;
# install.sh runs it after the pkg shims; the catch-up migration defers in a
# snapshot and never asks for first-install leaves.
t "upstream hardware leaves: every one has a verdict, and the runner honours it" bash -c '
  set -e
  lib=fedora/scripts/lib/upstream-hardware.sh conf=fedora/mappings/upstream-hardware.conf
  bash $lib check upstream/install upstream-stable/install
  ! grep -vE "^[[:space:]]*(#|\$)" $conf | awk "{print \$2}" | grep -vxE "run|skip|first-install"
  for l in $(grep -vE "^[[:space:]]*(#|\$)" $conf | awk "{print \$1}"); do
    grep -qF "hardware/$l\"" upstream/install/hardware/all.sh upstream-stable/install/hardware/all.sh
  done
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  mkdir -p $d/install/hardware/x $d/install/helpers $d/out
  cat >$d/install/helpers/logging.sh <<"L"
omarchy_leaf_platform() { local -n _p=$2; case $1 in hardware/arm.sh) _p=aarch64; return 0;; esac; return 1; }
L
  for n in a arm b c x/d; do echo "echo $n >>\$OUT/log" >$d/install/hardware/$n.sh; done
  echo "exit 3" >>$d/install/hardware/c.sh
  printf "run_logged \"\$OMARCHY_INSTALL/hardware/%s.sh\"\n" b arm a c x/d >$d/install/hardware/all.sh
  printf "a.sh run\narm.sh run\nb.sh first-install\nc.sh run\n" >$d/conf
  export OMARCHY_FEDORA_UPSTREAM_HARDWARE_CONF=$d/conf OUT=$d/out
  . $lib
  [ "$(_omarchy_fedora_hardware_list $d/install | tr "\n" ";")" = "first-install any hardware/b.sh;skip aarch64 hardware/arm.sh;run any hardware/a.sh;run any hardware/c.sh;unlisted any hardware/x/d.sh;" ]
  rc=0; omarchy_fedora_hardware_apply $d/install 0 >/dev/null 2>&1 || rc=$?
  [ "$rc" = 1 ] && [ "$(tr "\n" " " <$d/out/log)" = "a c " ]
  rm $d/out/log
  omarchy_fedora_hardware_apply $d/install 1 >/dev/null 2>&1 || true
  [ "$(tr "\n" " " <$d/out/log)" = "b a c " ]
  grep -qE "^fix-fkeys\.sh +first-install " $conf
  m=fedora/migrations/1797163269-hardware-fixes.sh
  [ -x $m ]
  rc=0; OMARCHY_BOOT_ROOT_FSTYPE=overlay bash $m >/dev/null || rc=$?
  [ "$rc" = 75 ]
  grep -q "apply --user \"\$user\" \"\$install\"\$" $m
  ! grep -q -- "--first-install" $m
  awk "/install_omarchy_pkg_shims\$/ {s=1} s && /\|\| install_hardware\$/ {f=1} END {exit !f}" fedora/scripts/install.sh
'

# fedora/migrations/1797175000-rerun-upstream-migrations.sh removes the done
# markers of upstream migrations Fedora used to skip, so omarchy-migrate runs
# them: each must exist in both vendored trees and be decided run, or the
# marker removal would do nothing (or run something Fedora skips). It only
# touches users' migration state, and a user with no state is left alone.
t "rerun-upstream-migrations: every listed migration exists and is run" bash -c '
  set -e
  m=fedora/migrations/1797175000-rerun-upstream-migrations.sh
  [ -x $m ]
  names=$(sed -n "/^rerun=(/,/^)/p" $m | grep -oE "[0-9]{10}\.sh")
  [ "$(echo "$names" | wc -l)" = 11 ]
  . fedora/scripts/lib/upstream-migrations.sh
  for n in $names; do
    [ -f upstream/migrations/$n ] && [ -f upstream-stable/migrations/$n ]
    [ "$(omarchy_fedora_upstream_migration_decision upstream/migrations/$n)" = run ]
  done
  ! grep -vE "^[[:space:]]*(#|\$)" $m | grep -E "rm |rm$" | grep -v "rm -f -- \"\$state/\$name\""
'

# fedora/migrations/1797180000-rerun-deferring-migrations.sh does the same for
# the exit-75 backlog. Two of its migrations are newer than Stable, so only the
# Edge tree must have each; every one must be run, and every file a run
# migration waits for must be one install.sh installs from both trees.
t "rerun-deferring-migrations: every listed migration exists in Edge and is run" bash -c '
  set -e
  m=fedora/migrations/1797180000-rerun-deferring-migrations.sh
  [ -x $m ]
  names=$(sed -n "/^rerun=(/,/^)/p" $m | grep -oE "[0-9]{10}\.sh")
  [ "$(echo "$names" | wc -l)" = 20 ]
  . fedora/scripts/lib/upstream-migrations.sh
  for n in $names; do
    [ -f upstream/migrations/$n ]
    [ "$(omarchy_fedora_upstream_migration_decision upstream/migrations/$n)" = run ]
  done
  ! grep -vE "^[[:space:]]*(#|\$)" $m | grep -E "rm |rm$" | grep -v "rm -f -- \"\$state/\$name\""
  for t in upstream upstream-stable; do
    for f in etc/systemd/user/session.slice.d/10-omarchy.conf etc/systemd/user/app-models.slice \
      etc/systemd/logind.conf.d/30-lid-external-power.conf etc/tmpfiles.d/omarchy-intel-hwp-boost.conf \
      etc/tmpfiles.d/omarchy-power-profiles.conf etc/sysctl.d/99-omarchy-nmi-watchdog.conf \
      etc/intel_lpmd/omarchy-mtl.xml etc/systemd/system/user@.service.d/20-omarchy-memory.conf \
      etc/sysctl.d/99-omarchy-desktop.conf etc/tmpfiles.d/omarchy-thp.conf \
      etc/udev/rules.d/60-omarchy-nvme-tuning.rules default/systemd/user/omarchy-clock-resync.timer \
      default/systemd/system/omarchy-mt7925-bluetooth-shutdown.service default/udev/shure-mv7plus.rules \
      config/cliamp/config.toml; do
      [ -f $t/$f ] || { echo "missing $t/$f"; exit 1; }
    done
  done
'

# Upstream moved the coding agents from mise to packages. The four the port's
# mise setup installed are COPR packages, named as omarchy-install-ai-cli
# --package names them, so 1795441383 and Install > AI > CLI find them; gh comes
# from Fedora through the github-cli map line. The marker removal reruns the
# three migrations only for users whose mise agents all have a package.
t "coding agents: the four COPR packages are what upstream installs, tracked by its PKGBUILDs" bash -c '
  set -e
  for agent in claude codex opencode agy; do
    pkg=$(bash upstream/bin/omarchy-install-ai-cli --package $agent)
    [ -f fedora/rpm/$pkg/$pkg.spec ] || { echo "no spec for $pkg"; exit 1; }
    python3 -c "import yaml,sys; m=yaml.safe_load(open(\"fedora/rpm/manifest.yaml\"))[\"packages\"][sys.argv[1]]; assert m[\"status\"]==\"verified\" and m[\"omarchy_pkg\"]==sys.argv[1], m" $pkg
    grep -qxF "      - $pkg" fedora/mappings/repositories.yaml
  done
  grep -q "gpgverify" fedora/rpm/claude-code/claude-code.spec
  grep -q "checksum" fedora/rpm/claude-code/claude-code.spec
  grep -q "__requires_exclude_from ^%{_prefix}/lib/openai-codex/" fedora/rpm/openai-codex/openai-codex.spec
  grep -qxF "github-cli|fedora|gh||||" fedora/mappings/menu-packages.conf
'
t "agents-as-packages: reruns the three agent migrations only where every mise agent is packaged" bash -c '
  set -e
  m=fedora/migrations/1797190000-agents-as-packages.sh
  [ -x $m ]
  . fedora/scripts/lib/upstream-migrations.sh
  for n in 1791382872 1792504295 1795441383; do
    [ -f upstream/migrations/$n.sh ] && [ -f upstream-stable/migrations/$n.sh ]
    [ "$(omarchy_fedora_upstream_migration_decision upstream/migrations/$n.sh)" = run ]
    grep -q "$n.sh" $m
  done
  # Every agent 1795441383 converts is listed, and each one the gate lets
  # through has a package here.
  for tool in $(sed -n "/^while read -r tool agent; do/,/^EOF/p" upstream/migrations/1795441383.sh | grep -E "^[a-z:@/-]+ [a-z-]+$" | cut -d" " -f1); do
    grep -qE "(^|[ (])$tool( |$)" <(sed -n "/^converted=(/,/^)/p" $m) || { echo "unlisted $tool"; exit 1; }
  done
  packaged=$(sed -n "s/^packaged=\"\(.*\)\"$/\1/p" $m)
  for tool in $packaged; do
    case $tool in
      gh) grep -qxF "github-cli|fedora|gh||||" fedora/mappings/menu-packages.conf ;;
      antigravity-cli) [ -f fedora/rpm/antigravity-cli/antigravity-cli.spec ] ;;
      claude) [ -f fedora/rpm/claude-code/claude-code.spec ] ;;
      codex) [ -f fedora/rpm/openai-codex/openai-codex.spec ] ;;
      opencode) [ -f fedora/rpm/opencode/opencode.spec ] ;;
      *) echo "unexpected $tool"; exit 1 ;;
    esac
  done
  ! grep -vE "^[[:space:]]*(#|\$)" $m | grep -E "rm |rm$" | grep -v "rm -f -- \"\$state/\$name\""
'

t "GPU memory cap reaches existing machines, new installs, and waits out snapshot boots" bash -c '
  m=fedora/migrations/1797161747-gpu-memory.sh
  [ -x "$m" ]
  rc=0; OMARCHY_BOOT_ROOT_FSTYPE=overlay bash "$m" >/dev/null || rc=$?
  [ "$rc" = 75 ]
  grep -q "omarchy-apply-gpu-memory" "$m"
  grep -q "HOME=\"\$home\"" "$m"
  grep -qE "^gpu-memory\.sh +run " fedora/mappings/upstream-hardware.conf
  . fedora/scripts/lib/upstream-migrations.sh
  for n in 1794855305 1795354093 1796559010; do
    [ "$(omarchy_fedora_upstream_migration_decision upstream/migrations/$n.sh)" = run ]
  done
'
t "boot-cmdline-only migrations are reported for review, not silently skipped" bash -c '
  d=$(mktemp -d); trap "rm -rf $d" EXIT; mkdir $d/migrations; : >$d/empty.conf
  printf "echo \"Set a parameter\"\nsudo omarchy-boot-cmdline set fix foo=1\nsudo omarchy-boot-rebuild\n" >$d/migrations/1.sh
  printf "echo \"Sync\"\nsudo omarchy-boot-sync sync\n" >$d/migrations/2.sh
  export OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF=$d/empty.conf
  out=$(bash fedora/scripts/lib/upstream-migrations.sh report $d/migrations/1.sh)
  [[ $out == review\ * ]]
  out=$(bash fedora/scripts/lib/upstream-migrations.sh report $d/migrations/2.sh)
  [[ $out == skip\ * ]]
  out=$(bash fedora/scripts/lib/upstream-migrations.sh report upstream/migrations/1796950673.sh)
  [[ $out == skip\ * ]]
  . fedora/scripts/lib/upstream-migrations.sh
  [ "$(omarchy_fedora_upstream_migration_decision $d/migrations/1.sh)" = skip ]
'
t "overlay covers every pacman step of upstream's update" python3 fedora/scripts/lib/overlay.py check
t "overlay overrides take their metadata from upstream (a Fedora summary aside)" bash -c '
  set -e
  out="$(mktemp -d)"; trap "rm -rf \"$out\"" EXIT
  python3 fedora/scripts/lib/overlay.py build --root /opt/omf --out "$out"
  for f in fedora/overlay/bin/*; do
    n="$(basename "$f")"
    rc=0; grep "^# omarchy:" "$f" | grep -qv "^# omarchy:summary=" || rc=$?
    [ "$rc" = 1 ] || { echo "$n: override sets metadata other than summary"; exit 1; }
    diff <(grep "^# omarchy:" "upstream/bin/$n" | grep -v "^# omarchy:summary=") \
         <(grep "^# omarchy:" "$out/$n" | grep -v "^# omarchy:summary=")
    [ "$(grep -c "^# omarchy:summary=" "$out/$n")" = 1 ]
    head -1 "$out/$n" | grep -q "^#!"
  done
  grep -q "^# omarchy:summary=Skipped on Fedora" "$out/omarchy-update-orphan-pkgs"
  grep -q "^# omarchy:summary=Report orphaned snapper" "$out/omarchy-update-pkg-prune"
'
# Fedora has no locale.gen: the language menu's locale comes from a
# glibc-langpack-<language> package, which the override installs only when the
# locale is missing, and only for a code from the registries.
t "omarchy-locale-generate installs the language's glibc langpack on Fedora" as_user bash -c '
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  printf "#!/bin/bash\ncat %s/have\n" "$d" > "$d/list"
  printf "#!/bin/bash\necho \"\$*\" >> %s/log\n[[ \$* == glibc-langpack-de ]] && echo de_DE.utf8 >> %s/have\nexit 0\n" "$d" "$d" > "$d/dnf"
  chmod +x "$d/list" "$d/dnf"; echo en_US.utf8 > "$d/have"; : > "$d/log"
  export OMARCHY_LOCALE_REGISTRY=upstream/default/i18n/locales.json OMARCHY_REGION_REGISTRY=upstream/default/i18n/regions.json \
         OMARCHY_FEDORA_LOCALE_LIST=$d/list OMARCHY_FEDORA_LOCALE_DNF=$d/dnf
  g=fedora/overlay/bin/omarchy-locale-generate
  $g en && [ ! -s "$d/log" ] || exit 1
  $g de && [ "$(cat "$d/log")" = glibc-langpack-de ] || exit 1
  ! $g fr 2>/dev/null && ! $g "de;x" 2>/dev/null && ! $g zz 2>/dev/null || exit 1
  [ "$(wc -l < "$d/log")" = 2 ]
  # every registry locale has a langpack name of this shape
  jq -er "[.[].locale | test(\"^[a-z]{2,3}_[A-Z]{2}\\\\.UTF-8$\")] | all" upstream/default/i18n/locales.json upstream/default/i18n/regions.json >/dev/null
'
# omarchy-system-login rewrites greetd's whole configuration, also long after
# the install: greetd does not start if the user it names does not exist.
t "the login configuration names Fedora's greetd user, on both channels" bash -c '
  set -e
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  for tree in upstream upstream-stable; do
    python3 -B fedora/scripts/lib/overlay.py build --root /x --out $d/$tree --upstream $tree
    mkdir -p $d/$tree-root/etc; echo "alice:x:1000:1000::/home/alice:/bin/bash" >$d/$tree-root/etc/passwd
    bash $d/$tree/omarchy-system-login --root $d/$tree-root alice --autologin
    c=$d/$tree-root/etc/greetd/config.toml
    grep -qx "user = \"greetd\"" $c && grep -qx "user = \"alice\"" $c
    ! grep -q "\"greeter\"" $c
  done
'
t "overlay rewrites follow the command, not the line around it" python3 -B -c "
import sys
sys.path.insert(0, 'fedora/scripts/lib')
import overlay
R = overlay.load_rewrites()
# upstream reshaped the kernel check into a loop (it did, in October)
old = 'for kernel in \"\$m\"/*/modules.builtin; do\n  if [[ -f \$kernel ]] && pacman -Qo \"\$kernel\" &>/dev/null; then\n'
text, applied, left = overlay.rewrite('omarchy-update-restart', R['omarchy-update-restart'], old)
assert 'omarchy-fedora-kernel-current \"\$kernel\"' in text and not left, text
# a rule with nothing left to match is done, not an error
text, applied, left = overlay.rewrite('omarchy-update', R['omarchy-update'], 'echo hi\n')
assert not left and all(n == 0 for _w, n in applied)
# a new kind of pacman call is what needs a human
text, applied, left = overlay.rewrite('omarchy-update', R['omarchy-update'], 'sudo pacman -Syu\n')
assert len(left) == 1, left
# paths and names that contain pacman are not calls
assert not overlay.arch_calls('for r in /var/lib/pacman/local/*; do\npacman_conf=/etc/pacman.conf\nwait_for_pacman_transaction\n')
"
t "overlay check fails when upstream's update gains a step that calls pacman" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  mkdir -p "$tmp/upstream"
  cp -r fedora "$tmp/"; cp -r upstream/bin "$tmp/upstream/"
  printf "#!/bin/bash\nsudo pacman -Syu foo\n" >"$tmp/upstream/bin/omarchy-update-newstep"
  sed -i "s/^  omarchy-update-keyring\$/  omarchy-update-keyring\n  omarchy-update-newstep/" "$tmp/upstream/bin/omarchy-update"
  grep -q omarchy-update-newstep "$tmp/upstream/bin/omarchy-update"
  if python3 "$tmp/fedora/scripts/lib/overlay.py" check 2>"$tmp/err"; then exit 1; fi
  grep -q "omarchy-update-newstep" "$tmp/err"
'
t "the sync PR carries the overlay report" grep -q "overlay.py report --base" .github/workflows/upstream-sync.yml
t "overlay builds with the checkout path substituted" bash -c '
  set -e
  out="$(mktemp -d)"; trap "rm -rf \"$out\"" EXIT
  python3 fedora/scripts/lib/overlay.py build --root /opt/omf --out "$out"
  for f in omarchy-update omarchy-update-restart omarchy-update-system-pkgs omarchy-update-keyring \
           omarchy-update-aur-pkgs omarchy-update-orphan-pkgs omarchy-update-pkg-prune; do
    test -x "$out/$f"
  done
  rc=0; grep -rq "@OMARCHY_FEDORA_ROOT@" "$out" || rc=$?
  [ "$rc" = 1 ] || { echo "unresolved checkout token (or grep error: $rc)"; exit 1; }
  grep -q "exec bash \"/opt/omf/fedora/scripts/update-system-pkgs.sh\"" "$out/omarchy-update-system-pkgs"
  grep -q "omarchy-fedora: generated from upstream bin/omarchy-update by" "$out/omarchy-update"
  grep -q "omarchy-fedora-kernel-current -- " "$out/omarchy-update-restart"
  test -x "$out/omarchy-fedora-kernel-current"
  rc=0; grep -q "pacman -Qo" "$out/omarchy-update-restart" || rc=$?
  [ "$rc" = 1 ] || { echo "pacman ownership check left in (or grep error: $rc)"; exit 1; }
  grep -q "omarchy-update-aur-pkgs --pending" "$out/omarchy-update"
  rc=0; "$out/omarchy-update-aur-pkgs" --pending || rc=$?
  [ "$rc" = 1 ] || { echo "the AUR stub must report nothing pending (exit 1), got $rc"; exit 1; }
  "$out/omarchy-update-aur-pkgs"
  # everything else in omarchy-update is upstream verbatim
  test "$(diff upstream/bin/omarchy-update "$out/omarchy-update" | grep -c "^>")" -le 6
'
t "install.sh installs the overlay by rename, after the tree copy" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'install_omarchy_update_shim' not in src, 'the old wholesale update shim must be gone'
fn = src[src.index('install_omarchy_update_overlay() {'):]
fn = fn[:fn.index('\n}\n')]
assert 'overlay.py\" build' in fn
assert '.fedora-new' in fn and 'mv -f' in fn, 'must write next to the target and rename into place'
main = src[src.index('main() {'):]
assert main.index('install_omarchy_tree') < main.index('install_omarchy_update_overlay'), 'overlay must follow the tree copy'
"
t "update.sh hands over to upstream's omarchy-update" python3 -c "
src = open('fedora/scripts/update.sh').read()
assert 'omarchy-fedora: generated from upstream bin/omarchy-update' in src, 'must detect the overlay build'
assert 'install.sh' in src and '--bootstrap-update' in src, 'must install the overlay on old installs'
assert '\"--update\"' not in src and ' --update\n' not in src, 'never the full update before the snapshot'
assert 'exec \"\$OMARCHY_UPDATE\"' in src, 'must exec upstream omarchy-update'
assert 'SUDO_USER' in src, 'a sudo run must drop to the desktop user'
# the installed flow must run this checkout's package step
assert 'update-system-pkgs.sh' in src and 'omarchy-update-system-pkgs' in src, 'must check the checkout binding'
"
# The bootstrap runs before upstream's confirmation and snapshot, so it may
# only install files: anything that installs or removes packages would land
# outside the rollback point.
t "install.sh --bootstrap-update installs files only, no packages" python3 -c "
src = open('fedora/scripts/install.sh').read()
main = src[src.index('main() {'):]
blk = main[main.index('if [ \"\$BOOTSTRAP_UPDATE\" = 1 ]; then'):]
blk = blk[:blk.index('  fi\n')]
for step in ('install_omarchy_tree', 'install_omarchy_update_overlay', 'install_omarchy_bin', 'install_omarchy_pkg_shims'):
    assert step in blk, step
for bad in ('backfill_packages', 'install_packages', 'install_repos', 'prune', 'dnf', 'configure_user'):
    assert bad not in blk, bad
assert 'return 0' in blk
assert main.index('BOOTSTRAP_UPDATE\" = 1') < main.index('backfill_packages'), 'bootstrap returns before any package step'
"
t "update-system-pkgs.sh: dnf, tree, Fedora migrations, skipped upstream migrations" python3 -c "
src = open('fedora/scripts/update-system-pkgs.sh').read()
order = ['omarchy_fedora_self_update \"\$@\"', 'omarchy_pkg_upgrade ||', 'INSTALL_SH\" --update', 'omarchy_fedora_migrate\n', 'omarchy_fedora_mark_skipped_upstream_migrations \"']
pos = [src.index(x) for x in order]
assert pos == sorted(pos), 'steps out of order'
assert 'omarchy_pkg_upgrade || warn' in src, 'dnf upgrade stays best-effort'
"
t "dnf upgrade runs in its own systemd scope (as upstream's pacman does)" python3 -c "
src = open('fedora/scripts/lib/pkg.sh').read()
fn = src[src.index('omarchy_pkg_upgrade() {'):]
fn = fn[:fn.index('\n}\n')]
assert 'systemd-run --scope --quiet --collect dnf --refresh upgrade -y' in fn
assert '! -L /run/systemd/system' in fn, 'only on a systemd-booted host'
"
t "omarchy update shows only the installer's warnings, keeping its full output in a log" python3 -c "
src = open('fedora/scripts/update-system-pkgs.sh').read()
assert 'INSTALL_SH\" --update >\"\$install_log\" 2>&1' in src, 'installer output goes to the log'
assert '[1;33m[omarchy]' in src, 'warnings (install.sh warn()) are still shown'
assert 'tail -n 40' in src, 'a failure shows the end of the log'
inst = open('fedora/scripts/install.sh').read()
assert inst.count('[1;33m[omarchy] %s') == 1 and \"warn() { printf '\\\\033[1;33m[omarchy] %s\" in inst, 'the filter matches install.sh warn()'
"
t "install.sh --update does not print the fresh-install reboot banner" python3 -c "
src = open('fedora/scripts/install.sh').read()
m = src[src.index('main() {'):]
assert m.index('UPDATE_MODE\" = 1') < m.index('Please REBOOT now')
"
t "util-linux-script (script(1) for the update log) is a base package" grep -qx util-linux-script fedora/packages/base.txt

echo "== omarchy update fast-forwards the checkout =="
t "auto-pull is a guarded fast-forward of clean main, with an opt-out" python3 -c "
src = open('fedora/scripts/update-system-pkgs.sh').read()
fn = src[src.index('omarchy_fedora_self_update() {'):]
fn = fn[:fn.index('\n}\n')]
assert 'pull --ff-only' in fn
assert '\"\$branch\" != main' in fn, 'main only'
assert 'status --porcelain --untracked-files=no' in fn, 'never with local changes'
assert '@{upstream}' in fn, 'needs a tracked remote'
assert 'omarchyFedora.autoPull' in fn and 'OMARCHY_FEDORA_AUTO_PULL' in fn, 'opt-outs'
assert 'OMARCHY_FEDORA_PULLED=1' in fn and 'exec env' in fn, 'continue with the pulled script'
"
t "auto-pull fast-forwards a clean main and skips a dirty or diverged one" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  git init -q -b main "$tmp/remote"
  mkdir -p "$tmp/remote/fedora/scripts"
  echo v1 >"$tmp/remote/file"; git -C "$tmp/remote" add -A; git -C "$tmp/remote" commit -qm one
  git clone -q "$tmp/remote" "$tmp/co"
  echo v2 >"$tmp/remote/file"; git -C "$tmp/remote" commit -qam two
  fn="$(sed -n "/^omarchy_fedora_self_update() {/,/^}/p" fedora/scripts/update-system-pkgs.sh)"
  run() { OMARCHY_ROOT="$tmp/co" bash -c "heading() { :; }; log() { :; }; warn() { echo \"\$*\" >&2; }; $fn
omarchy_fedora_self_update" 2>&1; }
  echo local >"$tmp/co/file"
  out="$(run)"; [[ $out == *"local changes"* ]]; [ "$(git -C "$tmp/co" log -1 --format=%s)" = one ]
  git -C "$tmp/co" checkout -q -- file
  out="$(OMARCHY_FEDORA_AUTO_PULL=0 run)"; [ "$(git -C "$tmp/co" log -1 --format=%s)" = one ]
  # the pulled tree has no update-system-pkgs.sh, so the re-exec fails after the pull
  run >/dev/null || true
  [ "$(git -C "$tmp/co" log -1 --format=%s)" = two ]
'

echo "== Upstream migrations run on Fedora unless they are Arch-only =="
t "migration rule: Arch-only and deferring migrations are skipped, others (hardware checks too) run, the .conf wins" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  mkdir "$tmp/m" "$tmp/state"
  printf "echo a\nsudo pacman -S foo\n" >"$tmp/m/100.sh"
  printf "echo b\nomarchy-theme-refresh\n" >"$tmp/m/200.sh"
  printf "echo c\n[[ -f /etc/x ]] || exit 75\n" >"$tmp/m/300.sh"
  printf "echo d\nomarchy-hw-pci 1:2 || exit 0\n" >"$tmp/m/400.sh"
  printf "echo e\nomarchy-pkg-add jq\n" >"$tmp/m/500.sh"
  printf "500.sh run  # mapped on Fedora\n200.sh skip # test\n" >"$tmp/conf"
  OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF="$tmp/conf"
  . fedora/scripts/lib/upstream-migrations.sh
  touch "$tmp/state/100.sh.keep"
  n="$(omarchy_fedora_mark_skipped_upstream_migrations "$tmp/m" "$tmp/state")"
  [ "$n" = 3 ]
  for f in 100 200 300; do test -e "$tmp/state/$f.sh"; done
  test ! -e "$tmp/state/400.sh" && test ! -e "$tmp/state/500.sh"
  [ "$(omarchy_fedora_mark_skipped_upstream_migrations "$tmp/m" "$tmp/state")" = 0 ]
'
# The rule above is a text search; this executes every "run" migration in a
# sandbox (temporary HOME, no session, stubbed sudo/systemctl/dnf) and fails if
# one reaches pacman, the AUR helpers, mkinitcpio or Limine.
t "no upstream migration Fedora runs reaches an Arch tool (sandboxed run)" bash fedora/tests/upstream-migrations-runtime.sh
# ...and the sandbox does catch one that does.
t "the migration sandbox catches a migration that calls pacman" bash -c '
  d=$(mktemp -d); trap "rm -rf $d" EXIT
  printf "echo test\nif ! pacman -Q foo; then sudo pacman -S --noconfirm foo; fi\n" > "$d/1.sh"
  out=$(bash fedora/tests/upstream-migrations-runtime.sh "$d/1.sh") && exit 1
  grep -q "ARCH pacman -Q foo" <<<"$out" && grep -q "ARCH sudo pacman -S --noconfirm foo" <<<"$out"
'
t "migration report flags package-only skips for review; hardware checks run" bash -c '
  d=$(mktemp -d); trap "rm -rf $d" EXIT; mkdir "$d/migrations" "$d/bin"
  printf "echo Pkg\nomarchy-pkg-add qrencode\n" > "$d/migrations/1.sh"
  printf "echo Hw\nomarchy-hw-asus && touch x\n" > "$d/migrations/2.sh"
  printf "echo Arch\nomarchy-pkg-add foo\nsudo pacman -S foo\n" > "$d/migrations/3.sh"
  printf "echo Plain\ntouch x\n" > "$d/migrations/4.sh"
  out=$(OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF=/dev/null bash fedora/scripts/lib/upstream-migrations.sh report "$d"/migrations/*.sh)
  [ "$(awk "{print \$1}" <<<"$out" | paste -sd" ")" = "review run skip run" ] || { echo "$out"; exit 1; }
  . fedora/scripts/lib/upstream-migrations.sh
  [ "$(omarchy_fedora_upstream_migration_decision "$d/migrations/1.sh")" = skip ]
'
t "migration rule follows called commands and sourced migrations one level" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  mkdir "$tmp/migrations" "$tmp/bin"
  printf "#!/bin/bash\nsudo pacman -S --needed rtkit\n" >"$tmp/bin/omarchy-fixer"
  printf "#!/bin/bash\n# pacman only in a comment\necho hi\n" >"$tmp/bin/omarchy-fine"
  printf "#!/bin/bash\nwait_for_pacman_transaction\n" >"$tmp/bin/omarchy-migrate"
  printf "echo a\nomarchy-fixer\n" >"$tmp/migrations/1.sh"
  printf "echo b\nomarchy-fine\nomarchy-migrate\n" >"$tmp/migrations/2.sh"
  printf "echo c\nomarchy-pkg-add x\n" >"$tmp/migrations/3.sh"
  printf "echo d\nsource \"\$OMARCHY_PATH/migrations/3.sh\"\n" >"$tmp/migrations/4.sh"
  OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF=/dev/null
  . fedora/scripts/lib/upstream-migrations.sh
  [ "$(omarchy_fedora_upstream_migration_decision "$tmp/migrations/1.sh")" = skip ]
  [ "$(omarchy_fedora_upstream_migration_decision "$tmp/migrations/2.sh")" = run ]
  [ "$(omarchy_fedora_upstream_migration_decision "$tmp/migrations/4.sh")" = skip ]
'
t "catch-up reruns, once, the runnable migrations that arrived after the install" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  mkdir "$tmp/m" "$tmp/state"
  printf "echo old\n" >"$tmp/m/1000.sh"          # in the tree at install time
  printf "echo new\n" >"$tmp/m/3000.sh"          # arrived later: rerun
  printf "echo arch\npacman -S x\n" >"$tmp/m/3001.sh"   # arrived later but Arch-only
  printf "echo pending\n" >"$tmp/m/3002.sh"      # not marked: omarchy-migrate runs it anyway
  touch "$tmp/state/1000.sh" "$tmp/state/3000.sh" "$tmp/state/3001.sh"
  export OMARCHY_FEDORA_CATCHUP_MARKER="$tmp/marker" OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF=/dev/null
  . fedora/scripts/lib/upstream-migrations.sh
  omarchy_fedora_install_time() { echo 2000; }
  omarchy_fedora_migration_arrivals() { for f in "$1"/*.sh; do echo "$(basename "$f") $(basename "$f" .sh)"; done; }
  [ "$(omarchy_fedora_upstream_migrations_catch_up "$tmp/m" "$tmp/state")" = 1 ]
  test -e "$tmp/state/1000.sh"; test ! -e "$tmp/state/3000.sh"; test -e "$tmp/state/3001.sh"
  test -e "$tmp/marker"
  touch "$tmp/state/3000.sh"
  [ "$(omarchy_fedora_upstream_migrations_catch_up "$tmp/m" "$tmp/state")" = 0 ]
  test -e "$tmp/state/3000.sh"
'
t "catch-up without a known install time records nothing, so it can run later" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  mkdir "$tmp/m" "$tmp/state"; printf "echo new\n" >"$tmp/m/3000.sh"; touch "$tmp/state/3000.sh"
  export OMARCHY_FEDORA_CATCHUP_MARKER="$tmp/marker" OMARCHY_FEDORA_UPSTREAM_MIGRATIONS_CONF=/dev/null
  . fedora/scripts/lib/upstream-migrations.sh
  stat() { echo 0; }      # a filesystem without birth times
  rc=0; n="$(omarchy_fedora_upstream_migrations_catch_up "$tmp/m" "$tmp/state")" || rc=$?
  [ "$rc" = 2 ] && [ "$n" = 0 ]; test ! -e "$tmp/marker"; test -e "$tmp/state/3000.sh"
  omarchy_fedora_migration_arrivals() { echo "3000.sh 3000"; }
  OMARCHY_FEDORA_INSTALL_TIME=2000
  [ "$(omarchy_fedora_upstream_migrations_catch_up "$tmp/m" "$tmp/state")" = 1 ]
  test -e "$tmp/marker"; test ! -e "$tmp/state/3000.sh"
  [ "$(OMARCHY_FEDORA_INSTALL_TIME=1970-01-01T00:33:20Z omarchy_fedora_install_time x)" = 2000 ]
'
t "a migration written before the install but synced after it is caught up (git arrival)" bash -c '
  set -e
  tmp="$(mktemp -d)"; trap "rm -rf \"$tmp\"" EXIT
  export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
  mkdir -p "$tmp/fedora/scripts/lib" "$tmp/fedora/mappings" "$tmp/upstream/migrations"
  cp fedora/scripts/lib/upstream-migrations.sh "$tmp/fedora/scripts/lib/"
  : >"$tmp/fedora/mappings/upstream-migrations.conf"
  git -C "$tmp" init -q -b main
  printf "echo old\n" >"$tmp/upstream/migrations/1790000000.sh"
  git -C "$tmp" add -A; GIT_COMMITTER_DATE="1790000500 +0000" git -C "$tmp" commit -qm install-era
  # written before the install (at ...2000), but synced in after it
  printf "echo late\n" >"$tmp/upstream/migrations/1790001900.sh"
  git -C "$tmp" add -A; GIT_COMMITTER_DATE="1790003000 +0000" git -C "$tmp" commit -qm sync
  mkdir "$tmp/state"; touch "$tmp/state/1790000000.sh" "$tmp/state/1790001900.sh"
  export OMARCHY_FEDORA_CATCHUP_MARKER="$tmp/marker"
  . "$tmp/fedora/scripts/lib/upstream-migrations.sh"
  [ "$(omarchy_fedora_migration_arrivals "$tmp/upstream/migrations" | awk "\$1==\"1790001900.sh\"{print \$2}")" = 1790003000 ]
  [ "$(omarchy_fedora_catch_up_candidates "$tmp/upstream/migrations" "$tmp/state" 1790002000)" = 1790001900.sh ]
'
t "migration arrivals come from the subtree sync merges" bash -c '
  . fedora/scripts/lib/upstream-migrations.sh
  grep -q "log --first-parent -m --diff-filter=A" fedora/scripts/lib/upstream-migrations.sh
  n=$(omarchy_fedora_migration_arrivals upstream/migrations | wc -l)
  [ "$n" -ge "$(ls upstream/migrations/*.sh | wc -l)" ]
'
t "update-system-pkgs.sh runs the catch-up before marking skipped migrations" python3 -c "
src = open('fedora/scripts/update-system-pkgs.sh').read()
assert src.index('omarchy_fedora_upstream_migrations_catch_up') < src.index('omarchy_fedora_mark_skipped_upstream_migrations \"')
"
t "every upstream-migrations.conf entry names an upstream migration (in either tree)" python3 -c "
import os
for line in open('fedora/mappings/upstream-migrations.conf'):
    line = line.split('#')[0].split()
    if not line:
        continue
    assert len(line) == 2 and line[1] in ('run', 'skip'), line
    assert any(os.path.exists(t + '/migrations/' + line[0]) for t in ('upstream', 'upstream-stable')), line[0]
"
t "first install marks every upstream migration done; later runs mark only the skipped ones" python3 -c "
src = open('fedora/scripts/install.sh').read()
fn = src[src.index('configure_user() {'):]
fn = fn[:fn.index('\n}\n')]
blk = fn[fn.index('local mig_dir='):]
assert 'UPDATE_MODE\" = 1' in blk and '-d \"\$mig_dir\"' in blk, 'mark all only on a first install'
assert 'omarchy_fedora_mark_skipped_upstream_migrations' in blk
"
t "omarchy update no longer runs mise itself (upstream's omarchy-update-mise does)" bash -c '
  rc=0; grep -Fq "mise up" fedora/scripts/update-system-pkgs.sh fedora/scripts/update.sh || rc=$?
  [ "$rc" = 1 ]
'

echo "== Agents install via mise (matches upstream) =="
# Upstream installs its coding-agent CLIs (opencode, codex, claude, ...) through
# mise at user setup, not as RPMs. The Fedora layer must do the same: install.sh
# runs the helper on fresh installs, a migration converges existing installs,
# and the helper drives the vendored upstream install/user/mise.sh as the user.
t "install.sh wires the mise agent setup" python3 -c "
src = open('fedora/scripts/install.sh').read()
assert 'lib/mise.sh' in src, 'must source the mise lib'
assert 'omarchy_fedora_install_mise_tools' in src, 'must call the helper'
"
t "mise lib runs the vendored upstream mise.sh as the user" python3 -c "
src = open('fedora/scripts/lib/mise.sh').read()
assert 'install/user/mise.sh' in src, 'must run the upstream agent setup'
assert 'runuser -u' in src, 'must drop to the target user when run as root'
assert 'HOME=' in src, 'agent tools are per-user home'
"
t "mise-agents migration exists and calls the helper" python3 -c "
import glob
migs = glob.glob('fedora/migrations/*-mise-agents.sh')
assert len(migs) == 1, migs
src = open(migs[0]).read()
assert 'omarchy_fedora_install_mise_tools' in src, 'must call the helper'
"

echo "== Elsewhen retire migration covers all users as themselves =="
# The migration runs as root (via sudo) and previously trusted XDG_RUNTIME_DIR
# from the environment. When that was root's /run/user/0 (no session), the shell
# ping went to the wrong socket and the migration wrongly reported no running
# shell. It must derive the runtime dir from the target user's uid.
t "retire migration targets all human users" python3 -c "
src = open('fedora/migrations/1792015000-elsewhen-retire.sh').read()
assert 'omarchy_fedora_human_users' in src, 'must cover everyone with an account (lib/users.sh)'
assert 'runuser -u' in src, 'must edit user files as the user'
"

echo "== Bundled application icons reach the hicolor theme =="
# Upstream's omarchy-settings package installs applications/icons/* into
# /usr/share/icons/hicolor/{48x48,256x256,scalable}/apps under safe_icon_name()
# names, which is exactly what the shipped launchers' Icon= keys reference. The
# port copies the tree and the launchers, so missing the packaging step left
# every bundled web app (X, YouTube, Discord, ...) on the generic gear icon.
t "install.sh installs bundled app icons" python3 -c "
lib = open('fedora/scripts/lib/app-icons.sh').read()
assert 'omarchy_fedora_install_app_icons()' in lib, 'must define the icon step'
assert '256x256/apps' in lib and '48x48/apps' in lib, 'must use the hicolor sizes upstream uses'
assert 'mktemp -d' in lib, 'must stage, so a partial render never lands in the theme'
src = open('fedora/scripts/install.sh').read()
assert 'lib/app-icons.sh' in src, 'install.sh must source the lib'
assert '\n  omarchy_fedora_install_app_icons\n' in src, 'install.sh must call it from main'
"
t "bundled icons cover the launchers' Icon= keys" python3 -c "
import glob, os, re
def safe(name):
    name = re.sub(r'[^A-Za-z0-9]+', '-', name.lower()).strip('-')
    return name
icons = {safe(os.path.splitext(os.path.basename(p))[0])
         for p in glob.glob('upstream/applications/icons/*')}
# Launchers may also use themed icons: an icon set under upstream/icons/<set>/
# is drawn into the user's icon theme at runtime (omarchy-theme-set-icons), so a
# template there covers the name too. Older trees kept them in
# default/themed/icons/<name>.svg.tpl; accept both while upstream moves.
def icon_name(path):
    base = os.path.basename(path)
    for ext in ('.svg.tpl', '.svg', '.png'):
        if base.endswith(ext):
            return base[:-len(ext)]
    return os.path.splitext(base)[0]
themed = {icon_name(p) for p in glob.glob('upstream/default/themed/icons/*.svg.tpl')}
themed |= {icon_name(p) for p in glob.glob('upstream/icons/*/*.svg.tpl')}
# foot and mpv are real programs whose icons come from their own packages.
# text-editor is a themed icon name (Adwaita/Yaru legacy), used by
# omarchy-launch-editor.desktop, not an Omarchy asset.
system = {'foot', 'mpv', 'text-editor'}
wanted = set()
for d in glob.glob('upstream/applications/*.desktop'):
    m = re.search(r'^Icon=(.+)\$', open(d).read(), re.M)
    if m:
        wanted.add(m.group(1).strip())
missing = wanted - system - icons - themed
assert not missing, 'launchers reference icons the tree never installs: %s' % sorted(missing)
"

echo
echo "== Result: $PASS passed, $FAIL failed =="
[ "$FAIL" -eq 0 ] || exit 1
