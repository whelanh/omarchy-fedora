#!/bin/bash
# Move node and npm onto Fedora's unversioned `nodejs` meta.
#
# Upstream lists `nodejs`: the unversioned node and npm. Fedora 44 has only the
# versioned stream, so the port installed nodejs22-bin/nodejs22-npm-bin to get
# those commands. Fedora 45+ ships a `nodejs` meta that provides nodejs-bin and
# Conflicts with the -bin packages, so a 45 machine left on the -bin pair can
# never install the meta — and anything that asks dnf for `nodejs` fails.
#
# install.sh now prefers the meta where the repository offers it, and does the
# switch with --allowerasing on a machine that already has the -bin pair, so
# updates converge on their own; this records the one-time move for machines
# whose update ran before that, or whose base backfill did not complete. On
# Fedora 44 there is no meta, so the helper installs the -bin pair and this is
# a no-op.
set -euo pipefail

here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd -- "$here/../.." && pwd)"

# shellcheck source=../scripts/lib/deps.sh
. "$root/fedora/scripts/lib/deps.sh"

omarchy_fedora_install_nodejs

echo "nodejs-meta: node and npm follow Fedora's nodejs meta where it exists"
