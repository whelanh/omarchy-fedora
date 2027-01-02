"""Targeted rewrites of upstream Omarchy scripts for Fedora.

Each entry generates the installed copy of an upstream bin/ script from the
vendored upstream file, replacing only what cannot work on Fedora. Everything
else stays byte-identical, so upstream's changes to the rest of the script
reach Fedora on the next sync with no work here.

Rules match the Arch command itself (a regex), not the line around it, so they
keep applying when upstream reshapes the surrounding code. A rule that no
longer matches anything is not an error: upstream dropped that command, and
the rule simply has nothing to do. What does fail `overlay.py check` is a
pacman (or yay, paru, ...) call that is still in a rewritten script after
every rule has run: upstream added a new kind of call, and a rule must be
written for it.

Format: {upstream bin name: [(regex, replacement, why), ...]}
Replacements are re.sub templates; every match is replaced.
"""

FINGERPRINT_REMOVE = [
    (
        r"(?<=omarchy-pkg-drop )fprintd libfprint libfprint-git\b",
        "fprintd-pam",
        "Removing fingerprint login on Fedora removes only fprintd-pam: "
        "fprintd and libfprint are part of a stock Fedora install, and other "
        "packages (login greeters, control centres) require them.",
    ),
]

# Fingerprint login: the terminal setup (omarchy-security-fingerprint) and
# the root helper the desktop panel runs through pkexec
# (omarchy-setup-security-fingerprint-enroll) install the same packages the
# same way. upstream-stable/ (v4.6.1) names the terminal setup
# omarchy-setup-security-fingerprint, and removes with a separate
# omarchy-remove-security-fingerprint (FINGERPRINT_REMOVE alone).
FINGERPRINT = [
    (
        r"\bpacman -Qqo /usr/lib/libfprint-2\.so\.2\b",
        "rpm -qf --qf '%{NAME}\\n' /usr/lib64/libfprint-2.so.2",
        "Upstream asks pacman who owns libfprint, to keep a vendor (TOD) "
        "build instead of replacing it. rpm answers the same question; Fedora "
        "installs the library in /usr/lib64. A library no package owns (built "
        "by hand) is kept too.",
    ),
    (
        r"(?<=packages=\()libfprint-git\b",
        "libfprint",
        "libfprint-git is an Arch package from omarchy-pkgs; Fedora's "
        "libfprint is the same library.",
    ),
    (
        r"\bfprintd usbutils\)",
        "fprintd fprintd-pam usbutils)",
        "Fedora ships pam_fprintd.so, which the PAM setup that follows "
        "needs, in its own package, fprintd-pam.",
    ),
    (
        r"(?:\bsudo )?\bpacman -S (?:-[-\w]+ (?:\d+ )?)*-- ",
        "omarchy-pkg-add ",
        "Install through the omarchy-pkg-add dnf shim, which uses sudo "
        "itself when not already root (the enroll helper runs under pkexec).",
    ),
] + FINGERPRINT_REMOVE

REWRITES = {
    "omarchy-security-fingerprint": FINGERPRINT,
    "omarchy-setup-security-fingerprint-enroll": FINGERPRINT,
    "omarchy-setup-security-fingerprint": FINGERPRINT,
    "omarchy-remove-security-fingerprint": FINGERPRINT_REMOVE,
    "omarchy-update": [
        (
            r"if \[\[ -z \$\{OMARCHY_UPDATE_LOGGED:-\} \]\]; then",
            "if [[ -z ${OMARCHY_UPDATE_LOGGED:-} ]] && command -v script >/dev/null 2>&1; then",
            "Upstream logs the update through script(1). Fedora ships it in "
            "util-linux-script, which the base manifest installs; should it be "
            "missing, update without the log rather than fail to start.",
        ),
        (
            r"\bpacman -Qem\b",
            "{ omarchy-cmd-present pacman && pacman -Qem; }",
            "Fedora has no pacman, so there are never AUR packages to update; "
            "skip the check instead of printing 'pacman: command not found'.",
        ),
        (
            r"https://omarchy\.org/discord",
            "https://github.com/whelanh/omarchy-fedora/issues",
            "Problems with the Fedora port belong in its issue tracker, not in "
            "upstream Omarchy's Discord.",
        ),
        (
            r"\(rebuild: pacman install\|sync-initcpio: pacman\)(?= hook failed)",
            "(rebuild|sync-initcpio):.*",
            "Upstream reads the update's log for a failed pacman boot hook. "
            "This only searches text, and Fedora has no such hooks, so it never "
            "matches; the pattern still finds the same messages without naming "
            "pacman, which `overlay.py check` takes for a call.",
        ),
    ],
    "omarchy-screensaver-run": [
        (
            r"(?<![\w/])/usr/lib/qt6/bin/qsb\b",
            "/usr/lib64/qt6/bin/qsb",
            "Fedora's x86_64 qt6-qtshadertools installs qsb under /usr/lib64. "
            "Without it no shader compiles, and every screensaver that has one "
            "gives way to Terminal Effects.",
        ),
    ],
    "omarchy-agent-account-add": [
        (
            r'\bpacman -Si -- "\$\{desktop_packages\[@\]\}" &>/dev/null',
            """(( $(dnf -q --assumeno repoquery --qf '%{name}\\n' "${desktop_packages[@]}" </dev/null 2>/dev/null | sort -u | wc -l) == ${#desktop_packages[@]} ))""",
            "Upstream asks pacman whether the agent's desktop apps are all in a "
            "repository before installing them on a first sign-in. dnf prints "
            "the ones it finds, so compare the count; openai-codex-desktop is "
            "in the COPR, and Fedora has neither of Grok's two.",
        ),
    ],
    "omarchy-system-login": [
        (
            r'user = \\"greeter\\"',
            r'user = \"greetd\"',
            "greetd runs the login screen as a user of its own, which Arch's "
            "package names greeter and Fedora's names greetd. greetd does not "
            "start with a user that does not exist, and this script rewrites "
            "its configuration whenever a person is added or removed, and at "
            "each boot of a computer with several (omarchy-login-select).",
        ),
    ],
    "omarchy-user-helper": [
        (
            r'(?<=\n  out=\$\(LC_ALL=C sudo -l -U "\$1" 2>&1\) \|\| rc=\$\?\n  if )\(\( rc != 0 \)\)(?=; then)',
            '[[ $rc != "0" || $out == *"is not allowed to run sudo"* ]]',
            "Not about Fedora: upstream expects `sudo -l -U` to fail for a "
            "person without sudo rights, but sudo 1.9.17 says so and succeeds, "
            "on Arch too. Every delete, and every change to a standard user, "
            "then stops at 'Could not verify sudo privileges'. Drop this once "
            "upstream reads the answer itself.",
        ),
    ],
    "omarchy-update-restart": [
        (
            r"\bpacman -Qo\b",
            "omarchy-fedora-kernel-current",
            "Upstream asks pacman whether the running kernel's modules are "
            "still owned; an Arch kernel upgrade replaces the kernel in place, "
            "so they are not. dnf keeps old kernels, so that test never fires "
            "on Fedora. The helper (fedora/overlay/helpers) instead succeeds "
            "only while the running kernel is the newest one installed.",
        ),
    ],
}
