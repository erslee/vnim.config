#!/usr/bin/env bash
# Critical path: setup.sh never loses what the user has, and can run twice. Uses a temporary home. Run: tests/setup.sh
SETUP=${SETUP:-$(cd "$(dirname "$0")/.." && pwd)/setup.sh}
HOME=$(mktemp -d)
export HOME SHELL=/bin/zsh
trap 'rm -rf "$HOME"' EXIT
SKILL=$HOME/.claude/skills/attention-collector
FAILED=0
expect() { # name, got, want
	[ "$2" = "$3" ] || { FAILED=$((FAILED + 1)); printf 'FAILED %s: got %s, want %s\n' "$1" "$2" "$3"; }
}
answer() { # step, answers
	printf '%s\n' "${@:2}" | "$SETUP" "$1" >"$HOME/out" 2>&1
}
tree() { find "$HOME" -type f ! -name out -exec shasum {} + | sort | shasum; }

# Arrange: a profile with its own hook and status line, one whose settings are a symlink, a broken one, and none
mkdir -p "$HOME"/.claude "$HOME"/.claude_link "$HOME"/.claude_broken "$HOME"/.claude-new "$HOME/dots"
echo '{"model":"x","statusLine":{"type":"command","command":"mine"},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"beep"}]}]}}' >"$HOME/.claude/settings.json"
echo '{"theme":"dark"}' >"$HOME/dots/settings.json"
ln -s "$HOME/dots/settings.json" "$HOME/.claude_link/settings.json"
echo '{ broken' >"$HOME/.claude_broken/settings.json"
echo 'alias a=b' >"$HOME/.zshrc"
before=$(tree)

# Act / Assert: "no" to everything changes nothing
answer vc n; answer hooks n n n n; answer collector n
expect "declined" "$(tree)" "$before"

# Act / Assert: hooks are added next to what is there
answer hooks y y y y
main=$HOME/.claude/settings.json
expect "own settings kept" "$(jq -r '[.model, .statusLine.command, .hooks.Stop[0].hooks[0].command] | join(" ")' "$main")" "x mine beep"
expect "hook added to every event" "$(jq '[.hooks[] | select(any(.[].hooks[]; .command | contains("claude-status hook")))] | length' "$main")" 8
expect "symlink kept" "$([ -L "$HOME/.claude_link/settings.json" ] && jq -r .theme "$HOME/dots/settings.json")" dark
expect "broken file left alone" "$(cat "$HOME/.claude_broken/settings.json")" "{ broken"
expect "missing file created" "$(jq '.hooks | length' "$HOME/.claude-new/settings.json")" 8
expect "backup made" "$(cat "$main".bak.* | jq -r '.hooks | length')" 1

# Act / Assert: vc is added once
answer vc y; answer vc y
expect "vc added once, file kept" "$(grep -c '^vc()' "$HOME/.zshrc") $(head -1 "$HOME/.zshrc")" "1 alias a=b"
expect "vc works in zsh" "$(zsh -fc "source $HOME/.zshrc; nvim() { print -r -- \"\$CLAUDE_MODE_ARGS\" }; vc --model 'a b'")" "--model a\\ b"

# Act / Assert: the collector reads only the chosen sources, and an installed one is not touched
answer collector y y bad U012AB3CD '#team & #a|b' n y n y acme.atlassian.net
expect "sources" "$(grep '^## ' "$SKILL/sources.md" | tr -d '#\n')" " Slack Calendar Jira"
expect "answers filled in" "$(grep -c '{{' "$SKILL/sources.md") $(grep -c 'U012AB3CD' "$SKILL/sources.md") $(grep -cF '#team & #a|b.' "$SKILL/sources.md") $(grep -c 'acme.atlassian.net' "$SKILL/sources.md")" "0 4 1 1"
expect "its own tests pass" "$(cd "$SKILL" && python3 -B test_monitor.py 2>&1 | tail -1)" OK
echo mine >"$SKILL/sources.md"
before=$(tree)
answer collector y; answer hooks y y y y
expect "second run changes nothing" "$(tree)" "$before"

echo "$FAILED failed"
[ "$FAILED" -eq 0 ]
