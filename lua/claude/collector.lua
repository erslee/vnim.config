-- The attention collector: one Claude per machine that runs /attention-collector on a schedule and fills the local
-- database behind lua/claude/attention.lua. `vc` starts it along with the orchestrator, in its own hidden tmux session.
local sessions = require("claude.sessions")
local tmux = require("claude.tmux")

local M = {}

M.TERM_ID = "attention-collector"

-- Optional and set up per user: without it there is nothing to run
local SKILL = vim.fn.expand("~/.claude/skills/attention-collector/SKILL.md")
local COMMAND = "/attention-collector"
local SCHEDULE = "*/30 9-17 * * 1-5"
local PROMPT = ("Create a session cron job with the schedule %s and the prompt %s, then run %s once now."):format(
	SCHEDULE,
	COMMAND,
	COMMAND
)
local LAUNCH = "--model claude-opus-5-6 --permission-mode auto -n " .. M.TERM_ID

local HOUR = 3600
local DAY = 24 * HOUR
-- Claude Code deletes a cron 7 days after its creation, with one last run at its next time
local EXPIRED_SEC = 7 * DAY + HOUR
-- This module's own collector is replaced earlier, so no scheduled run is missed
local RENEW_SEC = 6 * DAY
-- A new collector creates its cron within its first turn; one still without it after this long has failed
local SETUP_SEC = HOUR

-- When the newest cron that runs the collector was created, or nil when the session has none
local function cron_created(session)
	local created
	for _, loop in ipairs(session.loops) do
		if vim.startswith(loop.prompt or "", COMMAND) then
			created = math.max(created or 0, loop.created)
		end
	end
	return created
end

--- What to do about the collector: "keep", "wait" (being set up or in the middle of a run), "replace" this module's
--- own, or "start" one. Any other Claude running the collector counts too, but is never stopped.
---@param running table<string, { created: integer }> tmux.sessions()
---@param recorded table[] sessions.all()
---@return "keep"|"wait"|"replace"|"start" action, boolean known whether a collector runs, working or expired
function M.decide(running, recorded, now)
	local own, own_cron, known = running[M.TERM_ID], nil, false
	local own_working = false
	for _, session in ipairs(recorded) do
		if session.term and running[session.term] then
			local created = cron_created(session)
			if session.term == M.TERM_ID then
				-- A run that was cut off (reboot) leaves its record behind with the same term id: not this session's
				if session.started >= own.created then
					own_cron, own_working = created, session.state == "working"
				end
			elseif created then
				known = true
				if now - created < EXPIRED_SEC then
					return "keep", true
				end
			end
		end
	end
	if not own then
		return "start", known
	end
	local age = now - (own_cron or own.created)
	if age < (own_cron and RENEW_SEC or SETUP_SEC) then
		return own_cron and "keep" or "wait", true
	end
	-- "working" may be left over from a run that was cut off: past the expiry it no longer counts
	if own_working and age < EXPIRED_SEC then
		return "wait", true
	end
	return "replace", true
end

local function start()
	-- The skill and its connectors belong to ~/.claude, which needs CLAUDE_CONFIG_DIR unset
	local command = ("claude %s %s"):format(LAUNCH, vim.fn.shellescape(PROMPT))
	local projects = vim.fn.expand("~/dev")
	local cwd = vim.fn.isdirectory(projects) == 1 and projects or vim.fn.expand("~")
	local env = { NVIM_CLAUDE_TERM = M.TERM_ID }
	if tmux.start(M.TERM_ID, command, cwd, env, LAUNCH, { "CLAUDE_CONFIG_DIR" }) then
		-- Records of earlier runs under this term id; the new one has not reported yet
		sessions.forget(M.TERM_ID)
		vim.notify("Attention collector started")
	-- tmux refuses a second session of that name: another `vc` was faster
	elseif not tmux.sessions()[M.TERM_ID] then
		vim.notify("The attention collector failed to start", vim.log.levels.ERROR)
	end
end

local function apply(may_start)
	if vim.fn.filereadable(SKILL) == 0 or not tmux.available() then
		return
	end
	local running, recorded = tmux.sessions(), sessions.all()
	local action, known = M.decide(running, recorded, os.time())
	if action == "replace" then
		tmux.kill(M.TERM_ID, running[M.TERM_ID].created)
		start()
	elseif action == "start" and (may_start or known) then
		start()
	end
end

--- When `vc` starts: make sure exactly one collector runs
function M.ensure()
	apply(true)
end

--- While `vc` stays open: only replace a collector whose cron expires, so one the user stopped stays stopped
function M.renew()
	apply(false)
end

return M
