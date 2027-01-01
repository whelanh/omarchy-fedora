---
name: omarchy-fedora-morning-update
description: The owner's routine morning pass over this Fedora port. Review the nightly upstream sync PRs (Edge, and Stable when upstream tags a release): settle each new etc/ file and migration so the PR can merge. After the owner merges, confirm the packages published. Then review the nightly COPR app updates PR, or run the updater (auto-update.sh) by hand when that failed. Use when the owner asks for "the morning update", "morning steps", or to check what the nightly sync brought in.
---

# The morning update

A routine pass, usually once a day. It has four steps:
1. Review the nightly sync PRs.
2. Hand them to the owner to merge.
3. Confirm the packages published.
4. Review the nightly update of the first-party COPR apps.

**Not on the owner's Fedora laptop?** This also runs from a regular Arch
Omarchy laptop with a Fedora distrobox. Read `docs/REMOTE_MORNING_UPDATE.md`
first: it has the one-time setup (tools, `gh` and `copr-cli` logins, the
reference clones), the steps that cannot be done there, and the standing
holds. Everything below applies unchanged otherwise. `<scratchpad>` below is
any temporary directory outside the checkout.

The always-on rules are in `AGENTS.md`:
- Never merge a PR.
- Run every migration that can work on an x86_64 Fedora machine, even if it
  does nothing on the owner's laptop (see `AGENTS.md`).
- Do the work in worktrees in the scratchpad, and leave the checkout on `main`.
- There is no passwordless sudo.

The detailed procedures are in `omarchy-fedora-maintenance`. Read the parts it points to when a step needs them.

The sync PR and `auto-update.sh` are **independent**:
- The sync PR vendors upstream Omarchy's own files (`upstream/`, `upstream-stable/`).
- `auto-update.sh` follows each first-party app's own GitHub releases (the ~44 specs in `fedora/rpm/`).

Neither waits on the other.

## Keep the owner from waiting

- **The app updates normally ran overnight** (step 4), and need only a look at
  their PR. When they have to be run by hand, start them first, in the
  background, in a worktree of their own: COPR's queue alone can take ten minutes.
- **Say when a PR can be merged as soon as its checks pass.** Do not hold that
  back for the app updates, and do not wait on COPR with that news unsent.
  Finish the turn instead: a background command reports when it ends.
- Run independent checks side by side: the static suite with
  `fedora/tests/static-parallel.py`, and container tests together.
- Fetch and pull one at a time. Worktrees share one repository, so two at once
  can make a pull fail; check that `main` has the merge before submitting from it.
- Run one `submit-builds.sh` or `auto-update.sh` at a time: each clears the
  SRPMs the other may be using.

## 1. Find what the night brought

```
gh pr list -R whelanh/omarchy-fedora --state open
gh issue list -R whelanh/omarchy-fedora --state open --search 'Upstream sync conflict in:title'
gh run list -R whelanh/omarchy-fedora -L 10
```

- **No sync PR:** upstream did not change. Go to step 4.
- **"chore(upstream): sync Omarchy quattro"** (branch `upstream-sync`): Edge. This is the usual case.
- **"chore(upstream-stable): sync Omarchy vX.Y.Z"**: a new upstream release, for Stable. Read the maintenance skill's "A new upstream release". Suggest the owner tests it on the VM before merging, since it changes things for every Stable user.
- **An issue instead of a PR:** the sync failed. Follow the maintenance skill's failed-sync procedure.
- **A red `integration-test`, `copr-edge` or `copr-stable` run on `main`:** this comes first. A broken publish means nobody gets updates.

## 2. Review the sync PR

Read the PR body and its file list:

```
gh pr view <n> -R whelanh/omarchy-fedora --json body,files,statusCheckRollup
```

The body reports five things:
- the classification;
- the overlay check ("every pacman step of upstream's update is covered");
- **new upstream migrations**, with their run/skip/review decision;
- **new upstream `etc/` files**, with their verdict;
- **new hardware leaves** in `install/hardware/all.sh`, with their verdict.

### New `etc/` files

- The report's leading word is the verdict that already applies. A directory line in `fedora/mappings/upstream-etc.conf`, such as `sudoers.d/ install`, may cover a file already.
- `unlisted` needs a line.
- For an `install`, check that what the file names exists on Fedora. Example: a sudoers rule's binary path. `/usr/sbin` is a symlink to `bin` on Fedora 42 and later, so `/usr/bin/iw` exists.
- See the maintenance skill's `etc/` section.

### New hardware leaves

Upstream's per-machine fixes. A leaf upstream marks aarch64 needs nothing. Any other leaf shows as `unlisted` and needs a line in `fedora/mappings/upstream-hardware.conf`:
- `run` when it works on Fedora: its packages resolve through `menu-packages.conf` (check them as for migrations, below), and its files and boot parameters have Fedora equivalents;
- `first-install` for a default rather than a fix;
- `skip`, with the reason, otherwise.

New machines get a `run` leaf from install.sh. Existing ones get it only through upstream's own migration for it. That migration usually just sources the leaf, so when the leaf is `run`, add a `run` line for the migration as well.

### New migrations

`run` and `skip` from the default rule usually stand. Read the hardware ones (`omarchy-hw-*`) rather than judging by their title; the owner's policy is to run them.

**`review`** means the migration installs packages through `omarchy-pkg-add`. `fedora/scripts/lib/pkg.sh` passes a name that is not mapped straight to dnf. So check every package name it adds:

```
dnf repoquery -q --qf '%{name} %{repoid}\n' <arch-name>
dnf repoquery -q --qf '%{name} %{repoid}\n' --whatprovides <arch-name>
```

A name Fedora spells differently needs a line in `fedora/mappings/menu-packages.conf` (`arch|fedora|fedora-name||||`). Keep `fedora/mappings/packages.yaml` in step with it.

A package Fedora lacks becomes `unavailable` in both files; the shim then warns and skips it. Example: RPM Fusion-only packages such as `libva-intel-driver`.

If every name resolves, add a `run` line with the reason to `fedora/mappings/upstream-migrations.conf`. Otherwise add a `skip` line with the reason.

The `run` line must go **in the sync PR**: the static tests check that the migration exists in a vendored tree. Without the mapping fix, a `run` migration fails on every update and retries forever.

Test it before pushing:

```
bash fedora/tests/upstream-migrations-runtime.sh -v upstream/migrations/<file>
bash fedora/scripts/lib/upstream-migrations.sh report upstream/migrations/<file>
```

Then test the real package install in a container. Run it the way the migration calls it:

```
podman run --rm --security-opt label=disable -v <worktree>:/src:ro \
  registry.fedoraproject.org/fedora:45 bash -c '
  export MENU_PACKAGES_CONF=/src/fedora/mappings/menu-packages.conf
  . /src/fedora/scripts/lib/pkg.sh
  omarchy_pkg_install <names...>; echo rc=$?'
```

### Pushing fixes to the sync PR

Work on the PR's own branch, in a worktree:

```
git fetch origin upstream-sync
git worktree add <scratchpad>/sync-wt origin/upstream-sync -B upstream-sync
```

Run `python3 fedora/tests/static-parallel.py` and compare its pass count with `main`'s. Commit, push to `upstream-sync`, and comment on the PR. The comment says:
- what you decided for each item;
- what you tested;
- what you did not test. For example, the owner's laptop is AMD plus NVIDIA, so Intel-only migrations do nothing there.

**Tell the owner to merge the same day.** The next nightly run resets `upstream-sync` (peter-evans/create-pull-request) if upstream changed again, and drops the pushed commits.

Remove the worktree and the local `upstream-sync` branch afterwards.

## 3. After the owner merges

Pull `main` in the checkout (`git pull --ff-only`). Then confirm the publish runs on the merge commit:

```
gh run list -R whelanh/omarchy-fedora -L 6 --json workflowName,status,conclusion,headSha
```

- `copr-edge` runs when a push changes `upstream/` or the Fedora layer;
  `copr-stable` when it changes `upstream-stable/` or the Fedora layer (see
  the `paths:` in each workflow; `fedora/tests/` and the other `fedora/rpm/`
  specs count for neither). So an Edge sync PR publishes only Edge, and a
  docs-only merge publishes nothing.
- A green `copr-edge` or `copr-stable` run means the build was **submitted**, not
  finished; COPR can take another 15 minutes. Before telling the owner to
  update, check `copr-cli list-builds whelanh/omarchy | head` or, without that
  login, `dnf --refresh repoquery omarchy-fedora-edge` for the merge commit.
- `integration-test` should pass.
- Edge machines, the owner's laptop included, get the change on their next `omarchy update`. Say what that update will do: the migrations that will run, and the files that will be installed.

## 4. Update the first-party COPR apps

`.github/workflows/copr-app-updates.yml` does this every night at 04:00 UTC: it
bumps the specs that are behind, builds each in a container, submits them only
if all of them build, and opens the draft PR "chore(copr): update ..." from the
branch `copr-app-updates`. In the morning, look at how it ended:

```
gh run list -R whelanh/omarchy-fedora --workflow copr-app-updates.yml -L 3
gh pr list -R whelanh/omarchy-fedora --head copr-app-updates
gh issue list -R whelanh/omarchy-fedora --search 'in:title "Nightly COPR app updates failed"'
```

- **A PR whose builds all succeeded:** the packages are published already. Read
  the diff; the owner can merge. GitHub holds the checks of a PR a workflow
  opened until someone approves them, so run the static suite on it here too.
- **A PR with a failed build:** fix the spec on its branch, submit that package
  with `submit-builds.sh`, and only then is it ready to merge.
- **An issue:** nothing was merged, and usually nothing was submitted. Read the
  log in it, and run the updater by hand, below, fixing the spec on the way. Or
  put the fix alone in a PR and, once it is merged, repeat the nightly run:
  `gh workflow run copr-app-updates.yml -R whelanh/omarchy-fedora`. Close the
  issue afterwards.
- **No PR and a green run:** nothing to update, or the last PR is still open and
  the night was skipped (the run says so). Merge that PR the same day.
- The run's summary has the plan, with the held packages and the drift report
  ("How to read the plan", below).

### By hand

Run it on a branch in a worktree, in the background.
There is no need for a `--dry-run` first: the real run prints the same plan, and
edits no files when there is nothing to bump.

```
git worktree add -b copr-app-updates <scratchpad>/au-wt origin/main
cd <scratchpad>/au-wt && bash fedora/rpm/copr/auto-update.sh --yes --verify
```

`--verify` builds each bumped package in a Fedora container first, and submits
nothing unless all of them build. If one fails, read its log, fix the spec (a new
build dependency is the usual cause), build it again with
`bash fedora/rpm/verify-in-containers.sh <pkg>`, and submit all the bumped
packages with `bash fedora/rpm/copr/submit-builds.sh <pkg>...`.

How to read the plan:

- **`BUMP`** rows: the apps this run updates.
- **`HELD`**: deliberate. The reason is in `manifest.yaml`'s `hold:`.
- **"ok (ahead of latest release)"**: fine.
- **"would delete: …"**: the retired packages pruned from COPR on every real run. This is normal.
- **Stale mappings / unmapped:** check before believing it. The drift check counts both upstream's package lists and the dependencies of upstream's own packages (`check-upstream-deps.sh --list`). If that fetch failed, those dependency mappings show as stale again: `sudo`, `curl`, `omarchy-speedtest` and so on. Never retire a package only because this report says so. Check `upstream/install/*.packages` (now split per architecture) and the PKGBUILDs first.
- **Stale omarchy-pkgs pins:** a manual review (see the script's NOTE).

It submits and watches the COPR builds, which takes minutes. It uses the owner's `copr-cli` and `gh` logins.

It edits the bumped specs, `fedora/rpm/manifest.yaml` and `COMPATIBILITY.md`, and **does not commit**. When it finishes:

1. Check the log: every build succeeded, or failures were retried.
2. Run the static suite (`python3 fedora/tests/static-parallel.py`).
3. Commit the edits ("chore(copr): update <apps>").
4. Push and open a PR that lists each version change and the COPR build results.

Before starting, check that an earlier run has not already left a PR:
`gh pr list --state open` and `git ls-remote --heads origin copr-app-updates`.
If a session ends after the builds succeed but before the commit, COPR has the
builds and `main` still has the old specs: run it again on a fresh branch (it
rebuilds the same versions, which is harmless). A build COPR still lists as
`running` after its builder log says `RPMResults finished` is COPR lagging;
wait rather than resubmit.

Without the commit, the next run tries the same bumps again. The PR does not rebuild anything on merge: the builds already ran from the worktree.

### Standing holds

Check these on each pass and report any change (details in
`docs/REMOTE_MORNING_UPDATE.md`):
- `omarchy-splashd`: held in the manifest, for an aquamarine API.
- The `github-cli` and `python-yaml` "stale mappings" are false positives.

## 5. Report to the owner

A short summary:
- what the sync brought, and what you decided or fixed in it;
- the PRs waiting for the owner, with which can merge now and which need a VM test first;
- what the app updates did;
- anything to watch on the owner's next `omarchy update`.

Clean up worktrees and local branches of merged PRs. GitHub deletes the remote branches on merge.
