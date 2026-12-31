# Omarchy Quattro - omarchy-dictation (local dictation)
# Upstream: https://github.com/omacom/omarchy-dictation (C, MIT)
#
# In upstream's omarchy-base.packages since 29 December 2026: on a fresh install
# it is the dictation backend for the languages it understands, and Superwhisper
# for the others. omacom/omarchy-pkgs is the reference for the build.
#
# omarchy-speech, a subpackage since 1.4, is the speech recognition Dictation
# and Omi share. Its transcribe.cpp (built here with upstream's own patch) stays
# private in /usr/lib/omarchy-speech, the path Omi loads it from. Bump
# transcribe_version with _transcribe in Omarchy's PKGBUILD.
# omarchy-dictation-npu still installs into /usr/lib/omarchy-dictation.
%global debug_package %{nil}
%global transcribe_version 0.6.0
%global privlib %{_prefix}/lib/omarchy-speech
%global npulib %{_prefix}/lib/omarchy-dictation
# The private libraries are nobody else's to depend on.
%global __provides_exclude_from ^%{privlib}/
%global __requires_exclude ^lib(ggml|transcribe).*\\.so

Name:           omarchy-dictation
Version:        1.5.0
Release:        1%{?dist}
Summary:        Dictation that runs entirely on your own computer

License:        MIT
URL:            https://github.com/omacom/omarchy-dictation
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz#/%{name}-%{version}.tar.gz
Source1:        https://github.com/handy-computer/transcribe.cpp/archive/refs/tags/v%{transcribe_version}.tar.gz#/transcribe.cpp-%{transcribe_version}.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  cmake
BuildRequires:  gcc
BuildRequires:  gcc-c++
BuildRequires:  make
BuildRequires:  patch
BuildRequires:  pcre2-devel

Requires:       omarchy-speech%{?_isa} = %{version}-%{release}
Requires:       omarchy-dictation-models
# pw-record
Requires:       pipewire-utils

%description
Records the microphone, writes down what was said with a small speech model,
takes out hesitations and false starts with a second one, and hands the text to
a command. It has no account, cloud service or background service and never uses
the network. It is a dictation backend of Omarchy
(Setup > Defaults > Dictation > Omarchy).

%package -n omarchy-speech
Summary:        Speech recognition for Omarchy Dictation and Omi, on this machine only
Requires:       omarchy-speech-models
Provides:       bundled(transcribe-cpp) = %{transcribe_version}

%description -n omarchy-speech
The speech recognition library that Omarchy Dictation and Omi, Omarchy's voice
assistant, share. It runs on this computer only and never uses the network.

%prep
%setup -q -a 1
patch -d transcribe.cpp-%{transcribe_version} -p1 < transcribe.patch

%build
# One CPU module per processor generation: the fastest one that runs is picked
# at start, so none may be built for the build machine's own processor.
cmake -S transcribe.cpp-%{transcribe_version} -B build \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PWD/transcribe" \
  -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_RPATH='$ORIGIN' \
  -DTRANSCRIBE_BUILD_SHARED=ON -DTRANSCRIBE_GGML_BACKEND_DL=ON \
  -DGGML_CPU_ALL_VARIANTS=ON -DGGML_NATIVE=OFF \
  -DTRANSCRIBE_BUILD_TESTS=OFF -DTRANSCRIBE_BUILD_EXAMPLES=OFF
cmake --build build %{?_smp_mflags}
cmake --install build
# CFLAGS is set, which keeps the Makefile from using -march=native.
# The NPU's module stays with Dictation, the only one that uses it.
make CFLAGS="%{optflags}" SPEECH=%{_datadir}/omarchy-speech CPPFLAGS="-I$PWD/transcribe/include" \
  LDFLAGS="-L$PWD/transcribe/lib -Wl,-rpath,%{privlib}:%{npulib} %{?build_ldflags}"

%install
install -d %{buildroot}%{privlib}
cp -P transcribe/lib/*.so* %{buildroot}%{privlib}/
install -Dm755 -t %{buildroot}%{privlib} libomarchy-speech.so
install -d %{buildroot}%{npulib}
install -Dm755 -t %{buildroot}%{_bindir} dictate dictation-clean
cp transcribe.cpp-%{transcribe_version}/LICENSE LICENSE-transcribe.cpp

%check
make test CFLAGS="%{optflags}"

%files
%license LICENSE
%doc README.md
%{_bindir}/dictate
%{_bindir}/dictation-clean
%dir %{npulib}

%files -n omarchy-speech
%license LICENSE LICENSE-transcribe.cpp
%{privlib}/

%changelog
* Thu Dec 31 2026 whelanh <noreply@github.com> - 1.5.0-1
- Automatic update to upstream v1.5.0

* Wed Dec 30 2026 whelanh <noreply@github.com> - 1.4.1-1
- Update to upstream v1.4.1
- Split out omarchy-speech, which Omi uses too

* Tue Dec 29 2026 whelanh <noreply@github.com> - 1.3.2-1
- Initial Fedora package (v1.3.2)
