# Omarchy Quattro - omarchy-tiny-status (Tiny's Wayland status bar)
# Upstream: https://github.com/omacom/omarchy-tiny-status (C, MIT)
#
# Upstream b05efe039 adds it to Tiny (Hyprland alone): one layer-shell surface
# per monitor with the logo and workspaces on the left, the time in the middle
# and the battery on the right. One C file built with make against Wayland,
# pixman and FreeType; omacom/omarchy-pkgs is the reference for the build.
#
# It draws with FreeType from
# /usr/share/fonts/TTF/JetBrainsMonoNerdFont-Regular.ttf (the text) and
# /usr/share/fonts/omarchy/omarchy.ttf (the logo), Arch's ttf-jetbrains-mono-nerd
# and omarchy font paths. Fedora has no Nerd Font package: install.sh's
# install_omarchy_fonts links the first path to the Nerd Fonts release and
# installs the icon font at the second, so no source patch is needed here.
%global debug_package %{nil}

Name:           omarchy-tiny-status
Version:        0.1.2
Release:        1%{?dist}
Summary:        Tiny's lean Wayland status bar

License:        MIT
URL:            https://github.com/omacom/omarchy-tiny-status
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/%{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pkgconf-pkg-config
BuildRequires:  wayland-devel
BuildRequires:  wayland-protocols-devel
BuildRequires:  pixman-devel
BuildRequires:  freetype-devel

%description
A status bar that costs next to nothing, for Omarchy's Tiny session where
Hyprland runs without the shell: the logo and workspaces on the left, the time
in the middle and the battery percentage on the right, in the current theme's
colours. Clicking a workspace focuses it; the logo opens the default terminal.

%prep
%autosetup -n %{name}-%{version}

%build
%make_build

%install
%make_install PREFIX=%{_prefix}

%files
%license LICENSE
%{_bindir}/omarchy-tiny-status

%changelog
* Fri Dec 04 2026 whelanh <brickhousedevelopers@gmail.com> - 0.1.2-1
- Initial Fedora package (v0.1.2): Tiny's Wayland status bar, installed by
  default from omarchy-base.packages (upstream b05efe039)
