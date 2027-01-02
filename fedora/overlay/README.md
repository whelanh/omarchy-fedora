# Fedora overlay for upstream `bin/`

`omarchy update` on Fedora runs **upstream's own `bin/omarchy-update`**: its
screens, logging, sudo keepalive, snapshot, migrations, mise step and restart
prompt. Only the steps that drive pacman are replaced. Building the overlay
reads the vendored `upstream/` tree and never edits it: `install.sh` (and so
every `omarchy update`) generates the replacements in a staging directory and
installs them into `/usr/share/omarchy/bin` after copying the tree. (The
update's package step can still refresh `upstream/` itself: a git checkout
fast-forwards, and an archive install downloads upstream's tarball.)

There are two kinds of replacement:

| Kind | Where | Used for |
|---|---|---|
| Whole-file override | `bin/<name>` | Steps that are pacman/Arch-only end to end: keyring, AUR, orphans, cache prune, Apple Silicon graphics, the mkinitcpio log check, and the package step itself; `omarchy-update-boot`, the last step, which repeats what went wrong if the boot images could not be rebuilt; also `omarchy-locale-generate`, which installs a `glibc-langpack-<language>` because Fedora has no `locale.gen`; and the channel commands (`omarchy-channel-set`, `omarchy-channel-current`, `omarchy-version`, `omarchy-version-channel`), where the channel is the installed package, `omarchy-fedora` (Stable) or `omarchy-fedora-edge` (Edge), and a switch is a `dnf swap`; and `omarchy-boot-cmdline`, which still writes upstream's Limine drop-in but applies the system's groups to GRUB's BLS entries with `grubby` (refusing while booted into a snapshot, since `/boot` is outside the snapshots) |
| Targeted rewrite | `rewrites.py` | Scripts that are distro-neutral except for a pacman call or two: `omarchy-update` (AUR check, `script` guard, support link), `omarchy-update-restart` (the kernel check, via `helpers/omarchy-fedora-kernel-current`), `omarchy-system-login` (greetd's user is `greetd` on Fedora, `greeter` on Arch), `omarchy-agent-account-add` (whether an agent's desktop apps are in a repository), `omarchy-user-helper` (reads `sudo -l -U`'s answer, an upstream bug rather than a Fedora difference), and fingerprint setup, `omarchy-security-fingerprint` and `omarchy-setup-security-fingerprint-enroll` (Fedora package names, `rpm -qf`, the `omarchy-pkg-add` shim) |
| Helper | `helpers/<name>` | Fedora-only commands the rewrites call, installed alongside: `omarchy-fedora-kernel-current` succeeds while the running kernel is the newest one installed (dnf keeps old kernels, so upstream's "pacman no longer owns the running kernel" test never fires on Fedora) |

`@OMARCHY_FEDORA_ROOT@` in an override is replaced with the checkout's path.
An override holds the Fedora body and a Fedora `# omarchy:summary=` saying
what the command does on Fedora (that is what `omarchy ... --help` shows).
The rest of its metadata (args, `requires-sudo`, `hidden`) is copied from
upstream's current file when it is built, so it never falls behind.

## Keeping it in step with upstream

Nothing has to be done by hand when upstream edits a script the overlay
replaces:

- Overrides copy upstream's metadata (apart from their own summary) at build
  time, and their bodies are the Fedora behaviour, which upstream's edits to
  the pacman version do not change.
- Rewrites match the Arch command itself (`pacman -Qo`, `pacman -Qem`, the
  Discord link), not the line around it, so they keep applying when upstream
  reshapes the code. Replayed against all 20 upstream versions of these
  scripts since September 2026, none needed a hand edit. A rule with nothing
  left to match is simply done.

`fedora/scripts/lib/overlay.py check` (in `fedora/tests/static.sh`, so in
every sync) fails only when a decision is needed:

- a rewritten script still calls pacman after every rule ran: upstream added
  a new kind of call, so add a rule to `rewrites.py`;
- a step that upstream's `omarchy-update` runs calls pacman and has no
  override: upstream added a step, so add `bin/<step>`;
- upstream deleted a script that has an override: delete the override.

The upstream-sync PR includes `overlay.py report`: the result of the check,
any steps upstream's update gained (and whether they call pacman), and, for
information only, upstream's diffs to the scripts the overlay replaces.

## The package step

`bin/omarchy-update-system-pkgs` runs `fedora/scripts/update-system-pkgs.sh`.
That script takes the place of upstream's `pacman -Syu`, which also delivers
the new Omarchy tree:

1. fast-forward this checkout (`git pull --ff-only`, see UPDATING.md),
2. `dnf upgrade` (best-effort, in its own systemd scope),
3. `install.sh --update`: reinstall the Omarchy tree and this overlay,
4. run the Fedora migrations (`fedora/migrations/`),
5. mark the upstream migrations Fedora skips as done
   (`fedora/mappings/upstream-migrations.conf`).

Upstream's `omarchy-migrate` then runs the remaining upstream migrations as
the next step of `omarchy-update`.
