#!/usr/bin/env bash
# The people with an account on this machine, for steps that work on users'
# home directories. One definition for setup and every migration.
#
# A uid from 1000 to 59999 is not enough: Nix, for one, creates its 32 build
# accounts there. Those have no login shell, so nobody can use a desktop as them.

if [ -n "${OMARCHY_FEDORA_USERS_LIB:-}" ]; then return 0 2>/dev/null || exit 0; fi
OMARCHY_FEDORA_USERS_LIB=1

# Their passwd entries. OMARCHY_FEDORA_PASSWD: another file, for the tests.
omarchy_fedora_human_passwd() {
  awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /\/(nologin|false)$/' "${OMARCHY_FEDORA_PASSWD:-/etc/passwd}"
}

# Their names on one line, the user who ran sudo first. That one may be
# missing from /etc/passwd (a domain account).
omarchy_fedora_human_users() {
  local first="${SUDO_USER:-}"
  [ "$first" != root ] || first=""
  { [ -z "$first" ] || printf '%s\n' "$first"; omarchy_fedora_human_passwd | cut -d: -f1; } \
    | awk '!seen[$0]++' | paste -sd' '
}

# The one account to configure when no --user says which.
omarchy_fedora_first_user() {
  local users
  users="$(omarchy_fedora_human_users)"
  printf '%s\n' "${users%% *}"
}
