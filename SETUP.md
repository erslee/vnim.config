# Setting up this config on a new machine

Instructions for Claude Code (or a person) to set up everything this config needs on a new Mac. Ask Claude:
"set up my Neovim config, follow ~/.config/nvim/SETUP.md".

**For Claude:** work through the steps in order. Every step is safe to repeat: check first, change only what is missing,
and never overwrite or remove what the user already has. Back up every file before editing it. Ask the user only for what
needs them (a login, a choice between profiles). At the end, report each step as done, already there, or skipped, with the reason.

## 1. Tools

Check each with `command -v <tool>`, and install only the missing ones with Homebrew (install Homebrew first if it is missing):

```sh
brew install neovim git tmux jq ripgrep fd yazi lazygit node
brew install --cask font-jetbrains-mono-nerd-font
```

- Neovim must be 0.12 or newer (`nvim --version`). If Homebrew's is older, install the nightly: `brew install --HEAD neovim`.
- `node` is needed by Mason for the TypeScript tools.
- **Claude Code CLI**: if `command -v claude` finds nothing, install it as the official docs say
  (https://docs.claude.com/en/docs/claude-code/setup) and check that `claude --version` works.
- Tell the user to pick the Nerd Font in their terminal's settings; that can't be done from the shell.

## 2. The config

It must live at `~/.config/nvim`: the Claude hooks, `vc` and `claude-ctl` call its scripts by that path.

- If `~/.config/nvim` doesn't exist: `git clone <this repo's URL> ~/.config/nvim`.
- If it exists and is this repo: `git -C ~/.config/nvim pull`.
- If it exists and is something else: stop and ask the user (offer to move it to `~/.config/nvim.bak`).

Make sure the scripts are executable: `chmod +x ~/.config/nvim/scripts/claude-status ~/.config/nvim/scripts/claude-usage ~/.config/nvim/scripts/claude-ctl`.

Install the plugins without opening a window: `nvim --headless "+Lazy! sync" +qa`. Mason installs the LSP servers and
formatters on the first real start.

## 3. The `vc` command

Add this to `~/.zshrc` if no `vc()` function is defined there yet (`grep -n 'vc()' ~/.zshrc`):

```zsh
# Claude mode: a Neovim dedicated to Claude Code (see ~/.config/nvim/README.md)
vc() { CLAUDE_MODE_ARGS="${(j: :)${(q)@}}" nvim --cmd "let g:claude_mode = 1"; }
```

If the user's shell is bash rather than zsh, add to `~/.bashrc` instead:

```bash
vc() { CLAUDE_MODE_ARGS="$*" nvim --cmd "let g:claude_mode = 1"; }
```

## 4. Claude profiles

A profile is a Claude config folder with its own login and its own limits: `~/.claude` is the default one, and any
`~/.claude_<name>` or `~/.claude-<name>` folder is another (for example a work account). `vc` asks which profile a new Claude
uses when there is more than one.

- List the profiles that exist: `ls -d ~/.claude ~/.claude_* ~/.claude-* 2>/dev/null`.
- If `~/.claude` doesn't exist, the default profile is created by the first `claude` run.
- Ask the user whether they want more profiles. For each one, create the folder (`mkdir ~/.claude_<name>`) and ask them to
  log in once, in their own terminal (it's interactive):
  `CLAUDE_CONFIG_DIR=~/.claude_<name> claude` (and plain `claude` for the default profile).

## 5. Claude hooks and status line — in every profile

The status lines, the info sidebar, the token chart, session restore and the limit rules all read what
`scripts/claude-status` records. Every profile needs it in its own `settings.json`.

For each profile folder from step 4, merge the hooks into `<profile>/settings.json` (created if missing). The script below
keeps every existing setting and hook, adds only what is missing, and backs up the file first:

```sh
add_hooks() {
	local file="$1/settings.json" cmd="~/.config/nvim/scripts/claude-status"
	[ -f "$file" ] || echo '{}' >"$file"
	cp "$file" "$file.bak.$(date +%Y%m%d%H%M%S)"
	jq --arg cmd "$cmd" '
		.statusLine //= { type: "command", command: ($cmd + " statusline") }
		| reduce ("SessionStart", "SessionEnd", "UserPromptSubmit", "PostToolUse", "Notification",
		          "Stop", "SubagentStart", "SubagentStop") as $event (.;
			if ([.hooks[$event][]?.hooks[]?.command] | any(contains("claude-status"))) then .
			else .hooks[$event] += [{ hooks: [{ type: "command", command: ($cmd + " hook") }] }] end)
	' "$file" >"$file.tmp" && mv "$file.tmp" "$file"
}
for dir in ~/.claude ~/.claude_* ~/.claude-*; do [ -d "$dir" ] && add_hooks "$dir"; done
```

If a profile already has a different `statusLine`, the script leaves it alone: tell the user, and ask whether to replace it
with `~/.config/nvim/scripts/claude-status statusline` (the per-terminal status lines and the limits shown in `vc` need it).

## 6. Limit rules (optional)

`vc` checks per-profile limit rules every minute (see "Limit rules" in the README). Ask the user whether they want any; for
each, run for example:

```sh
~/.config/nvim/scripts/claude-ctl rules set claude 5h 90 warn
```

(`claude` is the default profile's name; other profiles go by the part after `.claude_` / `.claude-`.)
Skip this when the user has no preference: without rules nothing is watched.

## 7. Check

- `nvim --headless -c 'lua require("claude.mode"); require("claude.orchestrator"); print("ok")' -c qa` prints `ok`.
- `~/.config/nvim/scripts/claude-ctl list` runs without an error.
- `jq . <profile>/settings.json` parses for every profile.
- Tell the user to open a new terminal, run `vc` in a project folder and press `Ctrl-\ o` to open the orchestrator.

Nothing in `~/.local/state/` needs copying from another machine: it holds this machine's running sessions and saved layouts.
