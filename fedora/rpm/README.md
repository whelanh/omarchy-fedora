# Omarchy Quattro first-party RPMs

This directory scaffolds Fedora RPM packaging for the "first-party"
packages that Omarchy ships but that are **not** available (or not maintained)
in Fedora official/COPR repos. They map to `source: copr` entries in
`fedora/mappings/packages.yaml` and are distributed via the
`whelanh/omarchy` COPR.

> **Status: 32 VERIFIED, 1 RETIRED, 0 BLOCKED.** Every `verified` package builds
> cleanly in the
> Fedora Rawhide container (`manifest.yaml` status `verified`), driven by
> `build-rpm-in-ci.sh` — the same path the CI `rpm-build` job runs. `retired`
> specs (`elsewhen`) are kept only for migrations and are never built,
> published, installed, or auto-updated.

## Layout

- `manifest.yaml` — machine-readable record of every package: repo, language,
  build command, license, upstream reference, version, and verification status.
  A package can also carry `hold: "<reason>"` when upstream's newer release
  needs a dependency this repo cannot provide yet; `copr/auto-update.sh` skips
  held packages and `copr/check-updates.sh` reports them as `HELD` instead of
  `OUTDATED`. A package with no GitHub release can carry
  `omarchy_pkg: <name>`; its version is then read from the `pkgver=` of the
  `omacom/omarchy-pkgs` PKGBUILD at `pkgbuilds/<name>/PKGBUILD` (used by
  `openai-codex-desktop`, whose vendor ships no GitHub release). `npm_pin:`
  names the npm dependencies a spec vendors at an exact version, so
  `auto-update.sh` moves that version too (`copr/npm_pin.py`; `playwright-cli`).
- `build-rpm.sh <pkg>` — builds one package with `rpmbuild` (optionally via
  `mock`).
- `build-rpm-in-ci.sh [pkg...]` — builds all `verified` packages (or the
  listed ones when given args, with `FORCE=1` to verify unlisted specs) inside
  an already-running Fedora container; this is the CI `rpm-build` job.
- `<pkg>/<pkg>.spec` — one SPEC per package.

## How to build locally

Prereqs (Fedora, non-root in this case): the build scripts run inside a
`fedora:rawhide` container via podman.

```sh
# one package (inside an interactive rawhide container)
FEDORA=1 bash fedora/rpm/build-in-container.sh omasnap

# everything, exactly like CI (inside the container):
#   dnf -y install rpm-build dnf-plugins-core python3-pyyaml
#   dnf -y copr enable nett00n/hyprland   # gtk4-layer-shell-devel for the share-picker
#   bash /work/fedora/rpm/build-rpm-in-ci.sh
```

## The packages

| Package | Repo | Build | License | Status |
|---------|------|-------|---------|--------|
| aether | omacom/aether | prebuilt-repack | MIT | verified |
| antigravity-cli | google-antigravity/antigravity-cli | repack-release (vendor binary, installed as agy) | LicenseRef-proprietary | verified |
| claude-code | code.claude.com | repack-release (Bun binary, signed manifest) | LicenseRef-proprietary | verified |
| cliamp | bjarneo/cliamp | prebuilt-repack | MIT | verified |
| flowtunes | omacom/flowtunes | Qt6 / CMake | MIT | verified |
| disktree-bin | tobi/disktree | prebuilt-repack | MIT | verified |
| elsewhen | omacom/elsewhen | noarch-repack | MIT | retired |
| omarchy-boot-secure | omacom/omarchy-boot-secure | repack (prebuilt Go release) | MIT | verified |
| omarchy-folio | omacom/folio | Qt6 / CMake | MIT | verified |
| gliff | omacom/gliff | cargo (vendored) | MIT AND BSD-2-Clause | verified |
| herdr | herdrdev/herdr | prebuilt-repack | Apache-2.0 | verified |
| hype | omacom/hype | Qt6 / CMake | MIT | verified |
| maplemono-nf-cn-basic | subframe7536/maple-font | noarch font repack | OFL-1.1 | verified |
| hyprland-preview-share-picker | WhySoBad/… | cargo (stable Rust) | MIT | verified |
| monologue | omacom/monologue | Qt6 / CMake | MIT | verified |
| omacalc | omacom/omacalc | Qt6 / CMake | MIT | verified |
| omacut | omacom/omacut | Qt6 / CMake | MIT | verified |
| omawrite | omacom/omawrite | Qt6 / CMake | MIT | verified |
| omapresent | jethrojones/omapresent | Qt6 / qmake6 + QtWebEngine | MIT AND LicenseRef-Omarchy | verified |
| omarchy-dictation | omacom/omarchy-dictation | cmake + make (C, bundled transcribe.cpp) | MIT | verified |
| omarchy-dictation-models | omacom/omarchy-dictation | noarch model files | Apache-2.0 AND MIT | verified |
| omarchy-dictation-npu | omacom/omarchy-dictation | make (C, OpenVINO) + model file | MIT AND Apache-2.0 | verified |
| omarchy-emacs | scottjones/omarchy-emacs | noarch-repack | MIT | verified |
| omarchy-hyprland-titlebars | omacom/omarchy-hyprland-titlebars | cmake (Hyprland plugin) | BSD-3-Clause AND MIT | verified |
| omarchy-local-ai | omacom/omarchy-local-ai | noarch-repack (Python + TOML catalog) | MIT | verified |
| omarchy-screensaver | omacom/omarchy-screensaver | cargo (vendored) | MIT | verified |
| omarchy-splashd | omacom/omarchy-splashd | make (C, DRM/FreeType) | MIT | verified |
| omarchy-tiny-background | omacom/omarchy-tiny-background | make (C, Wayland) | MIT | verified |
| omarchy-tiny-launcher | omacom/omarchy-tiny-launcher | make (C, Wayland) | MIT | verified |
| omarchy-tiny-status | omacom/omarchy-tiny-status | make (C, Wayland) | MIT | verified |
| omarchy-voice | gradium-ai/xn-ptts | cargo (vendored) + model files | Apache-2.0 | verified |
| omarchy-voice-commands | omacom/omarchy-voice-commands | noarch model file | Apache-2.0 | verified |
| omasnap | tobi/omasnap | cmake (Qt6, source) | MIT | verified |
| omaview | omacom/omaview | Qt6 / CMake | MIT | verified |
| openai-codex | openai/codex | repack-release (standalone musl package) | Apache-2.0 | verified |
| openai-codex-desktop | chatgpt.com/codex | Debian .deb repack | LicenseRef-proprietary | verified |
| opencode | anomalyco/opencode | repack-release (Bun binary, baseline build) | MIT | verified |
| signed | omacom/signed | Qt6 / CMake | MIT | verified |
| owe | omacom/owe | meson (C) | MIT | verified |
| omarchy-pi-coding-agent | earendil-works/pi | repack-tarball | MIT | verified |
| owe-lockfeed | omacom/owe | cmake (Qt6 qml-plugin) | MIT | verified |
| plain | omacom/plain | Qt6 / CMake | MIT | verified |
| playwright-cli | microsoft/playwright-cli | noarch-repack (npm + vendored deps) | Apache-2.0 | verified |
| qtengine | kossLAN/qtengine | cmake (Qt6 only) | BSD-2-Clause | verified |
| quickshell | quickshell-mirror/quickshell | cmake | LGPL-3.0-or-later | verified |
| ssh-tpm-agent | Foxboron/ssh-tpm-agent | repack-release (Go, static) | MIT | verified |
| superwhisper-bin | superultrainc/… | vendor-repack (Minisign) | LicenseRef-proprietary AND MIT | verified |
| tobi-try | tobi/try | Ruby gem | MIT | verified |
| ttfx | omacom/ttfx | cargo | MIT | verified |
| voxtype-bin | peteonrails/voxtype | prebuilt-repack (upstream's RPM) | MIT | verified |

### Dropped from RPM scope (were in the original 13)

These are intentionally **not** RPMs here:

- **asdcontrol** (nikosdion/asdcontrol) — upstream archived Aug 2025,
  Apple Studio Display hardware only.
- **omarchy-nvim** (omacom/omarchy-pkgs) — assembles a ~116 MiB LazyVim cache
  via an in-tree config/headless-nvim sync; not a standalone source RPM.
- **usage** — shipped in-tree by the base fetch: `upstream/bin/omarchy-agent-
  usage-*` plus `upstream/shell/plugins/agents/usage/`, and `install_omarchy_bin`
  already symlinks every `bin/omarchy-*`. An RPM would file-conflict with the
  base install.

## Build notes (the repacks)

- **aether / cliamp / disktree-bin / herdr** — upstream ships a single
  prebuilt release asset (`*-linux-amd64` / `*-linux-x86_64`, or a full tree),
  which is exactly what Omarchy's Arch PKGBUILDs install; the specs repackage the
  release asset plus the desktop/icon/license bits. `%global debug_package
  %{nil}` because the prebuilt ELF carries no DWARF. `herdr` uses
  `herdrdev/herdr` release assets (the `omacom-io/herdr` fork has tags but no
  release binaries); `disktree-bin` mirrors the AUR name and adds
  `Provides: disktree`. `omasnap` used to be a repack too, but its Arch binaries
  link against Qt 6.12 (Fedora ships 6.11), so it builds from source with
  `%cmake`.
- **superwhisper-bin** — proprietary; repacks the vendor's portable x86_64
  Linux archive under `/opt/superwhisper`, but only after verifying its Minisign
  signature against the vendor key checked into `omacom/omarchy-pkgs`
  (`linux-release.pub`). Mirrors Omarchy's PKGBUILD (launcher, user service,
  desktop entries, fcitx5 addon, fonts/icons) and its Qt 6.12 palette patch.
- **ttfx / gliff / hyprland-preview-share-picker** — Rust builds. COPR/mock
  build chroots are OFFLINE, so the crates.io dependencies are **vendored** into
  a `<name>-<version>-vendor.tar.xz` Source (generated by
  `fedora/rpm/vendor-rust.sh` during SRPM creation) and the spec builds with
  `cargo build --offline --locked`. The share-picker additionally swaps in the
  pinned `hyprland-protocols` submodule and needs `gtk4-layer-shell-devel` from
  the `nett00n/hyprland` COPR; `gliff` needs `nasm` (openh264) and the
  libva/gtk4/libadwaita/wayland/vulkan devel packages.
- **hyprland-preview-share-picker** — compiles from source on **stable Fedora
  Rust** (no nightly needed); the empty git-submodule placeholder
  `lib/hyprland-protocols` is replaced with the pinned commit from
  `Source1`. Requires `gtk4-layer-shell-devel` from the `nett00n/hyprland`
  COPR — enable it as a build-repo in COPR for this package.

## Verification checklist before a package is "verified"

- [x] SPEC builds cleanly in a Fedora Rawhide `rpmbuild` container (CI job)
- [ ] `%files` matches real build output (no missing/unpackaged files)
- [ ] Runtime deps (WebKitGTK, Qt6, ffmpeg, gtk4-layer-shell, etc.) correct
- [ ] License `%license` file packaged
- [ ] `%{_bindir}/<name>` resolves; smoke-test the binary

Packages that previously sat as `blocked` stubs (aether, cliamp, herdr,
share-picker) have been rewritten as working specs and their prior
`%OT VERIFY:` risk comments are resolved in `manifest.yaml`.
