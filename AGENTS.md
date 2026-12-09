# Agent notes

## Reference repos

Projects that solved a similar problem, worth reading on GitHub (`gh`) before
writing code; cite what you rely on:

- `AndrewGaspar/omedora` (clone at `~/Downloads/omedora`): the **first place
  to look**. A Fedora port of Omarchy 4 that works well, and the source of
  much of this port's update flow and the coming Channels design. It is a
  direct fork: a patch stack rebased onto pinned upstream releases, editing
  upstream files in place (Fedora dispatch at the top of `bin/` scripts,
  gates inside migrations). This port instead vendors upstream unedited,
  syncs nightly and shims from `fedora/`. So borrow its solutions and
  findings, and translate the mechanism. See the maintenance skill for where
  to look.
- `elpritchos/omadora` (not omedora): a minimal Fedora Hyprland install based
  on Omarchy, last updated October 2026.
- `olafkfreund/nixarchy`: Omarchy vendored for NixOS, with the same "vendor
  upstream, shim the distro parts" design.
- `basecamp/omakub`: the Ubuntu sibling of Omarchy.
- `ublue-os/packages` and `ublue-os/bluefin`: Fedora COPR RPM specs, system
  files and a Fedora desktop build.

## Working rules

- **The checkout is the owner's live machine.** `omarchy update` runs
  `install.sh` from whatever branch `~/Downloads/omarchy-fedora` has checked
  out. Do branch and PR work in a `git worktree` in the scratchpad, and
  leave the checkout on `main`. A branch reaches the machine only when the
  owner chooses to test it. (Phase 2 of `docs/CHANNELS_DESIGN.md` will install
  the port from an RPM instead; revise this rule then.)
- **Never merge a PR.** Open it, keep it a draft while it is untested on a
  real machine, and say what was and was not tested.
- **No passwordless sudo.** For root-only state, give the owner the exact
  command, or a script in their home directory for anything longer.
- **Procedures** (a failed upstream sync, adding a COPR package, upstream
  `etc/` files and migrations, testing on the real machine, recovering from a
  bad update): the `omarchy-fedora-maintenance` skill,
  `.claude/skills/omarchy-fedora-maintenance/SKILL.md`.
