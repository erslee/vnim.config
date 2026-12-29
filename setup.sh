#!/usr/bin/env bash
# Sets up this config and `vc` on a Mac, step by step. Safe to repeat: it asks before every change, changes only what is
# missing and backs up the files it edits. Usage: setup.sh [--yes] [tools|config|vc|profiles|hooks|collector|check]...
# (all steps when none is named; --yes answers yes to the plain questions, not to the collector's)
set -uo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
CONFIG=$HOME/.config/nvim
SKILL=$HOME/.claude/skills/attention-collector
STATUS='~/.config/nvim/scripts/claude-status' # as written into settings.json: Claude Code expands it
YES=
FAILED=0

say() { printf '%s\n' "$*"; }
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
todo() { printf '  \033[33m!\033[0m %s\n' "$*"; }
bad() { printf '  \033[31m✗\033[0m %s\n' "$*"; FAILED=$((FAILED + 1)); }
has() { command -v "$1" >/dev/null 2>&1; }
backup() { cp "$1" "$1.bak.$(date +%Y%m%d%H%M%S)"; }

confirm() { # question; no answer means no
	local answer
	read -r -p "  $1 [y/N] " answer || say ""
	[[ ${answer:-} == [yY]* ]]
}
ask() { [ -n "$YES" ] || confirm "$1"; }
input() { # variable, question
	local value
	read -r -p "  $2 " value || say ""
	printf -v "$1" '%s' "${value:-}"
}

profiles() {
	local dir
	for dir in "$HOME"/.claude "$HOME"/.claude_* "$HOME"/.claude-*; do [ -d "$dir" ] && printf '%s\n' "$dir"; done
}

step_tools() {
	local tool missing=()
	for tool in nvim:neovim git:git tmux:tmux jq:jq rg:ripgrep fd:fd yazi:yazi lazygit:lazygit node:node gh:gh; do
		has "${tool%%:*}" || missing+=("${tool#*:}")
	done
	if [ ${#missing[@]} -eq 0 ]; then
		ok "all command line tools are installed"
	elif ! has brew; then
		bad "missing: ${missing[*]}. Install Homebrew first (https://brew.sh), then run this step again"
	elif ask "Install with Homebrew: ${missing[*]}?"; then
		brew install "${missing[@]}" || bad "Homebrew could not install everything"
	else
		todo "skipped, still missing: ${missing[*]}"
	fi
	if has nvim && ! nvim --headless -u NONE -c 'if !has("nvim-0.12") | cquit | endif' -c qa 2>/dev/null; then
		bad "Neovim is older than 0.12: brew upgrade neovim, or brew install --HEAD neovim"
	fi
	has claude || bad "Claude Code is missing: https://docs.claude.com/en/docs/claude-code/setup"
	if has brew && ! brew list --cask font-jetbrains-mono-nerd-font >/dev/null 2>&1; then
		if ask "Install the JetBrains Mono Nerd Font (the icons need a Nerd Font)?"; then
			brew install --cask font-jetbrains-mono-nerd-font || bad "the font was not installed"
		fi
	fi
	todo "pick a Nerd Font in your terminal's settings, if you have not yet"
}

in_place() { [ "$(cd "$CONFIG" 2>/dev/null && pwd -P)" = "$HERE" ]; }

step_config() {
	if ! in_place; then
		bad "this repo must be at ~/.config/nvim, but it is at $HERE. Move it there; keep a config you already have as ~/.config/nvim.bak"
		return
	fi
	ok "the repo is at ~/.config/nvim"
	if ask "Install the Neovim plugins now (at the versions this repo pins)?"; then
		nvim --headless "+Lazy! restore" +qa && say "" && ok "plugins installed" || bad "the plugins were not installed"
	fi
}

step_vc() {
	local rc=$HOME/.zshrc line='vc() { CLAUDE_MODE_ARGS="${(j: :)${(q)@}}" nvim --cmd "let g:claude_mode = 1"; }'
	if [ "$(basename "${SHELL:-zsh}")" = bash ]; then
		rc=$HOME/.bashrc line='vc() { CLAUDE_MODE_ARGS="$*" nvim --cmd "let g:claude_mode = 1"; }'
	fi
	if grep -qE '^[[:space:]]*(function[[:space:]]+vc|vc[[:space:]]*\(\))' "$rc" 2>/dev/null; then
		ok "vc is already defined in $rc"
	elif ask "Add the vc command to $rc?"; then
		[ ! -f "$rc" ] || backup "$rc"
		printf '\n# Claude mode: a Neovim dedicated to Claude Code (see ~/.config/nvim/README.md)\n%s\n' "$line" >>"$rc"
		ok "added; open a new terminal to use it"
	else
		todo "skipped: there is no vc command"
	fi
}

step_profiles() {
	local name
	say "  A profile is a Claude login with its own limits, for example a work account. You have:"
	profiles | sed "s|^$HOME|    ~|"
	[ -z "$YES" ] || return 0
	while input name "Name of a profile to add (empty: none):" && [ -n "$name" ]; do
		if [[ ! $name =~ ^[A-Za-z0-9_-]+$ ]]; then
			todo "only letters, digits, - and _"
			continue
		fi
		mkdir -p "$HOME/.claude_$name" && ok "log in once with: CLAUDE_CONFIG_DIR=~/.claude_$name claude"
	done
}

with_hooks() { # settings file: prints it with the missing hooks and status line added
	jq --arg cmd "$STATUS" '
		.statusLine //= { type: "command", command: ($cmd + " statusline") }
		| reduce ("SessionStart", "SessionEnd", "UserPromptSubmit", "PostToolUse", "Notification",
		          "Stop", "SubagentStart", "SubagentStop") as $event (.;
			if ([.hooks[$event][]?.hooks[]?.command // empty] | any(contains("claude-status"))) then .
			else .hooks[$event] += [{ hooks: [{ type: "command", command: ($cmd + " hook") }] }] end)' "$1"
}

step_hooks() {
	local dir file old new
	has jq || { bad "jq is missing: run the tools step first"; return; }
	[ -n "$(profiles)" ] || { bad "no Claude profile yet: run claude once, log in, then run this step again"; return; }
	while IFS= read -r dir <&3; do
		file=$dir/settings.json
		old=$(cat "$file" 2>/dev/null)
		if ! new=$(with_hooks <(printf '%s' "${old:-"{}"}") 2>/dev/null) || [ -z "$new" ]; then
			bad "$file is not valid JSON: left alone"
			continue
		fi
		if [ -n "$old" ] && [ "$(jq -S . <<<"$new")" = "$(jq -S . <<<"$old")" ]; then
			ok "$file has the hooks"
		elif ask "Add the vc hooks and status line to $file?"; then
			[ ! -f "$file" ] || backup "$file"
			printf '%s\n' "$new" >"$file" # not mv: the file may be a symlink
			ok "hooks added to $file"
		else
			todo "skipped: vc shows no status for Claudes of $dir"
		fi
		jq -e '.statusLine.command | contains("claude-status")' <<<"$new" >/dev/null 2>&1 ||
			todo "$file keeps its own status line, so vc shows no limits for it (to switch: \"$STATUS statusline\")"
	done 3< <(profiles)
}

write_sources() { # file, sections to keep; the rest of the example is left out
	awk -v keep=" $2 " '/^## / { show = index(keep, " " $2 " ") } NR == 1 { show = 1 } show' \
		"$HERE/extras/attention-collector/sources.example.md" |
		SLACK_ID=$slack_id SLACK_CHANNELS=$channels JIRA_SITE=$jira awk '
			function put(mark, value,    at) {
				while (at = index($0, mark)) $0 = substr($0, 1, at - 1) value substr($0, at + length(mark))
			}
			{ put("{{SLACK_ID}}", ENVIRON["SLACK_ID"]); put("{{SLACK_CHANNELS}}", ENVIRON["SLACK_CHANNELS"])
			  put("{{JIRA_SITE}}", ENVIRON["JIRA_SITE"]); print }' >"$1"
}

step_collector() {
	local keep="" slack_id="" channels="" jira="" file
	if [ -e "$SKILL" ]; then
		ok "the attention collector is already installed in $SKILL: left as it is"
		return
	fi
	say "  Optional: a Claude that reads your PRs, messages, mail and tickets every 30 minutes in work hours (Mon-Fri 9-18)"
	say "  and lists what needs you in vc (Ctrl-\\ a). It runs unattended in auto mode on your default profile and uses its"
	say "  tokens all day. It keeps summaries on this Mac only. Details: extras/attention-collector/README.md"
	confirm "Install it?" || { todo "skipped: vc works without it"; return; }
	has python3 && has gh && has tmux || { bad "it needs python3, gh and tmux"; return; }
	say "  GitHub and your Claudes are always read. The others need their connector in Claude (claude.ai, Settings, Connectors)."
	if confirm "Read Slack?"; then
		while input slack_id "Your Slack member ID (your profile, ⋮, Copy member ID; empty: no Slack):" && [ -n "$slack_id" ]; do
			[[ $slack_id =~ ^[UW][A-Z0-9]{6,}$ ]] && break
			todo "it looks like U012AB3CD"
		done
		if [ -n "$slack_id" ]; then
			input channels "Channels to read in full, for example #team #alerts (empty: none):"
			channels=${channels:-none} keep="$keep Slack"
		fi
	fi
	confirm "Read Gmail?" && keep="$keep Gmail"
	confirm "Read Google Calendar?" && keep="$keep Calendar"
	confirm "Read Notion meeting notes?" && keep="$keep Notion"
	if confirm "Read Jira?"; then
		input jira "Jira site, for example acme.atlassian.net (empty: no Jira):"
		[ -z "$jira" ] || keep="$keep Jira"
	fi
	mkdir -p "$SKILL" && write_sources "$SKILL/sources.md" "$keep" || { bad "could not write $SKILL"; return; }
	for file in act.py digest.py gather.sh redaction.py store.py test_monitor.py SKILL.md; do
		cp "$HERE/extras/attention-collector/$file" "$SKILL/" || { bad "could not copy $file"; return; }
	done
	ok "installed; your sources are in $SKILL/sources.md"
	gh auth status >/dev/null 2>&1 || todo "log in to GitHub: gh auth login"
	todo "try it once before you open vc: run claude in ~/dev (or ~ without one), trust the folder, type /attention-collector dry"
	todo "from then on vc starts it by itself; to remove it, delete $SKILL"
}

step_check() {
	local dir script
	in_place && ok "the repo is at ~/.config/nvim" || bad "the repo is not at ~/.config/nvim"
	for script in claude-status claude-usage claude-ctl; do
		[ -x "$HERE/scripts/$script" ] || bad "scripts/$script is not executable: chmod +x it"
	done
	if nvim --headless -c 'lua require("claude.mode"); require("claude.orchestrator"); io.write("ok")' -c qa 2>/dev/null | grep -q ok; then
		ok "Neovim loads the Claude mode"
	else
		bad "Neovim does not load the Claude mode: run nvim and read the message"
	fi
	"$HERE/scripts/claude-ctl" list >/dev/null 2>&1 && ok "claude-ctl works" || bad "claude-ctl list fails"
	while IFS= read -r dir; do
		jq -e '[.hooks[]?[]?.hooks[]?.command // empty] | any(contains("claude-status"))' "$dir/settings.json" >/dev/null 2>&1 &&
			ok "hooks in $dir" || bad "no hooks in $dir: run the hooks step"
	done < <(profiles)
}

steps=()
for arg in "$@"; do
	case $arg in
	--yes) YES=1 ;;
	tools | config | vc | profiles | hooks | collector | check) steps+=("$arg") ;;
	*) sed -n '2,4s/^# //p' "${BASH_SOURCE[0]}"; exit 2 ;;
	esac
done
[ ${#steps[@]} -gt 0 ] || steps=(tools config vc profiles hooks collector check)
for step in "${steps[@]}"; do
	printf '\n\033[1m%s\033[0m\n' "$step"
	"step_$step"
done
say ""
[ "$FAILED" -eq 0 ] || { say "$FAILED problem(s) above. Fix them and run ./setup.sh again."; exit 1; }
say "Done. In a new terminal run vc in a project folder; Ctrl-\\ o opens the orchestrator."
