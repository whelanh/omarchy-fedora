#!/usr/bin/env python3
"""Build and check the Fedora overlay for upstream bin/ (see fedora/overlay/README.md).

  overlay.py build --root PATH --out DIR   write every overlay file into DIR
  overlay.py check [--upstream DIR]...     fail if the overlay needs a human
                                           (default: upstream/ and upstream-stable/)
  overlay.py report --base REV             markdown for the upstream-sync PR

Nothing here needs updating by hand when upstream edits a script the overlay
replaces:

- Whole-file overrides (fedora/overlay/bin) carry the Fedora body and, at most,
  a Fedora `# omarchy:summary=`. The rest of their metadata (args,
  requires-sudo, hidden, ...) is copied from upstream's current file at build
  time, so it always matches upstream.
- Rewrites (fedora/overlay/rewrites.py) match the Arch command itself, so they
  survive upstream reshaping the code around it; a rule with nothing left to
  match is simply done.

check fails only for what needs a decision: a pacman-family call left in a
rewritten script after every rule ran (upstream added a new kind of call), a
step of upstream's omarchy-update that calls pacman and has no override
(upstream added a step), or an override whose upstream script is gone. build is lenient: a rewritten
script that still calls pacman is reported on stderr and left out, so the
installer keeps upstream's copy; it exits 1 if anything was left out.
"""

import argparse
import importlib.util
import os
import re
import subprocess
import sys

sys.dont_write_bytecode = True  # keep the checkout clean (rewrites.py is imported)

REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
UPSTREAM_BIN = os.path.join(REPO, "upstream", "bin")
OVERLAY = os.path.join(REPO, "fedora", "overlay")
OVERLAY_BIN = os.path.join(OVERLAY, "bin")
# Fedora-only commands the overlay adds (no upstream counterpart), used by
# the rewrites. Installed next to the overlay with their own metadata.
OVERLAY_HELPERS = os.path.join(OVERLAY, "helpers")
PLACEHOLDER = "@OMARCHY_FEDORA_ROOT@"
MARKER = "# omarchy-fedora: generated from upstream bin/{name} by fedora/scripts/lib/overlay.py; do not edit.\n"
METADATA = re.compile(r"^# omarchy:")
# A call into pacman's family. Guarded calls (`omarchy-cmd-present pacman &&`)
# are fine: they never run on Fedora.
# The command itself, not a path (/var/lib/pacman/local, /etc/pacman.d) or a
# name that contains it (pacman_conf, wait_for_pacman_transaction).
ARCH_CALL = re.compile(r"(?<![/\w.-])(pacman(-key|-conf)?|paccache|makepkg|yay|paru)(?![/\w.-])")
GUARDED = re.compile(r"omarchy-cmd-present pacman &&")


def load_rewrites():
    spec = importlib.util.spec_from_file_location("rewrites", os.path.join(OVERLAY, "rewrites.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.REWRITES


def overrides():
    return sorted(n for n in os.listdir(OVERLAY_BIN) if not n.startswith("."))


def helpers():
    if not os.path.isdir(OVERLAY_HELPERS):
        return []
    return sorted(n for n in os.listdir(OVERLAY_HELPERS) if not n.startswith("."))


def read(path):
    with open(path) as f:
        return f.read()


def metadata(text):
    """{key: line} for a script's '# omarchy:key=value' lines, in order."""
    out = {}
    for line in text.splitlines(keepends=True):
        if METADATA.match(line):
            out[line[len("# omarchy:"):].split("=", 1)[0].strip()] = line if line.endswith("\n") else line + "\n"
    return out


def with_upstream_metadata(body, upstream):
    """The override with upstream's metadata, after the shebang.

    A key the override sets itself (normally only `summary`, to describe what
    the Fedora command does) wins; every other key comes from upstream.
    """
    own = metadata(body)
    merged = dict(metadata(upstream))
    merged.update(own)
    meta = list(merged.values())
    lines = [l for l in body.splitlines(keepends=True) if not METADATA.match(l)]
    shebang, rest = (lines[:1], lines[1:]) if lines and lines[0].startswith("#!") else ([], lines)
    if meta:
        while rest and not rest[0].strip():
            rest = rest[1:]
        rest = ["\n"] + meta + ["\n"] + rest
    return "".join(shebang + rest)


def arch_calls(text):
    """(line number, line) for each unguarded pacman-family call outside comments."""
    out = []
    for i, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#") or GUARDED.search(line):
            continue
        if ARCH_CALL.search(line):
            out.append((i, line.strip()))
    return out


def rewrite(name, rules, text=None):
    """Return (text, applied, leftovers) for upstream bin/<name>.

    applied: [(why, matches)] per rule. leftovers: arch_calls() after the rules.
    """
    if text is None:
        text = read(os.path.join(UPSTREAM_BIN, name))
    applied = []
    for pattern, new, why in rules:
        text, n = re.subn(pattern, lambda _m, new=new: new, text)
        applied.append((why, n))
    if not text.endswith("\n"):
        text += "\n"
    return text + "\n" + MARKER.format(name=name), applied, arch_calls(text)


def write(path, text):
    with open(path, "w") as f:
        f.write(text)
    os.chmod(path, 0o755)


def cmd_build(args):
    # The tree being packaged: upstream/ by default, upstream-stable/ for the
    # Stable RPM. Overrides take its metadata and rewrites its bodies, so the
    # overlay always matches the tree it is installed into.
    global UPSTREAM_BIN
    if args.upstream:
        UPSTREAM_BIN = os.path.join(os.path.abspath(args.upstream), "bin")
    os.makedirs(args.out, exist_ok=True)
    failed = False
    for name in overrides():
        src = os.path.join(UPSTREAM_BIN, name)
        if not os.path.exists(src):
            print("overlay: upstream no longer has bin/%s; not installing its override" % name, file=sys.stderr)
            continue
        body = read(os.path.join(OVERLAY_BIN, name)).replace(PLACEHOLDER, args.root)
        write(os.path.join(args.out, name), with_upstream_metadata(body, read(src)))
    for name in helpers():
        write(os.path.join(args.out, name), read(os.path.join(OVERLAY_HELPERS, name)).replace(PLACEHOLDER, args.root))
    for name, rules in load_rewrites().items():
        if not os.path.exists(os.path.join(UPSTREAM_BIN, name)):
            continue
        text, _applied, leftovers = rewrite(name, rules)
        if leftovers:
            failed = True
            for n, line in leftovers:
                print("overlay: %s:%d still calls pacman after the rewrites (%s); keeping upstream's %s"
                      % (name, n, line, name), file=sys.stderr)
            continue
        write(os.path.join(args.out, name), text)
    return 1 if failed else 0


def trees():
    """bin/ of every vendored upstream tree: upstream/ (Edge) and, once it
    exists, upstream-stable/ (Stable). One overlay serves both."""
    return [b for b in (os.path.join(REPO, d, "bin") for d in ("upstream", "upstream-stable"))
            if os.path.isdir(b)]


def problems(bins=None):
    """What needs a decision, across every tree in bins (default: trees()).

    A script one tree still has keeps its override or rewrites; pacman left
    in a script, or an uncovered update step, is a problem in any tree.
    """
    bins = bins or trees()
    tag = (lambda b: "") if len(bins) == 1 else (lambda b: "[%s] " % os.path.basename(os.path.dirname(b)))

    def anywhere(name):
        return any(os.path.exists(os.path.join(b, name)) for b in bins)

    out = []
    rewrites = load_rewrites()
    for name in overrides():
        path = os.path.join(OVERLAY_BIN, name)
        if not os.access(path, os.X_OK):
            out.append("%s: override is not executable" % name)
        if not anywhere(name):
            out.append("%s: upstream removed bin/%s; delete fedora/overlay/bin/%s" % (name, name, name))
        if name in rewrites:
            out.append("%s: both overridden and rewritten" % name)
        extra = set(metadata(read(path))) - {"summary"}
        if extra:
            out.append("%s: override sets '# omarchy:' %s; only summary may differ from upstream"
                       % (name, ", ".join(sorted(extra))))
    # Every step upstream's update runs must be pacman-free on Fedora: either
    # it never calls pacman, or the overlay replaces it.
    covered = set(overrides()) | set(rewrites)
    for b in bins:
        for step in sorted(update_steps(read(os.path.join(b, "omarchy-update"))) - covered):
            path = os.path.join(b, step)
            if os.path.isfile(path):
                for n, line in arch_calls(read(path))[:1]:
                    out.append("%s%s:%d calls pacman, and upstream's omarchy-update runs it: %s  "
                               "(add an override in fedora/overlay/bin)" % (tag(b), step, n, line))
    for name in helpers():
        if not os.access(os.path.join(OVERLAY_HELPERS, name), os.X_OK):
            out.append("%s: helper is not executable" % name)
        if anywhere(name):
            out.append("%s: upstream now ships bin/%s; rename the helper or make it an override" % (name, name))
    for name, rules in rewrites.items():
        if not anywhere(name):
            out.append("%s: upstream removed bin/%s; drop its rewrites" % (name, name))
            continue
        for b in bins:
            path = os.path.join(b, name)
            if not os.path.exists(path):
                continue
            for n, line in rewrite(name, rules, read(path))[2]:
                out.append("%s%s:%d still calls pacman after the rewrites: %s  "
                           "(add a rule to fedora/overlay/rewrites.py)" % (tag(b), name, n, line))
    return out


def cmd_check(args):
    found = problems([os.path.join(os.path.abspath(u), "bin") for u in args.upstream] if args.upstream else None)
    for p in found:
        print("overlay: " + p, file=sys.stderr)
    return 1 if found else 0


def git(*args):
    return subprocess.run(["git", "-C", REPO, *args], capture_output=True, text=True).stdout


def update_steps(text):
    """The omarchy-* commands a version of upstream's omarchy-update runs."""
    code = "\n".join(l for l in text.splitlines() if not l.lstrip().startswith("#"))
    return set(re.findall(r"\bomarchy-[a-z0-9-]+", code))


def cmd_report(args):
    base = args.base
    out = ["### Fedora overlay", ""]
    found = problems()
    if found:
        out += ["**Needs a decision** (`overlay.py check` fails):", ""]
        out += ["- " + p for p in found] + [""]
    else:
        out += ["Builds cleanly: every pacman step of upstream's update is covered.", ""]

    # Upstream steps omarchy-update gained since the last sync, and whether
    # they drive pacman. Such a step runs on Fedora unless it is overridden.
    old = git("show", "%s:upstream/bin/omarchy-update" % base)
    new_steps = sorted(update_steps(read(os.path.join(UPSTREAM_BIN, "omarchy-update"))) - update_steps(old)) if old else []
    if new_steps:
        out += ["**New steps in upstream's omarchy-update:**", ""]
        for step in new_steps:
            path = os.path.join(UPSTREAM_BIN, step)
            calls = arch_calls(read(path)) if os.path.exists(path) else []
            if step in overrides():
                note = "overridden on Fedora"
            elif calls:
                note = "**calls pacman; add an override in fedora/overlay/bin** (line %d: `%s`)" % calls[0]
            else:
                note = "no pacman calls; runs as upstream's"
            out.append("- `%s`: %s" % (step, note))
        out.append("")

    # For information: upstream edits to scripts the overlay replaces. Nothing
    # to do; the overlay already follows them (see the module docstring).
    changed = [n for n in overrides() + sorted(load_rewrites())
               if subprocess.run(["git", "-C", REPO, "diff", "--quiet", base, "HEAD", "--",
                                  "upstream/bin/" + n]).returncode == 1]
    if changed:
        out += ["Upstream changed scripts the overlay replaces (for information; "
                "the overlay follows them automatically):", ""]
        for n in changed:
            diff = git("diff", base, "HEAD", "--", "upstream/bin/" + n)
            out += ["<details><summary><code>%s</code></summary>" % n, "", "```diff", diff.rstrip(), "```", "", "</details>"]
        out.append("")
    print("\n".join(out))
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--root", required=True, help="checkout path substituted for %s" % PLACEHOLDER)
    b.add_argument("--out", required=True)
    b.add_argument("--upstream", help="the upstream tree to build against (default: upstream/)")
    c = sub.add_parser("check")
    c.add_argument("--upstream", action="append",
                   help="check against this upstream tree (repeatable; default: every vendored tree)")
    r = sub.add_parser("report")
    r.add_argument("--base", required=True, help="the commit the sync started from")
    args = p.parse_args()
    return {"build": cmd_build, "check": cmd_check, "report": cmd_report}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
