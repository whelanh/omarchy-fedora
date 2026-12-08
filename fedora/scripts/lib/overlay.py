#!/usr/bin/env python3
"""Build and check the Fedora overlay for upstream bin/ (see fedora/overlay/README.md).

  overlay.py build --root PATH --out DIR   write every overlay file into DIR
  overlay.py check                         verify the overlay against upstream/
  overlay.py hashes [--write]              print (or record) upstream hashes

build is lenient: a rewrite whose anchor is gone is reported on stderr and its
file is left out, so the installer keeps upstream's copy. It exits 1 if
anything was left out. check is strict and is what CI runs.
"""

import argparse
import hashlib
import importlib.util
import os
import sys

sys.dont_write_bytecode = True  # keep the checkout clean (rewrites.py is imported)

REPO = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
UPSTREAM_BIN = os.path.join(REPO, "upstream", "bin")
OVERLAY = os.path.join(REPO, "fedora", "overlay")
OVERLAY_BIN = os.path.join(OVERLAY, "bin")
HASHES = os.path.join(OVERLAY, "upstream.sha256")
PLACEHOLDER = "@OMARCHY_FEDORA_ROOT@"
MARKER = "# omarchy-fedora: generated from upstream bin/{name} by fedora/scripts/lib/overlay.py; do not edit.\n"


def load_rewrites():
    spec = importlib.util.spec_from_file_location("rewrites", os.path.join(OVERLAY, "rewrites.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.REWRITES


def overrides():
    return sorted(n for n in os.listdir(OVERLAY_BIN) if not n.startswith("."))


def sha256(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def read_hashes():
    recorded = {}
    if os.path.exists(HASHES):
        for line in open(HASHES):
            line = line.strip()
            if line and not line.startswith("#"):
                digest, name = line.split(None, 1)
                recorded[os.path.basename(name)] = digest
    return recorded


def rewrite(name, rules):
    """Return (text, errors) for upstream bin/<name> with its rules applied."""
    text = open(os.path.join(UPSTREAM_BIN, name)).read()
    errors = []
    for old, new, _why in rules:
        count = text.count(old)
        if count != 1:
            errors.append("%s: rewrite anchor occurs %d times (expected 1): %r" % (name, count, old))
            continue
        text = text.replace(old, new)
    if not text.endswith("\n"):
        text += "\n"
    return text + "\n" + MARKER.format(name=name), errors


def cmd_build(args):
    os.makedirs(args.out, exist_ok=True)
    failed = False
    for name in overrides():
        text = open(os.path.join(OVERLAY_BIN, name)).read().replace(PLACEHOLDER, args.root)
        write(os.path.join(args.out, name), text)
    for name, rules in load_rewrites().items():
        text, errors = rewrite(name, rules)
        if errors:
            failed = True
            for e in errors:
                print("overlay: %s; keeping upstream's %s" % (e, name), file=sys.stderr)
            continue
        write(os.path.join(args.out, name), text)
    return 1 if failed else 0


def write(path, text):
    with open(path, "w") as f:
        f.write(text)
    os.chmod(path, 0o755)


def cmd_check(_args):
    problems = []
    recorded = read_hashes()
    rewrites = load_rewrites()
    for name in overrides():
        src = os.path.join(UPSTREAM_BIN, name)
        body = open(os.path.join(OVERLAY_BIN, name)).read()
        if not os.access(os.path.join(OVERLAY_BIN, name), os.X_OK):
            problems.append("%s: override is not executable" % name)
        if not os.path.exists(src):
            problems.append("%s: upstream removed bin/%s; drop the override" % (name, name))
            continue
        if name in rewrites:
            problems.append("%s: both overridden and rewritten" % name)
        if recorded.get(name) is None:
            problems.append("%s: no upstream hash recorded in fedora/overlay/upstream.sha256" % name)
        elif recorded[name] != sha256(src):
            problems.append("%s: upstream changed bin/%s since the override was reviewed; "
                            "port the change if needed, then run 'overlay.py hashes --write'" % (name, name))
        for line in open(src):
            if line.startswith("# omarchy:") and line not in body:
                problems.append("%s: override lacks upstream's metadata line %r" % (name, line.strip()))
    for name in recorded:
        if name not in overrides():
            problems.append("%s: stale hash entry (no override)" % name)
    for name, rules in rewrites.items():
        if not os.path.exists(os.path.join(UPSTREAM_BIN, name)):
            problems.append("%s: upstream removed bin/%s; drop its rewrites" % (name, name))
            continue
        problems.extend(rewrite(name, rules)[1])
    for p in problems:
        print("overlay: " + p, file=sys.stderr)
    return 1 if problems else 0


def cmd_hashes(args):
    lines = ["# sha256 of each upstream bin/ file a fedora/overlay/bin override replaces.",
             "# Refresh only after reviewing the upstream change: overlay.py hashes --write"]
    lines += ["%s  upstream/bin/%s" % (sha256(os.path.join(UPSTREAM_BIN, n)), n) for n in overrides()]
    out = "\n".join(lines) + "\n"
    if args.write:
        open(HASHES, "w").write(out)
    else:
        sys.stdout.write(out)
    return 0


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("build")
    b.add_argument("--root", required=True, help="checkout path substituted for %s" % PLACEHOLDER)
    b.add_argument("--out", required=True)
    sub.add_parser("check")
    h = sub.add_parser("hashes")
    h.add_argument("--write", action="store_true")
    args = p.parse_args()
    return {"build": cmd_build, "check": cmd_check, "hashes": cmd_hashes}[args.cmd](args)


if __name__ == "__main__":
    sys.exit(main())
