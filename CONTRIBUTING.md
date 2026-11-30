# CONTRIBUTING

Thanks for contributing to **Omarchy Fedora** — a Fedora adapter for Omarchy
Quattro.

## Core principles

1. **Upstream stays authoritative.** Never copy upstream desktop code into
   `fedora/`. Vendor upstream via `git subtree` (see UPSTREAM.md).
2. **Thin adapter.** Solve only Fedora-side problems here.
3. **No fork-and-diverge.** No `fedora/config/`, `fedora/themes/`,
   `fedora/shell/` duplicates of upstream.
4. **Prefer upstreamable abstractions.** If an abstraction benefits both Arch
   and Fedora (e.g. `omarchy_pkg_*`), propose it upstream rather than carrying
   a Fedora-only copy.
5. **No security bypass.** Never disable SELinux/systemd security/firewall to
   make something work.

## Change classification

Every upstream change you touch must be classified as one of:

1. Fedora-only → appropriate for the Fedora layer.
2. Distro-independent improvement → propose upstream.
3. Temporary compatibility patch → documented in `patches/README.md`, expected
   to disappear.

## Package changes

- Edit `fedora/mappings/packages.yaml` (and `repositories.yaml` if a new COPR).
- Never assume an Arch package == a Fedora package. Verify with
  `dnf info`, `dnf repoquery`, `dnf provides`.
- Every substitute needs a compatibility comment.

## Testing

- Run `bash fedora/tests/static.sh` before committing.
- Add offline tests where possible (syntax, mapping consistency).
- Destructive testing happens in a disposable Fedora VM, never a developer's
  daily system.

## Commits

Small, logically-separated commits, e.g.:

```
Add Fedora package abstraction
Add Fedora package mappings
Add Fedora COPR support
Add Fedora bootstrap
Add Fedora system integration
Add Quattro integration tests
Add upstream synchronization
```

## Reviewing contributor PRs

Land a contribution **through its PR**, with review fixes as commits on top of
the author's work — do not copy the files onto `main` and close the PR:

1. **Verify the diagnosis before the patch.** Reproduce the bug, or check the
   claim against the code. A plausible explanation is not a correct one; say so
   on the PR, with evidence, when it does not hold.
2. **Fetch the PR head and add commits on top.**
   ```bash
   git fetch origin pull/<n>/head
   git checkout -b review/<n> FETCH_HEAD
   # one commit per review finding, each with its own message
   git push -u origin review/<n>
   ```
   For a fork PR, push the fixes onto the contributor's branch instead
   (`git push <fork-url> HEAD:<branch>`); GitHub allows that while the author
   has "allow edits by maintainers" enabled. Merge the PR itself.
3. **Keep the author's commits and authorship.** Never force-push over them.
   Cherry-picking preserves the author but bypasses the PR, so use it only when
   the branch cannot be updated — then close the PR with a comment naming the
   commits that landed.
4. **Check automated review findings** (CodeRabbit, Vortex, …) against the
   code. Fix the ones that are real and reply with the reason on the ones that
   are not; a green test run does not prove a finding wrong.
5. **Run `bash fedora/tests/static.sh` on the result**, then merge with the
   fixes included, so the PR records what was reviewed and what changed
   afterwards. A merge commit is the default; squash only when the branch
   history is noise.
6. **Credit the author** in README's Contributors list when the change is
   theirs, however it was landed.

## Reporting phases

At the end of each phase, update docs and report: Completed, Remaining, Known
incompatibilities, Upstream dependencies, Fedora-specific patches, Tests
passed/failed.
