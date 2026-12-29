# Omarchy Quattro - omarchy-dictation-models (the models omarchy-dictation uses)
# Upstream: https://github.com/omacom/omarchy-dictation (release files, Apache-2.0)
#
# 480 MB that change far less often than the program, so upstream versions them
# apart: every release carries the files, but Omarchy's PKGBUILD moves only when
# they change. manifest.yaml follows that PKGBUILD (omarchy_pkg), not the
# project's releases, so nobody downloads the same models again.
%global debug_package %{nil}
# Already compressed data: a stronger payload only slows the build and install.
%global _binary_payload w3.zstdio

Name:           omarchy-dictation-models
Version:        1.2.0
Release:        1%{?dist}
Summary:        Speech and cleanup models for Omarchy Dictation

License:        Apache-2.0
URL:            https://github.com/omacom/omarchy-dictation
Source0:        %{url}/releases/download/v%{version}/speech.gguf#/%{name}-%{version}-speech.gguf
Source1:        %{url}/releases/download/v%{version}/cleanup.bin#/%{name}-%{version}-cleanup.bin
Source2:        https://raw.githubusercontent.com/omacom/omarchy-dictation/v%{version}/LICENSE-models#/%{name}-%{version}-LICENSE

BuildArch:      noarch

%description
The two models omarchy-dictation runs: the one that writes down speech and the
one that takes out hesitations, repeats and false starts.

%prep
%setup -q -c -T
cp %{SOURCE2} LICENSE

%build

%install
install -Dm644 %{SOURCE0} %{buildroot}%{_datadir}/omarchy-dictation/speech.gguf
install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/omarchy-dictation/cleanup.bin

%files
%license LICENSE
%dir %{_datadir}/omarchy-dictation
%{_datadir}/omarchy-dictation/speech.gguf
%{_datadir}/omarchy-dictation/cleanup.bin

%changelog
* Tue Dec 29 2026 whelanh <noreply@github.com> - 1.2.0-1
- Initial Fedora package (v1.2.0)
