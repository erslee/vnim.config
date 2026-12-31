#!/usr/bin/env bash
# Critical path of the hook: unique names, which sessions count as ended, and no record of a Claude that is gone. Run: tests/claude-status.sh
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

# Arrange: a Claude that runs, one killed without SessionEnd, one whose pid another process got, one without a process
listed() { CLAUDE_CTL_SOCKET=claude-status-test "${HOOK%/*}/claude-ctl" list --json | jq -r --arg sid "$1" '.[] | select(.sid == $sid) | .state'; }
kill_recorded() { # session id
	sleep 60 &
	local proc
	proc=$(TZ=UTC0 LC_ALL=C ps -o pid=,lstart= -p $! | awk '{ $1 = $1; print }')
	echo "{\"session_id\":\"$1\",\"term\":\"x-$1\",\"proc\":\"$proc\"}" >"$D/$1.meta.json"
	check "a running one is listed" "$(listed "$1")" idle
	kill $! && wait $! 2>/dev/null
}
E=00000010-e F=00000011-f G=00000012-g H=00000013-h
hook $E SessionStart
kill_recorded $F
mkdir -p "$D/$F.loops"
echo "{\"session_id\":\"$G\",\"proc\":\"$$ Thu Jan 1 00:00:00 1970\"}" >"$D/$G.meta.json"
echo "{\"session_id\":\"$H\"}" >"$D/$H.meta.json"
# Act / Assert
check "the hook records its Claude" "$(jq -r '.proc | split(" ") | length' "$D/$E.meta.json")" 6
check "a killed one is not listed" "$(listed $F)" ""
check "its record is gone, its loops stay" "$(ls "$D" | grep "^$F")" "$F.loops"
check "a reused pid does not count" "$(listed $G)" ""
check "a running one stays" "$(listed $E)" idle
check "one without a process stays" "$(listed $H)" idle

echo "$failed failed"
[ "$failed" = 0 ]
