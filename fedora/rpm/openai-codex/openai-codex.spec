# Omarchy Quattro - openai-codex (OpenAI Codex CLI)
# Upstream: https://github.com/openai/codex (Apache-2.0; prebuilt musl package)
#
# Upstream moved the coding agents from mise tools to packages (migration
# 1795441383, omarchy-install-ai-cli --package codex -> openai-codex). This
# mirrors omacom/omarchy-pkgs pkgbuilds/openai-codex: upstream's standalone
# package unpacked into /usr/lib/openai-codex, where Codex finds its sandbox,
# ripgrep and voice runtime through codex-package.json. The version follows
# that PKGBUILD's pkgver= (manifest.yaml omarchy_pkg).
%global debug_package %{nil}
# The voice runtime checks its libraries against the hashes in runtime.json.
%global __strip /bin/true
# Codex's bundled GStreamer/GLib libraries are private to it: keep them out of
# the package's Provides and Requires.
%global __provides_exclude_from ^%{_prefix}/lib/openai-codex/.*$
%global __requires_exclude_from ^%{_prefix}/lib/openai-codex/.*$

Name:           openai-codex
Version:        0.180.0
Release:        1%{?dist}
Summary:        OpenAI's coding agent that runs in your terminal

License:        Apache-2.0
URL:            https://github.com/openai/codex
Source0:        %{url}/releases/download/rust-v%{version}/codex-package-x86_64-unknown-linux-musl.tar.gz#/%{name}-%{version}-x86_64.tar.gz
Source1:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/openai-codex/LICENSE#/%{name}-LICENSE
Source2:        https://raw.githubusercontent.com/omacom/omarchy-pkgs/c4e7fb7ccd6efb546416ca24fd7d047ef7e4e2ed/pkgbuilds/openai-codex/NOTICE#/%{name}-NOTICE

# Upstream also publishes aarch64; the COPR builds x86_64 only.
ExclusiveArch:  x86_64

Suggests:       git

# The port's earlier repack of the same CLI, retired when Omarchy moved the agents
# to mise (retired-packages.conf); every version it published was 0.x.
Obsoletes:      openai-codex-bin < 1

%description
Codex is OpenAI's coding agent that runs in your terminal. The package turns
off Codex's own update check: dnf updates it.

%prep
%setup -q -c -n %{name}-%{version}

%install
install -d %{buildroot}%{_prefix}/lib/openai-codex %{buildroot}%{_bindir}
cp -a --no-preserve=ownership -- . %{buildroot}%{_prefix}/lib/openai-codex/

# dnf updates this install, so Codex's own check for a newer release would only
# nag. A -c override applies to every subcommand. Same wrapper as upstream's.
cat >%{buildroot}%{_bindir}/codex <<'WRAPPER'
#!/bin/sh
exec /usr/lib/openai-codex/bin/codex -c check_for_update_on_startup=false "$@"
WRAPPER
chmod 755 %{buildroot}%{_bindir}/codex

install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/licenses/%{name}/LICENSE
install -Dm644 %{SOURCE2} %{buildroot}%{_datadir}/licenses/%{name}/NOTICE

%files
%license %{_datadir}/licenses/%{name}/LICENSE
%license %{_datadir}/licenses/%{name}/NOTICE
%{_bindir}/codex
%{_prefix}/lib/openai-codex

%changelog
* Wed Dec 23 2026 whelanh <brickhousedevelopers@gmail.com> - 0.180.0-1
- Automatic update to upstream v0.180.0

* Fri Dec 18 2026 whelanh <brickhousedevelopers@gmail.com> - 0.179.0-1
- Automatic update to upstream v0.179.0

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 0.178.0-1
- Automatic update to upstream v0.178.0

* Sun Dec 13 2026 whelanh <brickhousedevelopers@gmail.com> - 0.177.4-1
- Initial Fedora package: repack of upstream's standalone musl package, as
  omacom/omarchy-pkgs does
