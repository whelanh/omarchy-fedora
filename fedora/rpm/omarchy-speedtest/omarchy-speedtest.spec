# Omarchy Quattro - omarchy-speedtest (network speed test client)
# Upstream: https://github.com/omacom/omarchy-speedtest (MIT)
#
# The client omarchy-network-speedtest runs, at the literal path
# /usr/lib/omarchy/speedtest. Upstream's omarchy package depends on it (it is
# not in omarchy-base.packages). A single Go module with no dependencies, so
# it builds offline. Built as upstream's PKGBUILD does: PIE, trimpath, linked
# with the distribution's flags, version stamped in.
#
# Fedora 44 ships Go 1.26: the module asks for 1.27 and imports
# encoding/json/v2, which 1.26 has behind GOEXPERIMENT=jsonv2. Both are
# adjusted there; Fedora 45 and Rawhide (Go 1.27) build it unchanged. The
# build and its tests pass on both (podman fedora:44 and fedora:45).
%global debug_package %{nil}

Name:           omarchy-speedtest
Version:        0.2.5
Release:        1%{?dist}
Summary:        Omarchy's network speed test client

License:        MIT
URL:            https://github.com/omacom/omarchy-speedtest
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz

ExclusiveArch:  x86_64 aarch64
BuildRequires:  golang

%description
The network speed test client that Omarchy's omarchy-network-speedtest command
runs to measure download and upload speed.

%prep
%autosetup -n %{name}-%{version}
%if 0%{?fedora} && 0%{?fedora} < 45
sed -i 's/^go 1\.27\.0$/go 1.26/' go.mod
%endif

%build
%if 0%{?fedora} && 0%{?fedora} < 45
export GOEXPERIMENT=jsonv2
%endif
export GOTOOLCHAIN=local GOPROXY=off GOFLAGS='-buildmode=pie -trimpath -mod=readonly -modcacherw'
export CGO_CPPFLAGS="%{?build_cppflags}" CGO_CFLAGS="%{build_cflags}" CGO_LDFLAGS="%{build_ldflags}"
go build -ldflags "-linkmode external -extldflags '%{build_ldflags}' -X main.version=%{version}" -o omarchy-speedtest .

%check
%if 0%{?fedora} && 0%{?fedora} < 45
export GOEXPERIMENT=jsonv2
%endif
export GOTOOLCHAIN=local GOPROXY=off GOFLAGS='-mod=readonly -modcacherw'
go test ./...

%install
install -Dm755 omarchy-speedtest %{buildroot}%{_prefix}/lib/omarchy/speedtest

%files
%license LICENSE
%dir %{_prefix}/lib/omarchy
%{_prefix}/lib/omarchy/speedtest

%changelog
* Tue Dec 29 2026 whelanh <brickhousedevelopers@gmail.com> - 0.2.5-1
- Automatic update to upstream v0.2.5

* Thu Dec 10 2026 whelanh <brickhousedevelopers@gmail.com> - 0.2.4-1
- Initial Fedora package, built from the v0.2.4 release tag (upstream's
  omarchy package depends on it)
