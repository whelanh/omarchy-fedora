# Omarchy Quattro - ssh-tpm-agent (SSH agent backed by the TPM)
# Upstream: https://github.com/Foxboron/ssh-tpm-agent (Go, MIT)
#
# Upstream Omarchy added ssh-tpm-agent to omarchy-base.packages: on a computer
# with a TPM, omarchy-security-ssh-agent makes it the session's SSH agent and
# omarchy-security-ssh-key creates a TPM-bound key with ssh-tpm-keygen. Fedora
# does not package it, so the port carries it in the COPR.
#
# Repack: the release ships static, CGO-free linux-amd64 binaries built by
# upstream's release workflow. The source tarball (the one Arch's package
# builds from) provides the man pages and the systemd units. Arch's
# `make install` writes the units by running the agent, which renders
# {{.GoBinary}} in the user service; the sed below does the same at build time.
# No unit is enabled or preset here: omarchy-security-ssh-agent enables
# ssh-tpm-agent.socket per user, only on computers with a TPM.
%global debug_package %{nil}

Name:           ssh-tpm-agent
Version:        0.9.0
Release:        1%{?dist}
Summary:        SSH agent with support for TPM-sealed keys

License:        MIT
URL:            https://github.com/Foxboron/ssh-tpm-agent
Source0:        %{url}/releases/download/v%{version}/%{name}-v%{version}.tar.gz
Source1:        %{url}/releases/download/v%{version}/%{name}-v%{version}-linux-amd64.tar.gz

ExclusiveArch:  x86_64

BuildRequires:  rubygem-asciidoctor
BuildRequires:  systemd-rpm-macros

# The units Omarchy enables beside it (ssh-agent.socket) and the ssh/ssh-add
# clients the agent serves.
Requires:       openssh-clients

%description
ssh-tpm-agent is an ssh-agent compatible agent that keeps SSH keys sealed by
the computer's TPM, so the private key never leaves the chip. It ships
ssh-tpm-keygen to create TPM keys, ssh-tpm-add to load them into the agent,
and ssh-tpm-hostkeys for TPM-backed sshd host keys, plus systemd user and
system units.

%prep
%setup -q -n %{name}-v%{version}
mkdir -p prebuilt
tar -xzf %{SOURCE1} -C prebuilt

%build
for page in man/*.1.adoc; do
  asciidoctor -b manpage -amansource="ssh-tpm-agent %{version}" \
    -amanversion="%{version}" "$page"
done
for unit in contrib/services/user/* contrib/services/system/*; do
  sed -i 's|{{.GoBinary}}|%{_bindir}/ssh-tpm-agent|g' "$unit"
done

%install
for bin in ssh-tpm-agent ssh-tpm-add ssh-tpm-hostkeys ssh-tpm-keygen; do
  install -Dm755 prebuilt/ssh-tpm-agent/$bin %{buildroot}%{_bindir}/$bin
  install -Dm644 man/$bin.1 %{buildroot}%{_mandir}/man1/$bin.1
done
install -Dm644 -t %{buildroot}%{_userunitdir} contrib/services/user/*
install -Dm644 -t %{buildroot}%{_unitdir} contrib/services/system/*

%check
! grep -rq '{{' %{buildroot}%{_userunitdir} %{buildroot}%{_unitdir}

%files
%license LICENSE
%doc README.md
%{_bindir}/ssh-tpm-agent
%{_bindir}/ssh-tpm-add
%{_bindir}/ssh-tpm-hostkeys
%{_bindir}/ssh-tpm-keygen
%{_mandir}/man1/ssh-tpm-*.1*
%{_userunitdir}/ssh-tpm-agent.service
%{_userunitdir}/ssh-tpm-agent.socket
%{_unitdir}/ssh-tpm-agent.service
%{_unitdir}/ssh-tpm-agent.socket
%{_unitdir}/ssh-tpm-genkeys.service

%changelog
* Wed Dec 09 2026 whelanh <brickhousedevelopers@gmail.com> - 0.9.0-1
- Initial Fedora package (v0.9.0): repack of the upstream release binaries,
  with man pages and systemd units from the source tarball. Upstream Omarchy
  added it to omarchy-base.packages for TPM-bound SSH keys.
