#!/usr/bin/env python3
"""The body of the nightly app-updates PR (.github/workflows/copr-app-updates.yml).

  update-pr-body.py SUBMIT_LOG RC RUN_URL     run in the tree with the bumps

Reads the version changes from git and the build results from the output of
submit-builds.sh.
"""

import re
import subprocess
import sys


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout


def version(text):
    fields = [re.search(r"^%s:\s*(\S+)" % f, text, re.M) for f in ("Version", "Release")]
    return "-".join(re.sub(r"%\{.*", "", m[1]) for m in fields if m)


def main():
    log, rc, run = open(sys.argv[1]).read(), sys.argv[2], sys.argv[3]
    print("Opened by the nightly `copr-app-updates` workflow: %s\n" % run)
    if rc == "0":
        print("Every package built in a container first, and then in the COPR. "
              "**They are already published**; merging records the versions.\n")
    else:
        print("**Not every COPR build succeeded. Do not merge yet:** the specs here would "
              "claim versions the COPR does not have. Fix the spec on this branch and submit "
              "that package again with `submit-builds.sh`.\n")
    print("| Package | Change | COPR build |\n|---|---|---|")
    for path in git("diff", "HEAD", "--name-only", "--", "fedora/rpm/*/*.spec").split():
        spec = open(path).read()
        name = re.search(r"^Name:\s*(\S+)", spec, re.M)[1]
        builds = re.findall(r"submitted \S*/%s-\d\S* -> build (\d+)" % re.escape(name), log)
        build = builds[-1] if builds else None
        if not build:
            result = "not submitted"
        elif re.search(r"OK: .*\(build %s\)" % build, log):
            result = "%s, succeeded" % build
        elif re.search(r"FAILED: .*\(build %s," % build, log):
            result = "%s, **failed**" % build
        else:
            result = "%s, did not finish in time" % build
        print("| `%s` | %s → %s | %s |" % (path.split("/")[-2], version(git("show", "HEAD:" + path)), version(spec), result))
    print("\nNot tested: running the apps on a real desktop.")


if __name__ == "__main__":
    main()
