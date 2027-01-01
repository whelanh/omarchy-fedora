# Omarchy Quattro - omarchy-voice-commands (Omi's desktop commands)
# Upstream: https://github.com/omacom/omarchy-voice-commands (model file, Apache-2.0)
#
# In upstream's omarchy-base.packages since 31 December 2026. Omi loads the
# model by this path (upstream/default/voice/omarchy_voice/brain.py) and runs it
# with llama-server from PATH. omacom/omarchy-pkgs is the reference for the
# package. Releases are numbered v1, v2, ...
Name:           omarchy-voice-commands
Version:        1
Release:        1%{?dist}
Summary:        Omi's desktop commands, understood on this machine only

License:        Apache-2.0
URL:            https://github.com/omacom/omarchy-voice-commands
Source0:        %{url}/releases/download/v%{version}/commands.gguf#/%{name}-%{version}.gguf
Source1:        https://raw.githubusercontent.com/omacom/omarchy-voice-commands/v%{version}/LICENSE#/%{name}-%{version}-LICENSE

BuildArch:      noarch

# llama-server, which Omi runs the model with.
Requires:       llama-cpp

%description
The small model that lets Omi, Omarchy's voice assistant, do quick desktop
commands by itself, without an agent or a cloud service.

%prep
%setup -q -c -T
cp -p %{SOURCE1} LICENSE

%build

%install
install -Dm644 %{SOURCE0} %{buildroot}%{_datadir}/%{name}/commands.gguf

%files
%license LICENSE
%{_datadir}/%{name}/

%changelog
* Fri Jan 01 2027 whelanh <noreply@github.com> - 1-1
- Initial Fedora package (v1)
