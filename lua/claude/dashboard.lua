-- Claude info buffer: limits, sessions, agents and loops, refreshed while visible
local orchestrator = require("claude.orchestrator")
local sessions = require("claude.sessions")
local status = require("claude.status")
local terminals = require("claude.terminals")
local tmux = require("claude.tmux")
local tree = require("claude.tree")

local M = {}

local BUF_NAME = "claude://status"
local REFRESH_MS = 2000
-- Removes the records of Claudes that no longer run, so none of them shows as idle
local PRUNE = { vim.fn.stdpath("config") .. "/scripts/claude-status", "prune" }
local SIDEBAR_WIDTH = 44
local NS = vim.api.nvim_create_namespace("claude-dashboard")
local NS_CURSOR = vim.api.nvim_create_namespace("claude-dashboard-cursor")
local STATE_HL = { working = "DiagnosticInfo", waiting = "DiagnosticWarn", idle = "Comment" }

local buf, timer
-- line number -> terminal buffer to show, a Claude running in tmux to attach, or a function (the orchestrator popup)
local targets = {}
-- { first, last, session id } line numbers of each session (the orchestrator line included), top to bottom
local spans = {}
-- Session id of the Claude on screen (▶), if any
local active

local function ago(timestamp)
	local seconds = math.max(0, os.time() - (timestamp or os.time()))
	if seconds < 60 then
		return seconds .. "s"
	elseif seconds < 3600 then
		return math.floor(seconds / 60) .. "m"
	end
	return math.floor(seconds / 3600) .. "h"
end

local function clock(timestamp)
	local same_day = os.date("%x", timestamp) == os.date("%x")
	return os.date(same_day and "%H:%M" or "%a %H:%M", timestamp)
end

-- A session: its name, then directory and model/context/cost/age, with its agents and loops as children.
-- ▶ marks a Claude shown in a window, ● one running hidden in this Neovim, ○ one running in tmux that <CR> attaches.
local function session_node(session, live_buf, running)
	local marker = live_buf and (vim.fn.bufwinid(live_buf) ~= -1 and "\u{25b6} " or "\u{25cf} ")
		or running and "\u{25cb} "
		or "  "
	local dir = vim.fn.fnamemodify(session.cwd or "?", ":~")
	local children = {}
	for _, agent in ipairs(session.agents) do
		table.insert(children, {
			line = {
				{ "\u{f06a9} ", "Special" },
				{ agent.type or "subagent" },
				{ agent.started and (" · " .. ago(agent.started)) or "", "Comment" },
			},
		})
	end
	for _, loop in ipairs(session.loops) do
		local next_run = loop.next and loop.next > os.time() and ("next " .. clock(loop.next)) or "due"
		table.insert(children, {
			line = { { "\u{f0456} ", "Special" }, { loop.schedule or "?" }, { " · " .. next_run, "Comment" } },
			details = { { { (loop.prompt or ""):gsub("\n", " "), "String" } } },
		})
	end
	-- The whole title takes the profile's color, so sessions of another config dir stand out
	local title_hl = session.profile and status.profile_hl(session.profile) or "Bold"
	local line = {
		{ marker, "DiagnosticOk" },
		{ (status.STATE_ICONS[session.state] or " ") .. " ", STATE_HL[session.state] },
		{ session.name and (session.name .. " ") or "", "Identifier" },
		{ session.title or vim.fn.fnamemodify(dir, ":t"), title_hl },
	}
	if session.profile then
		table.insert(line, { " " .. session.profile, title_hl })
	end
	return {
		span = session.session_id,
		target = live_buf
			or running and { term_id = session.term, session_id = session.session_id, cwd = running.cwd, launch = running.launch },
		line = line,
		details = {
			{ { #dir > 34 and ("…" .. dir:sub(-33)) or dir, "Directory" } },
			{ { ("%s · ctx %s · %s · %s"):format(
				session.model or "-",
				status.percent(session.context),
				session.cost and ("$%.2f"):format(session.cost) or "-",
				ago(session.updated)
			), "Comment" } },
		},
		children = children,
	}
end

-- Sessions without loops first, then the looping ones on their own branch
local function group_nodes(members, live_bufs, in_tmux)
	local nodes, looping = {}, {}
	for _, session in ipairs(members) do
		local node = session_node(session, live_bufs[session.session_id], in_tmux[session])
		table.insert(#session.loops > 0 and looping or nodes, node)
	end
	if #looping > 0 then
		table.insert(nodes, { line = { { "\u{f0456} with loops", "Comment" } }, children = looping })
	end
	return nodes
end

local function add_limits(rows, all, profile, indent)
	local limits = status.rate_limit_text(sessions.rate_limits(all, profile), true)
	-- Also when the last report's windows have all reset since: then there is data, just none current
	for limit in vim.gsplit(limits or "no current limits data", " · ", { plain = true }) do
		table.insert(rows, { { indent .. limit } })
	end
end

-- Limits are per account, so one block per profile once sessions use more than one config dir
local function add_all_limits(rows, all)
	local keys, seen = {}, {}
	for _, session in ipairs(all) do
		local key = session.profile or ""
		if not seen[key] then
			seen[key] = true
			table.insert(keys, key)
		end
	end
	table.sort(keys) -- "" (~/.claude) first
	if #keys <= 1 then
		add_limits(rows, all, keys[1] ~= "" and keys[1] or nil, " ")
		return
	end
	for _, key in ipairs(keys) do
		local profile = key ~= "" and key or nil
		table.insert(rows, { { " " .. (profile or "claude"), profile and status.profile_hl(profile) or "Bold" } })
		add_limits(rows, all, profile, "   ")
	end
end

-- ◆ orchestrator, with its state and profile once its hooks have reported
local function orchestrator_row(session, running)
	local row = { { " \u{25c6} ", "Special" } }
	if not running then
		return vim.list_extend(row, { { "orchestrator", "Bold" }, { " · not running", "Comment" } })
	end
	local state = session and session.state
	local title_hl = session and session.profile and status.profile_hl(session.profile) or "Bold"
	table.insert(row, { (status.STATE_ICONS[state] or " ") .. " ", STATE_HL[state] })
	table.insert(row, { "orchestrator", title_hl })
	if session and session.profile then
		table.insert(row, { " " .. session.profile, title_hl })
	end
	return row
end

local function build(width)
	local live_bufs = {}
	for _, term in ipairs(terminals.live()) do
		if term.session_id then
			live_bufs[term.session_id] = term.buf
		end
	end
	-- Background: Claudes still running in tmux that no Neovim shows (their `vc` was closed).
	-- Not the orchestrator: it has its own line at the top, as every `vc` shows it in a popup.
	local running = tmux.sessions()
	local orchestrator_running = running[orchestrator.TERM_ID] ~= nil
	running[orchestrator.TERM_ID] = nil
	-- An idle Claude writes nothing, so one still running stays listed however old its files are.
	-- Of the sessions sharing a running tmux term, only the one by_term picks is the Claude running there:
	-- in_tmux maps just that one to its tmux session, for the filter, the group, the ○ marker and <CR> alike.
	local recorded = sessions.all()
	local orchestrator_session = orchestrator.session(recorded)
	local in_tmux = {}
	for term_id, tmux_session in pairs(running) do
		local session = sessions.by_term(recorded, term_id)
		if session then
			in_tmux[session] = tmux_session
		end
	end
	local all = vim.tbl_filter(function(session)
		return session.term ~= orchestrator.TERM_ID
			and (live_bufs[session.session_id] ~= nil or in_tmux[session] ~= nil or sessions.is_recent(session))
	end, recorded)

	local counts, agents, loops = { working = 0, waiting = 0, idle = 0 }, 0, 0
	for _, session in ipairs(all) do
		counts[session.state] = (counts[session.state] or 0) + 1
		agents = agents + #session.agents
		loops = loops + #session.loops
	end

	targets = { orchestrator.toggle }
	spans = { { 1, 1, orchestrator.TERM_ID } }
	active = nil
	for session_id, live_buf in pairs(live_bufs) do
		if vim.fn.bufwinid(live_buf) ~= -1 and (not active or live_buf == vim.api.nvim_get_current_buf()) then
			active = session_id
		end
	end
	local rows = {
		orchestrator_row(orchestrator_session, orchestrator_running),
		{ { " \u{f09d1} Claude", "Title" }, { "  updated " .. os.date("%H:%M:%S"), "Comment" } },
		-- Two rows: the sidebar is too narrow for one
		{ { " <CR> show · n new · d in a folder", "Comment" } },
		{ { " p from a command · q close", "Comment" } },
		{},
	}
	-- Limits are per account: the orchestrator's report counts for its profile too
	add_all_limits(rows, orchestrator_session and vim.list_extend({ orchestrator_session }, all) or all)
	table.insert(rows, {
		{ (" %d sessions · "):format(#all) },
		{ ("%d working"):format(counts.working), STATE_HL.working },
		{ " · " },
		{ ("%d waiting"):format(counts.waiting), STATE_HL.waiting },
	})
	table.insert(rows, { { (" %d idle · %d agents · %d loops"):format(counts.idle, agents, loops) } })
	local function group_of(session)
		if live_bufs[session.session_id] then
			return "This Neovim"
		end
		local tmux_session = in_tmux[session]
		return tmux_session and tmux_session.clients == 0 and "Background" or "Elsewhere"
	end
	for _, group in ipairs({ "This Neovim", "Background", "Elsewhere" }) do
		local members = vim.tbl_filter(function(session)
			return group_of(session) == group
		end, all)
		if #members > 0 then
			table.insert(rows, {})
			table.insert(rows, { { " " .. group, "Title" } })
			tree.add(rows, targets, group_nodes(members, live_bufs, in_tmux), " ", nil, spans)
		end
	end
	if #all == 0 then
		table.insert(rows, {})
		-- Two rows: the sidebar is too narrow for one
		table.insert(rows, { { " No Claude sessions running in this Neovim", "Comment" } })
		table.insert(rows, { { " or in tmux, or active in the last 12h", "Comment" } })
	end
	return tree.render_lines(rows, width)
end

local function span_at(line)
	for _, span in ipairs(spans) do
		if line >= span[1] and line <= span[2] then
			return span
		end
	end
end

-- After a redraw the sessions may be on other lines. While the user is in the sidebar the cursor stays on the session
-- it was on (selected, `offset` lines into it); otherwise it goes to the Claude on screen.
local function restore_cursor(win, selected, offset)
	local wanted = win ~= vim.api.nvim_get_current_win() and active or selected
	for _, span in ipairs(spans) do
		if span[3] == wanted then
			local line = wanted == selected and math.min(span[1] + offset, span[2]) or span[1]
			vim.api.nvim_win_set_cursor(win, { line, 0 })
			return
		end
	end
end

-- Highlight every line of the session under the cursor
local function highlight_session()
	if not (buf and vim.api.nvim_buf_is_valid(buf)) then
		return
	end
	vim.api.nvim_buf_clear_namespace(buf, NS_CURSOR, 0, -1)
	local win = vim.fn.bufwinid(buf)
	if win == -1 then
		return
	end
	local span = span_at(vim.api.nvim_win_get_cursor(win)[1])
	for row = span and span[1] or 1, span and span[2] or 0 do
		vim.api.nvim_buf_set_extmark(buf, NS_CURSOR, row - 1, 0, { line_hl_group = "CursorLine" })
	end
end

-- Move the cursor to the first line of the next (1) or previous (-1) session
local function jump(direction)
	local line = vim.api.nvim_win_get_cursor(0)[1]
	for _ = 1, vim.v.count1 do
		local found
		for index = direction > 0 and 1 or #spans, direction > 0 and #spans or 1, direction do
			local first = spans[index][1]
			if direction > 0 and first > line or direction < 0 and first < line then
				found = first
				break
			end
		end
		line = found or line
	end
	vim.api.nvim_win_set_cursor(0, { line, 0 })
end

--- Focus the info sidebar and move its cursor to the next (1) or previous (-1) session
---@return boolean moved false when the info buffer is not shown in any window
function M.move(step)
	local win = buf and vim.api.nvim_buf_is_valid(buf) and vim.fn.bufwinid(buf) or -1
	if win == -1 then
		return false
	end
	vim.api.nvim_set_current_win(win)
	jump(step)
	return true
end

local function render()
	if not (buf and vim.api.nvim_buf_is_valid(buf)) then
		return
	end
	local win = vim.fn.bufwinid(buf)
	local line = win ~= -1 and vim.api.nvim_win_get_cursor(win)[1] or 1
	local selected = span_at(line)
	local lines, marks = build(win ~= -1 and vim.api.nvim_win_get_width(win) or SIDEBAR_WIDTH)
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
	for _, mark in ipairs(marks) do
		vim.api.nvim_buf_set_extmark(buf, NS, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] })
	end
	if win ~= -1 then
		restore_cursor(win, selected and selected[3], selected and line - selected[1])
	end
	highlight_session()
end

local function stop_timer()
	if timer then
		timer:stop()
		timer:close()
		timer = nil
	end
end

local function start_timer()
	if not timer then
		timer = vim.uv.new_timer()
		timer:start(0, REFRESH_MS, function()
			vim.system(PRUNE, {}, vim.schedule_wrap(render))
		end)
	end
end

-- Show the Claude under the cursor in the Claude window (right of the sidebar) and focus it
local function show()
	local target = targets[vim.api.nvim_win_get_cursor(0)[1]]
	if not target then
		vim.notify("This session is not running in this Neovim", vim.log.levels.INFO)
		return
	end
	if type(target) == "function" then
		target()
		return
	elseif type(target) == "table" then
		terminals.attach(target)
	else
		terminals.show(target)
	end
	render()
end

local function create()
	buf = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_name(buf, BUF_NAME)
	vim.bo[buf].bufhidden = "hide"
	vim.bo[buf].filetype = "claude-status"

	-- Refresh only while the buffer is shown in some window
	vim.api.nvim_create_autocmd("BufWinEnter", { buffer = buf, callback = start_timer })
	vim.api.nvim_create_autocmd("BufWinLeave", {
		buffer = buf,
		callback = function()
			if #vim.fn.win_findbuf(buf) <= 1 then
				stop_timer()
			end
		end,
	})
	vim.api.nvim_create_autocmd("BufWipeout", { buffer = buf, callback = stop_timer })
	vim.api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = highlight_session })

	local opts = { buffer = buf, nowait = true }
	vim.keymap.set("n", "<CR>", show, opts)
	vim.keymap.set("n", "<2-LeftMouse>", show, opts)
	for _, key in ipairs({ "j", "<Down>" }) do
		vim.keymap.set("n", key, function()
			jump(1)
		end, vim.tbl_extend("force", opts, { desc = "Next session" }))
	end
	for _, key in ipairs({ "k", "<Up>" }) do
		vim.keymap.set("n", key, function()
			jump(-1)
		end, vim.tbl_extend("force", opts, { desc = "Previous session" }))
	end
	vim.keymap.set("n", "R", render, opts)
	vim.keymap.set("n", "n", function()
		terminals.new("vertical")
	end, opts)
	vim.keymap.set("n", "p", function()
		require("claude.launch").prompt()
	end, opts)
	vim.keymap.set("n", "d", function()
		require("claude.folder").new_claude()
	end, vim.tbl_extend("force", opts, { desc = "New Claude in a folder" }))
	vim.keymap.set("n", "q", function()
		if vim.w.claude_info_sidebar then
			pcall(vim.api.nvim_win_close, 0, false)
			return
		end
		local ok = pcall(vim.cmd.buffer, "#")
		if not ok then
			vim.cmd.bprevious()
		end
	end, opts)
end

local function open_sidebar()
	vim.cmd("topleft " .. SIDEBAR_WIDTH .. "vsplit")
	vim.w.claude_info_sidebar = true
	vim.api.nvim_win_set_buf(0, buf)
	local wo = vim.wo[0][0]
	wo.winfixwidth = true
	wo.number = false
	wo.relativenumber = false
	wo.signcolumn = "no"
	wo.wrap = false
	wo.cursorline = true
end

--- Show the Claude info buffer (focus it if already visible)
---@param opts? { sidebar?: boolean } sidebar: a fixed-width window on the left instead of the current window
function M.open(opts)
	if not (buf and vim.api.nvim_buf_is_valid(buf)) then
		create()
	end
	local win = vim.fn.bufwinid(buf)
	if win ~= -1 then
		vim.api.nvim_set_current_win(win)
	elseif opts and opts.sidebar then
		open_sidebar()
	else
		vim.api.nvim_win_set_buf(0, buf)
	end
	start_timer()
end

return M
