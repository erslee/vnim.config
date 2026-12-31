# Neovim config

Personal Neovim 0.12 config for macOS, managed with [lazy.nvim](https://github.com/folke/lazy.nvim): LSP, pickers, git, debugging,
automatic sessions and a deep Claude Code integration, including a dedicated Claude mode (`vc`).

## Features

- **Pickers and explorer** ([snacks.nvim](https://github.com/folke/snacks.nvim)): files, grep, buffers, git, LSP symbols, diagnostics,
  help, keymaps and more; file explorer, scratch buffers, zen mode, notifications, lazygit, start dashboard with recent sessions
- **File manager**: [yazi](https://github.com/mikavilpas/yazi.nvim) in a floating window
- **Motion**: [flash.nvim](https://github.com/folke/flash.nvim) jumps, [treewalker](https://github.com/aaronik/treewalker.nvim) syntax-tree moves,
  [harpoon](https://github.com/ThePrimeagen/harpoon) file marks, tmux-aware window moves
- **Editing**: [mini.surround](https://github.com/echasnovski/mini.surround), autopairs, auto-closing HTML/JSX tags, expand region,
  [yanky](https://github.com/gbprod/yanky.nvim) yank history, `x` does not overwrite the clipboard
- **LSP and formatting**: Mason with `ts_ls`, `lua_ls`, `pyright`, `ruff`; nvim-cmp completion; prettierd and stylua via none-ls / formatter.nvim;
  Treesitter with sticky context; [trouble](https://github.com/folke/trouble.nvim) for diagnostics, symbols and references
- **Git**: gitsigns, diffview, lazygit, git pickers and browse
- **Debugging**: nvim-dap with the VS Code JS debugger, `.vscode/launch.json` support, dap-ui
- **Markdown**: rendered in place with [render-markdown](https://github.com/MeanderingProgrammer/render-markdown.nvim)
- **Sessions**: a plain `nvim` restores the session of the directory ([persistence](https://github.com/folke/persistence.nvim)),
  autosaves it as you work, reopens files at the last cursor position, and brings back its Claude terminals with their conversations
- **UI**: lualine with buffers, tabs, LSP progress, git branch, session autosave state and clock; per-window Claude status;
  smooth cursor; `retrobox` colorscheme
- **Claude Code**: [claudecode.nvim](https://github.com/coder/claudecode.nvim) IDE integration, several Claude terminals side by side,
  each with its own status line, an info buffer with every session, its agents and loops, and [Claude mode](#claude-mode-vc)

## Requirements

Neovim 0.12+, git, a Nerd Font, tmux (optional, keeps `vc` Claudes running), [ripgrep](https://github.com/BurntSushi/ripgrep), [jq](https://jqlang.github.io/jq/),
[yazi](https://yazi-rs.github.io/), [lazygit](https://github.com/jesseduffield/lazygit) and the [Claude Code](https://docs.claude.com/en/docs/claude-code) CLI.
LSP servers, formatters and debuggers are installed by Mason on first start.

On a new machine, run `~/.config/nvim/setup.sh`: it sets up everything outside this repo (tools, `vc`, Claude profiles and
hooks), asking before each change. [SETUP.md](SETUP.md) explains the steps.

## Hotkeys

Leader is `Space`. `<leader>?` shows the buffer's keymaps, and which-key lists every group as you type.

### Files, buffers and windows

| Key | Action |
| --- | --- |
| `<leader><space>` | Smart find files |
| `<leader>ff` / `fg` / `fr` / `fc` / `fp` | Find files / git files / recent / config file / projects |
| `<leader>,` or `<leader>fb` | Buffers |
| `<leader>/` or `<leader>sg` | Grep |
| `<leader>sw` | Grep word or selection |
| `<leader>e`, `<leader>bb`, `Cmd-b` | File explorer |
| `f`, `<leader>f`, `<leader>-` | Yazi at the current file |
| `<leader>cw` / `Ctrl-Up` | Yazi in the working directory / resume last Yazi |
| `[b` / `]b`, `<leader>bp` / `<leader>bn` | Previous / next buffer |
| `<leader>bd` / `<leader>bQ` / `<leader>br` | Delete buffer / delete other buffers / reopen last buffer |
| `<leader>s` / `<leader>v` | Split / vertical split |
| `<leader>=` | Equalize windows |
| `Ctrl-h/j/k/l` | Move between windows and tmux panes (also from terminals) |
| `<leader>z` / `<leader>Z` | Zen mode / zoom window |
| `<leader>.` / `<leader>S` | Scratch buffer / pick a scratch buffer |
| `<leader>ww`, `<leader>ss`, `Cmd-s` | Save |
| `<leader>wq` / `<leader>qq` | Close window / quit all |

### Motion and editing

| Key | Action |
| --- | --- |
| `s` / `S` | Flash jump / Flash Treesitter select |
| `r` / `R` (after an operator) | Remote Flash / Treesitter search |
| `Ctrl-s` (in `/` search) | Toggle Flash labels |
| `Cmd-h/j/k/l` | Treewalker: move between syntax nodes |
| `<leader>ha` / `<leader>hl` | Harpoon: add file / list |
| `Ctrl-1..4`, `[h` / `]h` | Harpoon: go to mark 1-4 / previous / next |
| `gsa` / `gsd` / `gsr` | Add / delete / replace surrounding |
| `gsf` / `gsF` / `gsh` | Find right / find left / highlight surrounding |
| `+` / `_` | Expand / shrink region |
| `p` / `P` / `gp` / `gP` | Put (yanky) |
| `<leader>y`, `<leader>yp` / `<leader>yn`, `<leader>yh` | Yank, cycle through yank history, yank history |
| `gc` / `gcc` | Toggle comment |
| `Cmd-h/l`, `Cmd-H/L` (insert) | Word back / forward, line start / end |
| `<leader>um` | Toggle Markdown rendering |
| `Ctrl-/` | Toggle terminal (also from inside a terminal, including Claude) |
| `<leader>tv` / `<leader>ts` | Terminal in a vertical / horizontal split |

### LSP, diagnostics and formatting

| Key | Action |
| --- | --- |
| `gd` / `gI` / `gy` | Definition / implementation / type definition |
| `gr` | References |
| `K` / `<leader>ck` | Hover / signature help |
| `<leader>rn` / `<leader>cR` | Rename symbol / rename file |
| `<leader>ca` / `<leader>ce` | Code action / diagnostic under cursor |
| `[d` / `]d`, `[[` / `]]` | Previous / next diagnostic, previous / next reference |
| `<leader>ft` | Format buffer |
| `<leader>sS` | Workspace symbols |
| `<leader>sd` / `<leader>sD` | Diagnostics / buffer diagnostics (picker) |
| `<leader>xx` / `<leader>xX` | Diagnostics / buffer diagnostics (Trouble) |
| `<leader>cs` / `<leader>cl` | Symbols / LSP references (Trouble) |
| `<leader>xL` / `<leader>xQ` | Location list / quickfix list (Trouble) |

### Search pickers

`<leader>s` followed by: `b` buffer lines · `B` grep open buffers · `"` registers · `/` search history · `c` command history ·
`C` commands · `h` help · `H` highlights · `i` icons · `j` jumps · `k` keymaps · `m` marks · `M` man pages · `l` location list ·
`q` quickfix · `a` autocmds · `p` plugin specs · `u` undo history · `R` resume the last picker.
Also `<leader>:` command history · `<leader>n` notification history · `<leader>un` dismiss notifications · `<leader>uC` colorschemes.

### Git

| Key | Action |
| --- | --- |
| `<leader>gg` | Lazygit |
| `<leader>gs` / `<leader>gd` / `<leader>gS` | Status / diff hunks / stash |
| `<leader>gl` / `<leader>gL` / `<leader>gf` | Log / log of line / log of file |
| `<leader>gb` / `<leader>gB` | Branches / open in browser |

### Debugging

| Key | Action |
| --- | --- |
| `F9` / `<leader>da` | Continue / run (loads `.vscode/launch.json`) |
| `F5` or `<leader>do` / `<leader>dO` | Step over / step out |
| `F4` | Toggle breakpoint |
| `F8` / `F2` | Toggle dap-ui / evaluate |

### Sessions

| Key | Action |
| --- | --- |
| `<leader>qs` / `<leader>ql` / `<leader>qS` | Restore session of this directory / last session / select a session |
| `<leader>qd` | Don't save the session on exit |

### Claude Code

| Key | Action |
| --- | --- |
| `<leader>ac` / `<leader>af` | Toggle / focus the Claude side panel |
| `<leader>ar` / `<leader>aC` | Resume / continue a conversation |
| `<leader>am` | Select model |
| `<leader>ab` / `<leader>as` | Add current file / send selection (or explorer file) to Claude |
| `<leader>aa` / `<leader>ad` | Accept / deny Claude's proposed diff |
| `<leader>av` / `<leader>ah` / `<leader>an` | New Claude in a vertical split / horizontal split / the current window |
| `<leader>ap` | New Claude from a pasted command (see below) |
| `<leader>aw` | New Claude in a folder you pick (see below) |
| `<leader>ao` | Toggle the orchestrator popup (in [`vc`](#orchestrator)) |
| `<leader>aD` | Claude info: sessions, agents, loops, limits |
| `<leader>ak` | Toggle caffeinate (keep the Mac awake) |

While typing in a Claude terminal: `Ctrl-\ n` new Claude in a split, `Ctrl-\ N` in this window, `Ctrl-\ p` from a command,
`Ctrl-\ d` in a folder, `Ctrl-\ t` shell next to this Claude (in `vc`), `Ctrl-\ s` info sidebar, `Ctrl-\ k` caffeinate, `Ctrl-\ o` the orchestrator (in `vc`).
Switching to a Claude puts you straight into typing. `Ctrl-Shift-[` / `Ctrl-Shift-]` move to the previous / next
session in the info sidebar (`<CR>` there shows it) or, with no sidebar open, show the previous / next Claude of
this Neovim, from anywhere (needs a terminal with the kitty keyboard protocol, e.g. Ghostty, kitty or WezTerm; elsewhere
they arrive as Esc and `Ctrl-]` and do nothing).

## Claude Code integration

Each Claude terminal has its own status line: state (working, waiting for you, idle), running agents, model, context use and
the account's 5h / 7d limits. It turns orange when Claude waits for an answer.

The Claude info buffer (`<leader>aD`) lists the Claude sessions running in this Neovim or in tmux, or active in the last
12h, as a tree (a Claude idle for longer in another terminal is not listed): this Neovim's sessions first, then the ones
elsewhere; within each, sessions without loops first, then the looping ones. Each session shows a short word that names it (`fox`,
`maple`: fixed for the session, the same word `claude-ctl` and the orchestrator accept, so "check fox" is enough), its title
(the `/rename` title, else the one Claude generated), directory, model, context, cost and age, with its running agents and scheduled
loops (`/loop`, cron) below it. The order stays fixed: by when each session started. A Claude that was cut off (a reboot, a crash)
drops out of this list and of `claude-ctl list` by itself; its conversation stays, for `claude --resume <id>`.

**Start a Claude from a shell command**: `<leader>ap` (or `Ctrl-\ p`) asks for a command and opens it as a new Claude, e.g.

```
cd ~/dev/my-app && claude --model haiku --permission-mode auto /review
```

The command must be `[cd <dir> &&] claude [args]`, with a single `claude` and no `&&`, `;` or `|` after it. The directory and
arguments are kept, so the Claude comes back the same way when its session is restored.

**Start a Claude in a folder**: `<leader>aw` (or `Ctrl-\ d`, or `d` in the info sidebar) opens a fuzzy folder picker: the
folders of recent Claude sessions first, then every folder under `~` (from `fd`, else `find`; hidden, `node_modules` and
`Library` folders are skipped, and with `fd` gitignored ones too). Typing a folder path (`/…` or `~/…`) adds it as the first
entry. Enter takes the highlighted entry. The folder is kept on restore.

### Setup

Point Claude Code's status line and hooks at `scripts/claude-status` in `~/.claude/settings.json`. The status lines, the info
buffer and session restore all read what it records.

```json
"statusLine": { "type": "command", "command": "~/.config/nvim/scripts/claude-status statusline" },
"hooks": {
  "SessionStart":     [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "PostToolUse":      [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "Notification":     [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "Stop":             [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "SubagentStart":    [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }],
  "SubagentStop":     [{ "hooks": [{ "type": "command", "command": "~/.config/nvim/scripts/claude-status hook" }] }]
}
```

## Claude mode (`vc`)

`vc` opens a Neovim dedicated to Claude Code, kept apart from your editor sessions:

```
┌ info sidebar ┬ Claude ─────────────────────┐
│ ◆ orchestr…  │                             │
│ sessions     │   the Claude you picked     │
│ ├─ ▶ ...     │                             │
│ └─ ● ...     │                             │
├ token usage ─┴─────────────────────────────┤
│ ▂▅▇▃▁▆█▄▂▃▅▇▆▄▂▁▃▅▇█▆▄▃▂                   │
└────────────────────────────────────────────┘
```

- **Info sidebar** on the left: the [orchestrator](#orchestrator) at the top (`◆`, `<CR>` opens its popup), then the
  session tree described above. `▶` marks the Claude on screen, `●` one running hidden, `○` one running in the background.
  `j`/`k` (and the arrow keys) move session by session and highlight the session under the cursor.
  `<CR>` (or a double click) shows that Claude on the right, `n` opens a new Claude, `d` one in a folder, `p` one from a command, `R` refreshes,
  `q` closes.
- **One Claude window** on the right where the Claudes take turns; new Claudes open there instead of as splits.
  When the Claude on screen exits, the window shows another one; when the last one exits, `vc` stays open and the window
  shows a hint (`Ctrl-\ n` new Claude, `Ctrl-\ d` in a folder, `Ctrl-\ o` orchestrator).
- **Token usage chart** across the bottom: tokens over the last 24h for all sessions (input + output + cache writes),
  rescanned every minute. `R` rescans now, `q` closes it.
- **Claudes outlive `vc`** (when tmux is installed): each Claude runs in a hidden tmux session (own server, no status bar,
  no prefix or key bindings), and the `vc` window only shows it. Closing `vc` leaves Claude working and its loops firing.
  The sidebar lists such Claudes under **Background** (`○`); `<CR>` brings one into this `vc`. `/exit` ends a Claude for good.
  Without tmux, Claudes run as plain terminals and stop with `vc`.
- **Popup shell**: `Ctrl-/` opens a shell in a popup, also from a Claude, and closes it again. With tmux it is kept per
  directory like the Claudes, so the next `vc` in that directory gets the same shell back; `exit` ends it.
- **Restore per directory**: the open Claudes are saved every 5 s and on exit; the next `vc` in the same directory attaches
  to the ones still running and resumes the others (`--resume <id>`) with their directory and launch arguments.
- **Keeps the Mac awake**: `caffeinate -i` runs while `vc` is open; the tabline shows `awake` / `off`, and `Ctrl-\ k`,
  `<leader>ak` or a click on it toggles it.

### Setup

Set up the [Claude Code hooks](#setup) above, then add to `~/.zshrc`:

```zsh
vc() { CLAUDE_MODE_ARGS="${(j: :)${(q)@}}" nvim --cmd "let g:claude_mode = 1"; }
```

### Usage

```zsh
vc                                         # restore this directory's Claudes, or start a new one
vc --model haiku --permission-mode auto    # arguments for a new Claude (used only when nothing is saved)
```

| In a Claude | Normal mode | Action |
| --- | --- | --- |
| `Ctrl-\ n` | `<leader>av` | New Claude (in the Claude window) |
| `Ctrl-\ N` | `<leader>an` | New Claude in the current window |
| `Ctrl-\ p` | `<leader>ap` | New Claude from a pasted command |
| `Ctrl-\ d` | `<leader>aw` | New Claude in a folder you pick |
| `Ctrl-\ t` | | Shell next to this Claude: a split to its right, in its folder. `Ctrl-\ t` again hides it; the shell keeps running and the key shows it again; it ends when its Claude ends |
| `Ctrl-\ s` | `<leader>aD` | Info sidebar |
| `Ctrl-\ k` | `<leader>ak` | Toggle caffeinate |
| `Ctrl-\ o` | `<leader>ao` | Toggle the orchestrator popup (also from inside it) |
| `Ctrl-/` | `Ctrl-/` | Toggle the popup shell |
| `Ctrl-h/j/k/l` | `Ctrl-h/j/k/l` | Move between the sidebar, Claude and the chart |

`vc` quits with `:qa` (its Claudes and the orchestrator keep running in tmux) or when the orchestrator ends.

### Orchestrator

One Claude that runs the others: ask it to start Claudes in several projects, on chosen profiles, to tell you what they
are doing, to send them a prompt, to stop them or to move them to another account, and how many tokens each profile used.
It drives them with [`claude-ctl`](#claude-ctl), which it may run without asking.

```
┌ info sidebar ┬ Claude ──────────────────────────┐
│ sessions  ┌ orchestrator ──────────────────┐   │
│           │ > start app-a and app-b on mts │   │
│           │ ● Started 2 Claudes …          │   │
│           └────────────────────────────────┘   │
├ token usage ─┴─────────────────────────────────┤
└────────────────────────────────────────────────┘
```

- **One per machine, shared by every `vc`**: it runs in `~/dev` (`~` when there is none) in its own tmux session (term id `orchestrator`). `vc` starts it
  hidden, or attaches to the one already running; if it ended, `vc` resumes its last conversation on the profile it ran on,
  else starts a fresh one on the profile `vc` was started with. Needs tmux.
- **Popup**: `Ctrl-\ o` (in a Claude or in the popup) / `<leader>ao` shows it in a float, ready for typing, and hides it
  again. Hiding only closes the view; the orchestrator keeps running. `<CR>` on `◆ orchestrator` in the sidebar opens it too.
- **Not one of the Claudes**: it never shows in the Claude window, is skipped by `Ctrl-Shift-[` / `]` and is not saved
  with the directory's Claudes.
- **Ending it closes `vc`**: `/exit` in the orchestrator quits every open `vc` (it is shared); their Claudes keep running
  in tmux and come back next time. `:qa` quits only this `vc` and leaves the orchestrator running.
- **No polling**: it does not watch usage on a loop, so it spends no tokens while nothing happens. The limit rules are
  applied by a script (see [Limit rules](#limit-rules)); ask it what the watcher did and it reads `claude-ctl events`.
- It asks before stopping or moving Claudes you did not name, and never stops or moves itself.

### Attention list

`Ctrl-\ a` lists what needs you, from your PRs, messages, mail, tickets and Claudes; the top bar counts it. A separate Claude
collects it on a schedule. It is optional and set up per person: [how to make yours](extras/attention-collector/README.md).

### `claude-ctl`

`scripts/claude-ctl` drives the `vc` Claudes from any shell; the orchestrator uses it, and so can you. Profiles are named
as in the status line: `claude` is `~/.claude`, `<name>` is `~/.claude_<name>` or `~/.claude-<name>`. `<who>` is the session's
name (its word in the sidebar), a session id, a term id, a unique prefix of either, or part of the title; no match or several matches is an error that lists them.
Only Claudes running in the `vc` tmux server can be driven; the others show in `list` and `usage` only.

| Command | Does |
| --- | --- |
| `list [--json]` | Every Claude: recent sessions (last 12h, like the sidebar), live tmux Claudes and stopped ones, with name, id, title, profile, directory, state, model, context, cost, agents, loops and whether it can be driven; marks the orchestrator |
| `start <dir>... [--profile P] [--prompt <text>] [-- <claude args>]` | A new tmux Claude per directory, on the profile (default: the caller's); prints the term ids. They show in the sidebar under **Background**. With `--prompt`, waits (60 s) until each is ready and types the text; types nothing into one on the folder-trust dialog |
| `send <who> <text>` | Types the text into the Claude and presses Enter, whatever it is doing, without asking |
| `read <who> [--lines N] [--clean]` | The last N (60) lines of its screen; `--clean` drops blank and border lines |
| `interrupt <who>` | Esc: stops its current turn, agents included |
| `stop <who> [--why <text>]` | `/exit`, killed after 10 s; remembered in `~/.local/state/claude-ctl/stopped.json` |
| `resume <who> \| --profile P \| --all` | Brings stopped Claudes back with their conversation, directory, launch arguments and profile |
| `move <who> <profile>` | Restarts it on another profile in the same tmux session, conversation kept (the first reply re-reads the whole context on the new account); refuses a profile at or over its own rule |
| `usage [--hours H] [--by session\|profile] [--json]` | Tokens over the last H (24) hours (input + output + cache writes), per profile or per session, and each profile's 5h / 7d limits with their reset times |
| `rules [show [--json] \| set ... \| clear <profile>]` | Shows or edits the limit rules (below) |
| `watch [--dry-run]` | One pass of the limit rules; prints what it did |
| `events [--since 30m\|2h\|1d\|"YYYY-MM-DD HH:MM"]` | What the watcher did |

```zsh
claude-ctl start ~/dev/app-a ~/dev/app-b --profile mts -- --model sonnet
claude-ctl send app-a "run the tests and fix what fails"
claude-ctl read app-a --lines 20
claude-ctl usage --by session
```

A stopped Claude stays stopped, also after its limit resets, until you (or the orchestrator, when you ask it) run
`claude-ctl resume`.

### Limit rules

One rule per profile, in `${XDG_CONFIG_HOME:-~/.config}/claude-ctl/rules.json` (no file, no rules). Edit it by hand, with
`claude-ctl rules set <profile> <5h|7d> <percent> <warn|stop|move> [<to profile>]`, or by asking the orchestrator:

```json
{
  "mts":    { "window": "5h", "at": 90, "action": "move", "to": "claude" },
  "claude": { "window": "5h", "at": 95, "action": "stop" },
  "work":   { "window": "7d", "at": 80, "action": "warn" }
}
```

When a profile's 5h or 7d limit use reaches `at` percent:

- `warn` only reports it;
- `stop` stops every Claude of that profile that can be driven, except the orchestrator;
- `move` moves each of them, the orchestrator included, to `to`; when `to` is itself at or over its own rule, or has no
  limit data yet, they are stopped instead.

A rule fires once per limit window, and again only after that limit has reset. `vc` runs `claude-ctl watch` every minute in
the background (several open `vc`s never act twice) and shows a notification when it did something. Every action is logged
in `~/.local/state/claude-ctl/events.log`; `claude-ctl events` prints it. Limits are known only from what the profile's
Claudes last reported in their status line, and nothing is watched while no `vc` is open.
