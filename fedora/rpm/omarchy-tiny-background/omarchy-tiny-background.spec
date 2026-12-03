# Omarchy Quattro - omarchy-tiny-background (Tiny's lean Wayland background)
# Upstream: https://github.com/omacom/omarchy-tiny-background (C, MIT)
#
# Upstream 2847263b5 added Tiny, a lean Hyprland session, and this background
# with it: one colour over every output and one PAM image in the middle, as a
# plain Wayland client with no toolkit. Upstream ships it as a package so Tiny
# works offline; omacom/omarchy-pkgs is the reference for the build (make, one
# C file, wayland-scanner over the layer-shell/viewporter/xdg-shell XML).
%global debug_package %{nil}

Name:           omarchy-tiny-background
Version:        0.1.0
Release:        1%{?dist}
Summary:        Tiny's lean Wayland background

License:        MIT
URL:            https://github.com/omacom/omarchy-tiny-background
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/%{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pkgconf-pkg-config
BuildRequires:  wayland-devel
BuildRequires:  wayland-protocols-devel

%description
A Wayland background that costs next to nothing: it fills every output with one
colour and puts one image in the middle, for Omarchy's Tiny session where
Hyprland runs alone. It is a plain Wayland client: a layer-shell surface filled
from a single stretched pixel, and a subsurface with the image. The image is an
8-bit PAM file, shown at half its pixel size so it stays sharp on 2x displays.

%prep
%autosetup -n %{name}-%{version}

%build
%make_build

%install
%make_install PREFIX=%{_prefix}

%files
%license LICENSE
%{_bindir}/omarchy-tiny-background

%changelog
* Thu Dec 03 2026 whelanh <brickhousedevelopers@gmail.com> - 0.1.0-1
- Initial Fedora package (v0.1.0): Tiny's Wayland background, installed by
  default from omarchy-base.packages (upstream 2847263b5)
