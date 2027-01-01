#!/usr/bin/env python3
"""Run fedora/tests/static.sh in parallel, for a faster local check.

  python3 fedora/tests/static-parallel.py [-j N] [TREE]

Splits the suite at its `echo "== section =="` headings, runs the sections in N
shells (default: half the processors, at most 6), and adds up the results.
Each shell gets everything above the first heading, so a section may use the
helpers there but nothing another section sets. Prints the failures and the
totals; exits 1 on a failure, or if a shell ends before its last section does.
static.sh stays the reference, and is what CI runs.
"""

import argparse
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT_LINE = 'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"'


def parses(lines):
    return subprocess.run(["bash", "-n"], input="\n".join(lines), text=True,
                          capture_output=True).returncode == 0


def split(text):
    """(preamble, sections), each a list of lines."""
    lines = text.split("\n")
    heads = [i for i, l in enumerate(lines) if l.startswith('echo "== ') and "Result:" not in l]
    ends = [i for i, l in enumerate(lines) if l.startswith('echo "== Result:')]
    if not heads or len(ends) != 1 or ROOT_LINE not in lines[:heads[0]]:
        sys.exit("static-parallel: static.sh changed shape; run it directly, and fix this script")
    sections = []
    for start, end in zip(heads, heads[1:] + ends):
        # A heading inside a quoted script is not a section of its own.
        if sections and not parses(sections[-1]):
            sections[-1] += lines[start:end]
        else:
            sections.append(lines[start:end])
    return lines[:heads[0]], sections


def run(job):
    root, preamble, sections = job
    lines = [f"ROOT='{root}'" if l == ROOT_LINE else l for l in preamble]
    for section in sections:
        lines += section
    lines.append('printf "TOTALS %s %s\\n" "$PASS" "$FAIL"')
    with tempfile.NamedTemporaryFile("w", suffix=".sh") as f:
        f.write("\n".join(lines) + "\n")
        f.flush()
        return subprocess.run(["bash", f.name], cwd=root, text=True, errors="replace",
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout


def main():
    parser = argparse.ArgumentParser(description="Run static.sh in parallel.")
    parser.add_argument("-j", "--jobs", type=int, default=max(1, min(6, (os.cpu_count() or 2) // 2)))
    parser.add_argument("tree", nargs="?", default=os.path.join(HERE, "..", ".."))
    args = parser.parse_args()
    root = os.path.realpath(args.tree)
    with open(os.path.join(root, "fedora/tests/static.sh")) as f:
        preamble, sections = split(f.read())
    jobs = max(1, min(args.jobs, len(sections)))
    work = [(root, preamble, sections[i::jobs]) for i in range(jobs)]
    passed = failed = broken = 0
    with ThreadPoolExecutor(jobs) as pool:
        for out in pool.map(run, work):
            for line in out.split("\n"):
                if re.match(r"(\x1b\[31m)?  FAIL", line):
                    print(line)
            totals = re.search(r"^TOTALS (\d+) (\d+)$", out, re.M)
            if totals:
                passed += int(totals[1])
                failed += int(totals[2])
            else:
                broken += 1
                print("A shell stopped early. Its last lines:\n" + "\n".join(out.split("\n")[-15:]))
    print(f"== Result: {passed} passed, {failed} failed" + (f", {broken} shells stopped early" if broken else "") + " ==")
    return 1 if failed or broken else 0


if __name__ == "__main__":
    sys.exit(main())
