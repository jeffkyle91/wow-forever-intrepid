-- The awards a client saw in other loot masters' sessions (IntrepidManager/core/Seen.lua) and how the loot history (core/History.lua)
-- shows them. Invented names, items and places only. See AGENTS.md.

local AT = 1796850300 -- 2026-12-09 21:05 UTC, a Wednesday evening
local MASTER = "Bram Tollet"

-- The item as an offer carries it (an item string; a whole link is read too).
local function link(id) return "item:" .. id .. "::::::::70:::::" end

local function make()
  local ns = load_core({}, "Names", "Council", "History", "Seen")
  local scene = { ns = ns, db = {}, at = AT }
  scene.seen = ns.Seen.new(scene.db, {
    now = function() return scene.at end, dateOf = function(at) return os.date("!%Y-%m-%d", at) end,
    place = function() return scene.place end,
  })
  return scene
end

local function offer(id, name, master) return { item = link(id), name = name, master = master or MASTER } end

test("an award heard is kept with the item its offer named, the winner, when, where and the loot master; heard again it changes nothing", function()
  local scene = make()
  scene.place = "Molten Test Core"
  is_true(scene.seen.heard("ab121", 2, "Mirelle Dunmore", offer(101, "Cloak of Fixtures")))
  deep_eq(scene.seen.log(), { {
    id = "seen-1796850300-ab121-2", at = AT, date = "2026-12-09", itemId = 101, item = "Cloak of Fixtures", to = "Mirelle Dunmore",
    place = "Molten Test Core", seen = true, master = MASTER, sid = "ab121", n = 2,
  } })
  eq(scene.db.seen.schema, 1)
  scene.at = AT + 30
  eq(scene.seen.heard("ab121", 2, "Mirelle Dunmore", offer(101, "Cloak of Fixtures")), false)
  eq(scene.seen.heard("ab121", 2, "mirelle dunmore-Testrealm", offer(101, "Cloak of Fixtures")), false) -- (the same raider)
  eq(#scene.seen.log(), 1)
end)

test("the same item to someone else takes the first award back and keeps a new one; a take-back marks it; one of nothing is no change", function()
  local scene = make()
  scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak of Fixtures"))
  scene.at = AT + 60
  is_true(scene.seen.heard("ab121", 1, "Jorren Ashvale", offer(101, "Cloak of Fixtures")))
  local log = scene.seen.log()
  eq(#log, 2)
  eq(log[1].status, "removed")
  eq(log[2].to, "Jorren Ashvale")
  eq(log[2].status, nil)
  is_true(scene.seen.heard("ab121", 1, "", offer(101, "Cloak of Fixtures")))
  eq(log[2].status, "removed")
  eq(scene.seen.heard("ab121", 1, nil, offer(101, "Cloak of Fixtures")), false)
  eq(scene.seen.heard("ab121", 3, "", offer(103, "Helm of Samples")), false)
  -- awarded again after the take-back: a new award
  is_true(scene.seen.heard("ab121", 1, "Jorren Ashvale", offer(101, "Cloak of Fixtures")))
  eq(#scene.seen.log(), 3)
end)

test("an award of an item this client was never offered, or with no session, item number or loot master, is not kept", function()
  local scene = make()
  eq(scene.seen.heard("ab121", 1, "Mirelle Dunmore", { master = MASTER }), false)
  eq(scene.seen.heard(nil, 1, "Mirelle Dunmore", offer(101, "Cloak")), false)
  eq(scene.seen.heard("ab121", nil, "Mirelle Dunmore", offer(101, "Cloak")), false)
  eq(scene.seen.heard("ab121", 1, "Mirelle Dunmore", { item = link(101) }), false)
  eq(scene.seen.heard("ab121", 1, "Mirelle Dunmore", nil), false)
  eq(#scene.seen.log(), 0)
end)

test("the same session id and item from another loot master, or more than 12 hours later, is another award", function()
  local scene = make()
  scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak of Fixtures"))
  is_true(scene.seen.heard("ab121", 1, "Jorren Ashvale", offer(101, "Cloak of Fixtures", "Ness Coyle")))
  scene.at = AT + 13 * 3600
  is_true(scene.seen.heard("ab121", 1, "Jorren Ashvale", offer(205, "Ring of Stand-ins")))
  local log = scene.seen.log()
  eq(#log, 3)
  for _, record in ipairs(log) do eq(record.status, nil) end -- none took another back
end)

test("Disenchant and Guild bank are kept as their labels; long texts are cut", function()
  local scene = make()
  scene.seen.heard("ab121", 1, "disenchant", offer(101, "Cloak"))
  scene.seen.heard("ab121", 2, "Guild Bank", offer(102, "Ring"))
  scene.seen.heard("ab121", 3, string.rep("x", 200), offer(103, string.rep("y", 200)))
  local log = scene.seen.log()
  deep_eq({ log[1].pseudo, log[1].to, log[2].pseudo, log[2].to }, { "disenchant", "Disenchant", "guild-bank", "Guild bank" })
  eq(#log[3].to, 121)
  eq(#log[3].item, 120)
  eq(log[3].place, nil) -- outside a dungeon or raid
  scene.seen.heard("ab121", 4, "Mirelle Dunmore", { item = "|cffa335ee|Hitem:104::::::::70:::::|h[Belt]|h|r", name = "Belt", master = MASTER })
  eq(log[4].itemId, 104)
end)

test("the log keeps at most Seen.MAX_LOG awards, the oldest drop off; a log that does not read is started again", function()
  local scene = make()
  local keep = scene.ns.Seen.MAX_LOG
  scene.ns.Seen.MAX_LOG = 3
  for n = 1, 5 do scene.seen.heard("ab121", n, "Mirelle Dunmore", offer(100 + n, "Thing " .. n)) end
  scene.ns.Seen.MAX_LOG = keep
  local log = scene.seen.log()
  eq(#log, 3)
  eq(log[1].n, 3)
  scene.db.seen = "not a table"
  eq(#scene.seen.log(), 0)
  is_true(scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak")))
  eq(#scene.db.seen.log, 1)
end)

test("the loot history merges both logs: seen rows carry seen and the loot master, and a raider's history is the seen log alone", function()
  local scene = make()
  scene.place = "Molten Test Core"
  scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak of Fixtures"))
  local own = { { id = "s-tpt2u0-q4tz-1", rev = 1, at = AT - 600, date = "2026-12-09", itemId = 301, item = "Helm of Samples",
    to = "Jorren Ashvale", decision = "council", delivery = { state = "assigned" }, place = "Molten Test Core" } }
  local History = scene.ns.History
  local merged = History.merge(own, scene.seen.log())
  eq(#merged, 2)
  eq(#own, 1) -- (merge copies)
  local history = History.build(merged, function(at) return os.date("!*t", at) end)
  eq(#history.rows, 2)
  eq(#history.raids, 1) -- one raid: the loot master's award and the one seen, ten minutes apart
  eq(history.rows[1].seen, true)
  eq(history.rows[1].master, MASTER)
  eq(history.rows[1].state, "Awarded")
  eq(history.rows[2].seen, nil)
  eq(history.rows[2].master, nil)
  local raider = History.build(History.merge(nil, scene.seen.log()), function(at) return os.date("!*t", at) end)
  eq(#raider.rows, 1)
  eq(#History.search(raider, "cloak mirelle", nil), 1)
end)

test("the loot master's Delete this session and Rename reach the awards seen too: deleted, or named (60 characters at most)", function()
  local scene = make()
  scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak of Fixtures"))
  scene.at = AT + 60
  scene.seen.heard("ab121", 2, "Bram Tollet", offer(102, "Ring of Stand-ins"))
  local first, second = scene.seen.log()[1], scene.seen.log()[2]
  eq(scene.seen.rename({ first.id, "seen-not-there" }, "  Alt run  "), 1)
  eq(first.label, "Alt run")
  eq(scene.seen.rename({ first.id }, "Alt run"), 0)
  eq(scene.seen.rename({ second.id }, string.rep("x", 70)), 1)
  eq(second.label, string.rep("x", 60))
  eq(scene.seen.rename({ first.id }, " "), 1)
  eq(first.label, nil)
  eq(scene.seen.delete({ first.id, 42 }), 1)
  deep_eq({ #scene.seen.log(), scene.seen.log()[1].item }, { 1, "Ring of Stand-ins" })
  eq(scene.seen.delete(nil), 0)
end)

test("a rename cleans the name as the loot master's own awards get it, so a raid of both stays one raid", function()
  local scene = make()
  scene.seen.heard("ab121", 1, "Mirelle Dunmore", offer(101, "Cloak of Fixtures"))
  local record = scene.seen.log()[1]
  scene.seen.rename({ record.id }, " Naxx \194\183 alts || 2 ")
  eq(record.label, "Naxx - alts | 2")
end)
