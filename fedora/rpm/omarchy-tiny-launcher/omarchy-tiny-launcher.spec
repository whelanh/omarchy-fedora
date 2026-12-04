# Omarchy Quattro - omarchy-tiny-launcher (Tiny's Wayland launcher)
# Upstream: https://github.com/omacom/omarchy-tiny-launcher (C, MIT)
#
# Upstream 39809aa71 adds it to Tiny (Hyprland alone): Super+Space opens a
# one-line layer-shell bar that completes desktop entries and omarchy commands.
# One C file built with make against Wayland, pixman, FreeType and xkbcommon;
# omacom/omarchy-pkgs is the reference for the build.
#
# It draws with FreeType from
# /usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf, Arch's
# ttf-jetbrains-mono-nerd path. Fedora has no such package: install.sh's
# install_omarchy_fonts links that path to the Nerd Fonts release it installs,
# so no source patch is needed here.
%global debug_package %{nil}

Name:           omarchy-tiny-launcher
Version:        0.1.2
Release:        1%{?dist}
Summary:        Tiny's lean Wayland app and command launcher

License:        MIT
URL:            https://github.com/omacom/omarchy-tiny-launcher
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/%{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pkgconf-pkg-config
BuildRequires:  wayland-devel
BuildRequires:  wayland-protocols-devel
BuildRequires:  pixman-devel
BuildRequires:  freetype-devel
BuildRequires:  libxkbcommon-devel

%description
A launcher that costs next to nothing, for Omarchy's Tiny session where
Hyprland runs without the shell. Super+Space opens one empty layer-shell bar
over the status bar: it completes desktop entries and omarchy commands, starts
the chosen app or runs the command, and closes on Escape.

%prep
%autosetup -n %{name}-%{version}

%build
%make_build

%install
%make_install PREFIX=%{_prefix}

%files
%license LICENSE
%{_bindir}/omarchy-tiny-launcher

%changelog
* Fri Dec 04 2026 whelanh <brickhousedevelopers@gmail.com> - 0.1.2-1
- Initial Fedora package (v0.1.2): Tiny's Wayland launcher, installed by default
  from omarchy-base.packages (upstream 39809aa71)
