-- Critical path: `vc` brings back only what was cut off, once, and never a second loop. Run: nvim -l tests/restore.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
package.loaded["claude.terminals"] = {}
local restore = require("claude.restore")

local DAY, NOW = 24 * 3600, 1800000000
local failed, count = 0, 0
local function check(name, got, want)
	count = count + 1
	if got ~= want then
		failed = failed + 1
		print(("FAILED %s: got %s, want %s"):format(name, got, want))
	end
end

-- Arrange
local silver = { session_id = "s2", name = "silver", cwd = "/p", loops = { { prompt = "/review:tick" } } }
local entry = { session_id = "s1", term_id = "old", cwd = "/a" }
local function facts(more)
	return vim.tbl_extend("force", {
		open = {}, running = {}, ended = false, active = NOW - DAY, loops = {}, max_age = 3 * DAY, now = NOW,
	}, more or {})
end
local plain = { session_id = "s2", name = "fox", cwd = "/b", loops = { { prompt = "check the PR" } } }
local cases = {
	{ "cut off yesterday", facts(), "resume" },
	{ "still running", facts({ running = { old = {} } }), "attach old" },
	{ "open in another terminal", facts({ open = { new = { session_id = "s1", loops = {} } } }), "attach new" },
	{ "saved twice", facts({ open = { new = { session_id = "s1", loops = {}, resumed = true } } }), "skip it is saved twice" },
	{ "exited", facts({ ended = true }), "skip it had ended" },
	{ "stopped with claude-ctl", facts({ stopped = NOW - DAY - 10 }), "skip it was stopped" },
	{ "stopped, but used again later", facts({ stopped = NOW - 2 * DAY }), "resume" },
	{ "cut off long ago", facts({ active = NOW - 10 * DAY }), "skip last active 10 days ago" },
	{ "no age limit outside vc", facts({ active = NOW - 10 * DAY, max_age = false }), "resume" },
	{ "same loop runs elsewhere", facts({ loops = { { prompt = "/review:tick" } }, open = { t = silver } }),
		"skip its loop already runs in silver" },
	{ "another loop runs", facts({ loops = { { prompt = "/nightly-check" } }, open = { t = silver } }), "resume" },
	{ "same words in another folder", facts({ loops = { { prompt = "check the PR" } }, open = { t = plain } }), "resume" },
}
for _, case in ipairs(cases) do
	-- Act
	local action, detail = restore.decide(entry, case[2])
	-- Assert
	check(case[1], action .. (detail and " " .. detail or ""), case[3])
end
check("conversation deleted", select(2, restore.decide(entry, vim.tbl_extend("force", facts(), { active = false }))),
	"its conversation is gone")

for launch, want in pairs({
	["--model haiku --permission-mode auto /review:start"] = "--model haiku --permission-mode auto",
	["--resume a7e1 --verbose 'fix it'"] = "--verbose",
	["--add-dir /a '/b c' --model=opus do\\ it"] = "--add-dir /a '/b c' --model=opus",
	["-c --name \"my --bare x\" -- --not-an-option"] = "--name \"my --bare x\"",
	["/loop 1h /nightly-check"] = "nil",
	[""] = "nil",
}) do
	-- Act / Assert
	check(launch, tostring(restore.options_only(launch)), want)
end

print(("%d cases, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
