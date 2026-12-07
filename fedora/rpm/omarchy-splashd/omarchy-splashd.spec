# Omarchy Quattro - omarchy-splashd (native DRM/KMS boot splash daemon)
# Upstream: https://github.com/omacom/omarchy-splashd (C, MIT)
#
# Upstream cbc96b066 replaced Plymouth on Arch with this daemon: it draws the
# themed boot screen, the wordmark and the LUKS unlock prompt straight into dumb
# DRM framebuffers with FreeType, libinput and xkbcommon, and runs from the
# initramfs at /usr/lib/omarchy-splash/omarchy-splashd.
#
# The port's initramfs is dracut's, which has no equivalent of upstream's
# mkinitcpio hook, so Plymouth still draws the splash here. The daemon is
# packaged (and part of the default set, as upstream ships it) but not wired
# into the initramfs yet; the path matches upstream's LIBDIR so a future dracut
# module can call it where the upstream scripts do.
%global debug_package %{nil}

Name:           omarchy-splashd
Version:        0.1.2
Release:        1%{?dist}
Summary:        Native DRM/KMS boot splash and LUKS unlock daemon for Omarchy

License:        MIT
URL:            https://github.com/omacom/omarchy-splashd
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/%{name}-%{version}.tar.gz

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pkgconf-pkg-config
BuildRequires:  libdrm-devel
BuildRequires:  freetype-devel
BuildRequires:  libinput-devel
BuildRequires:  libxkbcommon-devel
BuildRequires:  systemd-devel

%description
omarchy-splashd renders Omarchy's boot splash and its LUKS unlock prompt
directly into DRM/KMS framebuffers, with FreeType for the text, libinput and
xkbcommon for the keyboard and pointer, and no need for a compositor or Qt in
the initramfs.

%prep
%autosetup -n %{name}-%{version}

%build
%make_build

%install
# Upstream installs into /usr/lib/omarchy-splash (its LIBDIR) and its
# initramfs scripts call that literal path, so do not use %{_libdir} here.
install -Dm755 %{name} %{buildroot}%{_prefix}/lib/omarchy-splash/%{name}

%files
%license LICENSE
%{_prefix}/lib/omarchy-splash/omarchy-splashd

%changelog
* Mon Dec 07 2026 whelanh <brickhousedevelopers@gmail.com> - 0.1.2-1
- Initial Fedora package (v0.1.2): Omarchy's native DRM/KMS splash daemon,
  shipped by default upstream (cbc96b066). Not wired into the port's dracut
  initramfs yet; Plymouth still draws the splash.
