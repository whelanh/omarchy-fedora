# Omarchy Quattro - omarchy-boot-secure (opt-in Secure Boot for Omarchy)
# Upstream: https://github.com/omacom/omarchy-boot-secure (Go, MIT)
#
# Upstream 66392e2e3 ships it by default on x86_64 (base and x86_64-only lists,
# with a migration for existing machines): setup, teardown and posture checks
# for Omarchy's signed systemd-boot under UEFI Secure Boot.
#
# Repacked from the release rather than built from source: the module declares
# go 1.27, Fedora 44 still ships Go 1.26, and the COPR builds every chroot, so
# a source build would fail on 44. The release binary is static, and its
# version comes from the tag. (Note: keep the repack unless 44 gains Go 1.27.)
#
# Two Arch dependencies have no Fedora package: sbctl and
# systemd-boot-omarchy-signed (Omarchy's signed systemd-boot; Fedora ships
# systemd-boot-unsigned). The tool checks its own preconditions and stops
# cleanly where they are missing. The port boots GRUB by default, so this is
# opt-in and inert on a stock port install.
%global debug_package %{nil}

Name:           omarchy-boot-secure
Version:        1.1.10
Release:        1%{?dist}
Summary:        Opt-in Secure Boot setup and verification for Omarchy

License:        MIT
URL:            https://github.com/omacom/omarchy-boot-secure
Source0:        %{url}/releases/download/v%{version}/omarchy-boot-secure_%{version}_linux_amd64.tar.gz

BuildArch:      x86_64

Requires:       efibootmgr
Requires:       sbsigntools

%description
omarchy-boot-secure sets up, tears down and checks the posture of UEFI Secure
Boot on an Omarchy machine: it enrolls Omarchy's Secure Boot keys, signs the
signed systemd-boot Omarchy ships, and reports what the firmware verifies.

It requires a machine running systemd-boot, TPM 2.0, an IOMMU, sbctl,
sbsigntools and efibootmgr, and refuses to proceed when one is missing.

%prep
# The release tarball holds LICENSE, README.md and the binary at its top level.
%autosetup -c -n %{name}-%{version}

%install
install -Dm755 %{name} %{buildroot}%{_bindir}/%{name}

%files
%license LICENSE
%doc README.md
%{_bindir}/omarchy-boot-secure

%changelog
* Thu Dec 24 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.10-1
- Automatic update to upstream v1.1.10

* Thu Dec 17 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.8-1
- Automatic update to upstream v1.1.8

* Thu Dec 10 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.7-1
- Automatic update to upstream v1.1.7

* Sun Dec 6 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.5-1
- Automatic update to upstream v1.1.5

* Sat Dec 5 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.4-1
- Automatic update to upstream v1.1.4

* Fri Dec 4 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.3-1
- Automatic update to upstream v1.1.3

* Thu Dec 03 2026 whelanh <brickhousedevelopers@gmail.com> - 1.1.1-1
- Initial Fedora package (v1.1.1): repack of upstream's static release binary,
  shipped by default on x86_64 from omarchy-base.packages (upstream 66392e2e3).
  Built as a repack because Fedora 44's Go 1.26 cannot build the go 1.27 module.
