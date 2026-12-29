#!/usr/bin/env bash
# Critical path of the hook: unique names, and which sessions count as ended. Run: tests/claude-status.sh
set -u
HOOK=${HOOK:-$(cd "$(dirname "$0")/.." && pwd)/scripts/claude-status}
XDG_STATE_HOME=$(mktemp -d)
export XDG_STATE_HOME NVIM_CLAUDE_TERM=t
trap 'rm -rf "$XDG_STATE_HOME"' EXIT
D=$XDG_STATE_HOME/claude-status
failed=0
hook() { printf '{"session_id":"%s","hook_event_name":"%s","cwd":"/"%s}' "$1" "$2" "${3:-}" | "$HOOK" hook; }
name() { cat "$D/$1.name" 2>/dev/null; }
check() { [ "$2" = "$3" ] || { failed=$((failed + 1)); echo "FAILED $1: got '$2', want '$3'"; }; }

# Arrange: two sessions whose ids pick the same word (312 = 0x138), both recorded before names were given out
A=00000001-a B=00000139-b C=00000271-c
word() { sed -n "$1p" "${HOOK%/*}/session-names"; }
mkdir -p "$D"
echo "{\"session_id\":\"$B\",\"started\":2}" >"$D/$B.meta.json"
echo "{\"session_id\":\"$A\",\"started\":1}" >"$D/$A.meta.json"
# Act
hook $B UserPromptSubmit
# Assert
check "older session keeps the word" "$(name $A)" "$(word 2)"
check "newer one takes the next" "$(name $B)" "$(word 3)"

# Act: many start at once
for i in 1 2 3 4 5 6 7 8; do hook "$(printf '%08x' $((1 + 312 * (i + 2))))-x" SessionStart & done
wait
# Assert
check "names at a simultaneous start" "$(cat "$D"/*.name | sort | uniq -d)" ""

# Act: A exits, C starts, A comes back
mkdir -p "$D/$A.loops"
hook $A SessionEnd ',"reason":"prompt_input_exit"'
check "exit is recorded" "$(ls "$D" | grep -c "^$A.*\(ended\|loops\)")" 1
hook $C SessionStart
hook $A SessionStart
# Assert
check "a free word is reused" "$(name $C)" "$(word 2)"
check "a returning session never shares it" "$([ "$(name $A)" != "$(name $C)" ] && echo differs)" differs
check "a resumed session is not ended" "$(ls "$D" | grep -c "^$A.ended")" 0

# Act: a reboot
mkdir -p "$D/$C.loops"
hook $C SessionEnd ',"reason":"other"'
# Assert
check "cut off: not ended, loops kept" "$(ls "$D" | grep "^$C" | grep -c "ended\|loops")$([ -d "$D/$C.loops" ] && echo loops)" 1loops

echo "$failed failed"
[ "$failed" = 0 ]
