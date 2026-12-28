# Keyholder agent team

One round takes the top backlog item, builds it, has a separate agent check it,
fixes what it finds, and opens a draft pull request with a short report.

| File | For |
| --- | --- |
| VISION.md | What the app should be. Steers every new idea. Marc's. |
| BACKLOG.md | What's next. Agents fill it, Marc can reorder it. |
| NOTES.md | Lessons, so a mistake happens once. |
| config.sh | The branch they start from. |
| check.sh | The tests for whatever changed. |
| claude/ | The planner, builder and checker, and the guard. |

**Run it** on a Mac, from a clone that has this folder: `agent-team/start.sh`.
The first time, say yes when Claude Code asks whether to trust the folder: the
guard only works in a trusted one. `--unattended` runs a round alone.

The agents work in their own folder, `keyholder-agents`, next to the clone.
`claude/` is copied to `.claude/` there and nowhere else, so other Claude Code
sessions on this repository are not affected.

**Marc's part:** read the pull request, try it on a phone if it says so, merge.
Merging into the base branch publishes any change in `site/`.

**When they get something wrong,** add a line to claude/agents/checker.md or
NOTES.md, not just a fix.
