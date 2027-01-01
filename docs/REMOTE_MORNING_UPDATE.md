# Running the morning update from another machine

The morning update (`.claude/skills/omarchy-fedora-morning-update/SKILL.md`)
is normally run by Claude Code on the owner's Fedora laptop. This page is for
running it somewhere else: a regular Arch Omarchy laptop, with a **Fedora
distrobox** supplying `dnf`, `rpmbuild` and `copr-cli`.

Everything the procedure needs is in this repository: the two skills in
`.claude/skills/`, `AGENTS.md` for the working rules, and this page for the
setup. Nothing depends on the owner's Fedora machine or on Claude's memory
files, which stay on the machine that wrote them.

## What changes, and what does not

The procedure is the same four steps. Only the environment differs:

| | Owner's Fedora laptop | Arch laptop + Fedora distrobox |
|---|---|---|
| Where Claude Code runs | the host | **inside the distrobox** (see below) |
| Review the sync PR, fix mappings | yes | yes, unchanged |
| `static.sh` (or `static-parallel.py`), migration report and runtime test | yes | yes, inside the distrobox |
| Package checks (`dnf repoquery`, install in a container) | yes | yes; the distrobox is itself a disposable Fedora 45 |
| Review the nightly COPR app updates PR | yes | yes; the builds run on GitHub |
| `auto-update.sh` by hand, when the nightly run failed | yes | yes, but without `--verify` (below); needs the `copr-cli` login |
| Check what the owner's machine will do on `omarchy update` | by looking at it | **not possible**: say "not checked on the machine" |
| Install a test RPM of a branch | owner runs it | not possible; keep PRs draft and say what was not tested |

The rules in `AGENTS.md` still hold: **never merge a PR**, keep PRs draft while
untested on a real machine, and work in worktrees.

**Never run this port's `install.sh`, `omarchy-fedora-*` commands or
`omarchy update` of the port on the Arch host.** They would apply Fedora
configuration to an Arch system. Run everything in the distrobox. The one
exception is `omarchy-fedora-morning`, the launcher below: it is not part of
the port and only starts Claude Code in the distrobox.

## One-time setup

On the Arch host:

```sh
# 1. A Fedora 45 container. Fedora 45 matches the owner's machine, the COPR
#    chroots (fedora-45-x86_64, fedora-rawhide-x86_64) and the container tests.
distrobox create --name omarchy-fedora --image registry.fedoraproject.org/fedora:45
distrobox enter omarchy-fedora
```

Inside the distrobox (the home directory is shared with the host, so a
checkout and logins made here are visible on both):

```sh
# 2. Tools. copr-cli, rpm-build, python3-pyyaml and cargo are the COPR
#    tooling's prerequisites (fedora/rpm/copr/README.md); gh and git for the
#    PRs; git-subtree for a failed sync; the copr command for repoquery of
#    COPR packages.
sudo dnf install -y git gh copr-cli rpm-build python3-pyyaml cargo jq curl \
  git-subtree diffutils findutils util-linux 'dnf-command(copr)'

# 3. The repositories. The reference clone is read by the maintenance skill.
mkdir -p ~/Downloads
gh auth login
gh repo clone whelanh/omarchy-fedora ~/Downloads/omarchy-fedora
gh repo clone AndrewGaspar/omedora ~/Downloads/omedora
git -C ~/Downloads/omarchy-fedora config user.name  "<the owner's GitHub name>"
git -C ~/Downloads/omarchy-fedora config user.email "<the owner's GitHub email>"

# 4. COPR login. Create a token at https://copr.fedorainfracloud.org/api/
#    (it expires; the page shows the date) and paste it into ~/.config/copr.
copr-cli login
copr-cli whoami                  # must print the owner's COPR account

# 5. COPRs that `dnf repoquery` and the claude-code install below need.
sudo dnf copr enable -y nett00n/hyprland
sudo dnf copr enable -y whelanh/omarchy
```

That package list was checked on 17 December 2026 in a clean `fedora:45`
container: with it, `fedora/tests/static.sh` passes from a fresh clone
(667/0). Without a `gh` login, `auto-update.sh --dry-run` stops with an HTTP 403
from GitHub's rate limit, so the login in step 3 is required, not optional.

Install Claude Code inside the distrobox from the owner's COPR, enabled in
step 5:

```sh
sudo dnf install -y claude-code
```

Then, on the Arch host, install the launcher from the checkout:

```sh
install -Dm755 ~/Downloads/omarchy-fedora/docs/omarchy-fedora-morning \
  ~/.local/bin/omarchy-fedora-morning
```

From then on, `omarchy-fedora-morning` in a terminal upgrades the distrobox,
fast-forwards the checkout and starts Claude Code in it with the morning update
request. It calls `/usr/bin/claude` by path: Omarchy's `claude` wrapper is on
the shared `PATH` too, and does not work inside the container. It passes on the
Claude account Omarchy has selected. The `gh` and `copr-cli` logins made on the
host are visible in the distrobox, so step 3's `gh auth login` and step 4 are
only needed once.

Running Claude Code inside the container matters: its shell then has `dnf`,
`rpmbuild` and `copr-cli`, and the skills' commands run unchanged. Started on
the host, the Fedora tools would not be found.

Check the setup once before relying on it:

```sh
cd ~/Downloads/omarchy-fedora
gh auth status && copr-cli whoami
bash fedora/rpm/copr/auto-update.sh --dry-run | tail -20    # read-only
```

## Running the morning update

Run `omarchy-fedora-morning`, or start Claude Code in the checkout and say:
*"Please run the morning update process."* It reads the
`omarchy-fedora-morning-update` skill and follows it.
Read these notes first; they are the differences for this machine.

- **Pull first.** `git pull --ff-only` in the checkout before anything else,
  and fetch before creating a worktree. The owner's other machine may have
  merged or opened PRs since the last run.
- **"The scratchpad"** in the skills means any temporary directory outside the
  checkout. Use the one Claude Code provides, or `mktemp -d`. Work in
  `git worktree add` copies of `origin/main` or `origin/upstream-sync`, and
  leave the checkout on `main`.
- **Package checks in a container.** The skill's `podman run ... fedora:45`
  snippet checks that a migration's packages install. In the distrobox you
  are already in a Fedora 45 container, so run the same commands directly
  (`export MENU_PACKAGES_CONF=...; . fedora/scripts/lib/pkg.sh;
  omarchy_pkg_install <names>`) and treat the distrobox as disposable. Nested
  podman inside a distrobox is fiddly; avoid it unless you must.
- **No passwordless sudo on the owner's machine** is a rule about *that*
  machine. In the distrobox, `sudo` normally needs no password; do not
  use that to touch the Arch host.
- **The COPR app updates run on GitHub every night**
  (`.github/workflows/copr-app-updates.yml`), so there is normally nothing to
  build here: review the PR it opened, as step 4 of the skill says. That needs
  only the `gh` login.
- **When the nightly run failed**, prefer letting GitHub repeat it: open a PR
  with the fix to the spec (a missing build dependency, say, without the version
  bump), and once the owner has merged it,
  `gh workflow run copr-app-updates.yml -R whelanh/omarchy-fedora`.
- **Running the updater by hand here** differs in one step: `--verify` needs
  podman, which the distrobox does not have. Build in the distrobox instead:

  ```sh
  bash fedora/rpm/copr/auto-update.sh --yes --bump-only
  sudo dnf copr enable -y nett00n/hyprland
  sudo bash fedora/rpm/build-rpm-in-ci.sh <bumped packages>
  bash fedora/rpm/copr/submit-builds.sh <bumped packages>   # in the background
  ```

  First check that no earlier run was left half-finished: `gh pr list --state
  open` and `git ls-remote --heads origin copr-app-updates`. If a
  `copr-app-updates` PR is open, its builds already ran. If a run stopped
  between the builds and the commit, COPR has the builds and `main` the old
  specs; running it again on a fresh branch repairs that. A build COPR lists as
  `running` after its log says `RPMResults finished` is COPR lagging; wait.
- **Tell the owner what you could not test.** There is no real Fedora machine
  to run `omarchy update` on. The report's "anything to watch on the owner's
  next `omarchy update`" part is still needed, and it should say that nothing
  was tried on the machine.

## The owner's standing decisions

These were made in conversation and recorded in Claude's memory on the owner's
laptop. They apply on any machine and are repeated in `AGENTS.md`.

- **Run every migration that can work on an x86_64 Fedora machine**, even if it
  does nothing on the owner's AMD plus NVIDIA laptop (Intel-only,
  other-vendor or peripheral fixes). Mark `skip` only when it cannot work on
  Fedora at all: it calls pacman, waits for a file the port never installs,
  or is aarch64-only. The port is x86_64 only (`fedora/version.yaml`).
  Migrations that use `omarchy-boot-cmdline` silently do nothing on Fedora
  (GRUB, not Limine).
- **Install upstream's system files that work on Fedora** (`upstream/etc/...`
  from `omarchy-settings`) rather than leaving them out. When a migration waits
  on a file under `/etc`, check that `install.sh` lays it down.
- **A migration that waits (exit 75) forever must not be `run`.** It holds
  every later migration. If the file it waits for is one the port will never
  install, `skip` it and say so in the reason.
- **Do not start the Dev channel** (`docs/CHANNELS_DESIGN.md`, Phase 2 is
  finished). The routine work is the morning pass.

## Standing holds (as of 1 January 2027)

Update this section when one resolves.

- **`omarchy-splashd`** is held in `fedora/rpm/manifest.yaml` (`hold:`): it
  needs an API no released aquamarine has. The reason is in the manifest.
- **Stale mappings** (`github-cli`, `python-yaml`, `pinta`) are in `package-audit-baseline.conf`; the first two
  are false positives: upstream still uses both through `omarchy-pkg-add`.
  Leave them mapped.
  If the report lists many more stale mappings (`sudo`, `curl`, `perl`,
  `omarchy-speedtest`...), the fetch of upstream's own package dependencies
  failed (as on 18 December), or the parser truncated omarchy-dev's `depends`
  (fixed 19 December: a `)` in a comment ended the array); do not retire
  anything because of it.

## If something is wrong

- **`copr-cli` says the token is invalid or expired:** create a new one at
  https://copr.fedorainfracloud.org/api/ and run `copr-cli login`. GitHub has
  its own copy, for the nightly app updates and the Edge and Stable builds:
  renew that too, with
  `gh secret set COPR_API_TOKEN -R whelanh/omarchy-fedora < ~/.config/copr`.
- **`gh` says it is not logged in:** `gh auth login` inside the distrobox.
  `auto-update.sh` fails loudly on an API error rather than guessing.
- **A sync PR's CI shows `action_required`:** GitHub holds workflow runs on
  bot-authored PRs until the owner approves them. It is not a failure.
- **Anything about recovering the owner's machine** (snapper, the login
  screen) is in the maintenance skill and needs the owner at the machine.
