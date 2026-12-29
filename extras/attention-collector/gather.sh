#!/usr/bin/env bash
# Read-only facts for one collector run, printed compactly: Claudes and their changed screens, the user's open PRs,
# review requests, and the PRs in the work ledger. Usage: gather.sh [work PR as owner/repo#n]...
# A source that fails prints "UNREADABLE <source>: <reason>" and the others still print.
set -uo pipefail

STATE=${ATTN_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/attention-monitor}
CTL=${ATTN_CTL:-$HOME/.config/nvim/scripts/claude-ctl}
SELF_SID=${CLAUDE_CODE_SESSION_ID:-none}
SCREENS=$STATE/screens
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$SCREENS"

PR_FIELDS='number title url isDraft state mergeable reviewDecision headRefOid headRefName updatedAt
	author { login } repository { nameWithOwner }
	reviewRequests(first: 20) { nodes { requestedReviewer { ... on User { login } ... on Team { slug } } } }
	commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
	reviewThreads(last: 20) { nodes { isResolved comments(last: 1) { nodes { author { login } } } } }'
# One line per PR; "asks" counts open review threads where someone other than the user wrote last
PR_LINE='def line($me): [.repository.nameWithOwner + "#\(.number)", .headRefOid[0:7], .author.login,
	(if .state != "OPEN" then .state elif .isDraft then "DRAFT" else "OPEN" end), (.reviewDecision // "-"),
	"ci=" + (.commits.nodes[0].commit.statusCheckRollup.state // "-"),
	(if .mergeable == "CONFLICTING" then "CONFLICT" else "-" end),
	"asks=\([.reviewThreads.nodes[] | select((.isResolved | not) and .comments.nodes[0].author.login != $me)] | length)",
	"req=" + ([.reviewRequests.nodes[].requestedReviewer | .login // .slug] | join(",")),
	.updatedAt, .title] | @tsv;'

search() { # name, search query, PR fields
	gh api graphql --paginate -f q="$2" -f query="query(\$q: String!, \$endCursor: String) {
		search(type: ISSUE, query: \$q, first: 20, after: \$endCursor) {
			pageInfo { hasNextPage endCursor } nodes { ... on PullRequest { $3 } } } }" \
		>"$OUT/$1.json" 2>"$OUT/$1.err" || echo "UNREADABLE GitHub $1: $(head -n 1 "$OUT/$1.err")" >"$OUT/$1.bad"
}

work_pr() { # owner/repo#n
	local repo=${1%#*} number=${1#*#} file
	file=$OUT/work-$(tr '/#' '--' <<<"$1")
	gh api graphql -f owner="${repo%/*}" -f name="${repo#*/}" -F number="$number" \
		-f query="query(\$owner: String!, \$name: String!, \$number: Int!) {
			repository(owner: \$owner, name: \$name) { pullRequest(number: \$number) { $PR_FIELDS } } }" \
		>"$file.json" 2>"$file.err" || echo "UNREADABLE PR $1: $(head -n 1 "$file.err")" >"$file.bad"
}

# The screen up to its prompt box: the status line below it changes on every refresh
body() { awk '{ line[NR] = $0 } /^❯/ { box = NR } END { for (i = 1; i < (box ? box : NR + 1); i++) print line[i] }'; }

screen_of() { # sid, terminal, name, state
	local sid=$1 term=$2 name=$3 state=$4 screen hash
	if ! screen=$("$CTL" read "$term" --clean --lines 30 </dev/null 2>&1); then
		echo "UNREADABLE screen of $name: $(head -n 1 <<<"$screen")"
		return
	fi
	# A waiting Claude shows its dialog where the prompt box is
	[ "$state" = waiting ] || screen=$(body <<<"$screen")
	hash=$(shasum <<<"$state $screen" | cut -c1-40)
	if [ "$hash" = "$(cat "$SCREENS/$sid" 2>/dev/null)" ]; then
		echo "### $name ($state): screen unchanged"
	else
		echo "### $name ($state)"
		cut -c1-400 <<<"$screen"
		echo "$hash" >"$SCREENS/$sid"
	fi
}

claudes() {
	local sid term name state count=100
	"$CTL" list --json >"$OUT/claudes.json" 2>"$OUT/claudes.err" || {
		echo "UNREADABLE claude-ctl: $(head -n 1 "$OUT/claudes.err")"
		return
	}
	echo "## Claudes: name, session, state, loops, agents, folder, title"
	jq -r --arg self "$SELF_SID" '.[] | select(.sid != $self)
		| [.name, .sid, (if .orchestrator then "ORCHESTRATOR" else .state end), "loops=\(.loops)", "agents=\(.agents)", .cwd, .title // "-"]
		| @tsv' "$OUT/claudes.json"
	jq -r --arg self "$SELF_SID" '.[] | select(.sid != $self and .live and .controllable and (.orchestrator | not) and .state != "working")
		| [.sid, .term, .name, .state] | @tsv' "$OUT/claudes.json" >"$OUT/idle"
	while IFS=$'\t' read -r sid term name state; do
		count=$((count + 1))
		screen_of "$sid" "$term" "$name" "$state" >"$OUT/screen-$count" &
	done <"$OUT/idle"
	"$CTL" events --since 1d >"$OUT/events" 2>&1
	wait
	cat "$OUT"/screen-* 2>/dev/null
	echo "## Watcher events since yesterday"
	cat "$OUT/events"
}

me=$(gh api user --jq .login 2>&1) || {
	echo "UNREADABLE GitHub: $(head -n 1 <<<"$me")"
	claudes
	exit 0
}
search mine "is:pr is:open author:@me archived:false sort:updated-desc" "$PR_FIELDS" &
search requested "is:pr is:open review-requested:@me archived:false sort:updated-desc" "$PR_FIELDS" &
for pr in "$@"; do work_pr "$pr" & done
claudes >"$OUT/claudes.txt" &
wait

export LC_ALL=en_US.UTF-8
cat "$OUT/claudes.txt"
cat "$OUT"/*.bad 2>/dev/null
echo "## PRs: ref, head, author, state, review, CI, conflict, open threads, requested reviewers, updated, title"
if [ ! -f "$OUT/requested.bad" ]; then
	echo "### Your review is requested"
	jq -r --arg me "$me" "$PR_LINE"' .data.search.nodes[] | line($me)' "$OUT/requested.json"
fi
if [ ! -f "$OUT/mine.bad" ]; then
	echo "### Yours"
	jq -r --arg me "$me" "$PR_LINE"' .data.search.nodes[] | line($me)' "$OUT/mine.json"
fi
if [ $# -gt 0 ]; then
	echo "### In the work ledger"
	for file in "$OUT"/work-*.json; do
		[ -f "${file%.json}.bad" ] || jq -r --arg me "$me" "$PR_LINE"' .data.repository.pullRequest | line($me)' "$file"
	done
fi
