#!/usr/bin/env python3
"""The only two things the attention monitor does outside its own folder.

act.py nudge <work id> [--dry]    one fixed "check and continue" text to the Claude of a stalled work item
act.py notify [--dry]             one desktop notification for the urgent open items not notified before

The nudge rules live here, not with the caller. It is sent only when the work item is stalled for STALL_WAIT, was not
nudged at this same progress before (once per stall), and its Claude is live, idle, has no loop or agent, is not the
orchestrator, and shows no dialog, background job or unsent draft.
"""
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

import store

CTL = os.environ.get("ATTN_CTL") or str(Path.home() / ".config/nvim/scripts/claude-ctl")
SOCKET = os.environ.get("CLAUDE_CTL_SOCKET") or "claude-nvim"
STALL_WAIT = 900
NUDGE = (
    "Automatic check from the attention monitor, not a message from the user: it approves nothing and answers no "
    "question. Check where things stand and continue your unfinished work within what the user already allowed. "
    "If you are done or need the user, say so in one line."
)
ESCAPES = re.compile(r"\x1b\[[0-9;]*m")
DIALOG = re.compile(r"Do you want|Would you like|Esc to cancel|Enter to (select|confirm)|❯\s*\d+\. ")
BACKGROUND = re.compile(r"\b\d+ (shell|monitor|task|agent)s?\b|esc to interrupt")


def run(*command):
    return subprocess.run(command, capture_output=True, text=True, timeout=30)


def work_blocker(work, now):
    if work["state"] != "stalled":
        return f"the item is {work['state']}, not stalled"
    if not work["sid"]:
        return "no session is recorded for it"
    if work["nudged_at"] and work["nudged_progress"] == (work["progress"] or ""):
        return "already nudged for this stall"
    if now - work["stalled_at"] < STALL_WAIT:
        return f"stalled for less than {STALL_WAIT // 60} minutes"
    return None


def claude_blocker(claude):
    if claude is None:
        return "its session is gone"
    if claude["orchestrator"] or claude["term"] == "orchestrator":
        return "that is the orchestrator"
    if not (claude["live"] and claude["controllable"]):
        return "its session is not running"
    if claude["state"] != "idle":
        return f"it is {claude['state']}"
    if claude["loops"] or claude["agents"]:
        return "it has a loop or running agents"
    return None


def screen_blocker(screen):
    """Typed text would be sent along with the nudge, so a draft blocks it. Claude Code shows its own prompt
    suggestions dim (SGR 2): those are not a draft."""
    lines = screen.rstrip().splitlines()
    plain = [ESCAPES.sub("", line) for line in lines]
    if any(DIALOG.search(line) for line in plain[-25:]):
        return "a dialog or question is open"
    boxes = [index for index, line in enumerate(plain) if line.startswith("❯")]
    if not boxes:
        return "no prompt box on its screen"
    if any(BACKGROUND.search(line) for line in plain[boxes[-1] + 1:]):
        return "it still runs something in the background"
    typed = ESCAPES.sub("", re.split(r"\x1b\[2m", lines[boxes[-1]].split("❯", 1)[1])[0])
    if re.sub(r"\[⧉[^\]]*\]", "", typed).strip():
        return "an unsent draft is in its prompt box"
    return None


def nudge(db, work_id, dry, now):
    work = db.execute("SELECT * FROM work WHERE id = ?", (work_id,)).fetchone()
    if work is None:
        store.fail(f"no work item {work_id}")
    blocker = work_blocker(work, now)
    claude = None
    if blocker is None:
        listed = run(CTL, "list", "--json")
        if listed.returncode:
            store.fail(f"claude-ctl list failed: {listed.stderr.strip()}")
        claude = next((row for row in json.loads(listed.stdout) if row["sid"] == work["sid"]), None)
        blocker = claude_blocker(claude)
    if blocker is None:
        screen = run("tmux", "-L", SOCKET, "capture-pane", "-e", "-p", "-t", f"=claude-{claude['term']}:")
        blocker = "its screen could not be read" if screen.returncode else screen_blocker(screen.stdout)
    if blocker:
        return f"NOT SENT {work_id}: {blocker}"
    if dry:
        return f"WOULD SEND {work_id} to {claude['name']}"
    with db:  # recorded first: a send that fails halfway must not be repeated
        db.execute("UPDATE work SET nudged_at = ?, nudged_progress = ? WHERE id = ?", (now, work["progress"] or "", work_id))
    sent = run(CTL, "send", claude["term"], NUDGE)
    if sent.returncode:
        store.fail(f"nudge to {claude['name']} failed: {sent.stderr.strip()}")
    return f"SENT {work_id} to {claude['name']}"


def notify(db, dry, now):
    due = db.execute(f"SELECT * FROM items WHERE priority = 'urgent' AND {store.OPEN_ITEM} AND notified IS NULL"
                     " ORDER BY first_seen", (now,)).fetchall()
    if not due:
        return "nothing urgent and new"
    text = due[0]["title"][:150] + (f" (+{len(due) - 1} more)" if len(due) > 1 else "")
    if dry:
        return f"WOULD NOTIFY: {text}"
    # The text comes from Slack, mail or GitHub: an argument, never script source
    shown = run("osascript", "-e", "on run argv", "-e",
                'display notification (item 1 of argv) with title "Needs you" sound name "Ping"', "-e", "end run", text)
    if shown.returncode:
        store.fail(f"notification failed: {shown.stderr.strip()}")
    with db:
        db.executemany("UPDATE items SET notified = ? WHERE key = ?", [(now, row["key"]) for row in due])
    return f"NOTIFIED: {text}"


def main(args):
    dry = "--dry" in args
    args = [arg for arg in args if arg != "--dry"]
    now = int(time.time())
    if len(args) == 2 and args[0] == "nudge":
        print(nudge(store.connect(), args[1], dry, now))
    elif args == ["notify"]:
        print(notify(store.connect(), dry, now))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
