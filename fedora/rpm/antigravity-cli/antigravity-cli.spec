# Omarchy Quattro - antigravity-cli (Google Antigravity CLI, agy)
# Upstream: https://github.com/google-antigravity/antigravity-cli (proprietary)
#
# Upstream moved the coding agents from mise tools to packages (migration
# 1795441383, omarchy-install-ai-cli --package agy -> antigravity-cli). This
# mirrors omacom/omarchy-pkgs pkgbuilds/antigravity-cli. The archive holds one
# binary, named antigravity; it is installed as agy only, since
# /usr/bin/antigravity belongs to the Antigravity desktop app. The version
# follows that PKGBUILD's pkgver= (manifest.yaml omarchy_pkg).
#
# agy has no switch for its background self-update. It skips the update when
# the directory holding the binary is not writable, as /usr/bin is not, so dnf
# stays the only thing that replaces it.
%global debug_package %{nil}
%global __strip /bin/true

Name:           antigravity-cli
Version:        1.6.7
Release:        1%{?dist}
Summary:        Google Antigravity CLI (agy), a terminal coding agent

License:        LicenseRef-proprietary
URL:            https://github.com/google-antigravity/antigravity-cli
Source0:        %{url}/releases/download/%{version}/agy_cli_linux_x64.tar.gz#/%{name}-%{version}-x86_64.tar.gz
# https://antigravity.google/terms, which the README names as the CLI's terms.
Source1:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/antigravity-cli/TERMS#/%{name}-TERMS

# Upstream also publishes arm64; the COPR builds x86_64 only.
ExclusiveArch:  x86_64

%description
agy is the Google Antigravity CLI, a terminal coding agent. dnf updates it.

%prep
%setup -q -c -n %{name}-%{version}

%install
install -Dm755 antigravity %{buildroot}%{_bindir}/agy
install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/licenses/%{name}/LICENSE

%files
%license %{_datadir}/licenses/%{name}/LICENSE
%{_bindir}/agy

%changelog
* Thu Dec 31 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.7-1
- Automatic update to upstream v1.6.7

* Wed Dec 30 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.6-1
- Automatic update to upstream v1.6.6

* Tue Dec 29 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.5-1
- Automatic update to upstream v1.6.5

* Thu Dec 24 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.4-1
- Automatic update to upstream v1.6.4

* Wed Dec 23 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.3-1
- Automatic update to upstream v1.6.3

* Tue Dec 22 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.2-1
- Automatic update to upstream v1.6.2

* Sat Dec 19 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.1-1
- Automatic update to upstream v1.6.1

* Fri Dec 18 2026 whelanh <brickhousedevelopers@gmail.com> - 1.6.0-1
- Automatic update to upstream v1.6.0

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 1.5.32-1
- Automatic update to upstream v1.5.32

* Tue Dec 15 2026 whelanh <brickhousedevelopers@gmail.com> - 1.5.31-1
- Automatic update to upstream v1.5.31

* Sun Dec 13 2026 whelanh <brickhousedevelopers@gmail.com> - 1.5.30-1
- Initial Fedora package: repack of upstream's release binary, as
  omacom/omarchy-pkgs does
