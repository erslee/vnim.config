-- Critical path: never two attention collectors, and none whose cron runs out. Run: nvim -l tests/collector.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local collector = require("claude.collector")

local HOUR, DAY = 3600, 24 * 3600
local NOW = 1800000000

local function session(term, cron_age, more)
	local loops = cron_age and { { prompt = "/attention-collector", created = NOW - cron_age } } or {}
	return vim.tbl_extend("force", { term = term, started = NOW - 30 * DAY, state = "idle", loops = loops }, more or {})
end

local function live(term, age)
	return { [term] = { created = NOW - age } }
end

local OWN = collector.TERM_ID
local FRESH = { started = NOW }
local cases = {
	{ "nothing runs", {}, {}, "start", false },
	{ "another Claude runs it", live("island", 5 * DAY), { session("island", 5 * DAY) }, "keep", true },
	{ "another one still has its last run", live("island", 7 * DAY), { session("island", 7 * DAY) }, "keep", true },
	{ "another one expired", live("island", 8 * DAY), { session("island", 7 * DAY + HOUR) }, "start", true },
	{ "another one was closed", {}, { session("island", DAY) }, "start", false },
	{
		"a Claude with another loop",
		live("otter", DAY),
		{
			session("otter", nil, { loops = { { prompt = "/nightly-check", created = NOW } } }),
		},
		"start",
		false,
	},
	{ "own, being set up", live(OWN, 60), {}, "wait", true },
	{ "own, never made its cron", live(OWN, HOUR), { session(OWN, nil, FRESH) }, "replace", true },
	{ "own, healthy", live(OWN, 5 * DAY), { session(OWN, 5 * DAY, FRESH) }, "keep", true },
	{ "own, expires soon", live(OWN, 6 * DAY), { session(OWN, 6 * DAY, FRESH) }, "replace", true },
	{
		"own, expires soon, mid-run",
		live(OWN, 6 * DAY),
		{
			session(OWN, 6 * DAY, { started = NOW, state = "working" }),
		},
		"wait",
		true,
	},
	{
		"own, expired, stale working state",
		live(OWN, 8 * DAY),
		{
			session(OWN, 8 * DAY, { started = NOW, state = "working" }),
		},
		"replace",
		true,
	},
	{ "own, new, next to a record left by a reboot", live(OWN, 60), { session(OWN, 9 * DAY) }, "wait", true },
}

local failed = 0
for _, case in ipairs(cases) do
	-- Arrange
	local name, running, recorded, want_action, want_known = unpack(case)
	-- Act
	local action, known = collector.decide(running, recorded, NOW)
	-- Assert
	if action ~= want_action or known ~= want_known then
		failed = failed + 1
		print(("FAILED %s: got %s %s, want %s %s"):format(name, action, known, want_action, want_known))
	end
end

-- Without the skill no collector starts; with it one does
local tmux = require("claude.tmux")
for _, installed in ipairs({ false, true }) do
	-- Arrange
	local started = false
	vim.env.HOME = vim.fn.tempname()
	if installed then
		vim.fn.mkdir(vim.env.HOME .. "/.claude/skills/attention-collector", "p")
		vim.fn.writefile({}, vim.env.HOME .. "/.claude/skills/attention-collector/SKILL.md")
	end
	package.loaded["claude.collector"] = nil
	tmux.available = function()
		return true
	end
	tmux.sessions = function()
		return {}
	end
	tmux.start = function()
		started = true
		return true
	end
	require("claude.sessions").forget = function() end
	vim.notify = function() end
	-- Act
	require("claude.collector").ensure()
	-- Assert
	if started ~= installed then
		failed = failed + 1
		print(("FAILED skill installed %s: collector started %s"):format(installed, started))
	end
end
print(("%d cases, %d failed"):format(#cases + 2, failed))
os.exit(failed == 0 and 0 or 1)
