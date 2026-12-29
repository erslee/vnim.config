# Attention collector

A Claude Code skill that finds out what needs you and lists it in `vc`: a counter in the top bar, a popup on `Ctrl-\ a` and
a message for new items. `vc` runs it in one hidden Claude per Mac, every 30 minutes from 9 to 18, Monday to Friday.
It is optional: without it, `vc` starts no collector.

**It suggests only.** It never posts, replies, approves or merges. Its one action towards others is a fixed "check where
things stand and continue" text to a Claude of yours that stalled with unfinished work, once per stall.

## Before you install it

- **Privacy**: it saves summaries of your messages, mail and tickets in `~/.local/state/attention-monitor`, a folder only
  you can read. Claude reads the originals to write them, so check that your company allows that.
- **Cost**: it uses tokens of your default profile (`~/.claude`) all day.
- **Unattended**: it runs in auto mode, with every tool your connectors offer. The read-only rule is an instruction in
  `SKILL.md`, not a technical block. Connect only what you accept that for.

## Install

1. Install and log in: `python3`, `tmux`, `gh auth login`.
2. In Claude (Settings, Connectors) connect the sources you want: Slack, Gmail, Google Calendar, Notion, Jira.
   GitHub PRs and your other Claudes are always read, and need no connector.
3. Run `~/.config/nvim/setup.sh collector` and answer its questions. It copies this folder to
   `~/.claude/skills/attention-collector` and writes your answers to `sources.md` there.
4. Try it once: run `claude` in `~/dev` (in `~` when there is no `~/dev`), trust the folder when it asks, and type
   `/attention-collector dry`. It should end with a line like `attention 10:30: 1 urgent, 4 need you, …; unreadable none`.
5. Open `vc`. It starts the collector by itself, and `Ctrl-\ a` shows the list.

**Without the wizard**: copy every file of this folder except `README.md` and `sources.example.md` to
`~/.claude/skills/attention-collector`. Save `sources.example.md` there as `sources.md`, fill in the `{{…}}` marks and delete
the sections you don't use. Copy `SKILL.md` last: `vc` starts the collector once that file exists.

## Make it yours

| To change | Edit |
| --- | --- |
| What it reads | `sources.md`: channels, searches, a new `##` section for another connector |
| What counts as urgent, and how it words items | `SKILL.md`, section 4 |
| Work hours | both the hours in `store.py` (`cmd_begin`) and `SCHEDULE` in `lua/claude/collector.lua` |
| Model | `LAUNCH` in `lua/claude/collector.lua` |

A new source also needs its name in `SOURCES` in `store.py`. After a change to the scripts run `python3 test_monitor.py`.
Keep `sources.md` out of public repos: it holds your ids and channel names.

## Remove it

Delete `~/.claude/skills/attention-collector`, then end the running one with
`~/.config/nvim/scripts/claude-ctl stop attention-collector`. Its data stays in `~/.local/state/attention-monitor` until you delete it.
