"""Targeted rewrites of upstream Omarchy scripts for Fedora.

Each entry generates the installed copy of an upstream bin/ script from the
vendored upstream file, replacing only the lines that cannot work on Fedora.
Everything else stays byte-identical, so changes upstream makes to the rest of
the script reach Fedora on the next sync without any work here.

Every `old` must occur exactly once in the upstream file. When upstream edits
one of these lines, `overlay.py check` (run by fedora/tests/static.sh and so by
the nightly upstream-sync job) fails and names the rule, so the rewrite is
reviewed instead of silently not applying.

Format: {upstream bin name: [(old, new, why), ...]}
"""

REWRITES = {
    "omarchy-update": [
        (
            "if [[ -z ${OMARCHY_UPDATE_LOGGED:-} ]]; then",
            "if [[ -z ${OMARCHY_UPDATE_LOGGED:-} ]] && command -v script >/dev/null 2>&1; then",
            "Upstream logs the update through script(1). Fedora ships it in "
            "util-linux-script, which the base manifest installs; should it be "
            "missing, update without the log rather than fail to start.",
        ),
        (
            "  if pacman -Qem >/dev/null; then",
            "  if omarchy-cmd-present pacman && pacman -Qem >/dev/null; then",
            "Fedora has no pacman, so there are never AUR packages to update; "
            "skip the check instead of printing 'pacman: command not found'.",
        ),
        (
            "https://omarchy.org/discord",
            "https://github.com/whelanh/omarchy-fedora/issues",
            "Problems with the Fedora port belong in its issue tracker, not in "
            "upstream Omarchy's Discord.",
        ),
    ],
    "omarchy-update-restart": [
        (
            '    pacman -Qo -- "$kernel_modules_path/$running_kernel/modules.builtin" &>/dev/null; then',
            '    rpm -qf -- "$kernel_modules_path/$running_kernel/modules.builtin" &>/dev/null; then',
            "Ask rpm which package owns the running kernel's modules. Without "
            "pacman the check always failed, so every update asked to reboot "
            "for a kernel update.",
        ),
    ],
}
