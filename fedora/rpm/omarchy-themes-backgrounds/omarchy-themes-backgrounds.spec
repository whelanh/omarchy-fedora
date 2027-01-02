# Omarchy Quattro - omarchy-themes-backgrounds (theme background stills)
# Upstream: https://github.com/omacom/omarchy-themes-backgrounds (MIT)
#
# Upstream moved the built-in themes' background stills out of the omarchy
# tree into their own repository; its omarchy package depends on this one
# (omarchy-themes-backgrounds>=2026.11.25), next to omarchy-themes-intros. This
# noarch package installs them under /usr/share/omarchy/themes/<theme>/
# backgrounds/, which omarchy-theme-set copies into the theme it stages.
# Without it a theme has no background. Versioned by date and built from the
# release tag, matching upstream's PKGBUILD.
%global debug_package %{nil}

Name:           omarchy-themes-backgrounds
Version:        2027.01.01
Release:        1%{?dist}
Summary:        Background stills for the Omarchy themes

License:        MIT
URL:            https://github.com/omacom/omarchy-themes-backgrounds
Source0:        %{url}/archive/refs/tags/v%{version}.tar.gz

BuildArch:      noarch

%description
Background stills for the built-in Omarchy themes. omarchy-theme-set copies a
theme's stills into the theme it applies; the intros and loops packages add
videos beside them.

%prep
%autosetup -n %{name}-%{version}

%install
for still in */*; do
  theme="${still%%/*}"
  install -Dm644 "$still" \
    "%{buildroot}%{_datadir}/omarchy/themes/$theme/backgrounds/${still#*/}"
done

%files
%license LICENSE
%{_datadir}/omarchy/themes/*/backgrounds/*.*

%changelog
* Sat Jan 2 2027 whelanh <brickhousedevelopers@gmail.com> - 2027.01.01-1
- Automatic update to upstream v2027.01.01

* Thu Dec 31 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.30.2-1
- Automatic update to upstream v2026.12.30.2

* Mon Dec 28 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.28-1
- Automatic update to upstream v2026.12.28

* Sun Dec 27 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.26-1
- Automatic update to upstream v2026.12.26

* Sat Dec 26 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.25-1
- Automatic update to upstream v2026.12.25

* Thu Dec 24 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.23.1-1
- Automatic update to upstream v2026.12.23.1

* Mon Dec 21 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.21-1
- Automatic update to upstream v2026.12.21

* Thu Dec 10 2026 whelanh <brickhousedevelopers@gmail.com> - 2026.12.01-1
- Initial Fedora package: theme background stills, built from the v2026.12.01
  release tag (upstream's omarchy package depends on it)
