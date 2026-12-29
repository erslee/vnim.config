-- Brings the Claudes of a saved list back: attaches to the ones still running in tmux and resumes the ones that were
-- cut off (reboot, crash). One that ended, was stopped, is open elsewhere or whose loop already runs stays closed.
local sessions = require("claude.sessions")
local terminals = require("claude.terminals")
local tmux = require("claude.tmux")

local M = {}

local DAY = 24 * 3600
-- `vc` resumes a cut-off Claude only when it was active this recently (a weekend): older ones were likely replaced
local MAX_AGE_SEC = 3 * DAY
-- claude-ctl notes the time before it types /exit, which the conversation still records
local STOP_SLACK_SEC = 60

-- claude options without a value; the others take the next word, and the variadic ones all words up to the next option
local FLAGS = {}
for flag in
	([[--allow-dangerously-skip-permissions --ax-screen-reader --bare --brief --chrome --continue -c
	--dangerously-skip-permissions --disable-slash-commands --fork-session --ide --no-chrome --restricted --safe-mode
	--strict-mcp-config --verbose]]):gmatch("%S+")
do
	FLAGS[flag] = true
end
local VARIADIC = {}
for option in
	("--add-dir --allowedTools --allowed-tools --betas --disallowedTools --disallowed-tools --file --mcp-config --tools"):gmatch(
		"%S+"
	)
do
	VARIADIC[option] = true
end
-- Which conversation to open: the restore decides that
local CONVERSATION =
	{ ["--resume"] = true, ["-r"] = true, ["--continue"] = true, ["-c"] = true, ["--session-id"] = true, ["--fork-session"] = true }

-- The words of a shell command line, quotes kept
local function shell_words(line)
	local words, word, quote, i = {}, "", nil, 1
	while i <= #line do
		local char = line:sub(i, i)
		if char == "\\" and quote ~= "'" then
			word, i = word .. line:sub(i, i + 1), i + 1
		elseif quote then
			word, quote = word .. char, char ~= quote and quote or nil
		elseif char:find("%s") then
			if word ~= "" then
				table.insert(words, word)
			end
			word = ""
		else
			word, quote = word .. char, char:find("['\"]") and char or nil
		end
		i = i + 1
	end
	if word ~= "" then
		table.insert(words, word)
	end
	return words
end

--- Launch arguments without the start prompt and without the conversation to open: a resume must not repeat a task
--- or arm a second loop (Claude Code brings the conversation's own loops back)
---@param launch? string
---@return string?
function M.options_only(launch)
	local words, kept, i = shell_words(launch or ""), {}, 1
	while i <= #words and words[i] ~= "--" do
		local option = words[i]
		local values = 0
		if option:sub(1, 1) == "-" and not FLAGS[option] and not option:find("=", 1, true) then
			while words[i + values + 1] and words[i + values + 1]:sub(1, 1) ~= "-" and (values == 0 or VARIADIC[option]) do
				values = values + 1
			end
		end
		if option:sub(1, 1) == "-" and not CONVERSATION[option:match("^[^=]+")] then
			vim.list_extend(kept, words, i, i + values)
		end
		i = i + values + 1
	end
	return #kept > 0 and table.concat(kept, " ") or nil
end

-- A slash command does the same work from any folder; other text depends on where it runs
local function same_loop(a, a_cwd, b, b_cwd)
	return a.prompt ~= nil and a.prompt == b.prompt and (vim.startswith(a.prompt, "/") or a_cwd == b_cwd)
end

--- What to do with a saved Claude
---@param entry { term_id?: string, session_id?: string, cwd?: string }
---@param facts { open: table<string, table>, running: table, ended: boolean, stopped?: integer, active?: integer, loops: table[], max_age?: integer, now: integer }
---   open: term id -> session, of the Claudes that run (`resumed`: by this restore); the rest is about this entry
---@return "attach"|"resume"|"skip" action, string? detail the term id to attach to, or why it is skipped
function M.decide(entry, facts)
	if entry.term_id and facts.running[entry.term_id] then
		return "attach", entry.term_id
	end
	if not entry.session_id then
		return "resume"
	end
	for term_id, session in pairs(facts.open) do
		if session.session_id == entry.session_id then
			if session.resumed then
				return "skip", "it is saved twice"
			end
			return "attach", term_id
		end
	end
	if facts.ended then
		return "skip", "it had ended"
	elseif not facts.active then
		return "skip", "its conversation is gone"
	elseif facts.stopped and facts.active <= facts.stopped + STOP_SLACK_SEC then
		return "skip", "it was stopped"
	elseif facts.max_age and facts.now - facts.active > facts.max_age then
		return "skip", ("last active %d days ago"):format((facts.now - facts.active) / DAY)
	end
	for _, loop in ipairs(facts.loops) do
		for _, session in pairs(facts.open) do
			for _, other in ipairs(session.loops) do
				if same_loop(loop, entry.cwd, other, session.cwd) then
					return "skip", ("its loop already runs in %s"):format(session.name or "another Claude")
				end
			end
		end
	end
	return "resume"
end

-- When the conversation was last written to, or nil when it does not exist
local function last_active(entry)
	local dir = entry.config_dir or vim.env.CLAUDE_CONFIG_DIR or vim.fn.expand("~/.claude")
	local path = vim.fn.glob(dir .. "/projects/*/" .. entry.session_id .. ".jsonl", false, true)[1]
	local stat = path and vim.uv.fs_stat(path)
	return stat and stat.mtime.sec
end

-- Session id -> when claude-ctl stopped it
local function stopped_times()
	local path = vim.fs.dirname(sessions.dir) .. "/claude-ctl/stopped.json"
	local ok, list = pcall(function()
		return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
	end)
	local times = {}
	for _, entry in ipairs(ok and list or {}) do
		times[entry.sid] = entry.stopped
	end
	return times
end

--- Restore a saved list, telling the user which ones stay closed and why
---@param entries table[] terminals.snapshot()
function M.all(entries)
	local in_vc = vim.g.claude_mode == 1
	local running, stopped, open, skipped = tmux.sessions(), stopped_times(), {}, {}
	for _, session in ipairs(sessions.all()) do
		if session.term and running[session.term] and not open[session.term] then
			open[session.term] = session
		end
	end
	for _, entry in ipairs(entries) do
		local id = entry.session_id
		local loops = id and sessions.loops(id) or {}
		local cwd = entry.cwd or vim.fn.getcwd()
		local action, detail = M.decide(vim.tbl_extend("force", entry, { cwd = cwd }), {
			open = open,
			running = running,
			ended = id ~= nil and sessions.ended(id),
			stopped = stopped[id],
			active = id and last_active(entry),
			loops = loops,
			max_age = in_vc and MAX_AGE_SEC or nil,
			now = os.time(),
		})
		if action == "attach" and in_vc then
			terminals.attach(vim.tbl_extend("force", entry, { term_id = detail }), { focus = false })
		elseif action == "resume" then
			local saved = vim.deepcopy(entry)
			saved.launch = M.options_only(entry.launch)
			terminals.resume(saved)
			-- It reports only once it is up: the next entries must already count it as open
			open["resumed-" .. #vim.tbl_keys(open)] =
				{ session_id = id, name = sessions.name(id), cwd = cwd, loops = loops, resumed = true }
		else
			local why = action == "attach" and "it already runs in tmux" or detail
			table.insert(skipped, ("- %s: %s"):format(sessions.name(id) or "a Claude", why))
		end
	end
	if #skipped > 0 then
		vim.notify(table.concat(skipped, "\n"), vim.log.levels.INFO, { title = "Claudes left closed", timeout = 10000 })
	end
end

return M
