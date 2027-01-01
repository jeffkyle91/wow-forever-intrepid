-- The receipts sync (IntrepidManager/net/AwardSync.lua with core/Collected.lua and game/Exchange.lua; ADDON-004 as proposed, the loot
-- owner's decisions 1a to 3a of 2026-12-01): stand-in games in one guild pass loot masters' awards to the officers' addons through a
-- fake server (tests/support/fake_chat.lua). Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = {
  "core/Crc32", "core/Json", "core/Envelope", "core/Names", "core/Ids", "core/Check", "core/Council", "core/Night", "core/Awards",
  "core/History", "core/Collected", "net/AwardSync", "game/Exchange",
}
-- Officer Alt and higher in this guild (the officer() callback the addon gets from the council session)
local OFFICERS = { ["Jorren Ashvale"] = true, ["Bram Tollet"] = true, ["Ness Coyle"] = true, ["Orrin Vale"] = true }
local BASE = 1796866200 -- the server time when the world starts (2026-12-09)
local DAY = 86400

-- A guild on a fake server. scene.add(name, how) logs a client in; scene.award(client, n, item, winner) is an award in that client's
-- loot session (its awards log), as game/CouncilSession makes it; scene.leave(client) logs it out.
-- how: random (default 0.5: a login hello after 60 s, an answer after 5 s), db (saved variables), me (the name the addon thinks it
-- has, for a made-up addon), unknown (true: no officer's roster knows this name).
local function guild(options)
  options = options or {}
  local world = FakeChat.new(options.world)
  local scene = { world = world, clients = {}, unknown = {} }
  local function server() return math.floor(BASE + world.time) end
  scene.server = server
  function scene.add(name, how)
    how = how or {}
    local game = UI.new()
    local joined = world.join(game, name)
    joined.inGroup = false
    joined.guild = { name = "Test Guild", rank = OFFICERS[name] and "Officer" or "Member", index = OFFICERS[name] and 1 or 3 }
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local mine = { name = name, game = game, client = joined, ns = ns, db = how.db or {}, said = {}, open = false, sessions = 0 }
    if how.unknown then scene.unknown[name] = true end
    local counter = #name * 5 -- (each load its own random part: two loot sessions started in the same second differ)
    mine.store = ns.Collected.new(mine.db)
    mine.exchange = ns.Game.Exchange.new({
      db = mine.db, version = "0.0.48", now = server, dateOf = function(at) return os.date("!%Y-%m-%d", at) end,
      random = function(n) counter = counter + 7 return (counter % n) + 1 end,
      me = function() return how.me or name end, collected = function() return mine.store.list() end,
      place = function() return "Molten Test Core" end,
    })
    mine.sync = ns.Net.AwardSync.new({
      store = mine.store, own = function() return mine.exchange.log() end, tombs = function() return mine.exchange.tombstones() end,
      masterOf = function(record) return mine.exchange.masterOf(record) end,
      officer = function(who)
        local key = ns.Collected.nameKey(who)
        for each in pairs(OFFICERS) do
          if ns.Collected.nameKey(each) == key then return true end
        end
        for each in pairs(scene.clients) do
          if ns.Collected.nameKey(each) == key and not scene.unknown[each] then return false end
        end
        if ns.Collected.nameKey(how.me or name) == key then return false end
        return nil -- (not on the guild roster)
      end,
      sessionOpen = function() return mine.open end, server = server, random = how.random or function() return 0.5 end,
      me = function() return how.me or name end, version = "0.0.48",
      out = function(text) mine.said[#mine.said + 1] = text end,
      changed = function() mine.repaints = (mine.repaints or 0) + 1 end,
    })
    mine.sync.listen()
    scene.clients[name] = mine
    return mine
  end
  -- An award in the client's loot session (one session for each client), and the sync told, as the addon's hooks do.
  function scene.award(mine, n, item, winner)
    if not mine.key then
      mine.key = "k" .. (#mine.name)
      mine.exchange.beginSession(mine.key)
    end
    local record = mine.exchange.awarded(mine.key, { n = n, item = "item:" .. (900000 + n) .. "::::::::70", name = item }, winner)
    mine.sync.changed()
    return record
  end
  -- A new loot session for the next awards of `mine`.
  function scene.newSession(mine)
    world.advance(1)
    mine.sessions = mine.sessions + 1
    mine.key = "k" .. (#mine.name) .. "x" .. mine.sessions
    mine.exchange.beginSession(mine.key)
  end
  function scene.leave(mine)
    mine.client.guild = nil -- (offline: the guild channel no longer reaches it)
    mine.client.name = mine.name .. " (offline)"
  end
  return scene
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

-- Messages of a kind ("H", "I", "W" or "P") that `name` sent.
local function sentBy(scene, name, kind)
  local n, seen = 0, {}
  for _, delivery in ipairs(scene.world.delivered) do
    if delivery.prefix == "IMAwards1" and delivery.from == name and string.sub(delivery.text, 1, 2) == kind .. "~" and not seen[delivery.number] then
      seen[delivery.number] = true
      n = n + 1
    end
  end
  return n
end

local function held(mine, id)
  local awards = mine.db.collected and mine.db.collected.awards or {}
  return awards[id]
end

local function count(mine)
  local n = 0
  for _ in pairs(mine.db.collected and mine.db.collected.awards or {}) do n = n + 1 end
  return n
end

test("a loot master below Officer Alt reaches an officer: his addon keeps her awards with her name, and says so in one line", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100) -- (the login hellos)
  local one = scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  local two = scene.award(mirelle, 2, "Cloak of Fixtures", "Disenchant")
  scene.world.advance(60)
  eq(count(jorren), 2)
  eq(held(jorren, one.id).master, "Mirelle Dunmore")
  eq(held(jorren, one.id).to, "Tobin Ashvale")
  eq(held(jorren, one.id).place, "Molten Test Core")
  eq(held(jorren, two.id).pseudo, "disenchant")
  deep_eq({ held(jorren, one.id).sid, held(jorren, one.id).n }, { one.sid, 1 })
  is_true(said(jorren, "Receipts: 2 awards from Mirelle Dunmore's addon."))
  eq(#jorren.said, 1)
  -- her own addon keeps nobody's, and never asked anyone anything
  eq(mirelle.db.collected, nil)
  eq(sentBy(scene, "Mirelle Dunmore", "I"), 0)
  eq(sentBy(scene, "Mirelle Dunmore", "W"), 0)
  -- the same awards again change nothing, and say nothing
  scene.world.advance(600)
  mirelle.sync.hello("j")
  scene.world.advance(60)
  eq(#jorren.said, 1)
end)

test("an officer passes them on to a second officer who logs in after the loot master left", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  local one = scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  scene.world.advance(60)
  eq(count(jorren), 1)
  scene.leave(mirelle)
  scene.world.advance(600)
  local bram = scene.add("Bram Tollet")
  scene.world.advance(120)
  eq(count(bram), 1)
  eq(held(bram, one.id).master, "Mirelle Dunmore")
  is_true(said(bram, "Receipts: 1 award from Jorren Ashvale's addon."))
  -- and both ways: what Bram holds that Jorren lacks reaches Jorren
  bram.store.take({ awards = { {
    id = "s-tpt000-zzzz-1", rev = BASE + 650, session = "s-tpt000-zzzz", at = BASE + 650, date = "2026-12-09", itemId = 900009,
    item = "Bram's Find", to = "Garrick Vole", decision = "roll", master = "Ness Coyle", delivery = { state = "assigned" },
  } }, gone = {} }, "Ness Coyle", true, nil, scene.server())
  bram.sync.changed()
  scene.world.advance(120)
  eq(held(jorren, "s-tpt000-zzzz-1").master, "Ness Coyle")
  is_true(said(jorren, "Receipts: 1 award from Bram Tollet's addon."))
end)

test("a lower rank never collects: its addon asks nothing, keeps nothing, and is sent nothing", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local tobin = scene.add("Tobin Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  scene.award(jorren, 1, "Helm of Samples", "Garrick Vole")
  scene.world.advance(300)
  eq(count(jorren), 1)
  eq(tobin.db.collected, nil)
  eq(mirelle.db.collected, nil)
  eq(sentBy(scene, "Tobin Ashvale", "I") + sentBy(scene, "Tobin Ashvale", "W"), 0)
  -- asked directly, an officer's addon sends a lower rank nothing
  jorren.sync.onMessage("IMAwards1", "I~1~", "WHISPER", "Tobin Ashvale")
  jorren.sync.onMessage("IMAwards1", "W~1~" .. jorren.exchange.log()[1].session, "WHISPER", "Tobin Ashvale")
  scene.world.advance(30)
  for _, delivery in ipairs(scene.world.delivered) do
    if delivery.prefix == "IMAwards1" then is_true(delivery.to ~= "Tobin Ashvale" or delivery.chat == "GUILD") end
  end
end)

test("a lower rank's addon passing on someone else's award is refused and counted; a name off the roster is never asked", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  -- an addon made up to say Mirelle's awards are Bram's: the game still names its sender Mirelle Dunmore
  local forger = scene.add("Mirelle Dunmore", { me = "Bram Tollet" })
  scene.world.advance(100)
  local forged = scene.award(forger, 1, "Blade of the Fixture", "Mirelle Dunmore")
  eq(forger.exchange.masterOf(forged), "Bram Tollet")
  scene.world.advance(60)
  eq(count(jorren), 0)
  eq(jorren.sync.stats().refused, 1)
  is_true(table.concat(jorren.sync.status(scene.server()), " "):find("Receipts: 1 award refused since login", 1, true) ~= nil)
  eq(#jorren.said, 0)
  -- someone off the guild roster says hello: nobody asks them anything
  local stranger = scene.add("Stranger Outside", { unknown = true })
  scene.award(stranger, 1, "Ring of Stand-ins", "Stranger Outside")
  scene.world.advance(120)
  eq(sentBy(scene, "Jorren Ashvale", "I"), 1) -- (Mirelle's addon only)
end)

test("a take-back and a Change winner arrive as the newer revision; Delete this session reaches the officers' addons", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  local one = scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  local two = scene.award(mirelle, 2, "Cloak of Fixtures", "Garrick Vole")
  scene.world.advance(60)
  eq(count(jorren), 2)
  eq(count(bram), 2)
  -- the loot history's Take back and Change winner
  scene.world.advance(30)
  mirelle.exchange.takeBack(one.id)
  local made = mirelle.exchange.reassign(two.id, "Orrin Vale")
  mirelle.sync.changed()
  scene.world.advance(90)
  for _, officer in ipairs({ jorren, bram }) do
    eq(held(officer, one.id).status, "removed")
    eq(held(officer, one.id).rev, one.rev)
    eq(held(officer, two.id).status, "removed")
    eq(held(officer, made.id).to, "Orrin Vale")
    eq(held(officer, made.id).master, "Mirelle Dunmore")
  end
  is_true(said(jorren, "Receipts: 3 awards from Mirelle Dunmore's addon."))
  -- Delete this session: the copies go, and an officer who still has one passes on no copy of it
  scene.world.advance(30)
  local before = held(bram, made.id)
  eq(mirelle.exchange.deleteAwards({ one.id, two.id, made.id }), 3)
  mirelle.sync.changed()
  scene.world.advance(90)
  eq(count(jorren), 0)
  eq(count(bram), 0)
  is_true(said(jorren, "Receipts: 3 deletions from Mirelle Dunmore's addon."))
  -- a stale copy of a deleted award offered again is not taken
  local stale = bram.store.take({ awards = { before }, gone = {} }, "Ness Coyle", true, nil, scene.server())
  eq(stale.gone, 1)
  eq(count(bram), 0)
end)

test("an award made before 0.0.48 keeps the name it first went out under: the account's other character changes and deletes it", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local account = {} -- (Ness Coyle and Orrin Vale, her officer alt, share the saved variables)
  local ness = scene.add("Ness Coyle", { db = account })
  scene.world.advance(100)
  local award = scene.award(ness, 1, "Blade of the Fixture", "Tobin Ashvale")
  account.masters[award.id] = nil -- (made before 0.0.48: no name kept)
  scene.world.advance(120)
  eq(held(jorren, award.id).master, "Ness Coyle")
  scene.leave(ness)
  scene.world.advance(30)
  local alt = scene.add("Orrin Vale", { db = account })
  scene.world.advance(100)
  -- on the alt: Decided by (a new revision), then Delete this session
  is_true(alt.exchange.decide(award.id, "roll"))
  alt.sync.changed()
  scene.world.advance(200)
  eq(held(jorren, award.id).decision, "roll")
  eq(held(jorren, award.id).rev, award.rev)
  eq(alt.exchange.deleteAwards({ award.id }), 1)
  eq(alt.exchange.tombstones()[1].master, "Ness Coyle")
  alt.sync.changed()
  scene.world.advance(300)
  eq(held(jorren, award.id), nil)
  eq(jorren.sync.stats().refused, 0)
  eq(jorren.exchange.exportModel(true).count, 0)
end)

test("a boss fight pauses the sending, and so does the loot master's own loot session; both go on afterwards", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.open = true -- (her loot sessions run: their awards are made, and nothing of the sync goes out)
  local before = #scene.world.delivered
  for session = 1, 3 do
    scene.newSession(mirelle)
    for n = 1, 5 do
      local record = scene.award(mirelle, n, "Item " .. session .. "-" .. n, "Tobin Ashvale")
      record.note = string.rep("A long note to make the strings long. ", 10)
    end
  end
  scene.world.advance(120)
  eq(sentBy(scene, "Mirelle Dunmore", "H"), 0)
  eq(count(jorren), 0)
  eq(#scene.world.delivered, before)
  mirelle.open = false
  -- her hello goes out, Jorren asks; when the first session is in, a boss fight starts (they are in the same raid)
  local waited = 0
  while count(jorren) == 0 and waited < 60 do
    scene.world.advance(0.5)
    waited = waited + 0.5
  end
  eq(count(jorren), 5)
  mirelle.client.encounter, jorren.client.encounter = true, true
  scene.world.advance(0.5) -- (what was on the way arrives)
  local parts = sentBy(scene, "Mirelle Dunmore", "P")
  scene.world.advance(90)
  eq(sentBy(scene, "Mirelle Dunmore", "P"), parts)
  is_true(count(jorren) < 15)
  mirelle.client.encounter, jorren.client.encounter = false, false
  scene.world.advance(60)
  eq(count(jorren), 15)
  eq(sentBy(scene, "Jorren Ashvale", "I"), 1) -- (he waited through the fight: never gave up and asked again)
end)

test("an officer who gave up during the loot master's session and asks again when it ends is sent the inventory again", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.open = true
  local award = scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  scene.world.advance(30)
  -- (Jorren asks while her session runs: a hello of hers reached him before it began)
  jorren.sync.onMessage("IMAwards1", "H~1~0badf00d~1~n", "GUILD", "Mirelle Dunmore")
  scene.world.advance(3600) -- (he gives up, and asks again now and then; her inventory waits for her session)
  is_true(jorren.sync.stats().inventories > 1)
  eq(held(jorren, award.id), nil)
  mirelle.open = false
  -- the inventory that waited goes out while he is not asking; her hello then has him ask again, and he is answered
  local waited = 0
  while held(jorren, award.id) == nil and waited < 600 do
    scene.world.advance(5)
    waited = waited + 5
  end
  is_true(waited <= 60)
end)

test("no message is longer than the game takes, and the hellos stay few", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(100)
  -- a night: 6 loot sessions of 5 awards, with long names and notes
  for session = 1, 6 do
    scene.newSession(mirelle)
    for n = 1, 5 do
      local record = scene.award(mirelle, n, "Gauntlets of the Very Long Name Number " .. session .. "-" .. n .. string.rep(" Again", 10),
        "Zo\195\171 \195\134rinwald")
      record.note = string.rep("A note with | pipes ~ tildes and \"quotes\" ", 10)
    end
    scene.world.advance(120)
  end
  scene.award(tobin, 1, "Tobin's Ring", "Mirelle Dunmore")
  scene.world.advance(600)
  eq(count(jorren), 31)
  eq(count(bram), 31)
  for _, delivery in ipairs(scene.world.delivered) do is_true(#delivery.text <= 255) end
  -- one login hello, and one hello for each burst of news (an answer now and then)
  for _, name in ipairs({ "Jorren Ashvale", "Bram Tollet", "Mirelle Dunmore", "Tobin Ashvale" }) do is_true(sentBy(scene, name, "H") <= 16) end
  eq(sentBy(scene, "Tobin Ashvale", "H"), 1)
end)

test("/im sync says what an officer holds and from how many loot masters, and what a lower rank passes on", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local tobin = scene.add("Tobin Ashvale")
  eq(jorren.sync.status(scene.server())[1], "Receipts: none collected yet.")
  eq(mirelle.sync.status(scene.server())[1], "Receipts: you have no awards of the last 30 days to pass on.")
  scene.world.advance(100)
  scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  scene.award(mirelle, 2, "Cloak of Fixtures", "Garrick Vole")
  scene.award(tobin, 1, "Ring of Stand-ins", "Mirelle Dunmore")
  scene.world.advance(120)
  local lines = jorren.sync.status(scene.server() + 600)
  eq(lines[1], "Receipts: 3 awards from 2 loot masters, the last from Tobin Ashvale's addon 11 minutes ago.")
  eq(lines[2], "Receipts: heard from 2 addons with awards since login, 2 taken in.")
  jorren.sync.stats().conflicts = 2 -- (as core/Collected counts them: collected_test.lua)
  lines = jorren.sync.status(scene.server() + 600)
  eq(lines[3], "Receipts: 2 awards refused since login (another loot master's award has the same id).")
  lines = mirelle.sync.status(scene.server() + 600)
  eq(lines[1], "Receipts: your 2 awards of the last 30 days go to the officers' addons.")
  is_true(string.find(lines[2], "^Receipts: last sent to Jorren Ashvale ") ~= nil)
end)

test("receipts older than 30 days are neither passed on nor kept", function()
  local scene = guild()
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  local old = scene.award(mirelle, 1, "Blade of the Fixture", "Tobin Ashvale")
  scene.newSession(mirelle)
  local recent = scene.award(mirelle, 1, "Cloak of Fixtures", "Garrick Vole")
  old.at, old.rev = old.at - 31 * DAY, old.rev - 31 * DAY -- (an award of last month)
  mirelle.sync.changed()
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(200)
  eq(held(jorren, old.id), nil)
  eq(held(jorren, recent.id).item, "Cloak of Fixtures")
  eq(count(jorren), 1)
end)

test("odd messages are ignored, never an error: another version, a broken part, a sender with no name, a part nobody asked for", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local sync = jorren.sync
  sync.onMessage("IMAwards1", "H~2~abcdef01~1~j", "GUILD", "Bram Tollet")
  sync.onMessage("IMAwards1", "H~1~abcdef01~1~j", "GUILD", "")
  sync.onMessage("IMAwards1", "H~1~not hex!~1~j", "GUILD", "Bram Tollet")
  sync.onMessage("IMAwards1", "H~1~abcdef01~1~z", "GUILD", "Bram Tollet")
  sync.onMessage("IMAwards1", "P~1~b1~1~1~IM1:awards", "WHISPER", "Bram Tollet")
  sync.onMessage("IMAwards1", "W~1~", "WHISPER", "Bram Tollet")
  sync.onMessage("IMAwards1", "W~1~bad id!,,", "WHISPER", "Bram Tollet")
  sync.onMessage("OtherPrefix", "H~1~abcdef01~1~j", "GUILD", "Bram Tollet")
  sync.onMessage("IMAwards1", nil, "GUILD", "Bram Tollet")
  scene.world.advance(30)
  eq(count(jorren), 0)
  eq(sync.stats().errors, nil)
  -- a whole string that does not read is refused, and nothing is taken from it
  local refused = jorren.ns.Collected.read("IM1:awards:j:2:{}:00000000")
  eq(refused.ok, false)
end)
