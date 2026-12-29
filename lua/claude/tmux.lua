-- `vc` Claudes run in hidden tmux sessions, so they keep running after their Neovim closes and any `vc` can attach.
-- Without tmux, Claudes run as plain terminals (see lua/claude/terminals.lua).
local M = {}

local SOCKET = "claude-nvim"
local CONFIG = vim.fn.stdpath("config") .. "/scripts/claude-tmux.conf"

function M.available()
	return vim.fn.executable("tmux") == 1
end

local function tmux(args)
	return vim.list_extend({ "tmux", "-L", SOCKET, "-f", CONFIG }, args)
end

--- A running server never reads the config again, so one started before the config got its session-closed hook
--- would keep the shells of ended Claudes: load it now
function M.load_hooks()
	local shown = vim.system(tmux({ "show-hooks", "-g", "session-closed" }), { text = true }):wait()
	if shown.code == 0 and not shown.stdout:find("kill-session", 1, true) then
		vim.system(tmux({ "source-file", CONFIG })):wait()
	end
end

-- The session is named after the terminal id the Claude reports in its hooks (NVIM_CLAUDE_TERM)
local function session_name(term_id)
	return "claude-" .. term_id
end

--- Start a Claude command in a detached session; true when it is running.
--- Its launch arguments are kept on the session, so another `vc` attaching to it can restore it the same way.
--- Panes Claude opens later (agent-team teammates) get the session's env on top of the server's, which
--- holds whatever the shell that started the server had: `env` is set on the session, and `unset`
--- names are removed from the first process and from every later pane.
---@param env table<string, string>
---@param unset? string[]
function M.start(term_id, command, cwd, env, launch, unset)
	local name = session_name(term_id)
	local args = { "new-session", "-d", "-s", name, "-c", cwd }
	for key, value in pairs(env) do
		vim.list_extend(args, { "-e", key .. "=" .. value })
	end
	for _, key in ipairs(unset or {}) do
		command = "env -u " .. key .. " " .. command
	end
	vim.list_extend(args, { command, ";", "set-option", "-t", name, "@launch", launch or "" })
	for _, key in ipairs(unset or {}) do
		vim.list_extend(args, { ";", "set-environment", "-t", name, "-r", key })
	end
	return vim.system(tmux(args)):wait().code == 0
end

--- End a session, only while it is still the one created at `created`: another `vc` may have replaced it meanwhile
function M.kill(term_id, created)
	local target = "=" .. session_name(term_id)
	local same = ("#{==:#{session_created},%d}"):format(created)
	vim.system(tmux({ "if-shell", "-F", "-t", target .. ":", same, "kill-session -t " .. target })):wait()
end

--- Command for a terminal showing the session (a tmux client: closing it only detaches)
function M.attach_command(term_id)
	return tmux({ "attach-session", "-t", "=" .. session_name(term_id) })
end

--- Command for a shell kept per directory: attaches to it, starting it the first time
function M.shell_command(cwd)
	-- tmux session names cannot hold "." or ":", so the directory is hashed
	local name = "shell-" .. vim.fn.sha256(cwd):sub(1, 12)
	return tmux({ "new-session", "-A", "-s", name, "-c", cwd })
end

--- Command for a terminal showing the shell kept next to a Claude (<C-\>t), started in cwd the first time.
--- Closing the terminal only detaches; a session-closed hook (scripts/claude-tmux.conf) ends it with its Claude.
function M.claude_shell_command(term_id, cwd)
	return tmux({ "new-session", "-A", "-s", "term-" .. session_name(term_id), "-c", cwd })
end

--- Running Claude sessions: term_id -> { clients = attached Neovims, created = epoch seconds, cwd, launch? }
function M.sessions()
	if not M.available() then
		return {}
	end
	local format = "#{session_name}\t#{session_attached}\t#{session_created}\t#{session_path}\t#{@launch}"
	local result = vim.system(tmux({ "list-sessions", "-F", format }), { text = true }):wait()
	local sessions = {}
	for line in (result.stdout or ""):gmatch("[^\n]+") do
		local name, clients, created, cwd, launch = unpack(vim.split(line, "\t", { plain = true }))
		local term_id = name:match("^claude%-(.+)$")
		if term_id then
			sessions[term_id] = {
				clients = tonumber(clients) or 0,
				created = tonumber(created) or 0,
				cwd = cwd,
				launch = launch ~= "" and launch or nil,
			}
		end
	end
	return sessions
end

return M
