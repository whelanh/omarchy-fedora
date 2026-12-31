# Omarchy Quattro - voxtype-bin (push-to-talk dictation)
# Upstream: https://voxtype.io / https://github.com/peteonrails/voxtype (MIT).
# Omarchy installs it from Setup > Dictation > Engine > Voxtype
# (upstream bin/omarchy-install-dictation-voxtype), under the name voxtype-bin.
#
# Since 2.0 upstream ships one binary, which picks the processor's instructions
# and a Vulkan GPU when it starts, and an RPM that runs on Fedora. This repacks
# that RPM whole: the binaries, on-screen display, meetings window, manual pages
# and plugin files stay as upstream lays them out, in /usr/lib/voxtype (not
# %%{_libdir}), where Omarchy and Voxtype look.
%global debug_package %{nil}
# Leave upstream's binaries as built.
%global __strip /bin/true
%global __brp_check_rpaths %{nil}
%global privlib %{_prefix}/lib/voxtype
# The GTK windows are optional, as in upstream's RPM (Recommends below).
%global __requires_exclude_from ^%{privlib}/voxtype-(osd|meetings)-gtk4$

Name:           voxtype-bin
Version:        2.0.0
Release:        1%{?dist}
Summary:        Push-to-talk voice-to-text for Linux (prebuilt binaries)

License:        MIT
URL:            https://voxtype.io
Source0:        https://github.com/peteonrails/voxtype/releases/download/v%{version}/voxtype-%{version}-1.x86_64.rpm

ExclusiveArch:  x86_64
Provides:       voxtype = %{version}-%{release}
# Upstream's own RPM has the same files.
Conflicts:      voxtype

BuildRequires:  cpio
BuildRequires:  rpm

Requires:       curl
Recommends:     wtype
Recommends:     wl-clipboard
Recommends:     pipewire-alsa
Recommends:     vulkan-loader
Recommends:     gtk4
Recommends:     gtk4-layer-shell

%description
Voxtype is push-to-talk voice-to-text for Linux, transcribed on this computer.
This package repacks upstream's x86_64 RPM. It is a dictation backend for
Omarchy (Setup > Dictation > Engine > Voxtype).

%prep
%setup -q -c -T -n %{name}-%{version}
rpm2cpio %{SOURCE0} | cpio -idm --quiet

%build

%install
cp -a etc usr %{buildroot}/
# The license goes where Fedora keeps licenses.
mv %{buildroot}%{_datadir}/doc/voxtype/{LICENSE,THIRD_PARTY.md} .
mv %{buildroot}%{_datadir}/doc/voxtype/README.md .
rmdir %{buildroot}%{_datadir}/doc/voxtype

%files
%license LICENSE THIRD_PARTY.md
%doc README.md
%dir %{_sysconfdir}/voxtype
%config(noreplace) %{_sysconfdir}/voxtype/config.toml
%{_bindir}/voxtype
%{_bindir}/voxtype-*
%{privlib}/
%{_prefix}/lib/systemd/user/voxtype.service
%{_datadir}/voxtype/
%{_datadir}/applications/voxtype*.desktop
%{_datadir}/icons/hicolor/*/apps/voxtype.*
%{_mandir}/man1/voxtype*.1*
%{_datadir}/bash-completion/completions/voxtype
%{_datadir}/zsh/site-functions/_voxtype
%{_datadir}/fish/vendor_completions.d/voxtype.fish

%changelog
* Thu Dec 31 2026 whelanh <brickhousedevelopers@gmail.com> - 2.0.0-1
- Update to upstream v2.0.0, one binary for every processor and Vulkan GPU
- Repack upstream's RPM, in /usr/lib/voxtype, with its meetings window and
  manual pages

* Mon Dec 28 2026 whelanh <brickhousedevelopers@gmail.com> - 1.4.5-1
- Automatic update to upstream v1.4.5

* Sun Dec 27 2026 whelanh <brickhousedevelopers@gmail.com> - 1.4.4-1
- Automatic update to upstream v1.4.4

* Sat Dec 26 2026 whelanh <brickhousedevelopers@gmail.com> - 1.4.1-1
- Automatic update to upstream v1.4.1

* Thu Dec 24 2026 whelanh <brickhousedevelopers@gmail.com> - 1.4.0-1
- Automatic update to upstream v1.4.0

* Sat Nov 28 2026 whelanh <brickhousedevelopers@gmail.com> - 1.3.2-1
- Automatic update to upstream v1.3.2

* Sun Nov 22 2026 whelanh <brickhousedevelopers@gmail.com> - 1.3.1-1
- Automatic update to upstream v1.3.1

* Fri Nov 20 2026 whelanh <brickhousedevelopers@gmail.com> - 1.3.0-1
- Automatic update to upstream v1.3.0

* Sun Nov 15 2026 whelanh <brickhousedevelopers@gmail.com> - 1.2.2-1
- Automatic update to upstream v1.2.2

* Thu Nov 12 2026 whelanh <brickhousedevelopers@gmail.com> - 1.2.1-1
- Automatic update to upstream v1.2.1

* Thu Oct 15 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.1-1
- Automatic update to upstream v1.1.1

* Thu Oct 08 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.0-1
- Initial Fedora package: voxtype dictation backend for Omarchy (v1.1.0)
