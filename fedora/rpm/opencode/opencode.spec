# Omarchy Quattro - opencode (the open source AI coding agent, CLI)
# Upstream: https://github.com/anomalyco/opencode (MIT; Bun standalone binary)
#
# Upstream moved the coding agents from mise tools to packages (migration
# 1795441383, omarchy-install-ai-cli --package opencode -> opencode). This
# mirrors the CLI half of omacom/omarchy-pkgs pkgbuilds/opencode; Arch splits
# out opencode-desktop only because Arch's own desktop package pins the CLI,
# and Omarchy installs only the CLI. The baseline build runs on x86_64 CPUs
# without AVX2. The version follows that PKGBUILD's pkgver= (manifest.yaml
# omarchy_pkg).
%global debug_package %{nil}
# A Bun executable with its JavaScript appended: stripping breaks it.
%global __strip /bin/true

Name:           opencode
Version:        2.7.0
Release:        1%{?dist}
Summary:        The open source AI coding agent

License:        MIT
URL:            https://github.com/anomalyco/opencode
Source0:        %{url}/releases/download/v%{version}/opencode-linux-x64-baseline.tar.gz#/%{name}-%{version}-x86_64.tar.gz
Source1:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/opencode/LICENSE#/%{name}-LICENSE

# Upstream also publishes arm64; the COPR builds x86_64 only.
ExclusiveArch:  x86_64

# opencode downloads its own ripgrep when none is on PATH.
Requires:       ripgrep
Suggests:       wl-clipboard

%description
opencode is an open source AI coding agent for the terminal. The package turns
off opencode's own update check and auto-upgrade: dnf updates it.

%prep
%setup -q -c -n %{name}-%{version}

%install
install -Dm755 opencode %{buildroot}%{_prefix}/lib/opencode/opencode

# dnf updates this install, so opencode's own update check and auto-upgrade
# would only nag or fail. Same wrapper as upstream's.
install -d %{buildroot}%{_bindir}
cat >%{buildroot}%{_bindir}/opencode <<'WRAPPER'
#!/bin/sh
export OPENCODE_DISABLE_AUTOUPDATE=1
exec /usr/lib/opencode/opencode "$@"
WRAPPER
chmod 755 %{buildroot}%{_bindir}/opencode

install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/licenses/%{name}/LICENSE

%files
%license %{_datadir}/licenses/%{name}/LICENSE
%{_bindir}/opencode
%{_prefix}/lib/opencode

%changelog
* Tue Dec 29 2026 whelanh <brickhousedevelopers@gmail.com> - 2.7.0-1
- Automatic update to upstream v2.7.0

* Tue Dec 22 2026 whelanh <brickhousedevelopers@gmail.com> - 2.6.7-1
- Automatic update to upstream v2.6.7

* Sun Dec 20 2026 whelanh <brickhousedevelopers@gmail.com> - 2.6.6-1
- Automatic update to upstream v2.6.6

* Sat Dec 19 2026 whelanh <brickhousedevelopers@gmail.com> - 2.6.4-1
- Automatic update to upstream v2.6.4

* Fri Dec 18 2026 whelanh <brickhousedevelopers@gmail.com> - 2.6.3-1
- Automatic update to upstream v2.6.3

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 2.6.0-1
- Automatic update to upstream v2.6.0

* Sun Dec 13 2026 whelanh <brickhousedevelopers@gmail.com> - 2.5.1-1
- Initial Fedora package: repack of upstream's baseline CLI build, as
  omacom/omarchy-pkgs does
