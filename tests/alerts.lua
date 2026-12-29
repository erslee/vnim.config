-- Critical path: a toast for each thing that starts to need the user, once. Run: nvim -l tests/alerts.lua
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local alerts = require("claude.alerts")

local function item(key, priority)
	return { key = key, priority = priority or "normal" }
end

local function claude(id, state)
	return { session_id = id, term = "t-" .. id, state = state or "waiting" }
end

local LIVE = { ["t-a"] = {} }
local cases = {
	{ "first read of the list", "new_items", { nil, { item("a") } }, {} },
	{ "new item", "new_items", { { a = "normal" }, { item("a"), item("b") } }, { "b" } },
	{ "good-to-know item", "new_items", { {}, { item("a", "fyi") } }, {} },
	{ "item that became urgent", "new_items", { { a = "normal" }, { item("a", "urgent") } }, { "a" } },
	{ "item that stays urgent", "new_items", { { a = "urgent" }, { item("a", "urgent") } }, {} },
	{ "Claude that starts to wait", "new_waiting", { {}, { claude("a"), claude("b", "idle") }, {} }, { "a" } },
	{ "Claude that still waits", "new_waiting", { { a = true }, { claude("a") }, {} }, {} },
	{ "first read, one running and one cut off", "new_waiting", { nil, { claude("a"), claude("b") }, LIVE }, { "a" } },
}

local failed = 0
local function check(name, got, want)
	if not vim.deep_equal(got, want) then
		failed = failed + 1
		print(("FAILED %s: got %s, want %s"):format(name, vim.inspect(got), vim.inspect(want)))
	end
end

for _, case in ipairs(cases) do
	-- Arrange
	local name, fn, args, want = unpack(case)
	-- Act
	local new = alerts[fn](args[1], args[2], args[3])
	-- Assert
	check(name, vim.tbl_map(function(entry)
		return entry.key or entry.session_id
	end, new), want)
end

-- Arrange: an item is done, then comes back
local _, known = alerts.new_items({ a = "normal" }, {})
-- Act
local back = alerts.new_items(known, { item("a") })
-- Assert
check("item that comes back", #back, 1)

print(("%d cases, %d failed"):format(#cases + 1, failed))
os.exit(failed == 0 and 0 or 1)
