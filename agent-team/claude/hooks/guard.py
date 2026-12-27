#!/usr/bin/env python3
"""Stops the agents before anything live. Exit 2 blocks the tool call.

A guardrail against mistakes, not a sandbox. Any error in here also blocks.
"""
import json
import os
import re
import shlex
import sys

AGENT_BRANCH = re.compile(r"agents/[A-Za-z0-9][A-Za-z0-9._-]*")
OPERATORS = set("();<>|&\n")
SHELLS = {"bash", "sh", "zsh", "dash"}
PREFIXES = {"sudo", "env", "command", "exec", "time", "nohup", "caffeinate", "then", "do", "else", "!", "{"}
GH_OK = {
    "pr": {"create", "view", "list", "checks", "diff", "comment", "edit", "status"},
    "run": {"list", "view", "watch"},
    "issue": {"list", "view"},
    "auth": {"status"},
}
SECRETS = re.compile(r"\.appstoreconnect|\.keyholder-tools|\.ssh/|\.p8\b|\.p12\b|find-(generic|internet)-password")
LIVE = re.compile(r"supabase\.(co|com)|api\.revenuecat\.com|appstoreconnect\.apple\.com|api\.cloudflare\.com")
# Catches a push hidden inside $(...), eval or a quoted script.
HIDDEN_PUSH = re.compile(r"\bgit\s+(?:-\S+\s+\S+\s+)*push\b(?!\s+(?:(?:-u|--set-upstream)\s+)?origin\s+agents/[\w.-]+(?=$|[\s;&|)\"']))")


def block(why):
    print(f"Blocked by the Keyholder guard: {why} Record it for Marc and carry on "
          "with other work; don't look for another way round.", file=sys.stderr)
    sys.exit(2)


def commands(text):
    lexer = shlex.shlex(text, posix=True, punctuation_chars="();<>|&\n")
    lexer.whitespace = " \t\r"
    lexer.whitespace_split = True
    lexer.commenters = ""
    current = []
    for token in lexer:
        if token and set(token) <= OPERATORS:
            if current:
                yield current
            current = []
        else:
            current.append(token)
    if current:
        yield current


def check_git(args):
    while args and args[0].startswith("-"):
        args = args[2:] if args[0] in ("-C", "-c", "--git-dir", "--work-tree") else args[1:]
    if not args:
        return
    sub, rest = args[0], args[1:]
    if sub == "push":
        if rest and rest[0] in ("-u", "--set-upstream"):
            rest = rest[1:]
        if len(rest) != 2 or rest[0] != "origin" or not AGENT_BRANCH.fullmatch(rest[1]):
            block("only `git push -u origin agents/<item-name>` is allowed.")
    if sub == "remote" and rest and rest[0] in ("add", "set-url", "rename", "remove"):
        block("git remotes stay as they are.")
    if sub == "config" and not any(a in ("--get", "--list", "-l", "get", "list") for a in rest):
        block("git settings stay as they are.")
    if sub == "worktree" and rest and rest[0] != "list":
        block("worktrees are Marc's.")


def check_words(words):
    while words and (words[0] in PREFIXES or re.match(r"^\w+=", words[0])):
        words = words[1:]
    if not words:
        return
    name, args = os.path.basename(words[0]), words[1:]
    if name in SHELLS and "-c" in args[:-1]:
        check_bash(args[args.index("-c") + 1])
    elif name == "eval":
        check_bash(" ".join(args))
    elif name == "git":
        check_git(args)
    elif name == "gh":
        plain = [a for a in args if not a.startswith("-")]
        if plain[:1] == ["api"]:
            if any(re.match(r"^(-X|--method|-f|-F|--field|--raw-field|--input)", a) for a in args):
                block("only reading from the GitHub API is allowed.")
        elif plain and (plain[0] not in GH_OK or (plain[1:2] and plain[1] not in GH_OK[plain[0]])):
            block(f"`gh {' '.join(plain[:2])}` is Marc's to run.")
    elif name in ("supabase", "fastlane", "osascript", "security", "claude"):
        block(f"`{name}` is not for the agents.")
    elif name in ("npx", "bunx", "wrangler", "vercel"):
        tool = " ".join(words)
        if re.search(r"\b(supabase|vercel|fastlane)\b", tool) or (
                "wrangler" in tool and not re.search(r"\bpages dev\b", tool)):
            block("deploying is Marc's to do.")
    elif name == "xcodebuild":
        if any(a == "archive" or a in ("-exportArchive", "-allowProvisioningUpdates") for a in args):
            block("release builds are Marc's to make.")
    elif name == "xcrun" and any(a in ("altool", "notarytool") for a in args):
        block("uploads to Apple are Marc's to do.")
    elif name in ("curl", "wget", "http", "psql") and LIVE.search(" ".join(args)):
        block("live services are off limits.")


def check_bash(text):
    if SECRETS.search(text):
        block("that touches keys or passwords.")
    if HIDDEN_PUSH.search(text):
        block("only `git push -u origin agents/<item-name>` is allowed.")
    try:
        parsed = list(commands(text))
    except ValueError:
        block("the command couldn't be read safely. Split it into simpler ones.")
    for words in parsed:
        check_words(words)


def check_edit(path, root):
    full = os.path.realpath(os.path.join(root, path))
    team = os.path.realpath(os.path.join(root, "agent-team"))
    if full.startswith(team + os.sep):
        rel = os.path.relpath(full, team)
        if rel not in ("BACKLOG.md", "NOTES.md"):
            block("only BACKLOG.md and NOTES.md can be changed there.")
        return
    if full.startswith(os.path.realpath(os.path.join(root, ".claude")) + os.sep):
        block("the team's own setup is Marc's to change.")
    if "/supabase/migrations/" in full and os.path.exists(full):
        block("existing migrations may already be live. Add a new numbered file.")
    if SECRETS.search(full):
        block("that touches keys or passwords.")


def main():
    call = json.load(sys.stdin)
    tool, data = call.get("tool_name", ""), call.get("tool_input") or {}
    root = os.environ.get("CLAUDE_PROJECT_DIR") or call.get("cwd") or os.getcwd()
    if tool.startswith("mcp__"):
        block("connected apps are off for the agents.")
    if tool == "Bash":
        check_bash(data.get("command", ""))
    elif tool in ("Edit", "Write", "NotebookEdit"):
        check_edit(data.get("file_path") or data.get("notebook_path") or "", root)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except Exception as error:  # Any other exit code would let the call through.
        block(f"the guard itself failed ({error}).")
