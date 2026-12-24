#!/bin/bash
# Move each user's coding agents from mise to packages, as upstream does.
#
# Upstream moved its coding agents (Claude Code, Codex, opencode, Antigravity,
# ...) and CLI tools (gh, uv, playwright-cli) from mise to packages. Three of
# its migrations do the move: 1791382872 removes the ~/.local/bin mise
# wrappers and the `latest` entries they left in the user's mise config,
# 1792504295 builds shims for declared agents (none are declared now), and
# 1795441383 installs a package for each agent still in use and uninstalls
# mise's copy. Fedora skipped all three until the agents were packaged, so
# every machine has them marked done; fedora/mappings/upstream-migrations.conf
# now says `run` for each, and this removes their markers so omarchy-migrate,
# which follows this step in the same `omarchy update`, runs them as that user.
#
# Only the agents the port's mise setup installed are packaged here (the COPR's
# claude-code, openai-codex, opencode and antigravity-cli, and Fedora's gh).
# 1795441383 adds a package for every agent in use and fails when one does not
# exist, so a user with any other agent installed through mise (copilot, crush,
# grok, ...) keeps the markers and their mise agents, exactly as before.
set -euo pipefail

rerun=(1791382872.sh 1792504295.sh 1795441383.sh)

# The mise tools 1795441383 turns into packages, by the name mise lists them
# under, and the ones of those that have a package on Fedora.
converted=(
  gh hunk basecamp hey-cli npm:cf
  amp antigravity-cli claude codex copilot crush cursor-agent grok http:devin
  muse npm:@deepseek-ai/dsh npm:@kilocode/cli npm:@minimax-ai/code
  npm:@moonshot-ai/kimi-code npm:freebuff oh-my-pi opencode ori qwen
)
packaged=" gh antigravity-cli claude codex opencode "

if ! command -v mise >/dev/null 2>&1; then
  echo "agents-as-packages: mise is not installed; nothing to move"
  exit 0
fi

# The packages come from the COPR, built after this file merged. Until every
# one is published, 1795441383 would fail on the missing package, so wait for
# them rather than start the move.
for pkg in claude-code openai-codex opencode antigravity-cli gh; do
  if [ -z "$(dnf -q repoquery --latest-limit=1 --qf '%{name}\n' "$pkg" 2>/dev/null)" ]; then
    echo "agents-as-packages: $pkg is not in the enabled repositories yet; retrying on the next update" >&2
    exit 75
  fi
done

# 1791382872 recognizes the old wrappers with cmp (diffutils, which
# policycoreutils and snapper pull in). Without it the wrappers would stay and
# reinstall each agent through mise the next time it ran, so wait for it.
if ! command -v cmp >/dev/null 2>&1; then
  echo "agents-as-packages: cmp (diffutils) is missing; retrying on the next update" >&2
  exit 75
fi

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts/lib" && pwd)/users.sh"
while IFS=: read -r user _ _ _ _ home _; do
  state="$home/.local/state/omarchy/migrations"
  [ -d "$state" ] || continue

  # Every tool mise has installed for this user. A user whose mise cannot be
  # read is left alone, since what it holds is unknown.
  if ! installed="$(cd / && runuser -u "$user" -- env HOME="$home" mise ls --json 2>/dev/null |
      jq -r 'to_entries[] | select(any(.value[]; .installed)) | .key')"; then
    echo "agents-as-packages: could not list $user's mise tools; leaving their agents as they are" >&2
    continue
  fi

  missing=""
  for tool in "${converted[@]}"; do
    grep -qxF -- "$tool" <<<"$installed" || continue
    case "$packaged" in
      *" $tool "*) ;;
      *) missing="$missing $tool" ;;
    esac
  done
  if [ -n "$missing" ]; then
    echo "agents-as-packages: $user has mise agents Fedora does not package yet ($missing ); leaving their agents in mise"
    continue
  fi

  removed=0
  for name in "${rerun[@]}"; do
    if [ -e "$state/$name" ]; then
      rm -f -- "$state/$name"
      removed=$((removed + 1))
    fi
  done
  (( removed == 0 )) || echo "agents-as-packages: $user's agents move to packages in this update's migrations"
done < <(omarchy_fedora_human_passwd)
