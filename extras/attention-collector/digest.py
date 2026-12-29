"""The text of digest.md, from the attention monitor's database."""
import store


def item_lines(row):
    yield f"- **{row['title']}** (`{row['key']}`, since {store.local(row['first_seen'])})"
    if row["action"]:
        yield f"  - Suggested: {row['action']}"
    if row["draft"]:
        yield f"  - Draft: \"{row['draft']}\""
    if row["url"]:
        yield f"  - {row['url']}"


def digest_lines(db, now):
    yield f"# Attention digest, {store.local(now)}"
    errors = [f"{row['name']}: {row['error']}" for row in db.execute("SELECT * FROM sources WHERE error IS NOT NULL")]
    yield "Could not read: " + ("; ".join(errors) if errors else "nothing")
    for priority, heading in (("urgent", "Urgent"), ("normal", "Needs you"), ("fyi", "Good to know")):
        rows = db.execute(f"SELECT * FROM items WHERE {store.OPEN_ITEM} AND priority = ? ORDER BY first_seen, key",
                          (now, priority))
        lines = [line for row in rows for line in item_lines(row)]
        yield from ["", f"## {heading}", *(lines or ["- nothing"])]
    yield from ["", "## Meetings, next 3 days"]
    for row in db.execute("SELECT * FROM records WHERE kind = 'meeting' AND at BETWEEN ? AND ? ORDER BY at",
                          (now - 900, now + 3 * 86400)):
        yield f"- {store.local(row['at'])} {row['title']}" + (f": {row['text']}" if row["text"] else "")
    yield from ["", "## Work"]
    for row in db.execute("SELECT * FROM work WHERE state != 'done' OR closed > ? ORDER BY state = 'done', opened, id",
                          (now - 86400,)):
        refs = ", ".join(row[name] for name in ("tickets", "prs") if row[name])
        yield f"- **{row['title']}** [{row['state']}] {row['claude'] or 'no Claude'}{': ' + refs if refs else ''}"
        yield f"  - Done when: {row['done_when'] or '?'}. Next: {row['next'] or '-'}"
    nudges = db.execute("SELECT * FROM work WHERE nudged_at > ? ORDER BY nudged_at", (now - 86400,)).fetchall()
    yield from ["", "## Nudges sent, last 24 h"]
    yield from [f"- {store.local(row['nudged_at'])} {row['claude']}: {row['title']}" for row in nudges] or ["- none"]
