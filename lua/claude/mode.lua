-- Claude mode (`vc`): a Neovim holding only Claude terminals, restored per directory.
-- Kept apart from persistence sessions so `vc` never overwrites the editor session of the same directory.
local alerts = require("claude.alerts")
local attention = require("claude.attention")
local collector = require("claude.collector")
local orchestrator = require("claude.orchestrator")
local restore = require("claude.restore")
local terminals = require("claude.terminals")
local tmux = require("claude.tmux")

local M = {}

local STATE_FILE = vim.fn.stdpath("state") .. "/claude-mode.json"
local SAVE_MS = 5000
local WATCH_MS = 60000
-- Restored Claudes report their loops only once they are up: one of them may be the attention collector
local COLLECTOR_DELAY_MS = 30000
local CTL = vim.fn.stdpath("config") .. "/scripts/claude-ctl"

local cwd = vim.fn.getcwd()
local leaving = false

local function read_all()
	local ok, all = pcall(vim.json.decode, table.concat(vim.fn.readfile(STATE_FILE), "\n"))
	return ok and type(all) == "table" and all or {}
end

-- Saved on a timer as well as on exit, so a killed terminal or a Mac restart still restores
local function save()
	if leaving then
		return
	end
	local entries = vim.tbl_filter(function(entry)
		return entry.session_id ~= nil
	end, terminals.snapshot())
	local all = vim.fn.filereadable(STATE_FILE) == 1 and read_all() or {}
	all[cwd] = #entries > 0 and entries or nil
	-- Not a directory: the one orchestrator every `vc` shares, to resume on the profile it ran on
	all.orchestrator = orchestrator.entry()
	vim.fn.writefile({ vim.json.encode(all) }, STATE_FILE)
end

-- One pass of the limit rules (claude-ctl watch), which prints only what it did. Detached, and deaf to SIGPIPE
-- once this Neovim's end of its output is gone, so quitting `vc` mid-run never cuts a stop or a move in half.
-- Nothing goes to the orchestrator: it reads `claude-ctl events` when asked, so the watcher costs no tokens.
local function watch()
	if vim.fn.executable(CTL) ~= 1 then
		return
	end
	local command = { "sh", "-c", 'trap "" PIPE; exec "$0" watch', CTL }
	vim.system(command, { text = true, detach = true }, function(result)
		local output = vim.trim(result.stdout or "")
		if output ~= "" then
			vim.schedule(function()
				vim.notify(output, vim.log.levels.WARN, { title = "Claude limit rules" })
			end)
		end
	end)
end

--- Restore this directory's Claude sessions (or start a new Claude) in one window,
--- with the info sidebar on the left and the token usage chart at the bottom.
--- `vc <claude args>` passes its arguments in CLAUDE_MODE_ARGS; they are used only when nothing is saved.
function M.start()
	local launch = vim.env.CLAUDE_MODE_ARGS
	vim.env.CLAUDE_MODE_ARGS = nil -- not for the Claude terminals' environment
	require("claude.caffeinate").start()
	local state = vim.fn.filereadable(STATE_FILE) == 1 and read_all() or {}
	tmux.load_hooks()
	-- Hidden: <C-\>o / <leader>ao shows it in a popup
	orchestrator.ensure(state.orchestrator)
	restore.all(state[cwd] or {})
	if #terminals.live() == 0 then
		terminals.open("vertical", { focus = false, launch = launch ~= "" and launch or nil })
	end
	-- Sidebar first so it spans the full height; the usage chart then spans the full width below
	require("claude.dashboard").open({ sidebar = true })
	require("claude.usage").open()
	vim.api.nvim_set_current_win(terminals.claude_window())
	vim.cmd.startinsert()

	local timer = vim.uv.new_timer()
	timer:start(
		SAVE_MS,
		SAVE_MS,
		vim.schedule_wrap(function()
			save()
			alerts.claudes()
			orchestrator.quit_if_ended()
		end)
	)
	-- First pass right away: a limit may have been reached while no `vc` was open
	local watcher = vim.uv.new_timer()
	watcher:start(
		0,
		WATCH_MS,
		vim.schedule_wrap(function()
			watch()
			attention.refresh()
			collector.renew()
		end)
	)
	vim.defer_fn(collector.ensure, COLLECTOR_DELAY_MS)
	vim.api.nvim_create_autocmd("VimLeavePre", {
		callback = function()
			save()
			leaving = true
			timer:stop()
			watcher:stop()
		end,
	})
end

return M
