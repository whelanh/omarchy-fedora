# Agent notes

## Reference repos

Projects that solved a similar problem, worth reading on GitHub (`gh`) before
writing code; cite what you rely on:

- `AndrewGaspar/omedora` (clone at `~/Downloads/omedora`): the **first place
  to look**. A Fedora port of Omarchy 4 that works well, and the source of
  much of this port's update flow and its Stable / Edge channels
  (`docs/CHANNELS_DESIGN.md`). It is a
  direct fork: a patch stack rebased onto pinned upstream releases, editing
  upstream files in place (Fedora dispatch at the top of `bin/` scripts,
  gates inside migrations). This port instead vendors upstream unedited,
  syncs nightly and shims from `fedora/`. So borrow its solutions and
  findings, and translate the mechanism. See the maintenance skill for where
  to look.
- `olafkfreund/nixarchy`: Omarchy vendored for NixOS, with the same "vendor
  upstream, shim the distro parts" design.
- `basecamp/omakub`: the Ubuntu sibling of Omarchy.
- `ublue-os/packages` and `ublue-os/bluefin`: Fedora COPR RPM specs, system
  files and a Fedora desktop build.

## Working rules

- **If Omarchy offers it, the port should too.** The goal is to mimic upstream
  Omarchy as closely as possible, for every user of the port: they have
  different hardware, and different boot and login setups. Never decide that
  something does not matter from what the owner's laptop has or uses. A missing
  package or mapping is a question to investigate (can it be packaged, built
  with bundled or patched dependencies, or mapped to another Fedora name?), not
  an answer. omedora skipping something is not a reason to skip it here.
- **The owner's machine runs Edge.** It installs the port from the
  `omarchy-fedora-edge` RPM (COPR `whelanh/omarchy`), which
  `.github/workflows/copr-edge.yml` rebuilds on every push to `main`. So a
  merged PR reaches the machine on its next `omarchy update`. A branch
  reaches it only when the owner chooses to install a test RPM of it (see the
  maintenance skill). Do branch and PR work in a `git worktree` in the
  scratchpad, and leave `~/Downloads/omarchy-fedora` on `main`: it is a
  development copy now, and running its `install.sh` on the machine still
  applies that branch's configuration steps.
- **Never merge a PR.** Open it, keep it a draft while it is untested on a
  real machine, and say what was and was not tested.
- **No passwordless sudo.** For root-only state, give the owner the exact
  command, or a script in their home directory for anything longer.
- **Run every migration that can work on an x86_64 Fedora machine.** In a
  sync PR, give a migration a `run` line whenever it could work on some
  Fedora install of the port, even if it does nothing on the owner's AMD plus
  NVIDIA laptop. `skip` only when it cannot work on Fedora at all (pacman,
  Arch boot tooling, aarch64, a file the port never installs). Prefer
  installing upstream's `etc/` files that work on Fedora to leaving them out.
- **Running from another machine.** The morning update can run from an Arch
  Omarchy laptop through a Fedora distrobox: `docs/REMOTE_MORNING_UPDATE.md`.
  Never run the port's `install.sh` or its update commands on a non-Fedora host.
- **Procedures** (a failed upstream sync, adding a COPR package, upstream
  `etc/` files and migrations, testing on the real machine, recovering from a
  bad update): the `omarchy-fedora-maintenance` skill,
  `.claude/skills/omarchy-fedora-maintenance/SKILL.md`.
- **The routine morning pass** (review the nightly sync PRs, confirm the
  publish, update the COPR apps): the `omarchy-fedora-morning-update` skill,
  `.claude/skills/omarchy-fedora-morning-update/SKILL.md`.
