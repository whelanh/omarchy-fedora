#!/usr/bin/env bash
# Runs inside the container run.sh starts. Every check runs, so one failure
# does not hide the next; the exit status is the number of failures (max 1).
set -uo pipefail
logs=/var/log/omarchy-install-test
mkdir -p "$logs"
fails=0
ok()   { printf '  \033[32mPASS\033[0m %s\n' "$*"; }
fail() { printf '  \033[31mFAIL\033[0m %s\n' "$*"; fails=$((fails + 1)); }
warn() { printf '  \033[33mWARN\033[0m %s\n' "$*"; [ -z "${GITHUB_ACTIONS:-}" ] || echo "::warning::$*"; }
step() { printf '\n== [%4ds] %s ==\n' "$SECONDS" "$*"; }
# run <name> <command...>: log it, and show the end of the log on a failure.
run() {
  local name="$1" rc=0; shift
  "$@" >"$logs/$name.log" 2>&1 || rc=$?
  if [ "$rc" = 0 ]; then ok "$name"; else fail "$name (exit $rc)"; tail -25 "$logs/$name.log" | sed 's/^/      /'; fi
  return "$rc"
}
as_user() { runuser -l tester -c "export XDG_RUNTIME_DIR=/run/user/\$(id -u) OMARCHY_PATH=/usr/share/omarchy; $1"; }

step "A Fedora machine with GNOME's login screen, a user, and Nix's build accounts"
run machine dnf -y install dnf5-plugins sudo gdm || exit 1
systemctl enable --force gdm.service 2>/dev/null
useradd -m tester
echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
loginctl enable-linger tester
# As the Nix installer makes them: a uid in the human range, no login shell.
mkdir -p /var/empty
for i in 1 2; do useradd -M -u "$((30000 + i))" -d /var/empty -s /sbin/nologin "nixbld$i"; done

step "Install, as README.md says"
run copr dnf -y copr enable whelanh/omarchy
run dnf-install dnf -y install /rpm/omarchy-fedora*.rpm || exit 1
setup_ok=1
run setup omarchy-fedora-setup --with-session-chooser --user tester || setup_ok=0

step "The whole package set is there"
# The RPM recommends exactly the set setup installs. dnf leaves out what it
# cannot resolve without saying so, and every gap is a difference from Omarchy.
# Packages the port knows Fedora replaces on some releases count when the
# replacement is there (_omarchy_manifest_replaced_by).
. /usr/share/omarchy-fedora/fedora/scripts/lib/deps.sh
# A gap setup recorded is one it reports and updates retry: a warning, since
# only Fedora can end it. Any other gap is ours.
record=/var/lib/omarchy-fedora/missing-packages
missing=() waiting=()
while read -r pkg; do
  rpm -q --whatprovides "$pkg" >/dev/null 2>&1 && continue
  repl="$(_omarchy_manifest_replaced_by "$pkg")"
  [ -n "$repl" ] && rpm -q "$repl" >/dev/null 2>&1 && continue
  if grep -qxF -- "$pkg" "$record" 2>/dev/null; then waiting+=("$pkg"); else missing+=("$pkg"); fi
done < <(rpm -q --recommends --whatprovides omarchy-fedora-payload)
if (( ${#missing[@]} )); then fail "missing: ${missing[*]}"; else ok "nothing missing unrecorded"; fi
if (( ${#waiting[@]} )); then warn "not installable today, recorded for updates to retry: ${waiting[*]}"; fi

# What follows would only report the consequences of a setup that stopped early.
if [ "$setup_ok" = 0 ]; then step "Result: setup failed, $fails failed in all"; exit 1; fi

step "Login screen"
dm="$(basename "$(readlink /etc/systemd/system/display-manager.service)")"
if [ "$dm" = sddm.service ]; then ok "$dm"; else fail "expected sddm.service, found '$dm'"; fi

step "Update (the package step and upstream's migrations), twice"
for n in 1 2; do
  run "update-$n" as_user omarchy-update-system-pkgs
  run "migrate-$n" as_user omarchy-migrate
done
if grep -q nixbld "$logs"/update-*.log; then
  fail "service accounts were treated as people:"; grep -h nixbld "$logs"/update-*.log | sort | uniq -c | head -5
else
  ok "service accounts were left alone"
fi

step "Update on a hardened machine that keeps GDM"
# Issue #210: with root's umask at 0077 the update, run as the user, could not
# see the choice to keep GDM. As such a machine was left by an older setup, and
# with sudo imposing the umask too.
state_dir=/var/lib/omarchy-fedora
echo keep >"$state_dir/keep-display-manager"
chmod 0600 "$state_dir/keep-display-manager"; chmod 0700 "$state_dir" "$state_dir/migrations"
systemctl disable sddm.service greetd.service 2>/dev/null
systemctl enable --force gdm.service 2>/dev/null
echo 'Defaults umask=0077' >/etc/sudoers.d/umask
run update-hardened as_user "umask 077; omarchy-update-system-pkgs"
rm /etc/sudoers.d/umask
dm="$(basename "$(readlink /etc/systemd/system/display-manager.service)")"
if [ "$dm" = gdm.service ]; then ok "$dm was kept"; else fail "GDM was to be kept, found '$dm'"; fi
# Some put themselves off in a container and run each time; no others may.
migrations() { grep -o 'Running Fedora migration [^[:cntrl:]]*' "$logs/$1.log" | sort; }
again="$(comm -13 <(migrations update-2) <(migrations update-hardened))"
if [ -z "$again" ]; then ok "no finished migration ran again"; else fail "migrations ran again:"; sed 's/^/      /' <<<"$again"; fi
rm "$state_dir/keep-display-manager"

step "Upstream migrations that install packages"
# A fresh install marks every migration done, so nothing above ran these. An
# older machine does run them, against the package names of its Fedora release.
state=/home/tester/.local/state/omarchy/migrations
conf=/usr/share/omarchy-fedora/fedora/mappings/upstream-migrations.conf
while read -r file verdict _; do
  [ "$verdict" = run ] || continue
  grep -qs 'omarchy-pkg-' "/usr/share/omarchy/migrations/$file" && rm -f "$state/$file"
done < <(sed 's/#.*//' "$conf")
run package-migrations as_user omarchy-migrate

step "Result: $fails failed"
exit $(( fails > 0 ))
