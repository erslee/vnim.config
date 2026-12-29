#!/usr/bin/env python3
"""Database of the attention monitor: ~/.local/state/attention-monitor/attention.db (folder mode 700).

store.py begin [--now]            OFF outside Mon-Fri 09:00-17:59 (--now skips that), else what to read since when,
                                  and the open work and items
store.py save <batch.json>        saves one batch (format: SKILL.md) in one transaction
store.py handled <key> [why]      closes an item until its sig changes
store.py snooze <key>             hides an item until the next workday 09:00, or until its sig changes
store.py list [key]               open items that need no waiting, as JSON for the vc popup; with a key, that item
store.py seen <key>...            the user has seen these items: no longer marked new, until their sig changes
store.py search <words> [--kind K] [--days N] [--limit N]    full-text search, newest first
store.py show <record id>         one record in full
store.py digest                   writes digest.md and prints it
"""
import argparse
import json
import os
import sqlite3
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

from redaction import redact

STATE = Path(os.environ.get("ATTN_STATE") or Path.home() / ".local/state/attention-monitor")
SOURCES = ("slack", "gmail", "calendar", "notion", "jira", "github", "claudes")
FIRST_FILL = 7 * 86400
OVERLAP = 3600  # Slack search indexes late; records are keyed by id, so reading an hour twice adds nothing
PRIORITIES = ("urgent", "normal", "fyi")
WORK_STATES = ("working", "waiting-others", "needs-user", "stalled", "done")
KINDS = ("message", "mail", "meeting", "report", "decision", "pr", "ticket")
OPEN_ITEM = "handled IS NULL AND coalesce(snoozed, 0) <= ?"  # parameter: now
WORK_FIELDS = ("title", "sid", "claude", "tickets", "prs", "done_when", "state", "next", "progress")

SCHEMA = """
CREATE TABLE IF NOT EXISTS records(id TEXT PRIMARY KEY, kind TEXT NOT NULL, source TEXT NOT NULL, title TEXT NOT NULL,
  who TEXT, at INTEGER NOT NULL, url TEXT NOT NULL, text TEXT, work TEXT, saved INTEGER NOT NULL);
CREATE VIRTUAL TABLE IF NOT EXISTS records_fts USING fts5(id UNINDEXED, title, who, text, work);
CREATE TABLE IF NOT EXISTS work(id TEXT PRIMARY KEY, title TEXT, sid TEXT, claude TEXT, tickets TEXT, prs TEXT,
  done_when TEXT, state TEXT NOT NULL, next TEXT, progress TEXT, opened INTEGER, updated INTEGER, closed INTEGER,
  stalled_at INTEGER, nudged_at INTEGER, nudged_progress TEXT);
CREATE TABLE IF NOT EXISTS items(key TEXT PRIMARY KEY, priority TEXT NOT NULL, sig TEXT NOT NULL, title TEXT NOT NULL,
  action TEXT, draft TEXT, url TEXT, first_seen INTEGER, last_seen INTEGER, handled INTEGER, why TEXT, notified INTEGER,
  snoozed INTEGER, seen INTEGER);
CREATE TABLE IF NOT EXISTS sources(name TEXT PRIMARY KEY, at INTEGER, error TEXT);
"""

def fail(message):
    sys.exit(f"attention: {message}")


def connect():
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True)
    STATE.chmod(0o700)
    db = sqlite3.connect(STATE / "attention.db", timeout=20)
    db.row_factory = sqlite3.Row
    db.executescript(SCHEMA)
    add_item_columns(db)
    return db


def add_item_columns(db):
    """Databases made before these existed. Two processes may get here at once: the later one finds it done."""
    present = {row["name"] for row in db.execute("PRAGMA table_info(items)")}
    for name in {"snoozed", "seen"} - present:
        try:
            with db:
                db.execute(f"ALTER TABLE items ADD COLUMN {name} INTEGER")
                if name == "seen":  # the items so far are not news
                    db.execute("UPDATE items SET seen = last_seen")
        except sqlite3.OperationalError as error:
            if "duplicate column" not in str(error):
                raise


def local(epoch, form="%a %d %b %H:%M"):
    return datetime.fromtimestamp(epoch).strftime(form)


def check(value, allowed, what):
    if value not in allowed:
        fail(f"bad {what}: {value!r} (one of {', '.join(allowed)})")


def save_record(db, record, now):
    check(record["kind"], KINDS, "kind")
    row = {name: redact(record.get(name)) for name in ("id", "kind", "source", "title", "who", "url", "text", "work")}
    row.update(at=int(record["at"]), saved=now)
    db.execute(
        "INSERT OR REPLACE INTO records(id, kind, source, title, who, at, url, text, work, saved)"
        " VALUES(:id, :kind, :source, :title, :who, :at, :url, :text, :work, :saved)", row)
    db.execute("DELETE FROM records_fts WHERE id = ?", (row["id"],))
    db.execute("INSERT INTO records_fts VALUES(:id, :title, :who, :text, :work)", row)


def save_work(db, work, now):
    unknown = set(work) - set(WORK_FIELDS) - {"id"}
    if unknown:
        fail(f"unknown work fields: {', '.join(sorted(unknown))}")
    old = db.execute("SELECT * FROM work WHERE id = ?", (work["id"],)).fetchone()
    row = dict(old) if old else {"id": work["id"], "state": "working", "opened": now}
    before = (row.get("state"), row.get("progress"))
    row.update({name: redact(work[name]) for name in WORK_FIELDS if name in work}, updated=now)
    check(row["state"], WORK_STATES, "work state")
    if row["state"] != "stalled":
        row["stalled_at"] = None
    elif before != ("stalled", row.get("progress")):
        row["stalled_at"] = now
    row["closed"] = (row.get("closed") or now) if row["state"] == "done" else None
    names = list(row)
    db.execute(f"INSERT OR REPLACE INTO work({', '.join(names)}) VALUES({', '.join(':' + n for n in names)})", row)


def save_item(db, item, now):
    check(item["priority"], PRIORITIES, "priority")
    row = {name: redact(item.get(name)) for name in ("key", "priority", "sig", "title", "action", "draft", "url")}
    old = db.execute("SELECT * FROM items WHERE key = ?", (row["key"],)).fetchone()
    same = old is not None and old["sig"] == row["sig"]
    row.update(now=now, first=old["first_seen"] if old else now)
    row.update({name: old[name] if same else None for name in ("handled", "why", "notified", "snoozed", "seen")})
    db.execute(
        "INSERT OR REPLACE INTO items(key, priority, sig, title, action, draft, url, first_seen, last_seen, handled, why,"
        " notified, snoozed, seen) VALUES(:key, :priority, :sig, :title, :action, :draft, :url, :first, :now,"
        " :handled, :why, :notified, :snoozed, :seen)", row)


def set_handled(db, key, why, now):
    if not db.execute("UPDATE items SET handled = ?, why = ? WHERE key = ?", (now, redact(why), key)).rowcount:
        fail(f"no item {key}")


def next_workday_morning(now):
    morning = datetime.fromtimestamp(now).replace(hour=9, minute=0, second=0, microsecond=0)
    while morning.timestamp() <= now or morning.weekday() > 4:
        morning += timedelta(days=1)
    return int(morning.timestamp())


def snooze(db, key, now):
    until = next_workday_morning(now)
    if not db.execute("UPDATE items SET snoozed = ? WHERE key = ?", (until, key)).rowcount:
        fail(f"no item {key}")
    return until


def save_source(db, source):
    check(source["name"], SOURCES, "source")
    db.execute("INSERT OR IGNORE INTO sources(name) VALUES(?)", (source["name"],))
    if source.get("error"):  # the cursor stays, so the next run reads the gap again
        db.execute("UPDATE sources SET error = ? WHERE name = ?", (redact(source["error"]), source["name"]))
    if source.get("at"):
        db.execute("UPDATE sources SET at = ?, error = ? WHERE name = ?",
                   (int(source["at"]), redact(source.get("error")), source["name"]))


def cmd_save(db, args, now):
    batch = json.loads(Path(args.batch).read_text())
    with db:
        for record in batch.get("records", []):
            save_record(db, record, now)
        for work in batch.get("work", []):
            save_work(db, work, now)
        for item in batch.get("items", []):
            save_item(db, item, now)
        for item in batch.get("handled", []):
            set_handled(db, item["key"], item.get("why"), now)
        for source in batch.get("sources", []):
            save_source(db, source)
    print("saved " + ", ".join(f"{len(batch[name])} {name}" for name in batch if batch[name]))


def cmd_begin(db, args, now):
    clock = datetime.fromtimestamp(now)
    if not args.now and (clock.weekday() > 4 or not 9 <= clock.hour < 18):
        print("OFF")
        return
    print(f"RUN now={now} ({local(now)})")
    cursors = {row["name"]: row["at"] for row in db.execute("SELECT * FROM sources")}
    for name in SOURCES:
        since = cursors[name] - OVERLAP if cursors.get(name) else now - FIRST_FILL
        print(f"{name}: since {since} ({local(since)}){'' if cursors.get(name) else ', first fill'}")
    print("## Open work")
    for row in db.execute("SELECT * FROM work WHERE state != 'done' ORDER BY opened"):
        print(json.dumps({k: row[k] for k in row.keys() if row[k] is not None}, ensure_ascii=False))
    print("## Open items")
    for row in db.execute("SELECT * FROM items WHERE handled IS NULL ORDER BY first_seen"):
        print(json.dumps({k: row[k] for k in ("key", "priority", "sig", "title", "url")}, ensure_ascii=False))


def cmd_list(db, args, now):
    where, value = ("key = ?", args.key) if args.key else (OPEN_ITEM, now)
    rows = db.execute(f"SELECT * FROM items WHERE {where} ORDER BY first_seen DESC, key", (value,)).fetchall()
    if args.key and not rows:
        fail(f"no item {args.key}")
    rows.sort(key=lambda row: PRIORITIES.index(row["priority"]))
    names = ("key", "priority", "title", "action", "draft", "url", "first_seen")
    print(json.dumps({"read_at": db.execute("SELECT max(at) FROM sources").fetchone()[0],
                      "items": [{"new": row["seen"] is None, **{name: row[name] for name in names if row[name] is not None}}
                                for row in rows]},
                     ensure_ascii=False))


def cmd_search(db, args, now):
    words = " ".join('"' + word.replace('"', '""') + '"' for word in args.words)
    rows = db.execute(
        "SELECT r.*, snippet(records_fts, 3, '', '', ' … ', 40) AS part FROM records_fts JOIN records r USING(id)"
        " WHERE records_fts MATCH ? AND r.at >= ? AND r.kind LIKE ? ORDER BY r.at DESC LIMIT ?",
        (words, now - args.days * 86400, args.kind or "%", args.limit)).fetchall()
    for row in rows:
        print(f"{local(row['at'], '%Y-%m-%d %H:%M')} {row['kind']} [{row['id']}] {row['title']} ({row['who'] or '-'})"
              f"\n  {row['part'] or ''}\n  {row['url']}")
    like = f"%{' '.join(args.words)}%"
    for row in db.execute("SELECT * FROM work WHERE id || ' ' || coalesce(title, '') || ' ' || coalesce(tickets, '') || ' '"
                          " || coalesce(prs, '') LIKE ?", (like,)):
        print(f"work [{row['id']}] {row['title']}: {row['state']}, next: {row['next'] or '-'}")
    if not rows:
        print("no records match")


def cmd_show(db, args, now):
    row = db.execute("SELECT * FROM records WHERE id = ?", (args.id,)).fetchone()
    if row is None:
        fail(f"no record {args.id}")
    print(json.dumps(dict(row, at=local(row["at"], "%Y-%m-%d %H:%M")), ensure_ascii=False, indent=1))


def cmd_digest(db, args, now):
    import digest  # it imports this module

    text = "\n".join(digest.digest_lines(db, now)) + "\n"
    path = STATE / "digest.md"
    path.write_text(text)
    path.chmod(0o600)
    print(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("begin").add_argument("--now", action="store_true")
    commands.add_parser("save").add_argument("batch")
    handled = commands.add_parser("handled")
    handled.add_argument("key")
    handled.add_argument("why", nargs="?")
    commands.add_parser("snooze").add_argument("key")
    commands.add_parser("seen").add_argument("keys", nargs="+")
    commands.add_parser("list").add_argument("key", nargs="?")
    search = commands.add_parser("search")
    search.add_argument("words", nargs="+")
    search.add_argument("--kind", choices=KINDS)
    search.add_argument("--days", type=int, default=3650)
    search.add_argument("--limit", type=int, default=15)
    commands.add_parser("show").add_argument("id")
    commands.add_parser("digest")
    args = parser.parse_args()
    db, now = connect(), int(time.time())
    if args.command == "handled":
        with db:
            set_handled(db, args.key, args.why, now)
    elif args.command == "seen":
        with db:
            db.executemany("UPDATE items SET seen = ? WHERE key = ?", [(now, key) for key in args.keys])
    elif args.command == "snooze":
        with db:
            print(f"snoozed until {local(snooze(db, args.key, now))}")
    else:
        {"begin": cmd_begin, "save": cmd_save, "search": cmd_search, "show": cmd_show, "list": cmd_list, "digest": cmd_digest}[
            args.command](db, args, now)


if __name__ == "__main__":
    main()
