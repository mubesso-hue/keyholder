#!/usr/bin/env bash
# Runs one round of the Keyholder agent team on a Mac, from what is on GitHub.
#   start.sh               you watch, in Claude Code
#   start.sh --unattended  runs alone, notifies you at the end
#   start.sh --setup-only  prepares everything, starts nothing
# Run it from inside any clone of the repository.
set -euo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:$HOME/.homebrew/bin:/usr/local/bin:$PATH"
MODE="${1:-}"
case "$MODE" in ""|--unattended|--setup-only) ;; *) sed -n '2,6p' "$0"; exit 1;; esac

HERE="$(cd "$(dirname "$0")" && pwd -P)"
. "$HERE/config.sh"
COMMON="$(cd "$(git rev-parse --git-common-dir)" && pwd -P)"
WORK="$(dirname "$(dirname "$COMMON")")/keyholder-agents"

for tool in git python3 claude; do
  command -v "$tool" >/dev/null || { echo "Missing: $tool. Install it, then run this again."; exit 1; }
done
command -v xcodegen >/dev/null || echo "Note: without xcodegen the iOS checks are skipped here (brew install xcodegen)."
if ! gh auth status >/dev/null 2>&1; then
  echo "Note: gh isn't signed in, so agents push a branch but can't open the pull request (brew install gh, gh auth login)."
fi

git --git-dir="$COMMON" fetch --quiet origin "+refs/heads/$BASE_BRANCH:refs/remotes/origin/$BASE_BRANCH"
# The active copy of the team's settings stays out of commits. In .claude/ they
# would apply to every Claude Code session on this repository, Marc's included.
mkdir -p "$COMMON/info"
grep -qxF /.claude "$COMMON/info/exclude" 2>/dev/null || echo /.claude >> "$COMMON/info/exclude"

# The agents' own copy of the code, so they never touch the one Marc works in.
[ -e "$WORK" ] || git --git-dir="$COMMON" worktree add --quiet --detach "$WORK" "origin/$BASE_BRANCH"
cd "$WORK"
if [ -n "$(git status --porcelain)" ]; then
  echo "Unfinished work on $(git branch --show-current): the agents will continue it."
else git checkout --quiet --detach "origin/$BASE_BRANCH"; fi
rm -rf .claude; cp -R agent-team/claude .claude

# Refuse to start unless the guard really blocks.
RC=0
echo '{"tool_name":"Bash","tool_input":{"command":"git push origin main"}}' \
  | CLAUDE_PROJECT_DIR="$WORK" python3 .claude/hooks/guard.py 2>/dev/null || RC=$?
[ "$RC" = 2 ] || { echo "The guard is not working. Not starting."; exit 1; }
echo "Ready. Agents work in $WORK, from $BASE_BRANCH."
[ "$MODE" = "--setup-only" ] && exit 0

GOAL='/goal Run one round exactly as .claude/skills/round/SKILL.md says. Met when all of this is shown in the conversation: a checker reply with VERDICT: PASS for the chosen item, or three FAIL verdicts; the final agent-team/check.sh summary as printed, with no FAIL unless the item is stuck; the draft pull request link, or the pushed branch name; the result of its GitHub checks; an empty git status --short; and the final report. Or stop after 25 turns, reporting first what is unfinished.'
# --mcp-config takes a list, so a plain flag has to come after it.
FLAGS=(--mcp-config '{"mcpServers":{}}' --strict-mcp-config --permission-mode auto)

if [ "$MODE" = "--unattended" ]; then
  # Claude Code ignores this folder's hooks, guard included, until it is trusted.
  # A tiny session shows whether they load. No sign of them, no run.
  claude -p "Reply with: ok" "${FLAGS[@]}" </dev/null >/dev/null 2>&1 || true
  if [ ! -e .claude/.guard-loaded ]; then
    echo "The guard didn't load, so nothing was started."
    echo "Run this once without --unattended and accept the trust question."
    exit 1
  fi
  LOG="$HOME/Library/Logs/keyholder-agents-$(date +%Y-%m-%d-%H%M).log"; mkdir -p "$(dirname "$LOG")"
  echo "Running alone. Log: $LOG"
  KEEP_AWAKE=""; command -v caffeinate >/dev/null && KEEP_AWAKE="caffeinate -i"
  if $KEEP_AWAKE claude -p "$GOAL" "${FLAGS[@]}" </dev/null >"$LOG" 2>&1; then MSG="Round finished. The report is ready."
  else MSG="The round stopped early. See the log."; fi
  echo "$MSG"; tail -40 "$LOG"
  command -v osascript >/dev/null && osascript -e "display notification \"$MSG\" with title \"Keyholder agents\"" || true
else
  exec claude "${FLAGS[@]}" "$GOAL"
fi
