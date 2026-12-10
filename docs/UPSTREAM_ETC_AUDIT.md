# Audit: upstream `etc/` on Fedora

Status: **steps 1 to 4 implemented** (9 December 2026), audited against
upstream `quattro` as of the upstream-sync PR #123.
`fedora/mappings/upstream-etc.conf` records each verdict below, and
`install_upstream_etc` installs the "install" files on install and on every
`omarchy update`. The Adapt rows below say how each was resolved. Only
step 5 (Splash) is open.

## Background

Upstream's `etc/` tree (112 files) is the payload of the `omarchy-settings`
package. On Arch it is installed whole, and upstream migrations that need one
of its files wait for it (`exit 75`) until the package delivers it.

The port has never installed this tree as a whole. `install.sh` copies a few
files by hand, ships its own versions of a few more, and the rest never reach
a Fedora machine. Because the files are missing, Fedora skips about 15
upstream migrations that only lay them down or switch them on (the journald
cap, THP, oomd and session-slice memory protection, the NMI watchdog, HWP
boost, power profiles, NVMe APST, NPU access, the AI-model slice and others).
Every machine is therefore missing the tuning those migrations deliver on Arch.

Findings that change behaviour today:

- **Shift+Caps Lock as Compose does not work.** Upstream's
  `default/hypr/input.lua` sets `kb_options = "omarchy:shift_caps_compose"`,
  an XKB option defined only by `etc/xkb/rules/evdev` and
  `etc/xkb/symbols/omarchy`. Without `/etc/xkb`, libxkbcommon drops the
  unknown option.
- **The port's `99-omarchy-sysctl.conf` has drifted.** It sets
  `vm.swappiness = 150` and `vm.vfs_cache_pressure = 50`. Upstream now sets
  `vm.swappiness=1`, BBR with fq, watermark and dirty-page limits, and drops
  `vfs_cache_pressure`.
- **The ssh-tpm-agent feature needs `71-omarchy-tpm-uaccess.rules`.** Fixed by
  PR #124, together with the other four udev rules.

## Summary

| Verdict | Files | Meaning |
|---|---:|---|
| Installed | 9 | Already reaches Fedora (5 of them by PR #124) |
| Drifted | 1 | The port ships its own version, which differs from upstream's |
| Apply | 66 | Works on Fedora as written: copy it as `omarchy-settings` does |
| Adapt | 9 | Wanted, but a path, UID or mechanism differs on Fedora |
| Splash | 13 | Shutdown- and boot-splash plumbing: decide with the splash work |
| Skip | 14 | Arch-only (mkinitcpio, Limine, pacman), or Fedora has its own mechanism |
| **Total** | **112** | |

## Per file

### Installed (9)

| File | How |
|---|---|
| `udev/rules.d/*` (5) | `install_udev` copies the tree's rules (PR #124) |
| `sysctl.d/90-omarchy-file-watchers.conf` | `fedora/system/sysctl` copy, same content |
| `pam.d/omarchy-login` | `install.sh` greetd setup |
| `profile.d/omarchy.sh` | `install.sh` |
| `sudoers.d/omarchy-theme-browser` | `install.sh` |

### Drifted (1)

| File | Difference | Recommendation |
|---|---|---|
| `sysctl.d/99-omarchy-sysctl.conf` | Port: swappiness 150, vfs_cache_pressure 50, page-cluster 0, mtu_probing. Upstream: swappiness 1, page-cluster 0, BBR+fq, watermark boost 0 and scale 125, dirty bytes 64M/256M, mtu_probing | Install upstream's file and drop the port's copy. Fedora also runs swap on zram, which upstream's values are tuned for. `CONFIG_TCP_CONG_BBR=m` autoloads |

### Apply as written (66)

Each was checked against Fedora 45: the unit, binary or path it refers to
exists here, or the file is inert without its hardware or package.

**Kernel, memory and power**
- `sysctl.d/90-omarchy-arp.conf`, `99-omarchy-desktop.conf`,
  `99-omarchy-nmi-watchdog.conf`
- `tmpfiles.d/omarchy-thp.conf`, `omarchy-intel-hwp-boost.conf` (no-op off
  Intel HWP), `omarchy-zswap.conf` (Fedora already boots with zswap off, so
  this is parity only), `omarchy-power-profiles.conf`
  (power-profiles-daemon is what the port installs)
- `tmpfiles.d/omarchy-chromium.conf`, `omarchy-nopasswd-sudo.conf` (pairs with
  `omarchy-sudo-passwordless`, which exists here)
- `intel_lpmd/omarchy-mtl.xml`: inert unless passed with `-c`. intel-lpmd is
  installed

**systemd managers** (systemd-oomd and systemd-resolved are enabled on Fedora)
- `systemd/logind.conf.d/20-inhibit-delay.conf`,
  `30-lid-external-power.conf`
- `systemd/oomd.conf.d/10-omarchy.conf`
- `systemd/resolved.conf.d/10-disable-multicast.conf`, `20-docker-dns.conf`
- `systemd/system.conf.d/` (3), `systemd/user.conf.d/` (2)

**System units and drop-ins**
- `user.slice.d`, `user-.slice.d`, `user@.service.d/10-faster-shutdown.conf`,
  `user@.service.d/20-omarchy-memory.conf`
- `systemd-{suspend,hibernate,hybrid-sleep,suspend-then-hibernate}.service.d`
  (4): `omarchy-system-login-recover` exists here
- `greetd.service.d/10-omarchy-wait-drm.conf`: `omarchy-system-wait-drm`
  exists here
- `systemd-user-sessions.service`: a full override whose only change from
  Fedora's unit is dropping `network.target` from `After=` (diffed against
  systemd 258 on F45)
- `ldconfig.service.d`: dnf runs ldconfig through glibc's file triggers, as
  pacman does, so the rationale holds
- `plocate-updatedb.service.d`, `snapper-cleanup.service.d`,
  `docker.service.d` (moby-engine keeps the unit name),
  `thermald.service.d` (inert, thermald not installed),
  `proc-sys-fs-binfmt_misc.mount.d`, `systemd-binfmt.service.d`

**User units** (uwsm is installed, so `wayland-wm@hyprland.desktop.service`
and `session.slice` exist; flatpak is installed)
- `systemd/user/app-models.slice`,
  `omarchy-agent-local-model-.service.d`, `session.slice.d`,
  `wayland-wm@hyprland.desktop.service.d`, `xdg-document-portal.service.d`

**Desktop and tools**
- `xkb/rules/evdev`, `xkb/symbols/omarchy`: fixes Shift+Caps Compose
- `pipewire/client.conf.d`, `pipewire/jack.conf.d` (rtkit)
- `wireplumber/wireplumber.conf.d/50-cix-sky1-audio.conf` (inert off CIX
  Sky1)
- `NetworkManager/conf.d/omarchy-connectivity.conf`: replaces Fedora's
  fedoraproject.org check with the endpoint the network panel opens for
  captive portals
- `NetworkManager/conf.d/omarchy-wifi-powersave.conf` and
  `dispatcher.d/90-omarchy-wifi-powersave`: the pair with
  `99-omarchy-wifi-powersave.rules` (PR #124). The dispatcher must be
  executable and relabelled (`restorecon`) to run under NetworkManager's
  SELinux domain
- `fastfetch/config.jsonc` (fastfetch reads `/etc/fastfetch/`),
  `gnupg/dirmngr.conf`, `mise/conf.d/` (2), `xdg/kitty/kitty.conf`
  (inert, kitty not installed)
- `docker/daemon.json`
- `security/faillock.conf` (`deny = 10`). It replaces the `pam` package's
  `%config(noreplace)` file, so dnf keeps it and writes `.rpmnew` alongside
- `sudoers.d/` (9 besides theme-browser): every helper they name exists in
  `/usr/bin`. Install mode 0440 and check each with `visudo -cf`. One caveat:
  `omarchy-locale-generate` edits `/etc/locale.gen` and runs Arch's
  `locale-gen`, which Fedora does not have (glibc langpacks instead). The
  grant is harmless, but the helper needs a Fedora override. That is a
  separate gap

### Adapt (9): how each was resolved

| File | Problem on Fedora | Resolution |
|---|---|---|
| `cups/cups-files.conf` | `User 209` / `Group 209` is Arch's cups UID; Fedora runs filters as `lp` (4). Copied as is, printing breaks **Skip.** Upstream no longer installs cups-browsed (it left the base packages, and migration 1788009111 removes it); Fedora ships it disabled, which is the same end state. Running it unprivileged would also need an SELinux label for `/var/cache/cups-browsed` (`var_t`, not writable by the cups domain) |
| `cups/cups-browsed.conf` | Fine alone. It is one set with the three below **Skip**, with the set |
| `systemd/system/cups-browsed.service.d/10-omarchy.conf` | Runs cups-browsed as a non-root user, which needs `SystemGroup` above **Skip**, with the set |
| `sysusers.d/omarchy-cups-browsed.conf` | Creates that user **Skip**, with the set |
| `systemd/system/ufw.service` | Full override with `ExecStart=/usr/lib/ufw/ufw-init`; Fedora's is `/usr/libexec/ufw/ufw-init`. Copied as is, ufw breaks **Skip.** The port keeps Fedora's firewalld (decided 9 December), which is the enabled firewall; ufw is installed but disabled |
| `modprobe.d/omarchy-usb-autosuspend.conf` | `usbcore` is built into Fedora's kernel (`CONFIG_USB=y`), so a modprobe option never applies **Install as written.** The file is just as inert on upstream's kernel, where usbcore is built in too (upstream says so in `install/hardware/samsung/galaxy-book4-edge-14.sh`). Upstream sets `usbcore.autosuspend=-1` on the command line only for that board, so a global kernel argument would go beyond upstream |
| `systemd/logind.conf.d/10-ignore-power-button.conf` | `HandlePowerKey=ignore` assumes Omarchy handles the key. Upstream's desktop does, but the port's SDDM login screen does not, so the power button does nothing there. That was seen on a real machine (9 December), with the login screen not appearing **Install.** `fedora/sddm/hyprland.lua` now binds `XF86PowerOff` to `systemctl poweroff` (polkit allows it for the active greeter session), and the desktop binds it to the power menu as upstream does. Upstream's own greetd greeter has no such binding |
| `systemd/journald.conf.d/10-omarchy.conf` | `SystemMaxUse=100M` keeps about a day of boots: on its first boot journald vacuumed the older logs, which removed the evidence needed to diagnose a login-screen failure on the same machine | **Port** (10 December): `install.sh` installs `fedora/system/journald/10-omarchy-fedora.conf`, with `SystemMaxUse=500M` (about ten days of boots) and upstream's `RuntimeMaxUse=32M`. Upstream's reason for a cap (journal watchers such as `omarchy-crash-watch` mapping journal files into RAM on 8 GiB machines) still holds at 500M: the watcher used 12 MB on a 75 MB journal, mostly reclaimable file cache. Migration `1795784791`, which vacuums to 100M, is listed as skip |
| `NetworkManager/dispatcher.d/90-omarchy-resync-time` | Restarts systemd-timesyncd; Fedora uses chrony, which ships its own NetworkManager dispatcher (`20-chrony-onoffline`) **Skip**: nothing to add |

### Splash (13): decide with the boot-splash work

The port keeps Plymouth (dracut has no `omarchy-splash` hook). These files
coordinate the hand-off between the graphical session, the login screen and
the shutdown splash. They are only worth installing once the port settles the
splash: either upstream's `omarchy-splashd` in a dracut module, or a decision
to stay on Plymouth and wire `default/splash/shutdown-handoff` into it.

`systemd/system/omarchy-shutdown-splash.service`, `omarchy-splash-hold.service`,
`plymouth-{halt,kexec,poweroff,reboot}.service` (4, full overrides of
Fedora's Plymouth units), `greetd.service.d/20-omarchy-shutdown-splash.conf`,
`session-.scope.d/10-omarchy-shutdown-splash.conf`,
`user@.service.d/30-omarchy-shutdown-splash.conf`, `pam.d/greetd-greeter`,
`plymouth/plymouthd.conf` (the port writes its own, selecting its theme),
`initcpio/hooks/omarchy-splash`, `initcpio/install/omarchy-splash`.

### Skip (14)

| Files | Why |
|---|---|
| `initcpio/install/omarchy-kms`, `omarchy-slim-hwdb` | mkinitcpio; the port's dracut config covers early KMS |
| `mkinitcpio.conf.d/*` (7) | mkinitcpio |
| `limine-entry-tool.d/*` (2) | Limine; the port boots with GRUB |
| `systemd/system/omarchy-shutdown-ramfs.timer` | Generates mkinitcpio's shutdown ramfs |
| `tmpfiles.d/linux-modules-cleanup.conf` | Arch's kernel-modules-hook |
| `nsswitch.conf` | Fedora's is authselect's symlink (`/etc/authselect/nsswitch.conf`) and already resolves mDNS (nss-mdns installed) |

`cups-files.conf`, `ufw.service`, the USB autosuspend file and the time-resync
dispatcher must not be copied as written either; they are counted under Adapt.

## Recommended implementation

1. **Install the tree the way the package does, minus a skip list.** Add
   `install_upstream_etc` to `install.sh`, run on install and on every
   `--update`, beside `install_udev`. It copies `upstream/etc` into `/etc`,
   excluding a `fedora/mappings/upstream-etc.conf` that lists every Skip and
   Splash path and each Adapt file handled separately, with a reason per
   line, like `upstream-migrations.conf`. Copy with `install -m` per file
   (0440 for sudoers after `visudo -cf`, 0755 for dispatcher scripts), then
   run `restorecon`, `systemctl daemon-reload`, `systemd-sysctl`,
   `systemd-tmpfiles --create` on the new files, and `udevadm control
   --reload`. New upstream files then reach Fedora by default, and a static
   test fails when a sync adds an `etc/` file the list does not mention, the
   same way the package-mapping test works.
2. **Retire the port's own copies** (`fedora/system/sysctl/*`, the hand-copied
   sudoers, `install_udev`'s upstream loop) in favour of step 1, which fixes
   the sysctl drift.
3. **Adapt**: done, see the Adapt table.
4. **Migrations**: no `run` lines needed. Every machine has already marked
   the migrations that only waited on an `etc/` file as done: existing installs
   mark skipped migrations done on each update, and a fresh install marks every
   shipped one. A `run` line would change nothing. Their effect arrives through
   step 1 instead, which installs the files and reloads sysctl, tmpfiles, udev
   and units itself. A future migration of this kind shows up in the sync PR's
   report and gets a `run` line there, as `1796630073.sh` did.
5. **Splash** stays with the boot-splash decision.

Risks: logind, oomd and slice drop-ins change system behaviour on every
machine at its next update. The power button now opens the power menu on
the desktop and powers off at the login screen, as before; only a text console
ignores it. That is the point
of the exercise, but the release note should list them. Each `omarchy update`
takes a snapshot first, so a bad drop-in can be rolled back.
