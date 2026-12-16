-- The orchestrator: one Claude per machine, shared by every `vc`, that drives the others through scripts/claude-ctl.
-- It runs in its own hidden tmux session and shows in a popup, apart from the Claudes of the Claude window.
local profiles = require("claude.profiles")
local sessions = require("claude.sessions")
local tmux = require("claude.tmux")

local M = {}

M.TERM_ID = "orchestrator"

-- Where it runs: the projects folder, so it sees them all (falls back to ~ when there is no ~/dev)
local CWD = vim.fn.isdirectory(vim.fn.expand("~/dev")) == 1 and vim.fn.expand("~/dev") or vim.fn.expand("~")
local SCRIPTS = vim.fn.stdpath("config") .. "/scripts"

-- A Claude that fails to come up (a resume error, a missing or updating binary, a rejected flag) exits within
-- a second or two; a tmux session that has lasted this long holds one that came up
local CONFIRM_SEC = 5

-- Conversation to resume when it is not running: claude-mode.json's at `vc` start, then what its hooks report
local saved
-- Seen up by this `vc`: only then does its absence mean it ended (not that it failed to start)
local started = false
-- Launched by this `vc` and not yet seen up: { session_id = resumed sid or nil }
local launched
-- A resume that failed: never saved again, or every `vc` would retry it
local failed_sid

-- Its instructions, its skills (.claude/skills of this config, loaded from the added dir) and its one permission come
-- on its command line, so no profile needs setting up for it.
-- Kept as the session's launch arguments too: claude-ctl restarts it with them when a rule moves it.
local function launch_args()
	return table.concat({
		"--append-system-prompt-file",
		vim.fn.shellescape(SCRIPTS .. "/orchestrator-prompt.md"),
		"--add-dir",
		vim.fn.shellescape(vim.fn.stdpath("config")),
		"--allowedTools",
		vim.fn.shellescape("Bash(" .. SCRIPTS .. "/claude-ctl:*)"),
		"-n",
		M.TERM_ID,
		-- It only drives claude-ctl by a playbook: Sonnet does; effort set, as the user's default may be higher
		"--model",
		"sonnet",
		"--effort",
		"medium",
	}, " ")
end

-- --resume finds a session only in the config dir it was created in
local function resumable(entry)
	return entry
		and entry.session_id
		and entry.config_dir
		and vim.fn.glob(entry.config_dir .. "/projects/*/" .. entry.session_id .. ".jsonl") ~= ""
end

--- Its recorded session, if its hooks have reported.
--- The latest started wins: a run killed without SessionEnd leaves older files with the same term id.
function M.session(all)
	local found
	for _, session in ipairs(all) do
		if session.term == M.TERM_ID then
			found = session
		end
	end
	return found
end

--- What `vc` saves to bring it back on the profile it ran on: { session_id, config_dir }, or nil when never known
function M.entry()
	local session = M.session(sessions.all())
	if session and session.session_id ~= failed_sid then
		saved = { session_id = session.session_id, config_dir = session.config_dir }
	end
	return saved
end

-- Up is judged by the age of its tmux session, never by this `vc` having seen it running: the popup or a second
-- `vc` can find it running a moment before a failed start ends it
local function check_up(running)
	if os.time() - running.created >= CONFIRM_SEC then
		started, launched = true, nil
	end
end

--- Make sure it runs: nothing when it does, else resume its saved conversation on that profile,
--- else start a fresh one on this Neovim's profile. In ~, as it works across projects. True when it runs.
---@param entry? { session_id?: string, config_dir?: string } what claude-mode.json saved
function M.ensure(entry)
	saved = entry or saved
	if not tmux.available() then
		vim.notify("The orchestrator needs tmux", vim.log.levels.WARN)
		return false
	end
	local running = tmux.sessions()[M.TERM_ID]
	if running then
		check_up(running)
		return true
	end
	local config_dir, resume, session_id = profiles.current(), "", nil
	if resumable(saved) then
		config_dir, resume, session_id = saved.config_dir, "--resume " .. saved.session_id .. " ", saved.session_id
	end
	local launch = launch_args()
	-- No IDE env: it is shared by every `vc`, so no single Neovim is its IDE
	local env = { CLAUDE_CONFIG_DIR = profiles.env_value(config_dir), NVIM_CLAUDE_TERM = M.TERM_ID }
	-- ~/.claude needs CLAUDE_CONFIG_DIR unset: the tmux server may have another one
	local unset = not env.CLAUDE_CONFIG_DIR and { "CLAUDE_CONFIG_DIR" } or nil
	if not tmux.start(M.TERM_ID, "claude " .. resume .. launch, CWD, env, launch, unset) then
		vim.notify("The orchestrator Claude failed to start", vim.log.levels.ERROR)
		return false
	end
	-- tmux returns once the session exists, before Claude has come up: quit_if_ended confirms it.
	-- Any orchestrator seen before has ended, so only this one coming up may quit `vc` when it ends.
	started, launched = false, { session_id = session_id }
	return true
end

-- It ended before a check saw it up: quitting would make every `vc` quit on launch while the saved resume fails.
-- A failed resume falls back to a fresh start; a failed fresh start waits for <C-\>o to try again.
local function launch_failed()
	local resumed = launched.session_id
	launched = nil
	if resumed then
		failed_sid, saved = resumed, nil
		vim.notify(
			"The orchestrator Claude could not resume its conversation: starting a fresh one",
			vim.log.levels.WARN
		)
		M.ensure()
	else
		vim.notify("The orchestrator Claude ended right after starting: <C-\\>o tries again", vim.log.levels.ERROR)
	end
end

--- Quit `vc` once the orchestrator it saw up has ended. It is shared, so every `vc` checks on its own
--- (on its save timer, and when its popup closes): a `vc` that never opened the popup quits too.
--- Their Claudes keep running in tmux.
function M.quit_if_ended()
	local running = tmux.sessions()[M.TERM_ID]
	if running then
		check_up(running)
	elseif launched then
		launch_failed()
	elseif started then
		vim.cmd("qall")
	end
end

-- The popup is a tmux client: its job ends when it detaches or when the orchestrator ends.
-- Only the end of the orchestrator quits `vc`, right away here rather than on the next save tick.
local function setup_popup(buf)
	vim.keymap.set("t", "<C-\\>o", M.toggle, { buffer = buf, desc = "Toggle orchestrator" })
	vim.api.nvim_create_autocmd("TermClose", {
		buffer = buf,
		callback = function()
			vim.schedule(M.quit_if_ended)
		end,
	})
end

--- Show or hide the orchestrator popup (starting the orchestrator when it is not running).
--- Hiding only detaches the view: the orchestrator keeps running.
function M.toggle()
	if vim.g.claude_mode ~= 1 then
		vim.notify("The orchestrator runs in vc")
		return
	end
	if not M.ensure() then
		return
	end
	-- Like the `vc` popup shell (lua/plugins/snacks.lua); a fixed cwd keeps it one popup wherever `vc` cd'ed to
	local terminal, created =
		Snacks.terminal.get(tmux.attach_command(M.TERM_ID), { cwd = CWD, win = { position = "float" } })
	if created then
		setup_popup(terminal.buf)
	else
		terminal:toggle()
	end
	-- Hidden: back to the Claude window, not wherever focus was before the popup (often the sidebar)
	if not terminal:win_valid() then
		vim.api.nvim_set_current_win(require("claude.terminals").claude_window())
	end
end

return M
