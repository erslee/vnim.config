-- Start a new Claude in any folder: a fuzzy picker of recent Claude folders, then every folder under ~
local sessions = require("claude.sessions")
local terminals = require("claude.terminals")

local M = {}

-- Far above any fuzzy match score, so a recent folder that matches at all ranks above every other folder
local RECENT_BONUS = 1000
local EXCLUDED = { "node_modules", ".git", "Library" }

--- Folders of the recorded Claude sessions that still exist, most recently active first
---@return string[]
function M.recent()
	local recorded = vim.tbl_filter(function(session)
		return session.cwd ~= nil
	end, sessions.all())
	table.sort(recorded, function(a, b)
		return a.updated > b.updated
	end)
	local folders, seen = {}, {}
	for _, session in ipairs(recorded) do
		if not seen[session.cwd] and vim.fn.isdirectory(session.cwd) == 1 then
			seen[session.cwd] = true
			table.insert(folders, session.cwd)
		end
	end
	return folders
end

--- The command listing every folder under root, one absolute path per line (fd adds a trailing slash)
---@param root string an absolute path: both tools print each folder as root followed by its relative path
---@param tool? "fd"|"find" default: fd when installed
---@return string cmd, string[] args
function M.command(root, tool)
	tool = tool or (vim.fn.executable("fd") == 1 and "fd" or "find")
	if tool == "fd" then
		-- fd already skips hidden and gitignored folders. No --absolute-path: it resolves symlinks (/var is
		-- /private/var), and the paths must match the session folders to list each folder once
		local args = { "--type", "d", "--color", "never" }
		for _, name in ipairs(EXCLUDED) do
			vim.list_extend(args, { "--exclude", name })
		end
		return "fd", vim.list_extend(args, { ".", root })
	end
	-- -mindepth 1: root itself is never pruned, even when it is hidden
	local args = { root, "-mindepth", "1", "(", "-name", ".*" }
	for _, name in ipairs(EXCLUDED) do
		vim.list_extend(args, { "-o", "-name", name })
	end
	return "find", vim.list_extend(args, { ")", "-prune", "-o", "-type", "d", "-print" })
end

--- The folder Enter starts a Claude in: a typed path to an existing folder, else the highlighted folder
---@param item? { file: string }
---@param text? string what was typed
---@return string|nil folder, string? error
function M.resolve(item, text)
	text = vim.trim(text or "")
	-- Not vim.fn.expand: it runs backtick shell commands and globs. normalize expands only ~ and $VARS
	local typed = text:find("^[/~]") and vim.fs.normalize(text) or nil
	if typed and vim.fn.isdirectory(typed) == 1 then
		return typed
	end
	if item and item.file then
		return item.file
	end
	if typed then
		return nil, "No such folder: " .. typed
	end
	return nil, "No folder picked"
end

-- Runs in the picker's async finder, where vim.fn is off limits: plain string work only
local function tilde(path, home)
	return path:find(home .. "/", 1, true) == 1 and ("~" .. path:sub(#home + 1)) or path
end

local function finder(opts, ctx)
	local home = vim.fn.expand("~")
	local recent = M.recent()
	local seen = {}
	local cmd, args = M.command(home)
	local all = require("snacks.picker.source.proc").proc(
		ctx:opts({
			cmd = cmd,
			args = args,
			-- Folders it may not read make fd and find exit non-zero, though the listing is fine
			notify = false,
			transform = function(item)
				local path = item.text:gsub("/$", "")
				if seen[path] then
					return false
				end
				item.file, item.text, item.dir = path, tilde(path, home), true
			end,
		}),
		ctx
	)
	return function(cb)
		for _, path in ipairs(recent) do
			seen[path] = true
			cb({ file = path, text = tilde(path, home), dir = true, score_add = RECENT_BONUS })
		end
		all(cb)
	end
end

-- snacks' "file" format shortens a path to the cwd or its git root (⋮repo/…): show every folder from ~ instead
local function format(item, picker)
	return {
		{ picker.opts.icons.files.dir, "SnacksPickerDirectory", virtual = true },
		{ item.text, "SnacksPickerDirectory" },
	}
end

--- Pick a folder (or type its path) and start a new Claude there, asking for the profile when there is more than one
function M.new_claude()
	Snacks.picker.pick({
		title = "Start Claude in",
		finder = finder,
		format = format,
		win = { preview = { minimal = true } },
		confirm = function(picker, item)
			-- The typed path wins only right after typing (the highlight on the first entry): typing ~/dev to filter
			-- and then arrowing to ~/dev/x must start in ~/dev/x. Typing again puts the highlight back on the first entry
			local typed = picker.list.cursor <= 1 and picker.input:get() or nil
			local folder, err = M.resolve(item, typed)
			picker:close()
			if not folder then
				vim.notify(err, vim.log.levels.ERROR)
				return
			end
			-- Like snacks' own vim.ui.select: the picker windows close on the next tick, and the profile chooser
			-- may be another picker
			vim.schedule(function()
				terminals.new("vertical", { cwd = folder })
			end)
		end,
	})
end

return M
