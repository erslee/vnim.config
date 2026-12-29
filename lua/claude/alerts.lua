-- Toasts in `vc` for what starts to need the user: new items of the attention list, and Claudes waiting for an answer
local sessions = require("claude.sessions")
local tmux = require("claude.tmux")

local M = {}

-- Longer than the usual 3 s: these ask for something
local TIMEOUT_MS = 10000
local MAX_TITLES = 3

local known_items -- key -> priority, as last read
local known_waiting -- session id -> true, as last read

--- Items that appeared or became urgent since `known`. "Good to know" ones never count, as in the tabline counter.
---@param known? table<string, string> nil on the first read, when nothing is new: the counter shows those
---@return table[] new, table<string, string> known
function M.new_items(known, items)
	local new, now = {}, {}
	for _, item in ipairs(items) do
		if item.priority ~= "fyi" then
			now[item.key] = item.priority
			local before = known and known[item.key]
			if known and (not before or (item.priority == "urgent" and before ~= "urgent")) then
				table.insert(new, item)
			end
		end
	end
	return new, now
end

--- Claudes that started to wait since `known`. On the first read only those running in tmux count:
--- a Claude that was cut off leaves its last state behind.
---@param known? table<string, boolean>
---@return table[] new, table<string, boolean> known
function M.new_waiting(known, all, running)
	local new, now = {}, {}
	for _, session in ipairs(all) do
		if session.state == "waiting" then
			now[session.session_id] = true
			if known and not known[session.session_id] or not known and running[session.term] then
				table.insert(new, session)
			end
		end
	end
	return new, now
end

local function toast(lines, level, title, id)
	vim.notify(table.concat(lines, "\n"), level, { title = title, id = id, timeout = TIMEOUT_MS })
end

--- Call after each read of the attention list
function M.items(items)
	local new
	new, known_items = M.new_items(known_items, items)
	if #new == 0 then
		return
	end
	local lines, level = {}, vim.log.levels.WARN
	for i, item in ipairs(new) do
		if i <= MAX_TITLES then
			table.insert(lines, "- " .. item.title)
		end
		if item.priority == "urgent" then
			level = vim.log.levels.ERROR
		end
	end
	if #new > MAX_TITLES then
		table.insert(lines, ("- and %d more"):format(#new - MAX_TITLES))
	end
	table.insert(lines, "\n`Ctrl-\\ a` shows the list")
	toast(lines, level, "Needs you")
end

-- Whether the terminal the user is in shows this Claude: its job is the tmux attach command, which ends in the target
local function on_screen(session)
	local channel = vim.bo.channel
	local argv = channel ~= 0 and vim.api.nvim_get_chan_info(channel).argv or {}
	return argv[#argv] == "=claude-" .. session.term
end

--- Call on a timer
function M.claudes()
	local all = sessions.all()
	local new
	new, known_waiting = M.new_waiting(known_waiting, all, known_waiting and {} or tmux.sessions())
	for _, session in ipairs(new) do
		if not on_screen(session) then
			local name = session.name or "A Claude"
			-- One toast per Claude: a later one replaces it
			toast({ session.title or session.cwd or "" }, vim.log.levels.WARN, name .. " waits for your answer", session.session_id)
		end
	end
end

return M
