-- Reads Claude session state written by scripts/claude-status
local profiles = require("claude.profiles")

local M = {}

local MAX_AGE_SEC = 12 * 3600

M.dir = (vim.env.XDG_STATE_HOME or vim.fn.expand("~/.local/state")) .. "/claude-status"

local function read_file(path)
	local f = io.open(path, "r")
	if not f then
		return nil
	end
	local content = f:read("*a")
	f:close()
	return content
end

local function read_json(path)
	local content = read_file(path)
	if not content or content == "" then
		return nil
	end
	local ok, value = pcall(vim.json.decode, content, { luanil = { object = true, array = true } })
	return ok and value or nil
end

local function mtime(path)
	local stat = vim.uv.fs_stat(path)
	return stat and stat.mtime.sec or 0
end

-- One JSON file per entry (agents, loops); older agent files are empty, so default to {}
local function read_entries(path)
	local entries = {}
	if vim.uv.fs_stat(path) then
		for name in vim.fs.dir(path) do
			local entry = read_json(path .. "/" .. name) or {}
			entry.id = name
			entry.created = mtime(path .. "/" .. name)
			table.insert(entries, entry)
		end
	end
	return entries
end

-- A one-shot cron is gone once it has fired, and no hook reports that
local function active_loops(loops)
	local now = os.time()
	return vim.tbl_filter(function(loop)
		return loop.recurring ~= false or (loop.next or 0) > now
	end, loops)
end

local names

--- A short word that names the session for the user and the orchestrator. scripts/claude-status gives each session its
--- own; until then the word picked by the first 8 hex digits of its id, the same way scripts/claude-ctl picks it
function M.name(session_id)
	local own = session_id and read_file(M.dir .. "/" .. session_id .. ".name")
	if own then
		return vim.trim(own)
	end
	names = names or vim.fn.readfile(vim.fn.stdpath("config") .. "/scripts/session-names")
	local number = tonumber((session_id or ""):sub(1, 8), 16)
	return number and names[number % #names + 1]
end

--- Whether its Claude was exited (not cut off by a reboot or a kill) and has not run since
function M.ended(session_id)
	return vim.uv.fs_stat(M.dir .. "/" .. session_id .. ".ended") ~= nil
end

--- Loops of a session, also of one that was cut off
function M.loops(session_id)
	return active_loops(read_entries(M.dir .. "/" .. session_id .. ".loops"))
end

local function load(session_id)
	local base = M.dir .. "/" .. session_id
	local meta = read_json(base .. ".meta.json") or {}
	local status = read_json(base .. ".status.json") or {}
	local state = vim.trim(read_file(base .. ".state") or "idle")
	local title = vim.trim(read_file(base .. ".title") or "")
	return {
		session_id = session_id,
		name = M.name(session_id),
		title = title ~= "" and title or nil,
		-- Sessions recorded before "started" existed: when their meta was written (their last start or resume)
		started = meta.started or mtime(base .. ".meta.json"),
		cwd = meta.cwd,
		nvim = meta.nvim,
		term = meta.term,
		-- Sessions recorded before config_dir was have neither
		config_dir = meta.config_dir,
		profile = profiles.name(meta.config_dir),
		state = state,
		model = status.model,
		context = status.context,
		cost = status.cost,
		rate_limits = status.rate_limits,
		reported = mtime(base .. ".status.json"),
		agents = read_entries(base .. ".agents"),
		loops = M.loops(session_id),
		updated = math.max(mtime(base .. ".meta.json"), mtime(base .. ".state"), mtime(base .. ".status.json")),
	}
end

--- Every recorded session, however long idle, in a fixed order: by start, so a new session goes last.
--- An idle Claude writes nothing, so age says nothing about whether it still runs.
function M.all()
	local sessions = {}
	if not vim.uv.fs_stat(M.dir) then
		return sessions
	end
	for name in vim.fs.dir(M.dir) do
		local session_id = name:match("^(.+)%.meta%.json$")
		if session_id then
			table.insert(sessions, load(session_id))
		end
	end
	table.sort(sessions, function(a, b)
		if a.started ~= b.started then
			return a.started < b.started
		end
		return a.session_id < b.session_id
	end)
	return sessions
end

--- Remove the records of a terminal whose Claude was killed for good, and mark it ended so nothing restores it:
--- its SessionEnd hook cannot tell that from a reboot
function M.forget(term_id)
	for _, session in ipairs(M.all()) do
		if session.term == term_id then
			for _, suffix in ipairs({ "meta.json", "status.json", "state", "title", "agents", "loops" }) do
				vim.fn.delete(M.dir .. "/" .. session.session_id .. "." .. suffix, "rf")
			end
			vim.fn.writefile({}, M.dir .. "/" .. session.session_id .. ".ended")
		end
	end
end

--- Whether the session wrote anything in the last 12h (for display only: an idle Claude may still run)
function M.is_recent(session)
	return os.time() - session.updated < MAX_AGE_SEC
end

--- Rate limits are account-wide, and each config dir has its own account:
--- take the ones the profile's sessions reported last
function M.rate_limits(sessions, profile)
	local latest
	for _, session in ipairs(sessions) do
		if
			session.profile == profile
			and session.rate_limits
			and (not latest or session.reported > latest.reported)
		then
			latest = session
		end
	end
	return latest and latest.rate_limits
end

--- Session whose terminal tag matches, if its hooks have reported.
--- A terminal can hold several: agent-team teammates in tmux panes inherit the lead's NVIM_CLAUDE_TERM.
--- The earliest started is the lead, and `sessions` (from all()) is in start order, so the first match wins.
function M.by_term(sessions, term_id)
	for _, session in ipairs(sessions) do
		if session.term == term_id then
			return session
		end
	end
	return nil
end

return M
