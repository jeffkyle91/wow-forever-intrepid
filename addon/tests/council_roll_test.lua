-- Decided by Roll (IntrepidManager/game/CouncilSession.lua with core/Council.lua's rolls, the loot owner's decisions of 2026-11-17): three
-- stand-in games exchange the messages through the fake server (tests/support/fake_chat.lua). The loot master's rolls come from a list
-- given here, so every test knows them. Invented names, guild and items only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local GUILD = "Test Guild"
local MASTER, OFFICER, RAIDER = "Jorren Ashvale", "Bram Tollet", "Mirelle Dunmore"
local RANK_NAMES = { "Guild Master", "Officer", "Officer Alt", "Member", "Initiate" }

local function link(id, name) return "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end

-- random(low, high) for the loot master: the numbers of `picks` in turn (each the place in what is left of 1 to 100, so the first
-- roll of an item is the number itself), then 1.
local function picker(picks)
  local at = 0
  return function(low, high)
    at = at + 1
    local value = picks[at] or 1
    return math.max(low, math.min(high, value))
  end
end

local function client(world, name, guild, options)
  local game = UI.new()
  local joined = world.join(game, name)
  joined.guild = guild
  game.env.C_Item = {
    GetItemInfo = function(item)
      local id = tonumber(string.match(item, "item:(%d+)"))
      return "Thing " .. id, link(id, "Thing " .. id)
    end,
  }
  local ns = {}
  load_core(ns, "Names", "Council", "Votes", "Version", "History", "Seen")
  game.load("IntrepidManager/net/CouncilWire.lua", ns)
  game.load("IntrepidManager/net/Outbox.lua", ns)
  game.load("IntrepidManager/game/Bags.lua", ns)
  game.load("IntrepidManager/game/Trade.lua", ns)
  game.load("IntrepidManager/game/CouncilSession.lua", ns)
  local mine = { game = game, joined = joined, db = {}, said = {}, ns = ns }
  mine.seen = ns.Seen.new(mine.db, {
    now = function() return math.floor(game.clock) end, dateOf = function(at) return os.date("!%Y-%m-%d", at) end,
  })
  if options.exchange then
    load_core(ns, "Crc32", "Json", "Envelope", "Ids", "Check", "Night", "Awards")
    game.load("IntrepidManager/game/Exchange.lua", ns)
    mine.exchange = ns.Game.Exchange.new({ db = mine.db, version = "0.0.38", now = function() return 1796867000 + math.floor(game.clock) end,
      dateOf = function() return "2026-12-09" end, random = function() return 7 end })
  end
  mine.council = ns.Game.CouncilSession.new({
    out = function(text) mine.said[#mine.said + 1] = text end, db = mine.db, version = "0.0.38", sid = name == MASTER and "ml" or "rd",
    seen = mine.seen, exchange = mine.exchange, random = options.random,
  })
  mine.council.listen()
  return mine
end

-- The loot master (with the rolls `picks`), an officer's alt and an initiate in one group.
local function trio(picks, options)
  options = options or {}
  local world = FakeChat.new()
  world.rankNames = RANK_NAMES
  local scene = { world = world }
  scene.master = client(world, MASTER, { name = GUILD, rank = "Officer", index = 1 },
    { random = picker(picks or {}), exchange = options.exchange })
  scene.officer = client(world, OFFICER, { name = GUILD, rank = "Officer Alt", index = 2 }, {})
  scene.raider = client(world, RAIDER, { name = GUILD, rank = "Initiate", index = 4 }, {})
  return scene
end

-- (`seconds` may carry more words of /im session start: "10 custom Roll night" answers what the awards are filed under)
local function start(scene, seconds, ...)
  local text = ""
  for _, id in ipairs({ ... }) do text = text .. link(id, "Thing " .. id) .. " " end
  scene.master.council.command("add " .. text)
  scene.master.council.command("start " .. tostring(seconds))
  scene.world.advance(1)
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

-- A list of rows as "name answer roll*" (* the top roll), in their order.
local function rolls(rows)
  local list = {}
  for i, row in ipairs(rows) do
    list[i] = tostring(row.who) .. " " .. tostring(row.code) .. " " .. tostring(row.roll) .. (row.topRoll and "*" or "")
  end
  return list
end

-- Everyone answers, one after the other: the officer and the raider ask for item 1, only the raider for item 2.
local function answer(scene)
  scene.officer.council.respond("1 bis")
  scene.world.advance(1)
  scene.raider.council.respond("1 up")
  scene.raider.council.respond("2 up")
  scene.officer.council.respond("2 pass")
  scene.world.advance(1)
end

test("Decided by Roll: once the time runs out every raider who did not pass gets a roll; the loot master's list and every voting window show them", function()
  local scene = trio({ 87, 54, 12 })
  local master, officer, raider = scene.master, scene.officer, scene.raider
  master.council.command("decided roll")
  start(scene, 10, 101, 102)
  answer(scene)
  eq(master.council.rowsModel(1)[1].roll, nil) -- nothing is rolled while the answers are open
  scene.world.advance(15)
  is_true(said(master, "rolled for 2 items."))
  scene.world.advance(3)
  local expected = { OFFICER .. " b 87*", RAIDER .. " u 54" }
  local masterRows = {}
  for _, row in ipairs(master.council.rowsModel(1)) do
    if not row.missing then masterRows[#masterRows + 1] = row end
  end
  deep_eq(rolls(masterRows), expected)
  for _, mine in ipairs({ officer, raider }) do
    deep_eq(rolls(mine.council.votingRows(1)), expected)
    deep_eq(rolls(mine.council.votingRows(2)), { RAIDER .. " u 12*", OFFICER .. " p nil" })
  end
  is_true(said(raider, "your rolls: " .. link(101, "Thing 101") .. " 54, " .. link(102, "Thing 102") .. " 12."))
  is_true(said(officer, "your roll: " .. link(101, "Thing 101") .. " 87."))
  eq(said(master, "your roll"), false)
end)

test("within one answer the highest roll comes first and is marked; Pass never rolls; no two rolls of an item are alike", function()
  local scene = trio({ 20, 20 })
  local master = scene.master
  master.council.command("decided roll")
  start(scene, 10, 101)
  scene.officer.council.respond("1 up")
  scene.world.advance(1)
  scene.raider.council.respond("1 up")
  master.council.respond("1 pass")
  scene.world.advance(15)
  scene.world.advance(3)
  -- the second pick is place 20 of what is left: 20 went to the officer, so the raider's roll is the number moved there, 100
  deep_eq(rolls(scene.officer.council.votingRows(1)), { RAIDER .. " u 100*", OFFICER .. " u 20", MASTER .. " p nil" })
end)

test("a council session rolls nothing; Decided by set to Roll after the end rolls then, once", function()
  local scene = trio({ 87, 54, 12, 99, 98, 97 })
  local master, raider = scene.master, scene.raider
  start(scene, 10, 101, 102)
  answer(scene)
  scene.world.advance(18)
  eq(said(master, "rolled for"), false)
  deep_eq(rolls(raider.council.votingRows(1)), { OFFICER .. " b nil", RAIDER .. " u nil" })
  master.council.command("decided roll")
  is_true(said(master, "rolled for 2 items."))
  scene.world.advance(3)
  deep_eq(rolls(raider.council.votingRows(1)), { OFFICER .. " b 87*", RAIDER .. " u 54" })
  master.council.command("decided council")
  master.council.command("decided roll")
  scene.world.advance(3)
  deep_eq(rolls(raider.council.votingRows(1)), { OFFICER .. " b 87*", RAIDER .. " u 54" })
  local count = 0
  for _, line in ipairs(master.said) do
    if string.find(line, "rolled for", 1, true) then count = count + 1 end
  end
  eq(count, 1)
end)

test("an award keeps its winner's roll in the loot history (the loot master's and the raiders'), and the export leaves it out", function()
  local scene = trio({ 87, 54, 12 }, { exchange = true })
  local master, raider = scene.master, scene.raider
  master.council.command("decided roll")
  start(scene, "10 custom Roll night", 101, 102)
  answer(scene)
  scene.world.advance(18)
  master.council.award(1, OFFICER)
  master.council.award(2, "Disenchant")
  scene.world.advance(2)
  local log = master.exchange.log()
  deep_eq({ log[1].to, log[1].roll, log[1].decision }, { OFFICER, 87, "roll" })
  eq(log[2].roll, nil)
  -- the award changed to the raider: the new one has the raider's roll
  master.council.award(1, RAIDER)
  scene.world.advance(2)
  log = master.exchange.log()
  deep_eq({ log[3].to, log[3].roll }, { RAIDER, 54 })
  eq(master.ns.Game.Exchange.forExport(log[3]).roll, nil)
  local text = master.exchange.exportModel(false).text
  is_true(text ~= nil)
  local count, rowErrors = master.exchange.verify(text)
  eq(count, 3)
  eq(#(rowErrors or {}), 0)
  local seen = raider.seen.log()
  eq(seen[#seen].to, RAIDER)
  eq(seen[#seen].roll, 54)
  local history = master.ns.History.build(log, function(at) return os.date("!*t", at) end)
  local byRoll = {}
  for _, row in ipairs(history.rows) do byRoll[#byRoll + 1] = row.to .. " " .. tostring(row.roll) end
  table.sort(byRoll)
  deep_eq(byRoll, { OFFICER .. " 87", "Disenchant nil", RAIDER .. " 54" })
end)

test("Change winner from the loot history on an item given: the new award has the new winner's roll", function()
  local scene = trio({ 87, 54 }, { exchange = true })
  local master = scene.master
  master.council.command("decided roll")
  start(scene, "10 custom Roll night", 101)
  scene.officer.council.respond("1 bis")
  scene.world.advance(1)
  scene.raider.council.respond("1 up")
  scene.world.advance(18)
  master.council.award(1, OFFICER)
  master.council.session().give(1)
  local first = master.exchange.log()[1]
  is_true(master.council.editAward(first.id, "winner", RAIDER))
  local log = master.exchange.log()
  deep_eq({ log[2].to, log[2].roll, log[1].status }, { RAIDER, 54, "removed" })
  -- a name the session never rolled for has no roll
  is_true(master.council.editAward(log[2].id, "winner", "Guild bank"))
  eq(master.exchange.log()[3].roll, nil)
end)
