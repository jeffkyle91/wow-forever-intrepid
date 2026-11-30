-- What raiders keep of a loot session and who sees the loot master's tools (IntrepidManager/game/CouncilSession.lua with
-- core/Seen.lua): three stand-in games exchange the messages through the fake server (tests/support/fake_chat.lua). The loot master is
-- an Officer, one raider an Officer Alt (on the council), one an Initiate. Invented names, guild and items only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local GUILD = "Test Guild"
local MASTER, OFFICER, RAIDER = "Jorren Ashvale", "Bram Tollet", "Mirelle Dunmore"
local RANK_NAMES = { "Guild Master", "Officer", "Officer Alt", "Member", "Initiate" }

local function link(id, name) return "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end

local function client(world, name, guild, withExchange)
  local game = UI.new()
  local joined = world.join(game, name)
  joined.guild = guild
  local env = game.env
  env.C_Item = {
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
  local mine = { game = game, joined = joined, db = {}, said = {}, events = {}, ns = ns }
  mine.seen = ns.Seen.new(mine.db, {
    now = function() return math.floor(game.clock) end, dateOf = function(at) return os.date("!%Y-%m-%d", at) end,
    place = function() return "Molten Test Core" end,
  })
  if withExchange then -- the loot master's awards log (game/Exchange)
    load_core(ns, "Crc32", "Json", "Envelope", "Ids", "Check", "Night", "Awards")
    game.load("IntrepidManager/game/Exchange.lua", ns)
    mine.exchange = ns.Game.Exchange.new({ db = mine.db, version = "0.0.36", now = function() return math.floor(game.clock) end,
      dateOf = function(at) return os.date("!%Y-%m-%d", at) end, random = function() return 7 end })
  end
  mine.council = ns.Game.CouncilSession.new({
    out = function(text) mine.said[#mine.said + 1] = text end, db = mine.db, version = "0.0.33", sid = name == MASTER and "ml" or "rd",
    seen = mine.seen, exchange = mine.exchange,
  })
  for _, hook in ipairs({ "onSeen", "onAudience" }) do
    mine.council.hooks[hook] = function(...) mine.events[#mine.events + 1] = { hook, ... } end
  end
  mine.council.listen()
  return mine
end

-- The loot master, an officer's alt and an initiate in one group (options.ranks changes who has which rank: { name, index } or
-- false for no guild; options.rankNames = false leaves the guild's rank list out; options.exchange gives the loot master an awards log).
local function trio(options)
  options = options or {}
  local world = FakeChat.new()
  if options.rankNames ~= false then world.rankNames = options.rankNames or RANK_NAMES end
  local ranks = options.ranks or {}
  local function guildOf(name, default)
    local rank = ranks[name]
    if rank == nil then rank = default end
    if rank == false then return nil end
    return { name = GUILD, rank = rank[1], index = rank[2] }
  end
  local scene = { world = world }
  scene.master = client(world, MASTER, guildOf(MASTER, { "Officer", 1 }), options.exchange)
  scene.officer = client(world, OFFICER, guildOf(OFFICER, { "Officer Alt", 2 }))
  scene.raider = client(world, RAIDER, guildOf(RAIDER, { "Initiate", 4 }))
  return scene
end

local function start(scene, seconds, ...)
  local text = ""
  for _, id in ipairs({ ... }) do text = text .. link(id, "Thing " .. id) .. " " end
  scene.master.council.command("add " .. text)
  scene.master.council.command("start " .. tostring(seconds))
  scene.world.advance(1)
end

local function count(mine, hook)
  local n = 0
  for _, event in ipairs(mine.events) do
    if event[1] == hook then n = n + 1 end
  end
  return n
end

-- A client's seen log as "item > winner (state) by loot master".
local function seenLines(mine)
  local lines = {}
  for _, record in ipairs(mine.seen.log()) do
    lines[#lines + 1] = record.item .. " > " .. record.to .. " (" .. (record.status or "awarded") .. ") by " .. record.master
  end
  return lines
end

test("every raider keeps the awards the loot master announces, with the item its offer named; the loot master keeps none of its own", function()
  local scene = trio()
  start(scene, 60, 101, 102)
  scene.raider.council.respond("1 up")
  scene.officer.council.respond("1 bis")
  scene.world.advance(1)
  scene.master.council.award(1, OFFICER)
  scene.world.advance(1)
  for _, mine in ipairs({ scene.officer, scene.raider }) do
    deep_eq(seenLines(mine), { "Thing 101 > " .. OFFICER .. " (awarded) by " .. MASTER })
    local record = mine.seen.log()[1]
    deep_eq({ record.itemId, record.place, record.n, record.seen }, { 101, "Molten Test Core", 1, true })
    eq(count(mine, "onSeen"), 1)
  end
  deep_eq(seenLines(scene.master), {})
  eq(count(scene.master, "onSeen"), 0)
end)

test("the award changed to someone else, then taken back: each raider's history follows, and nothing is kept twice", function()
  local scene = trio()
  start(scene, 60, 101)
  scene.raider.council.respond("1 up")
  scene.officer.council.respond("1 bis")
  scene.world.advance(1)
  scene.master.council.award(1, OFFICER)
  scene.world.advance(1)
  scene.master.council.award(1, RAIDER)
  scene.world.advance(1)
  deep_eq(seenLines(scene.raider), {
    "Thing 101 > " .. OFFICER .. " (removed) by " .. MASTER,
    "Thing 101 > " .. RAIDER .. " (awarded) by " .. MASTER,
  })
  scene.master.council.unaward(1)
  scene.world.advance(1)
  deep_eq(seenLines(scene.raider), {
    "Thing 101 > " .. OFFICER .. " (removed) by " .. MASTER,
    "Thing 101 > " .. RAIDER .. " (removed) by " .. MASTER,
  })
  -- the same award message again (as the whisper to a raider who comes back would bring it): no change
  scene.master.council.award(1, RAIDER)
  scene.world.advance(1)
  local text
  for _, delivery in ipairs(scene.world.delivered) do
    if string.sub(delivery.text, 1, 1) == "A" and delivery.to == RAIDER then text = delivery.text end
  end
  local before = #scene.raider.seen.log()
  scene.raider.game.send("CHAT_MSG_ADDON", scene.raider.ns.Net.CouncilWire.PREFIX, text, "WHISPER", MASTER)
  eq(#scene.raider.seen.log(), before)
  eq(scene.raider.db.council.errorCount, nil)
end)

test("an award message from someone who is not the session's loot master is not kept", function()
  local scene = trio()
  start(scene, 60, 101)
  scene.world.advance(1)
  local fake = scene.raider.ns.Net.CouncilWire.award("ml1", 1, OFFICER)
  scene.raider.game.send("CHAT_MSG_ADDON", scene.raider.ns.Net.CouncilWire.PREFIX, fake, "RAID", OFFICER)
  deep_eq(seenLines(scene.raider), {})
end)

test("a seen log that fails is counted in the record, and the session goes on", function()
  local scene = trio()
  scene.raider.seen.heard = function() error("boom from a stand-in") end
  start(scene, 60, 101)
  scene.master.council.award(1, RAIDER)
  scene.world.advance(1)
  local record = scene.raider.db.council
  eq(record.seenErrors, 1)
  is_true(string.find(record.lastSeenError, "boom from a stand-in", 1, true) ~= nil)
  eq(scene.raider.council.votingModel().items[1].winner, RAIDER)
end)

test("the loot master's tools are for Officer Alt and higher: an Officer and an Officer Alt have them, an Initiate does not", function()
  local scene = trio()
  local master, officer, raider = scene.master.council.audience(), scene.officer.council.audience(), scene.raider.council.audience()
  deep_eq(master, { lootMaster = true, byRank = true, session = false, rank = "Officer Alt" })
  deep_eq(officer, { lootMaster = true, byRank = true, session = false, rank = "Officer Alt" })
  deep_eq(raider, { lootMaster = false, byRank = false, session = false, rank = "Officer Alt" })
end)

test("outside a guild, before the game tells the rank, or in a guild with no rank of that name, nobody has them by rank", function()
  local scene = trio({ ranks = { [RAIDER] = false, [OFFICER] = { "Member", 2 } }, rankNames = { "Guild Master", "Officer", "Member" } })
  eq(scene.raider.council.audience().byRank, false) -- not in a guild
  eq(scene.master.council.audience().byRank, false) -- no rank is called Officer Alt
  local early = trio()
  early.officer.game.env.GetGuildInfo = function() return nil end -- the game has not told it yet
  eq(early.officer.council.audience().lootMaster, false)
  -- the guild's rank list not loaded: a member of the group with that rank still names it
  local roster = trio({ rankNames = false })
  eq(roster.master.council.audience().byRank, true)
  eq(roster.raider.council.audience().byRank, false)
end)

test("a session of one's own keeps the tools whatever the rank, so it never disappears from under its loot master", function()
  local scene = trio()
  eq(scene.raider.council.audience().lootMaster, false)
  scene.raider.council.command("add " .. link(101, "Thing 101"))
  local audience = scene.raider.council.audience()
  eq(audience.lootMaster, true)
  eq(audience.session, true)
  eq(audience.byRank, false)
end)

test("the guild's events tell the windows when the tools come or go, once per change", function()
  local scene = trio()
  local raider = scene.raider
  raider.game.send("GUILD_ROSTER_UPDATE")
  eq(count(raider, "onAudience"), 1) -- the first answer
  raider.game.send("GUILD_ROSTER_UPDATE")
  raider.game.send("PLAYER_GUILD_UPDATE")
  eq(count(raider, "onAudience"), 1) -- no change
  raider.joined.guild = { name = GUILD, rank = "Officer Alt", index = 2 } -- promoted
  raider.game.send("PLAYER_GUILD_UPDATE")
  eq(count(raider, "onAudience"), 2)
  eq(raider.events[2][2].lootMaster, true)
end)

test("a winner changed from the loot master's History while the session is open reaches every raider's history", function()
  local scene = trio({ exchange = true })
  local master, exchange = scene.master, scene.master.exchange
  scene.master.council.command("add " .. link(101, "Thing 101"))
  scene.master.council.command("start 60 date")
  scene.world.advance(1)
  scene.raider.council.respond("1 up")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  scene.world.advance(1)
  eq(master.council.editAward(exchange.log()[1].id, "winner", OFFICER), true)
  scene.world.advance(1)
  for _, mine in ipairs({ scene.officer, scene.raider }) do
    deep_eq(seenLines(mine), {
      "Thing 101 > " .. RAIDER .. " (removed) by " .. MASTER,
      "Thing 101 > " .. OFFICER .. " (awarded) by " .. MASTER,
    })
  end
  -- taken back from the History: the raiders' histories mark it
  eq(master.council.editAward(exchange.log()[2].id, "takeback"), true)
  scene.world.advance(1)
  eq(seenLines(scene.raider)[2], "Thing 101 > " .. OFFICER .. " (removed) by " .. MASTER)
end)

test("an item given already, taken back and deleted from the loot master's History: each raider's history follows; the loot master's own seen awards go too", function()
  local scene = trio({ exchange = true })
  local master = scene.master
  master.council.command("add " .. link(101, "Thing 101") .. " " .. link(102, "Thing 102"))
  master.council.command("start 60 custom Alt run")
  scene.world.advance(1)
  master.council.award(1, "disenchant")
  master.council.trade("disenchant")
  master.council.award(2, RAIDER)
  scene.world.advance(1)
  eq(master.council.session().items()[1].given, true)
  eq(master.council.editAward(master.exchange.log()[1].id, "takeback"), true)
  scene.world.advance(1)
  deep_eq(seenLines(scene.raider)[1], "Thing 101 > Disenchant (removed) by " .. MASTER)
  -- Delete this session: the item still awarded is taken back first, so the raiders hear it
  local ids = {}
  for i, record in ipairs(master.exchange.log()) do ids[i] = record.id end
  master.seen.heard("zz9", 1, OFFICER, { item = link(103, "Thing 103"), name = "Thing 103", master = OFFICER })
  ids[#ids + 1] = master.seen.log()[1].id
  eq(master.council.deleteGroup(ids), 3)
  scene.world.advance(1)
  deep_eq(seenLines(scene.raider), {
    "Thing 101 > Disenchant (removed) by " .. MASTER, "Thing 102 > " .. RAIDER .. " (removed) by " .. MASTER,
  })
  eq(#master.seen.log(), 0)
  eq(#master.exchange.log(), 0)
end)
