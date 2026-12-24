# Omarchy Quattro - claude-code (Claude Code, Anthropic's terminal coding agent)
# Upstream: https://code.claude.com (proprietary; Bun standalone binary)
#
# Upstream moved the coding agents from mise tools to packages (migration
# 1795441383, omarchy-install-ai-cli --package claude -> claude-code). This
# mirrors omacom/omarchy-pkgs pkgbuilds/claude-code: Anthropic signs each
# release's manifest rather than its binaries, so %%prep checks the manifest's
# OpenPGP signature and then the binary against the checksum it lists. The
# version follows that PKGBUILD's pkgver= (manifest.yaml omarchy_pkg).
%global debug_package %{nil}
# A Bun executable with its JavaScript appended: stripping breaks it.
%global __strip /bin/true

Name:           claude-code
Version:        2.1.358
Release:        1%{?dist}
Summary:        Claude Code, Anthropic's agentic coding tool for the terminal

License:        LicenseRef-proprietary
URL:            https://code.claude.com
Source0:        https://downloads.claude.ai/claude-code-releases/%{version}/linux-x64/claude#/%{name}-%{version}-x86_64
Source1:        https://downloads.claude.ai/claude-code-releases/%{version}/manifest.json#/%{name}-%{version}-manifest.json
Source2:        https://downloads.claude.ai/claude-code-releases/%{version}/manifest.json.sig#/%{name}-%{version}-manifest.json.sig
# Anthropic Claude Code Release Signing <security@anthropic.com>
Source3:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/claude-code/keys/pgp/31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE.asc#/%{name}-release-key.asc
Source4:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/claude-code/LICENSE.md#/%{name}-LICENSE.md

# Upstream also publishes linux-arm64; the COPR builds x86_64 only.
ExclusiveArch:  x86_64

BuildRequires:  gnupg2
BuildRequires:  jq

Suggests:       git
Suggests:       ripgrep

%description
Claude Code is Anthropic's agentic coding tool for the terminal. The package
turns off Claude Code's own updater: dnf updates it.

%prep
%{gpgverify} --keyring='%{SOURCE3}' --signature='%{SOURCE2}' --data='%{SOURCE1}'
expected=$(jq -er '.platforms["linux-x64"].checksum' '%{SOURCE1}')
echo "${expected}  %{SOURCE0}" | sha256sum -c -

%install
install -Dm755 %{SOURCE0} %{buildroot}%{_prefix}/lib/claude-code/claude
install -Dm644 %{SOURCE4} %{buildroot}%{_datadir}/licenses/%{name}/LICENSE.md

# dnf updates this install, so turn off every update path Claude Code has
# (DISABLE_UPDATES also refuses `claude update` and `claude install`), and skip
# the health check that looks for the native installer's ~/.local/bin/claude.
# Same wrapper as upstream's.
install -d %{buildroot}%{_bindir}
cat >%{buildroot}%{_bindir}/claude <<'WRAPPER'
#!/bin/bash
export DISABLE_UPDATES=1
export DISABLE_INSTALLATION_CHECKS=1
exec /usr/lib/claude-code/claude "$@"
WRAPPER
chmod 755 %{buildroot}%{_bindir}/claude

%files
%license %{_datadir}/licenses/%{name}/LICENSE.md
%{_bindir}/claude
%{_prefix}/lib/claude-code

%changelog
* Thu Dec 24 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.358-1
- Automatic update to upstream v2.1.358

* Wed Dec 23 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.357-1
- Automatic update to upstream v2.1.357

* Tue Dec 22 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.355-1
- Automatic update to upstream v2.1.355

* Sat Dec 19 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.353-1
- Automatic update to upstream v2.1.353

* Fri Dec 18 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.352-1
- Automatic update to upstream v2.1.352

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.351-1
- Automatic update to upstream v2.1.351

* Tue Dec 15 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.347-1
- Automatic update to upstream v2.1.347

* Sun Dec 13 2026 whelanh <brickhousedevelopers@gmail.com> - 2.1.346-1
- Initial Fedora package: repack of Anthropic's release binary, verified
  against the signed release manifest, as omacom/omarchy-pkgs does
