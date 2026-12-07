# Vendored SDDM assets (opt-in session chooser)

Upstream removed its SDDM theme and configuration when it replaced SDDM with
greetd and its own login screen (`omacom/omarchy` commit `d0190471d`,
2026-11-28). The port still offers SDDM as its opt-in
`install.sh --with-session-chooser` greeter, so it keeps the last upstream
files that greeter needs:

| Path | What it is |
|---|---|
| `sddm.conf.d/10-theme.conf` | selects the `omarchy` theme |
| `sddm.conf.d/10-wayland.conf` | runs SDDM's Wayland greeter under Hyprland |
| `hyprland.lua` | the minimal compositor config that greeter runs |
| `omarchy/` | the stock Omarchy SDDM theme (`Main.qml`, `metadata.desktop`, `theme.conf` and its artwork) |

`fedora/sddm-omarchy-plus` symlinks the artwork from `omarchy/`, so the session
chooser matches the stock login screen. `fedora/scripts/install.sh`
(`install_omarchy_sddm_config`, `install_omarchy_sddm_theme`) and
`fedora/scripts/enable-session-chooser.sh` publish these files; both fall back
to `upstream/` if a future sync brings SDDM assets back.

Origin: `github.com/omacom/omarchy` at `d0190471d^`, MIT (see
`upstream/LICENSE`). Copied verbatim. There is no runtime recolouring any more:
upstream's `omarchy-refresh-sddm` went with SDDM, so the theme keeps the colours
it shipped with.
