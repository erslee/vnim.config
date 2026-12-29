-- Claude terminals opened from this Neovim, each tagged so its session id can be found
local profiles = require("claude.profiles")
local sessions = require("claude.sessions")
local tmux = require("claude.tmux")

local M = {}

-- Must match the env passed to claudecode.nvim's own terminal (lua/plugins/claudecode.lua)
M.MAIN_TERM_ID = "main-" .. vim.fn.getpid()

-- term_id -> { buf, layout = "vertical" | "horizontal", session_id?, launch? (claude args to reuse on restore), cwd?,
-- config_dir? (profile it was started with) }
local terms = {}
local counter = 0
-- term_id -> buffer showing that Claude's shell (<C-\>t)
local shells = {}
-- Session id a terminal was resumed with: covers the gap before its hooks report again
local main_resumed_session_id

--- config_dir: the profile to start with; nil keeps this Neovim's
local function ide_env(term_id, config_dir)
	require("lazy").load({ plugins = { "claudecode.nvim" } })
	local port = require("claudecode").state.port
	local config_env = vim.env.CLAUDE_CONFIG_DIR
	if config_dir then
		config_env = profiles.env_value(config_dir)
	end
	return {
		-- tmux sessions get the tmux server's env, not this Neovim's: pass the config dir explicitly
		CLAUDE_CONFIG_DIR = config_env,
		CLAUDE_CODE_SSE_PORT = port and tostring(port) or nil,
		ENABLE_IDE_INTEGRATION = "true",
		FORCE_CODE_TERMINAL = "true",
		NVIM_CLAUDE_TERM = term_id,
	}
end

-- In `vc` all Claudes share one window, right of the info sidebar
local function shared_window()
	return vim.g.claude_mode == 1
end

local function usable(win)
	return vim.api.nvim_win_is_valid(win)
		and vim.api.nvim_win_get_config(win).relative == ""
		and not vim.w[win].claude_info_sidebar
		and not vim.w[win].claude_usage
		and not vim.w[win].claude_shell
end

--- The window to show a Claude in: the current one unless it is the info sidebar or the usage chart
function M.claude_window()
	local current = vim.api.nvim_get_current_win()
	if usable(current) then
		return current
	end
	local previous = vim.fn.win_getid(vim.fn.winnr("#"))
	if previous ~= 0 and usable(previous) then
		return previous
	end
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		if usable(win) then
			return win
		end
	end
	-- Only the sidebar is left: split it, the Claude replaces its buffer in the new window
	vim.cmd("botright vsplit")
	vim.w.claude_info_sidebar = nil
	vim.wo.winfixwidth = false
	return vim.api.nvim_get_current_win()
end

--- Focus a Claude terminal, showing it in the Claude window if it is not visible
function M.show(buf)
	local win = vim.fn.bufwinid(buf)
	if win == -1 then
		win = M.claude_window()
		vim.api.nvim_win_set_buf(win, buf)
	end
	vim.api.nvim_set_current_win(win)
end

--- Show the next (step 1) or previous (step -1) Claude of this Neovim, in the order they were opened
function M.cycle(step)
	local live = M.live()
	if #live == 0 then
		return
	end
	local current = vim.api.nvim_get_current_buf()
	local index = 0
	for i, term in ipairs(live) do
		if term.buf == current then
			index = i
		end
	end
	-- Not in a Claude: next goes to the first, previous to the last
	if index == 0 and step < 0 then
		index = 1
	end
	M.show(live[(index - 1 + step) % #live + 1].buf)
end

-- Ctrl-Shift-[ / Ctrl-Shift-]: previous / next session in the info sidebar when it is open (<CR> there shows it),
-- else previous / next Claude, from anywhere. They reach Neovim only from terminals
-- that send them as their own keys (kitty keyboard protocol); elsewhere they arrive as Esc and Ctrl-],
-- which these maps don't match, so Esc keeps working in Claude.
for lhs, step in pairs({ ["<C-S-[>"] = -1, ["<C-{>"] = -1, ["<C-S-]>"] = 1, ["<C-}>"] = 1 }) do
	vim.keymap.set({ "n", "t" }, lhs, function()
		if not require("claude.dashboard").move(step) then
			M.cycle(step)
		end
	end, { desc = step > 0 and "Next session (sidebar) or Claude" or "Previous session (sidebar) or Claude" })
end

-- <C-\>n/N/p/d/k/s/o/a: in Claude terminals while typing, and on the hint left when `vc`'s last Claude exits.
-- buf nil maps them for every window (`vc`, below).
local function map_keys(buf, mode)
	local keys = {
		{
			"n",
			"New Claude",
			function()
				M.new("vertical")
			end,
		},
		{
			"N",
			"New Claude in this window",
			function()
				M.new("vertical", { here = true })
			end,
		},
		{
			"p",
			"New Claude from command",
			function()
				require("claude.launch").prompt()
			end,
		},
		{
			"d",
			"New Claude in a folder",
			function()
				require("claude.folder").new_claude()
			end,
		},
		{
			"t",
			"Shell next to this Claude",
			function()
				M.shell()
			end,
		},
		{
			"k",
			"Toggle caffeinate",
			function()
				require("claude.caffeinate").toggle()
			end,
		},
		{
			"s",
			"Claude info",
			function()
				require("claude.dashboard").open({ sidebar = true })
			end,
		},
		{
			"o",
			"Toggle orchestrator",
			function()
				require("claude.orchestrator").toggle()
			end,
		},
		{
			"a",
			"What needs you",
			function()
				require("claude.attention").toggle()
			end,
		},
	}
	for _, key in ipairs(keys) do
		vim.keymap.set(mode, "<C-\\>" .. key[1], key[3], { buffer = buf, desc = key[2] })
	end
end

-- `vc` keeps running when its last Claude exits (it quits with the orchestrator): its windows show what to do next
local function show_hint(wins)
	local hint = vim.api.nvim_create_buf(false, true)
	vim.api.nvim_buf_set_lines(hint, 0, -1, false, {
		"",
		"  No Claude here",
		"",
		"  <C-\\>n new Claude · <C-\\>d in a folder · <C-\\>o orchestrator",
	})
	vim.bo[hint].modifiable = false
	vim.bo[hint].bufhidden = "wipe"
	map_keys(hint, "n")
	for _, win in ipairs(wins) do
		vim.api.nvim_win_set_buf(win, hint)
	end
end

-- Exited Claude: drop its buffer (which closes its windows); `vc` shows another Claude in its window,
-- or the hint after its last one
local function close_exited(buf)
	if shared_window() then
		local others = vim.tbl_filter(function(term)
			return term.buf ~= buf
		end, M.live())
		local wins = vim.fn.win_findbuf(buf)
		if others[1] then
			for _, win in ipairs(wins) do
				vim.api.nvim_win_set_buf(win, others[1].buf)
			end
		elseif #wins > 0 then
			show_hint(wins)
		end
	end
	if vim.api.nvim_buf_is_valid(buf) then
		vim.api.nvim_buf_delete(buf, { force = true })
	end
end

-- Focusing a Claude terminal goes straight to typing
local function setup_buffer(buf)
	vim.api.nvim_create_autocmd({ "BufEnter", "WinEnter" }, {
		buffer = buf,
		callback = function()
			vim.schedule(function()
				if vim.api.nvim_get_current_buf() == buf and vim.fn.mode() ~= "t" then
					vim.cmd.startinsert()
				end
			end)
		end,
	})
	map_keys(buf, "t")
end

-- In `vc` the keys work from every window, not only while typing in a Claude: hiding the orchestrator
-- popup or leaving a Claude lands in the sidebar or the usage chart, in normal mode
if shared_window() then
	map_keys(nil, { "n", "t" })
end

-- In `vc` with tmux, a Claude runs in its own hidden tmux session and the terminal only shows it,
-- so it keeps running when this Neovim closes; otherwise the terminal runs Claude itself
local function claude_command(term_id, opts, env)
	local args = opts.args or opts.launch
	local command = "claude" .. (args and (" " .. args) or "")
	-- No config dir means ~/.claude, which needs CLAUDE_CONFIG_DIR unset: this Neovim
	-- or the tmux server may have another one
	local unset = not env.CLAUDE_CONFIG_DIR and { "CLAUDE_CONFIG_DIR" } or nil
	local plain_command = unset and ("env -u CLAUDE_CONFIG_DIR " .. command) or command
	if not (shared_window() and tmux.available()) then
		return plain_command, env
	end
	if opts.term_id or tmux.start(term_id, command, opts.cwd or vim.fn.getcwd(), env, opts.launch, unset) then
		return tmux.attach_command(term_id), nil
	end
	return plain_command, env
end

--- Open a new Claude connected to Neovim's IDE server, or (term_id) show a Claude still running in tmux
---@param layout "vertical"|"horizontal"
--- here (and always in `vc`): in the current window, or the Claude window when in the info sidebar; else a split
---@param opts? { args?: string, launch?: string, cwd?: string, focus?: boolean, session_id?: string, here?: boolean, term_id?: string, config_dir?: string }
function M.open(layout, opts)
	opts = opts or {}
	local term_id = opts.term_id
	if not term_id then
		counter = counter + 1
		term_id = ("%d-%d"):format(vim.fn.getpid(), counter)
	end
	local previous_win = vim.api.nvim_get_current_win()

	vim.api.nvim_set_current_win(M.claude_window())
	if shared_window() or opts.here then
		vim.cmd.enew()
	else
		vim.cmd(layout == "vertical" and "vertical rightbelow new" or "horizontal rightbelow new")
	end
	local buf = vim.api.nvim_get_current_buf()
	local cmd, env = claude_command(term_id, opts, ide_env(term_id, opts.config_dir))
	vim.fn.jobstart(cmd, {
		term = true,
		cwd = opts.cwd,
		env = env,
		on_exit = function()
			vim.schedule(function()
				close_exited(buf)
			end)
		end,
	})

	terms[term_id] = {
		buf = buf,
		layout = layout,
		session_id = opts.session_id,
		launch = opts.launch,
		cwd = opts.cwd,
		config_dir = opts.config_dir,
	}
	vim.api.nvim_create_autocmd("BufWipeout", {
		buffer = buf,
		once = true,
		callback = function()
			terms[term_id] = nil
		end,
	})
	setup_buffer(buf)

	if opts.focus == false then
		vim.api.nvim_set_current_win(previous_win)
	else
		vim.cmd.startinsert()
	end
end

--- Toggle the shell of the current Claude in a split to its right, in its folder, starting it the first time.
--- It runs in tmux: closing its window keeps it, and it ends when its Claude does (lua/claude/tmux.lua).
function M.shell()
	local current = vim.api.nvim_get_current_buf()
	local shown = vim.api.nvim_win_get_buf(M.claude_window())
	local claude
	for _, term in ipairs(M.live()) do
		if shells[term.term_id] == current or (term.buf == shown and not claude) then
			claude = term
		end
	end
	local running = claude and tmux.sessions()[claude.term_id]
	if not running then
		vim.notify("No Claude running in tmux here to open a shell for", vim.log.levels.WARN)
		return
	end
	local buf = shells[claude.term_id]
	local win = buf and vim.fn.bufwinid(buf) or -1
	-- Shown: the key hides it (it keeps running) and goes back to its Claude
	if win ~= -1 then
		vim.api.nvim_win_close(win, false)
		M.show(claude.buf)
		return
	end
	-- One shell split: after switching Claudes it shows the new one's shell
	local shell_win = vim.iter(vim.api.nvim_tabpage_list_wins(0)):find(function(w)
		return vim.w[w].claude_shell
	end)
	if shell_win then
		vim.api.nvim_set_current_win(shell_win)
	else
		local claude_win = vim.fn.bufwinid(claude.buf)
		vim.api.nvim_set_current_win(claude_win ~= -1 and claude_win or M.claude_window())
		vim.cmd("rightbelow vsplit")
		vim.w.claude_shell = true
	end
	if buf then
		vim.api.nvim_win_set_buf(0, buf)
		vim.cmd.startinsert()
		return
	end
	vim.cmd.enew()
	buf = vim.api.nvim_get_current_buf()
	local term_id = claude.term_id
	shells[term_id] = buf
	vim.fn.jobstart(tmux.claude_shell_command(term_id, running.cwd), {
		term = true,
		on_exit = function()
			vim.schedule(function()
				-- Its window goes too (deleting the buffer would leave the current one showing an empty buffer);
				-- the last window of the tab can't close
				for _, shell_win in ipairs(vim.fn.win_findbuf(buf)) do
					pcall(vim.api.nvim_win_close, shell_win, true)
				end
				if vim.api.nvim_buf_is_valid(buf) then
					vim.api.nvim_buf_delete(buf, { force = true })
				end
			end)
		end,
	})
	vim.api.nvim_create_autocmd("BufWipeout", {
		buffer = buf,
		once = true,
		callback = function()
			shells[term_id] = nil
		end,
	})
	setup_buffer(buf)
	vim.cmd.startinsert()
end

--- Start a new Claude, first asking which profile (config dir) when there is more than one
---@param layout "vertical"|"horizontal"
---@param opts? { args?: string, launch?: string, cwd?: string, here?: boolean, focus?: boolean }
function M.new(layout, opts)
	profiles.choose(function(config_dir)
		M.open(layout, vim.tbl_extend("force", opts or {}, { config_dir = config_dir }))
	end)
end

local function main_terminal_buf()
	if not package.loaded["claudecode"] then
		return nil
	end
	local ok, buf = pcall(require("claudecode.terminal").get_active_terminal_bufnr)
	return ok and buf or nil
end

--- Live Claude terminals of this Neovim, with their session ids when known
function M.live()
	local all_sessions = sessions.all()
	local live = {}
	local function add(term_id, term)
		if term.buf and vim.api.nvim_buf_is_valid(term.buf) then
			local session = sessions.by_term(all_sessions, term_id)
			table.insert(live, {
				term_id = term_id,
				buf = term.buf,
				layout = term.layout,
				session_id = session and session.session_id or term.session_id,
				launch = term.launch,
				cwd = term.cwd,
				-- Resume finds a session only in the config dir it was created in
				config_dir = session and session.config_dir or term.config_dir,
			})
		end
	end

	add(M.MAIN_TERM_ID, { buf = main_terminal_buf(), layout = "main", session_id = main_resumed_session_id })
	for term_id, term in pairs(terms) do
		add(term_id, term)
	end
	-- Opening order (buffer numbers grow), so a restore puts them back left to right
	table.sort(live, function(a, b)
		return a.buf < b.buf
	end)
	return live
end

--- What a restore needs, for every live terminal
function M.snapshot()
	return vim.tbl_map(function(term)
		return {
			layout = term.layout,
			session_id = term.session_id,
			launch = term.launch,
			cwd = term.cwd,
			term_id = term.term_id,
			config_dir = term.config_dir,
		}
	end, M.live())
end

--- Show a Claude still running in tmux (focus it when this Neovim already shows it)
---@param saved { term_id: string, session_id?: string, launch?: string, cwd?: string }
---@param opts? { focus?: boolean }
function M.attach(saved, opts)
	local term = terms[saved.term_id]
	if term and vim.api.nvim_buf_is_valid(term.buf) then
		if not (opts and opts.focus == false) then
			M.show(term.buf)
		end
		return
	end
	M.open("vertical", {
		term_id = saved.term_id,
		launch = saved.launch,
		cwd = saved.cwd,
		session_id = saved.session_id,
		focus = opts and opts.focus,
	})
end

--- Reopen a saved terminal: attach to it if it still runs in tmux, else resume its conversation
--- with the arguments it was launched with
---@param saved { layout?: string, session_id?: string, launch?: string, cwd?: string, term_id?: string, config_dir?: string }
function M.restore(saved)
	if saved.term_id and shared_window() and tmux.sessions()[saved.term_id] then
		M.attach(saved, { focus = false })
		return
	end
	local resume = saved.session_id and ("--resume " .. saved.session_id) or "--continue"
	local args = resume .. (saved.launch and (" " .. saved.launch) or "")
	if saved.layout == "main" then
		main_resumed_session_id = saved.session_id
		require("lazy").load({ plugins = { "claudecode.nvim" } })
		require("claudecode.terminal").toggle_open_no_focus({}, args)
	else
		M.open(saved.layout or "vertical", {
			args = args,
			launch = saved.launch,
			cwd = saved.cwd,
			session_id = saved.session_id,
			config_dir = saved.config_dir,
			focus = false,
		})
	end
end

return M
