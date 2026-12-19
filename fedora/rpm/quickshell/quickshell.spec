# Omarchy Quattro - quickshell (the toolkit Omarchy's shell, bar and dock run on)
# Upstream: https://git.outfoxxed.me/quickshell/quickshell, mirrored at
# https://github.com/quickshell-mirror/quickshell (LGPL-3.0-or-later).
#
# Packaged here because the only COPR build of a release new enough for
# Omarchy's shell (nett00n/hyprland) lagged Fedora's Qt by weeks: it links
# Qt's private API (Qt_6.N_PRIVATE), so it blocks every Qt minor update until
# it is rebuilt. Fedora's own quickshell is an old 0.2.1 snapshot that rejects
# the shell's `//@ pragma OmarchyLoadPatch` line. Building it ourselves lets
# the port move to a new Qt the day Fedora ships it.
#
# Modelled on nett00n's spec (copr nett00n/hyprland, quickshell 0.3.2-3). Its
# cpptrace-devel BuildRequires comes from that COPR, which the build chroot
# already has registered.
%global upstream_tag v%{version}

Name:           quickshell
Version:        0.3.2
Release:        4%{?dist}
Summary:        Flexible QtQuick based desktop shell toolkit

License:        LGPL-3.0-or-later
URL:            https://github.com/quickshell-mirror/quickshell
Source0:        %{url}/archive/refs/tags/%{upstream_tag}.tar.gz#/%{name}-%{version}.tar.gz

BuildRequires:  cli11-devel
BuildRequires:  cmake
BuildRequires:  cpptrace-devel
BuildRequires:  gcc-c++
BuildRequires:  glib2-devel
BuildRequires:  glslang-devel
BuildRequires:  libdrm-devel
BuildRequires:  libzstd-devel
BuildRequires:  mesa-libgbm-devel
BuildRequires:  ninja-build
BuildRequires:  pam-devel
BuildRequires:  pipewire-devel
BuildRequires:  pkgconfig(jemalloc)
BuildRequires:  polkit-devel
BuildRequires:  qt6-qtbase-devel
BuildRequires:  qt6-qtbase-private-devel
BuildRequires:  qt6-qtdeclarative-devel
BuildRequires:  qt6-qtshadertools-devel
BuildRequires:  wayland-protocols-devel

%description
Quickshell is a toolkit for building status bars, widgets, lockscreens, and
other desktop components using QtQuick. It can be used alongside a Wayland
compositor or window manager to build a complete desktop environment.

Omarchy's shell, bar and dock are Quickshell configurations.

%package devel
Summary:        Development files for Quickshell
Requires:       %{name} = %{version}-%{release}

%description devel
Development files for quickshell.

%prep
%autosetup -p1 -n quickshell-%{version}

%build
%cmake -GNinja -DCRASH_REPORTER=OFF
%cmake_build

%install
%cmake_install

%files
%doc README.md
%license LICENSE
%{_bindir}/qs
%{_bindir}/quickshell
%{_datadir}/applications/org.quickshell.desktop
%{_datadir}/icons/hicolor/scalable/apps/org.quickshell.svg

%files devel

%changelog
* Sat Dec 19 2026 whelanh <brickhousedevelopers@gmail.com> - 0.3.2-4
- Initial package: build quickshell against Fedora's current Qt instead of
  waiting for nett00n/hyprland. Release 4 outranks nett00n's 0.3.2-3.
