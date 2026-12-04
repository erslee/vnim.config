# vc orchestrator: one Claude that runs the others

Date: 2026-12-04 · Status: draft, awaiting approval

## Intent and why

`vc` already runs many Claudes (hidden tmux sessions on the `claude-nvim` socket) across several Claude profiles
(config dirs `~/.claude`, `~/.claude_<name>`, `~/.claude-<name>`, each its own account with its own 5h / 7d limits).
Driving them means sidebar keys, one Claude at a time. The user wants one place to:

- **watch token consumption** — per profile and per session, and the 5h / 7d limits of each profile;
- **start many sessions for different projects** at once, each on a chosen profile, and **control them** (list, send a
  prompt, read what one is doing, stop it);
- **react to limits by rule**, adjustable per profile: when a profile nears a limit, warn, stop its Claudes, or move them to
  another profile.

That place is an **orchestrator Claude** that every `vc` opens, plus a command-line tool it (and the user) drives.

## Goals

1. Every `vc` starts the orchestrator Claude and shows it in a popup toggled by a hotkey, apart from the Claudes that take turns in the Claude window.
2. `scripts/claude-ctl`: list / start / stop / send / read / usage / move / watch over the `vc` tmux Claudes, profile-aware.
3. A watcher, run by `vc` every minute, applies per-profile limit rules from a config file the user or the orchestrator edits.
4. Moving a Claude to another profile keeps its conversation (resume on the new account).

## Non-goals

- Watching limits while no `vc` is open (that is approach B, a launchd job; `claude-ctl watch` is built so B can call it later).
- An MCP server (approach C).
- Controlling Claudes that are not in the `vc` tmux server (plain terminals, the editor's claudecode.nvim terminal, other
  machines). They still show in `list` / `usage` (read-only), from the status files.
- Killing a single subagent inside a Claude: there is no handle for it. `claude-ctl interrupt` (Esc) stops the Claude's current
  turn, agents included; that is the finest control offered.

## Anti-goals (failure even if it works)

- The orchestrator spending tokens while nothing happens (no polling by the Claude; the watcher is a script).
- A rule stopping or moving the same Claudes over and over, or two `vc`s acting on the same rule twice.
- Breaking the default profile: `~/.claude` needs `CLAUDE_CONFIG_DIR` **unset**, never set to `~/.claude` (see
  `lua/claude/profiles.lua` `env_value`).
- Losing a conversation on move or stop.

## Constraints (from the code today)

- tmux: socket `claude-nvim`, config `scripts/claude-tmux.conf`; a Claude's session is `claude-<term_id>`, its launch
  arguments are in the session option `@launch` (`lua/claude/tmux.lua`). The sidebar lists any such session it does not show
  under **Background**, and `<CR>` attaches it — Claudes started by `claude-ctl` appear there with no Lua change.
- Status files (`scripts/claude-status`, `~/.local/state/claude-status/<sid>.*`): `meta.json` has `session_id, cwd, term,
  config_dir, started`; `status.json` has `model, context, cost, rate_limits` with
  `rate_limits.{five_hour,seven_day}.{used_percentage,resets_at}`; `state` is `working|waiting|idle`; `agents/`, `loops/`.
  `term` (NVIM_CLAUDE_TERM) links a session to its tmux session; agent-team panes share the lead's term, earliest start is the lead.
- Limits are per account, so per profile: take the latest `status.json` among that profile's sessions (as
  `sessions.rate_limits()` does). They only refresh while a session of that profile renders its status line.
- Transcripts live in `<config_dir>/projects/<cwd with / and . turned into ->/<sid>.jsonl`, subagent transcripts in
  `<sid>/` next to it; `--resume <sid>` only finds a session in the config dir it was created in.
- `scripts/claude-usage` sums tokens across all profiles; it has no per-profile split.
- `vc` quits when its last Claude exits (`terminals.close_exited`); that changes (see layout): `vc` quits with the orchestrator.
- The `vc` popup shell (`Ctrl-/`, `lua/plugins/snacks.lua`) is a `Snacks.terminal` float attached to a hidden tmux session;
  the orchestrator popup follows the same pattern.
- Scripts are bash + jq + rg, like `claude-status` / `claude-usage`.

## Approaches

- **A. `claude-ctl` CLI + watcher run by `vc`** — *chosen.* Fewest new parts; no per-profile setup (the orchestrator's
  instructions and permission come on its command line); the watcher is a plain command so B can reuse it.
- B. Same, watcher as a launchd job — watches with `vc` closed, but one more thing to install and keep healthy. Deferred.
- C. MCP server — typed tools, but a server process and registration in every profile's settings. Rejected for the setup cost.

## Design

### `scripts/claude-ctl` (bash)

Talks to the same tmux server as `lua/claude/tmux.lua` (`tmux -L claude-nvim -f scripts/claude-tmux.conf`). A Claude is
addressed by session id, tmux term id, or a unique prefix / title match; ambiguous → error listing the matches.
Output is plain text by default, `--json` for scripts. Every command exits non-zero with a one-line reason on failure.

| Command | Does |
| --- | --- |
| `list` | Every recorded session: id, title, profile, cwd, state, model, context %, cost, agents, loops, and whether it is controllable (has a live `claude-<term>` tmux session). Same 12h recency rule as the sidebar, plus every live tmux Claude. |
| `start <dir> [--profile <name>] [-- <claude args>]` | New tmux Claude in `<dir>` on the profile (default: the caller's `CLAUDE_CONFIG_DIR`). New term id `ctl-<epoch>-<n>`. Sets `@launch` to the claude args, `NVIM_CLAUDE_TERM`, and `CLAUDE_CONFIG_DIR` (unset for `~/.claude`, mirroring `terminals.claude_command`). No IDE env (no Neovim to connect to). Prints the term id. Several `<dir>`s allowed. |
| `send <who> <text>` | Types text into the Claude and presses Enter (`send-keys -l`, then `Enter`). No checks and no confirmation, whatever the Claude is doing. |
| `read <who> [--lines N]` | The last N (default 60) lines of its screen (`capture-pane -p -J`). |
| `interrupt <who>` | Sends Esc: stops the current turn and its agents. |
| `stop <who>` | Graceful: Esc, then `/exit` Enter; waits up to 10 s for the tmux session to end, then `kill-session`. A kill skips SessionEnd, so it then removes that session's status files itself. Records the Claude in `~/.local/state/claude-ctl/stopped.json` (sid, term id, cwd, profile, `@launch`, why). |
| `resume <who\|--profile P\|--all>` | Brings stopped Claudes back: a tmux Claude with the same term id, cwd and `@launch`, running `claude --resume <sid> <launch>` on its profile; removes them from `stopped.json`. Only ever run on request, never by the watcher. |
| `events [--since T]` | The watcher's log (`~/.local/state/claude-ctl/events.log`): what fired, what it stopped or moved. |
| `usage [--hours H] [--by session\|profile]` | Tokens (same formula as `claude-usage`: input + output + cache writes, each message id once) over the window, split per profile or per session, plus each profile's latest 5h / 7d `used_percentage` and reset time. |
| `move <who> <profile>` | Restart in place, so a `vc` showing it stays attached: set `remain-on-exit on` on its tmux session, Esc + `/exit`, wait for the pane to die; copy `<sid>.jsonl` and `<sid>/` from the source profile's projects folder to the target's (same subfolder name); set the session's `CLAUDE_CONFIG_DIR` (or unset it for `~/.claude`); `respawn-pane` with `claude --resume <sid> <launch>`; turn `remain-on-exit` off again. Then wait up to 30 s for the session's `meta.json` to report the target `config_dir`: on success delete the source copy (so `/resume` and per-profile usage see it once); on failure respawn on the source profile and report. Refuses if the target is at/over its own rule threshold. Warns that the first reply re-reads the whole context on the new account. |
| `rules [show\|set <profile> ...\|clear <profile>]` | Read / edit the rules file (below), so the orchestrator never hand-edits JSON. |
| `watch [--dry-run]` | One pass of the rule engine (below); prints what it did. |

Because `move` never ends the tmux session, a `vc` showing the Claude keeps showing it and its saved state is unchanged.

### Rules and the watcher

Rules file: `${XDG_CONFIG_HOME:-~/.config}/claude-ctl/rules.json` (user config, not in the repo; absent = no rules):

```json
{
  "mts":     { "window": "5h", "at": 90, "action": "move", "to": "claude" },
  "claude":  { "window": "5h", "at": 95, "action": "stop" },
  "work":    { "window": "7d", "at": 80, "action": "warn" }
}
```

Keys are profile names as `profiles.name()` gives them, with `claude` meaning `~/.claude`. `window`: `5h` | `7d`.
`action`: `warn` | `stop` | `move` (needs `to`).

`claude-ctl watch`, per profile with a rule, when its `used_percentage` for the window is ≥ `at`:

- `warn`: report only.
- `stop`: stop every controllable Claude of that profile (recorded in `stopped.json`). They stay stopped after the limit resets; they come back only when the user asks (`claude-ctl resume`, directly or through the orchestrator).
- `move`: move each to `to`; if `to` is itself over its threshold (or has no limits data), fall back to `stop` and say so.

Each firing is recorded in `~/.local/state/claude-ctl/fired.json` keyed by profile + window + `resets_at`, so a rule fires
once per limit window and again only after the limit resets. A lock (`mkdir`-based, stale after 5 min) makes concurrent
`watch` runs from several `vc`s a no-op.

`vc` runs `claude-ctl watch` every 60 s (a `vim.uv` timer in `lua/claude/mode.lua`), detached from Neovim
(`vim.system(..., { detach = true })`) so quitting `vc` mid-run never cuts a move in half. Each action goes to `events.log`;
when a run did something, `vc` shows a `vim.notify`. Nothing is typed into the orchestrator: it reads `claude-ctl events`
when the user asks, so the watcher never costs tokens.

### The orchestrator Claude

- One per machine: tmux term id `orchestrator` (session `claude-orchestrator`). Every `vc` attaches to it if it runs, else
  starts it, on the profile `vc` was started with, in `~/dev` (`~` when there is none; it works across projects).
- Started as `claude --append-system-prompt-file scripts/orchestrator-prompt.md --allowedTools
  "Bash(~/.config/nvim/scripts/claude-ctl:*)" -n orchestrator`. The prompt file says what `claude-ctl` does, that it must
  never start/stop/move itself, that it must not poll (no `/loop` on usage), and to confirm before `stop`/`move` the user did
  not ask for by name.
- `claude-ctl list` marks it as the orchestrator. A `stop` rule never stops it (the user would lose control); a `move` rule
  moves it like any other Claude.
- If it exits, the next `vc` start (or `<leader>ao` / `Ctrl-\ o`) brings it back, resuming its last session on the profile it
  ran on: session id and config dir saved in `claude-mode.json` under the key `orchestrator` (a fresh orchestrator when that
  session can no longer be found).

### `vc` layout

The layout stays as today (sidebar, Claude window, usage chart). The orchestrator lives in a popup:

```
┌ info sidebar ┬ Claude ──────────────────────────┐
│ sessions  ┌ orchestrator ──────────────────┐   │
│           │ > start app-a and app-b on mts │   │
│           │ ● Started 2 Claudes …          │   │
│           └────────────────────────────────┘   │
├ token usage ─┴─────────────────────────────────┤
└────────────────────────────────────────────────┘
```

- `vc` starts (or attaches to) the orchestrator's tmux session at startup, hidden. `Ctrl-\ o` (in a terminal) /
  `<leader>ao` (normal mode) toggles a `Snacks.terminal` float attached to it, like the `Ctrl-/` popup shell; focus goes into
  it, typing ready. The same key hides it again; hiding only detaches the view, the orchestrator keeps running.
- The orchestrator is not in `terminals.live()`: cycling, the Claude window and the per-directory save ignore it.
- **`vc` quits when the orchestrator exits** (`/exit` in it): its popup terminal's exit runs `qall`. The orchestrator is
  shared, so ending it closes every open `vc`; their Claudes keep running in tmux and are restored next time. `:qa` also
  quits, leaving the orchestrator running.
- `vc` no longer quits when its last Claude exits (`close_exited` drops the `qall`): the Claude window shows a short hint
  (`<C-\\>n` new Claude, `<C-\\>d` in a folder, `<C-\\>o` orchestrator).
- Startup otherwise as today: restore this directory's Claudes, else start one with the `vc <args>`; the Claude window is
  focused.
- The sidebar shows the orchestrator at the top, marked `◆`, outside the session tree; `<CR>` on it opens the popup.

### README

New section under Claude mode: the orchestrator, `claude-ctl` commands, the rules file with an example, and the new hotkey.

## My calls (check these)

- Popup hotkey `Ctrl-\ o` / `<leader>ao`, popup started hidden at `vc` start.
- One orchestrator per machine, shared by every `vc`, running in `~/dev` on the profile of the `vc` that first started it.
- Rules file location and format; rules fire once per limit window.
- `move` falls back to `stop` when the target profile is over its own threshold; it restarts in the same tmux session and
  deletes the source copy only after the target start is confirmed.
- The watcher never types into the orchestrator; it logs and notifies.
- `vc` no longer quits with its last Claude; ending the orchestrator closes every `vc` (it is shared).
- A `stop` rule never stops the orchestrator; a `move` rule moves it.

## Decided by the user

- Approach A.
- Limit rules adjustable per profile: warn, stop, or move to another profile.
- Claudes a rule stopped stay stopped after the limit resets; they come back only when the user asks.
- The orchestrator is a popup on a hotkey, not a pinned window.
- `vc` quits when the orchestrator quits.
- `send` types into a Claude without any confirmation.
- `stop` is graceful `/exit` first, kill after 10 s.

## Left to the builder

- Exact text/JSON output formats of `claude-ctl`, flag spelling, matching rules for `<who>`.
- Timer plumbing in `mode.lua`, how the watcher result is parsed.
- Orchestrator prompt wording.
- Tests: `claude-ctl` against a throwaway tmux socket (`CLAUDE_CTL_SOCKET` override) with a fake `claude` on PATH; rule
  engine with fixture status files.
