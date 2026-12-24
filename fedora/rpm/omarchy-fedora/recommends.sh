#!/usr/bin/env bash
# Print a `Recommends:` line per package in the set install.sh installs
# (install_packages in fedora/scripts/install.sh, through fedora/scripts/lib/
# deps.sh): fedora/packages/base.txt, desktop.txt and applications.txt, the
# nett00n/hyprland desktop packages and the default first-party apps from
# whelanh/omarchy, minus fedora/mappings/retired-packages.conf. Sorted and
# deduplicated. Used by make-srpm.sh for the omarchy-fedora spec.
#
# Not included: optional.txt (opt-in); package groups (@name), which an RPM
# cannot depend on, so omarchy-fedora-setup keeps installing them.
set -euo pipefail

# shellcheck source=../../scripts/lib/deps.sh
. "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../scripts/lib" && pwd)/deps.sh"

omarchy_fedora_package_set | sed 's/^/Recommends:     /'
