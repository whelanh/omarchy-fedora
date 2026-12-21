# Omarchy Quattro - cliamp (terminal music player)
# Upstream: https://github.com/bjarneo/cliamp (Go, CGO audio deps)
%global debug_package %{nil}
# Repack of the upstream release binary (cliamp-linux-amd64), mirroring the
# Arch PKGBUILD's package layout. No Go toolchain needed.
Name:           cliamp
Version:        3.1.0
Release:        1%{?dist}
Summary:        A retro terminal music player inspired by Winamp 2.x

License:        MIT
URL:            https://github.com/bjarneo/cliamp
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz
Source1:        %{url}/releases/download/v%{version}/cliamp-linux-amd64

BuildArch:      x86_64

Requires:       alsa-lib
# Either FFmpeg build provides the binary: RPM Fusion's full ffmpeg Conflicts
# with Fedora's ffmpeg-free, so require the file, not one of the packages.
Requires:       /usr/bin/ffmpeg
Requires:       yt-dlp

%description
Cliamp is a Curses-based command-line music player inspired by Winamp 2.x. It
plays local audio and streams, with ffmpeg/yt-dlp handling remote sources.

%prep
%autosetup -n %{name}-%{version}

%install
install -Dm755 %{SOURCE1} %{buildroot}%{_bindir}/cliamp
install -Dm644 cliamp.desktop %{buildroot}%{_datadir}/applications/cliamp.desktop
install -Dm644 Cliamp.png %{buildroot}%{_datadir}/icons/hicolor/512x512/apps/cliamp.png
install -Dm644 Cliamp.png %{buildroot}%{_datadir}/pixmaps/cliamp.png
install -Dm644 LICENSE %{buildroot}%{_datadir}/licenses/%{name}/LICENSE

%files
%license LICENSE
%{_bindir}/cliamp
%{_datadir}/applications/cliamp.desktop
%{_datadir}/icons/hicolor/512x512/apps/cliamp.png
%{_datadir}/pixmaps/cliamp.png

%changelog
* Mon Dec 21 2026 whelanh <brickhousedevelopers@gmail.com> - 3.1.0-1
- Automatic update to upstream v3.1.0

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 3.0.2-1
- Automatic update to upstream v3.0.2

* Tue Dec 15 2026 whelanh <brickhousedevelopers@gmail.com> - 3.0.1-1
- Automatic update to upstream v3.0.1

* Wed Dec 2 2026 whelanh <brickhousedevelopers@gmail.com> - 2.5.0-1
- Automatic update to upstream v2.5.0

* Sun Nov 15 2026 whelanh <brickhousedevelopers@gmail.com> - 2.4.1-2
- Require /usr/bin/ffmpeg instead of the ffmpeg-free package: RPM Fusion's
  full ffmpeg provides the file and Conflicts with ffmpeg-free, so the hard
  package dependency made cliamp uninstallable on machines that have it

* Thu Nov 12 2026 whelanh <brickhousedevelopers@gmail.com> - 2.4.1-1
- Automatic update to upstream v2.4.1

* Thu Nov 5 2026 whelanh <brickhousedevelopers@gmail.com> - 2.4.0-1
- Automatic update to upstream v2.4.0

* Fri Oct 2 2026 whelanh <brickhousedevelopers@gmail.com> - 2.3.0-1
- Automatic update to upstream v2.3.0

* Fri Sep 25 2026 whelanh <brickhousedevelopers@gmail.com> - 2.2.0-1
- Automatic update to upstream v2.2.0

* Wed Sep 02 2026 whelanh <brickhousedevelopers@gmail.com> - 2.0.1-1
- Update to upstream v2.0.1 (prebuilt cliamp-linux-amd64 repack

* Tue Sep 01 2026 whelanh <brickhousedevelopers@gmail.com> - 2.0.0-2
- Use ffmpeg-free (Fedora official) and drop stale CGO deps (flac/libvorbis/libogg not linked)

* Tue Sep 01 2026 whelanh <brickhousedevelopers@gmail.com> - 2.0.0-1
- Update to upstream v2.0.0 (prebuilt cliamp-linux-amd64 repack)

* Mon Aug 31 2026 whelanh <brickhousedevelopers@gmail.com> - 1.63.2-1
- Repack of upstream release binary (v1.63.2), mirroring the Arch PKGBUILD
