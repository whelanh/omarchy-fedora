# Omarchy Quattro - omarchy-dictation-models (the models omarchy-dictation uses)
# Upstream: https://github.com/omacom/omarchy-dictation (release files, Apache-2.0)
#
# 480 MB that change far less often than the program, so upstream versions them
# apart: every release carries the files, but Omarchy's PKGBUILD moves only when
# they change. omarchy-speech-models, a subpackage, has the ones Omi uses too.
# manifest.yaml follows that PKGBUILD (omarchy_pkg), not the
# project's releases, so nobody downloads the same models again.
%global debug_package %{nil}
%global silero_url https://huggingface.co/handy-computer/silero-vad-v6.2-gguf/resolve/a9b2d61c20ae4ddf3644edb34969e8185a485448
# Already compressed data: a stronger payload only slows the build and install.
%global _binary_payload w3.zstdio

Name:           omarchy-dictation-models
Version:        1.5.0
Release:        1%{?dist}
Summary:        Cleanup model of Omarchy Dictation

License:        Apache-2.0 AND MIT
URL:            https://github.com/omacom/omarchy-dictation
Source0:        %{url}/releases/download/v%{version}/speech.gguf#/%{name}-%{version}-speech.gguf
Source1:        %{url}/releases/download/v%{version}/cleanup.bin#/%{name}-%{version}-cleanup.bin
Source2:        https://raw.githubusercontent.com/omacom/omarchy-dictation/v%{version}/LICENSE-models#/%{name}-%{version}-LICENSE
Source3:        %{silero_url}/silero-vad-v6.2-F32.gguf#/%{name}-silero-vad-v6.2.gguf
Source4:        https://raw.githubusercontent.com/snakers4/silero-vad/5cd7945/LICENSE#/%{name}-LICENSE-silero-vad
Source5:        https://raw.githubusercontent.com/facebookresearch/fairseq/3d262bb25690/LICENSE#/%{name}-LICENSE-xlm-roberta

BuildArch:      noarch

# Older versions look for the speech model in /usr/share/omarchy-dictation.
Conflicts:      omarchy-dictation < 1.4.0

%description
The model with which omarchy-dictation takes out hesitations, repeats and false
starts.

%package -n omarchy-speech-models
Summary:        Models that hear when someone speaks, and what they say

%description -n omarchy-speech-models
The two models omarchy-speech runs: the one that writes down speech and the one
that tells speech from silence.

%prep
%setup -q -c -T
cp %{SOURCE2} LICENSE
cp %{SOURCE4} LICENSE-silero-vad
cp %{SOURCE5} LICENSE-xlm-roberta

%build

%install
install -Dm644 %{SOURCE0} %{buildroot}%{_datadir}/omarchy-speech/speech.gguf
install -Dm644 %{SOURCE3} %{buildroot}%{_datadir}/omarchy-speech/silero-vad.gguf
install -Dm644 %{SOURCE1} %{buildroot}%{_datadir}/omarchy-dictation/cleanup.bin

%files
%license LICENSE LICENSE-xlm-roberta
%dir %{_datadir}/omarchy-dictation
%{_datadir}/omarchy-dictation/cleanup.bin

%files -n omarchy-speech-models
%license LICENSE LICENSE-silero-vad
%{_datadir}/omarchy-speech/

%changelog
* Thu Dec 31 2026 whelanh <noreply@github.com> - 1.5.0-1
- Automatic update to upstream v1.5.0

* Wed Dec 30 2026 whelanh <noreply@github.com> - 1.2.0-2
- Move the speech model to omarchy-speech-models, with silero-vad, for Omi

* Tue Dec 29 2026 whelanh <noreply@github.com> - 1.2.0-1
- Initial Fedora package (v1.2.0)
