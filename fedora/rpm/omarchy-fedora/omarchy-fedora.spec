# The Omarchy tree and this port's Fedora layer, as one package per channel
# (docs/CHANNELS_DESIGN.md, sections 2 and 3):
#
#   omarchy-fedora-edge   upstream/ (quattro, synced nightly)
#   omarchy-fedora        upstream-stable/ (the latest release tag)
#
# Built from this repository by fedora/rpm/omarchy-fedora/make-srpm.sh (COPR:
# .copr/Makefile), which fills in the @...@ fields below: the channel, the
# version computed from git, and Recommends for the package set install.sh
# installs. Modeled on omedora's omedora.spec (github.com/AndrewGaspar/omedora).

%global channel @CHANNEL@
%global omarchy_version @OMARCHY_VERSION@
%global upstream_dir @UPSTREAM_DIR@

# Do not clamp the payload's file mtimes to SOURCE_DATE_EPOCH. Fedora rpmbuild
# takes that epoch from the newest changelog entry, and this spec has a single
# frozen one, so clamping stamps every published version with the same mtime
# and mtime-keyed caches never notice an update. Quickshell's QML disk cache
# (~/.cache/quickshell/qmlcache) is one: after an update it kept running the
# previous release's compiled Model.js for Elsewhen, breaking the panel until
# the cache was deleted. The source tarball is `git archive` output, so every
# file already carries HEAD's commit time: leaving it alone moves the mtimes
# with each commit and is still reproducible for a given commit.
%global source_date_epoch_from_changelog 0
%global clamp_mtime_to_source_date_epoch 0

# Scripts plus Go programs built without debug data worth splitting out.
%global debug_package %{nil}

%if "%{channel}" == "stable"
Name:           omarchy-fedora
%global other_name omarchy-fedora-edge
%else
Name:           omarchy-fedora-edge
%global other_name omarchy-fedora
%endif
Version:        @VERSION@
Release:        @RELEASE@%{?dist}
Summary:        Omarchy for Fedora: the Omarchy tree and its Fedora layer (%{channel} channel)
License:        MIT
URL:            https://github.com/whelanh/omarchy-fedora
Source0:        omarchy-fedora-src.tar.gz
# The Go modules upstream/cmd needs (make-srpm.sh), since the build is offline.
Source1:        omarchy-fedora-go-vendor.tar.gz
# Not noarch: upstream/cmd holds Go programs (omarchy-theme-core).
ExclusiveArch:  x86_64

BuildRequires:  bash
BuildRequires:  python3
BuildRequires:  golang

Requires:       bash
Requires:       python3
Requires:       python3-pyyaml
Provides:       omarchy = %{version}-%{release}
Provides:       omarchy-fedora-payload = %{version}-%{release}
Conflicts:      %{other_name}

# The package set install.sh installs (fedora/packages/*.txt and the default
# first-party apps). Weak on purpose: a package missing on one Fedora release
# must not make the payload uninstallable.
@RECOMMENDS@

# The tree's scripts are run by Omarchy, not linked against: no automatic
# dependencies from them, and no shebang or bytecode rewriting of upstream's
# files.
%global __requires_exclude_from ^(%{_datadir}/omarchy|%{_datadir}/omarchy-fedora|/etc/skel)/
%global __provides_exclude_from ^(%{_datadir}/omarchy|%{_datadir}/omarchy-fedora|/etc/skel)/
%global __brp_mangle_shebangs %{nil}
%global __brp_python_bytecompile %{nil}

%description
Omarchy (omacom/omarchy) for Fedora, %{channel} channel: upstream's tree in
/usr/share/omarchy with the Fedora overlay applied (the update steps that drive
pacman replaced by dnf ones), the omarchy commands on PATH, and the Fedora layer
in /usr/share/omarchy-fedora that omarchy update and omarchy-fedora-setup run.

%prep
%setup -q -n omarchy-fedora-src -a 1
# The licenses of the modules compiled into the programs.
mkdir go-licenses
(cd go-vendor && find . -name 'LICENSE*' -exec cp --parents -t ../go-licenses {} +)

%build

%install
OMARCHY_GO_VENDOR="$PWD/go-vendor" bash fedora/scripts/build-tree.sh \
  --destdir %{buildroot} \
  --upstream %{upstream_dir} \
  --root %{_datadir}/omarchy-fedora \
  --version %{omarchy_version}

%check
bash -n %{buildroot}%{_datadir}/omarchy/bin/omarchy
test -x %{buildroot}%{_datadir}/omarchy/bin/omarchy-update-system-pkgs
grep -q '%{_datadir}/omarchy-fedora/fedora/scripts/update-system-pkgs.sh' \
  %{buildroot}%{_datadir}/omarchy/bin/omarchy-update-system-pkgs
! grep -rqF "$PWD" %{buildroot}%{_datadir}/omarchy/bin %{buildroot}%{_datadir}/omarchy-fedora
# omarchy-fedora-setup: the packaged install.sh, which skips what this owns.
test -f %{buildroot}%{_datadir}/omarchy-fedora/packaged
grep -q '^exec bash %{_datadir}/omarchy-fedora/fedora/scripts/install.sh ' %{buildroot}%{_bindir}/omarchy-fedora-setup
bash -n %{buildroot}%{_datadir}/omarchy-fedora/fedora/scripts/install.sh

%files
%license LICENSE go-licenses
%{_datadir}/omarchy/
%{_datadir}/omarchy-fedora/
%{_bindir}/omarchy
%{_bindir}/omarchy-*
%dir /etc/skel/.local
%dir /etc/skel/.local/state
%dir /etc/skel/.local/state/omarchy
/etc/skel/.local/state/omarchy/migrations/

%changelog
* Thu Dec 10 2026 whelanh <noreply@github.com> - 0-1
- Phase 2, stage 1: the Omarchy tree and the Fedora layer as an RPM.
