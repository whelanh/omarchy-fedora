"""Keep a spec's pinned npm dependency in step with its Version.

An npm package that vendors its dependencies (playwright-cli) needs two edits
per release: `Version:`, and the exact version of the dependencies its
package.json pins, which the spec carries as a %global. manifest.yaml says
where to find it:

  npm_pin:
    package: "@playwright/cli"
    dependencies: [playwright, playwright-core]   # must agree on one version
    macro: pwver

auto-update.sh reads the pin from the npm registry for the version it is about
to package, and writes both. It never guesses: a range, or dependencies that
disagree, skips the bump.
"""

import json
import re
import urllib.error
import urllib.request

_EXACT = re.compile(r"\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?")


class PinError(Exception):
    """The registry does not give one exact version to pin."""


def registry_url(package, version):
    return f"https://registry.npmjs.org/{package}/{version}"


def fetch(url):
    try:
        with urllib.request.urlopen(url, timeout=20) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        raise PinError(f"HTTP {e.code} from {url}") from e
    except Exception as e:
        raise PinError(f"{e} ({url})") from e


def resolve(pin, version, get=fetch):
    """The one exact version `version` of the package pins its dependencies to."""
    deps = get(registry_url(pin["package"], version)).get("dependencies") or {}
    if set(deps) != set(pin["dependencies"]):
        raise PinError(f"{pin['package']} {version} depends on {sorted(deps)}, "
                       f"not {sorted(pin['dependencies'])}: the spec's sources need a look")
    versions = set(deps.values())
    if len(versions) != 1 or not _EXACT.fullmatch(next(iter(versions))):
        raise PinError(f"{pin['package']} {version} does not pin one exact version: {deps}")
    return versions.pop()


def set_macro(text, macro, value):
    """The spec with `%global <macro>` set to value."""
    new, n = re.subn(rf"(?m)^(%global\s+{re.escape(macro)}\s+)\S+", rf"\g<1>{value}", text)
    if n != 1:
        raise PinError(f"expected one %global {macro} in the spec, found {n}")
    return new
