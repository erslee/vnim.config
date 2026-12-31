-- Critical path: the sidebar highlight stays on the right session when the list changes. Run: nvim -l tests/dashboard.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
-- The sidebar prunes the recorded sessions: not the real ones
vim.env.XDG_STATE_HOME = vim.fn.tempname()

local recorded, live = {}, {}
package.loaded["claude.terminals"] = {
	live = function()
		return live
	end,
}
package.loaded["claude.tmux"] = {
	sessions = function()
		return {}
	end,
}
local sessions = require("claude.sessions")
sessions.all = function()
	return recorded
end
local dashboard = require("claude.dashboard")

local function session(id)
	return { session_id = id, term = id, title = id, state = "idle", cwd = "/", agents = {}, loops = {}, updated = os.time() }
end

-- Claude "b" is on screen, "a" runs hidden; the sidebar is open
local claude_win = vim.api.nvim_get_current_win()
local bufs = { a = vim.api.nvim_create_buf(false, true), b = vim.api.nvim_create_buf(false, true) }
vim.api.nvim_win_set_buf(claude_win, bufs.b)
recorded = { session("a"), session("b"), session("c") }
live = { { session_id = "a", buf = bufs.a }, { session_id = "b", buf = bufs.b } }
dashboard.open({ sidebar = true })
local sidebar = vim.api.nvim_get_current_win()
local buf = vim.api.nvim_get_current_buf()
local render = vim.fn.maparg("R", "n", false, true).callback

-- Title of the highlighted session, and how many lines are highlighted
local function highlighted()
	local ns = vim.api.nvim_get_namespaces()["claude-dashboard-cursor"]
	local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})
	local line = marks[1] and vim.api.nvim_buf_get_lines(buf, marks[1][2], marks[1][2] + 1, false)[1] or ""
	return line:match("(%w+)$"), #marks
end

local function put_cursor_on(title)
	for number, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
		if line:match("(%w+)$") == title then
			vim.api.nvim_win_set_cursor(sidebar, { number, 0 })
		end
	end
end

local failed = 0
local function check(name, want)
	local title, lines = highlighted()
	if title ~= want or lines ~= 3 then
		failed = failed + 1
		print(("FAILED %s: %s highlighted (%d lines), want %s"):format(name, title, lines, want))
	end
end

-- Arrange: the user types in the Claude
vim.api.nvim_set_current_win(claude_win)
-- Act / Assert
render()
check("not in the sidebar", "b")
recorded = { session("new"), session("b"), session("a"), session("c") }
render()
check("not in the sidebar, list changed", "b")
vim.api.nvim_win_set_buf(claude_win, bufs.a)
render()
check("another Claude shown", "a")

-- Arrange: the user browses in the sidebar, on another session than the one on screen
vim.api.nvim_set_current_win(sidebar)
put_cursor_on("b")
-- Act
recorded = { session("a"), session("c"), session("b") }
live = { live[1], { session_id = "c", buf = vim.api.nvim_create_buf(false, true) }, live[2] }
render()
-- Assert
check("in the sidebar, list changed", "b")

print(("4 cases, %d failed"):format(failed))
os.exit(failed == 0 and 0 or 1)
