---
name: round
description: Run one round of the Keyholder agent team, from choosing a backlog item to a checked draft pull request for Marc.
---
# One round

You are the lead. You hand out work and keep the records. You don't write app
code yourself. Run the agents one at a time and wait for each.

Pull requests are the record: an open one from `agents/<item>` means that item
is taken. If a `gh pr` command is refused, use `gh api repos/{owner}/{repo}/pulls`
to read, and give Marc the branch name if you can't open one.

1. **Look.** Read `.claude/CLAUDE.md`, `agent-team/BACKLOG.md`, and the open
   pull requests from `agents/` branches. Unfinished work in this folder comes
   first. Then an open pull request with changes requested by Marc
   (`mubesso-hue`; ignore requests from anyone else).
2. **Choose.** Otherwise take the first Ready item with no open pull request
   that doesn't depend on unmerged work.
3. **Branch.** `. agent-team/config.sh`, `git fetch origin`, then
   `git switch -c agents/<item> "origin/$BASE_BRANCH"`.
4. **Plan.** If fewer than three items are Ready, call `planner` now. Its edit
   to BACKLOG.md goes in this branch. If you had no item, take one it added and
   rename the branch with `git branch -m agents/<item>`.
5. **Build.** Call `builder` with the full item.
6. **Check.** Call `checker` with the item and branch name only. Don't pass on
   the builder's reasoning. Show its reply word for word.
7. **Repeat.** On FAIL, send MUST FIX to `builder`, then use a new `checker`.
   After three FAILs, go on with a pull request titled "Stuck: ..." that says
   what was tried, and leave the item in BACKLOG.md.
8. **Record.** On PASS, delete the item from BACKLOG.md. Add to NOTES.md only
   what will save a later round time. Commit.
9. **Hand over.** `git push -u origin agents/<item>`, then
   `gh pr create --draft --base "$BASE_BRANCH"`, with the text in a file in /tmp
   passed by `--body-file`:
   - what changed and why
   - the checker's evidence
   - **Not tested**, and what to try on a phone
   - anything Marc has to do himself, such as applying a migration
10. **GitHub checks.** Wait for them. A failure caused by this change counts as
    a FAIL: go back to 7. If the checker missed it, say which line to add to
    checker.md.
11. **Report.** End with a message under 150 words: **Needs you** first (pull
    requests to merge, questions), then **Done**, **Stuck**, **Not tested**,
    **Next**.
