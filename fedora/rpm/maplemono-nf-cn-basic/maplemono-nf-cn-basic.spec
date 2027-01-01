# Omarchy Quattro - maplemono-nf-cn-basic (Maple Mono NF CN, CJK terminal font)
# Upstream: https://github.com/subframe7536/maple-font (OFL-1.1)
#
# Upstream 81a9b7763 starts Simplified Chinese installs on Maple Mono NF CN: a
# dual-width monospace with Nerd Font glyphs and mainland Han forms, so CJK in
# the terminal matches the Latin beside it. omacom/omarchy-pkgs builds the four
# styles a terminal uses from the upstream release, and this repacks the same
# archive (the release publishes no per-style files) because no Fedora package
# and no COPR carries the family.
%global debug_package %{nil}

Name:           maplemono-nf-cn-basic
Version:        8.1
Release:        1%{?dist}
Summary:        Maple Mono Nerd Font with Chinese glyphs, basic styles

License:        OFL-1.1
URL:            https://github.com/subframe7536/maple-font
Source0:        %{url}/releases/download/v%{version}/MapleMono-NF-CN.zip

BuildArch:      noarch
BuildRequires:  unzip

Requires:       fontpackages-filesystem

%description
Maple Mono NF CN is a monospace font with round corners, ligatures, Nerd Font
glyphs and Chinese glyphs in mainland forms. This package installs the four
styles a terminal uses: Regular, Bold, Italic and Bold Italic.

Omarchy starts a Simplified Chinese install on it; the family name is
"Maple Mono NF CN".

%prep
# The release archive holds loose font files, with no directory of its own.
%setup -q -c -T
unzip -q %{SOURCE0}

%install
install -d %{buildroot}%{_datadir}/fonts/maplemono-nf-cn
for style in Regular Bold Italic BoldItalic; do
  install -Dm644 "MapleMono-NF-CN-${style}.ttf" \
    "%{buildroot}%{_datadir}/fonts/maplemono-nf-cn/MapleMono-NF-CN-${style}.ttf"
done

%files
%license LICENSE.txt
%{_datadir}/fonts/maplemono-nf-cn/

%changelog
* Fri Jan 1 2027 whelanh <brickhousedevelopers@gmail.com> - 8.1-1
- Automatic update to upstream v8.1

* Thu Dec 31 2026 whelanh <brickhousedevelopers@gmail.com> - 8.0-1
- Automatic update to upstream v8.0

* Tue Dec 01 2026 whelanh <brickhousedevelopers@gmail.com> - 7.9-1
- Initial Fedora package (v7.9): repack of upstream's MapleMono-NF-CN archive,
  the four styles Omarchy installs for Simplified Chinese, because no Fedora or
  COPR package provides the family
