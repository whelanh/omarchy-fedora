# Omarchy Quattro - omarchy-dictation-npu (Omarchy Dictation on an Intel NPU)
# Upstream: https://github.com/omacom/omarchy-dictation (C, MIT; model Apache-2.0)
#
# omarchy-install-dictation-dictate adds it on Panther Lake. dictate loads
# dictate-npu.so when the machine has an NPU and it is installed, and the
# processor does the work until, or unless, the NPU is ready.
#
# Fedora 44's OpenVINO has no NPU plugin. The package still installs there, so
# the menu's install does not fail, and dictation stays on the processor.
#
# Versioned by Omarchy's PKGBUILD, as omarchy-dictation-models is.
%global debug_package %{nil}
%global _binary_payload w3.zstdio
%global privlib %{_prefix}/lib/omarchy-dictation
%global __provides_exclude_from ^%{privlib}/

Name:           omarchy-dictation-npu
Version:        1.5.0
Release:        1%{?dist}
Summary:        Run the speech model of Omarchy Dictation on an Intel NPU

License:        MIT AND Apache-2.0
URL:            https://github.com/omacom/omarchy-dictation
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/omarchy-dictation-%{version}.tar.gz
Source1:        %{url}/releases/download/v%{version}/speech-npu.xml#/%{name}-%{version}.xml
Source2:        %{url}/releases/download/v%{version}/speech-npu.bin#/%{name}-%{version}.bin

ExclusiveArch:  x86_64

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  pkgconfig(openvino)

Requires:       omarchy-dictation
%if 0%{?fedora} >= 45
Requires:       libopenvino-intel-npu-plugin
%endif

%description
The speech model of Omarchy Dictation compiled for Intel NPUs, and the module
that runs it there. The first dictation prepares it, which takes about 20
seconds in the background.

%prep
%setup -q -n omarchy-dictation-%{version}

%build
make dictate-npu.so CFLAGS="%{optflags}" LDFLAGS="%{?build_ldflags}"

%install
install -Dm755 -t %{buildroot}%{privlib} dictate-npu.so
install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/omarchy-dictation/speech-npu.xml
install -Dm644 %{SOURCE2} %{buildroot}%{_datadir}/omarchy-dictation/speech-npu.bin

%files
%license LICENSE LICENSE-models
%{privlib}/dictate-npu.so
%{_datadir}/omarchy-dictation/speech-npu.xml
%{_datadir}/omarchy-dictation/speech-npu.bin

%changelog
* Thu Dec 31 2026 whelanh <noreply@github.com> - 1.5.0-1
- Automatic update to upstream v1.5.0

* Tue Dec 29 2026 whelanh <noreply@github.com> - 1.2.0-1
- Initial Fedora package (v1.2.0)
