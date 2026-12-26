-- The sync test (IntrepidManager/net/SyncTest.lua, build 0.0.49; ADDON-004 as proposed): stand-in games in one guild run /im sync
-- test, /im sync test prio and /im sync test clear through a fake server (tests/support/fake_chat.lua), each with the real receipts
-- sync and priority sync beside the test ones, as the addon has them. Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = {
  "core/Crc32", "core/Json", "core/Envelope", "core/Names", "core/Ids", "core/Check", "core/Council", "core/Night", "core/PriorityView",
  "core/Awards", "core/History", "core/Collected", "net/PrioSync", "net/AwardSync", "net/SyncTest", "game/Exchange", "ui/Sample",
}
-- Officer Alt and higher in this guild; everyone else in it is below (Mirelle Dunmore is the loot master below Officer Alt)
local OFFICERS = { ["Jorren Ashvale"] = true, ["Bram Tollet"] = true, ["Ness Coyle"] = true }
local BASE = 1796866200 -- the server time when the world starts (2026-12-09)
local DAY = 86400
local SMALL = read_file(SPEC .. "fixtures/night-small.j.txt")
local SCOPED = read_file(SPEC .. "fixtures/night-scoped.j.txt")

-- A guild on a fake server. scene.add(name, how) logs a client in, with the real receipts sync and priority sync and the sync test,
-- as the addon wires them; scene.leave(client) logs it out. scene.shift moves the server clock (a day later, without running the
-- day). how: db (saved variables), me (the name the addon thinks it has), unknown (no roster knows the name), audience.
local function guild(options)
  options = options or {}
  local world = FakeChat.new(options.world)
  local scene = { world = world, clients = {}, unknown = {}, shift = 0, sends = {} }
  local function server() return math.floor(BASE + world.time + scene.shift) end
  scene.server = server
  function scene.add(name, how)
    how = how or {}
    local game = UI.new()
    local joined = world.join(game, name)
    joined.inGroup = false
    joined.guild = { name = "Test Guild", rank = OFFICERS[name] and "Officer" or "Member", index = OFFICERS[name] and 1 or 3 }
    -- (every send, with its time: the pacing)
    local send = game.env.C_ChatInfo.SendAddonMessage
    game.env.C_ChatInfo.SendAddonMessage = function(prefix, text, chat, target)
      local result = send(prefix, text, chat, target)
      if result == 0 then scene.sends[#scene.sends + 1] = { from = name, prefix = prefix, text = text, t = world.time } end
      return result
    end
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    if options.audience then ns.PriorityView.AUDIENCE = options.audience end
    local mine = { name = name, game = game, client = joined, ns = ns, db = how.db or {}, said = {}, open = false }
    if how.unknown then scene.unknown[name] = true end
    local function officer(who)
      local key = ns.Collected.nameKey(who)
      for each in pairs(OFFICERS) do
        if ns.Collected.nameKey(each) == key then return true end
      end
      for each in pairs(scene.clients) do
        if ns.Collected.nameKey(each) == key and not scene.unknown[each] then return false end
      end
      if ns.Collected.nameKey(how.me or name) == key and not scene.unknown[name] then return false end
      return nil -- (not on the guild roster)
    end
    local function say(text) mine.said[#mine.said + 1] = text end
    local counter = #name * 5
    mine.store = ns.Collected.new(mine.db)
    mine.exchange = ns.Game.Exchange.new({
      db = mine.db, version = "0.0.49", now = server, dateOf = function(at) return os.date("!%Y-%m-%d", at) end,
      random = function(n) counter = counter + 7 return (counter % n) + 1 end,
      me = function() return how.me or name end, collected = function() return mine.store.list() end,
      place = function() return "Molten Test Core" end,
    })
    mine.real = ns.Net.AwardSync.new({
      store = mine.store, own = function() return mine.exchange.log() end, tombs = function() return mine.exchange.tombstones() end,
      masterOf = function(record) return mine.exchange.masterOf(record) end, officer = officer,
      sessionOpen = function() return mine.open end, server = server, random = function() return 0.5 end,
      me = function() return how.me or name end, version = "0.0.49", out = say,
    })
    mine.prio = ns.Net.PrioSync.new({
      random = function() return 0.5 end, out = say, officer = officer, me = function() return how.me or name end,
      held = function()
        local night = mine.db.night
        if not night then return nil end
        return { id = night.id, at = night.at, text = night.text, importedAt = night.importedAt }
      end,
      import = function(text, result)
        local answer = mine.exchange.importNight(result, true)
        if answer.ok then
          mine.db.night.text = text
          mine.test.realImported()
        end
        return answer
      end,
    })
    -- (each addon its own random numbers: two addons' test sessions made in the same second differ, as in the game)
    local seed = #name * 13 + string.byte(name, 1)
    local function random()
      seed = (seed * 31 + 17) % 1009
      return seed / 1009
    end
    mine.test = ns.Net.SyncTest.new({
      db = mine.db, version = "0.0.49", out = say, officer = officer, sessionOpen = function() return mine.open end,
      yield = function() return mine.real.active() or mine.prio.active() end,
      changed = function() mine.repaints = (mine.repaints or 0) + 1 end,
      server = server, random = random, me = function() return how.me or name end,
      dateOf = function(at) return os.date("!%Y-%m-%d", at) end, itemName = function(id) return "Test Item " .. id end,
    })
    mine.real.listen()
    mine.prio.listen()
    mine.test.listen()
    scene.clients[name] = mine
    return mine
  end
  function scene.leave(mine)
    mine.client.guild = nil -- (offline: the guild channel no longer reaches it)
    mine.client.name = mine.name .. " (offline)"
  end
  -- A loot master's real award in a session of their own, and the real sync told.
  function scene.award(mine, n, item, winner)
    if not mine.key then
      mine.key = "k" .. (#mine.name)
      mine.exchange.beginSession(mine.key)
    end
    local record = mine.exchange.awarded(mine.key, { n = n, item = "item:" .. (900000 + n) .. "::::::::70", name = item }, winner)
    mine.real.changed()
    return record
  end
  -- A loot master pastes a real copy of the night.
  function scene.paste(mine, text)
    local answer = mine.exchange.importNight(mine.ns.Night.read(text))
    assert(answer.ok, "the fixture imports")
    mine.db.night.text = text
    mine.test.realImported()
    mine.prio.imported()
  end
  return scene
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local function testAwards(mine)
  local held = mine.db.synctest and mine.db.synctest.collected and mine.db.synctest.collected.awards or {}
  local n = 0
  for _ in pairs(held) do n = n + 1 end
  return n, held
end

local function copyId(mine)
  local copy = mine.test.copy()
  return copy and copy.night.id or nil
end

-- Sends from `name` with `prefix`, of a kind ("H", "I", "W", "P" or "D"; nil: all).
local function sent(scene, name, prefix, kind)
  local list = {}
  for _, each in ipairs(scene.sends) do
    if each.from == name and each.prefix == prefix and (kind == nil or string.sub(each.text, 1, 2) == kind .. "~") then
      list[#list + 1] = each
    end
  end
  return list
end

-- The saved variables of a client without db.synctest: what the real addon keeps.
local function realPart(db)
  local copy = {}
  for key, value in pairs(db) do
    if key ~= "synctest" then copy[key] = value end
  end
  return copy
end

local function deepCopy(value)
  if type(value) ~= "table" then return value end
  local made = {}
  for key, inner in pairs(value) do made[key] = deepCopy(inner) end
  return made
end

test("/im sync test on a loot master below Officer Alt: three test awards reach every officer's addon, and nothing real changes", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(100) -- (the login hellos)
  local before = {}
  for name, mine in pairs(scene.clients) do before[name] = deepCopy(realPart(mine.db)) end
  local lines = mirelle.test.awards()
  eq(lines[1], "Test: 3 test awards to you in a TEST session; the officers' addons hear of them in about 20 seconds.")
  scene.world.advance(60)
  for _, officer in ipairs({ jorren, bram }) do
    local n, held = testAwards(officer)
    eq(n, 3)
    local items = {}
    for _, award in pairs(held) do
      is_true(award.test)
      eq(award.master, "Mirelle Dunmore")
      eq(award.to, "Mirelle Dunmore")
      eq(award.label, "TEST")
      is_true(string.find(award.session, "^t%-") ~= nil)
      items[#items + 1] = award.itemId
    end
    table.sort(items)
    deep_eq(items, { 25, 6948, 19019 })
    is_true(said(officer, "Test: 3 awards from Mirelle Dunmore's addon."))
  end
  -- the loot master below Officer Alt and the raider keep nobody's; the raider never asked anything
  eq(mirelle.db.synctest.collected, nil)
  eq(tobin.db.synctest, nil)
  eq(#sent(scene, "Mirelle Dunmore", "IMAwardsT1", "I") + #sent(scene, "Tobin Ashvale", "IMAwardsT1", "W"), 0)
  -- nothing real changed anywhere, and nothing went with the real prefixes but hellos
  for name, mine in pairs(scene.clients) do deep_eq(realPart(mine.db), before[name]) end
  for _, each in ipairs(scene.sends) do
    if each.prefix == "IMAwards1" or each.prefix == "IMPrio1" then eq(string.sub(each.text, 1, 2), "H~") end
    is_true(#each.text <= 255)
  end
  is_true(#sent(scene, "Mirelle Dunmore", "IMAwardsT1", "P") > 0)
end)

test("an officer passes test awards on after their loot master logged off; a lower rank's addon passes on only its own", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.test.awards()
  scene.world.advance(60)
  eq(testAwards(jorren), 3)
  scene.leave(mirelle)
  scene.world.advance(600)
  local ness = scene.add("Ness Coyle")
  scene.world.advance(120)
  eq(testAwards(ness), 3)
  is_true(said(ness, "Test: 3 awards from Jorren Ashvale's addon."))
  -- an addon below Officer Alt made up to say its test awards are Bram's: the game still names its sender Tobin Ashvale
  local forger = scene.add("Tobin Ashvale", { me = "Bram Tollet" })
  scene.world.advance(100)
  forger.test.awards()
  scene.world.advance(60)
  eq(testAwards(jorren), 3)
  eq(jorren.test.awardSync.stats().refused, 3)
  local status = jorren.test.status(scene.server())
  eq(status[2], "Test: 3 test awards refused since login (not that addon's to pass on).")
  -- someone off the guild roster: never asked
  local stranger = scene.add("Stranger Outside", { unknown = true })
  scene.world.advance(100)
  stranger.test.awards()
  scene.world.advance(60)
  eq(testAwards(jorren), 3)
  local asked = {}
  for _, each in ipairs(sent(scene, "Jorren Ashvale", "IMAwardsT1", "I")) do asked[#asked + 1] = each end
  eq(#asked, 2) -- (Mirelle's addon, then Tobin's: never the stranger's)
end)

test("/im sync test prio: an officer's test copy goes to the guild by the priority sync, and never touches the night", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(70)
  local lines = jorren.test.prio()
  eq(lines[1], "Test: a test copy of the priorities (14 priorities); the guild's addons take it in a few seconds.")
  scene.world.advance(30)
  for _, mine in ipairs({ bram, tobin }) do
    is_true(copyId(mine) ~= nil)
    eq(copyId(mine), copyId(jorren))
    eq(#mine.test.copy().night.priorities, 14)
    eq(mine.db.night, nil)
    is_true(said(mine, "Test: a test copy of the priorities from Jorren Ashvale's addon."))
  end
  is_true(jorren.ns.Night.isTest({ by = "IntrepidManager/0.0.49 test" }))
  -- it went by the test prefix only
  is_true(#sent(scene, "Jorren Ashvale", "IMPrioT1", "D") > 0)
  eq(#sent(scene, "Jorren Ashvale", "IMPrio1", "D"), 0)
  -- a lower rank's test copy stays in their addon, as a raider's real copy would
  local other = guild()
  local ness = other.add("Ness Coyle")
  local mirelle = other.add("Mirelle Dunmore")
  other.world.advance(70)
  eq(mirelle.test.prio()[1], "Test: a test copy of the priorities (14 priorities) stays in your addon: only an officer's copy goes to the guild.")
  other.world.advance(120)
  eq(copyId(ness), nil)
  eq(#sent(other, "Ness Coyle", "IMPrioT1", "W"), 0)
end)

test("with the audience set to officers, the test copy goes to officers only, as a real copy does", function()
  local scene = guild({ audience = "officers" })
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  eq(jorren.test.prio()[1], "Test: a test copy of the priorities (14 priorities); the officers' addons take it in a few seconds.")
  scene.world.advance(600)
  is_true(copyId(bram) ~= nil)
  eq(copyId(mirelle), nil)
  eq(#sent(scene, "Mirelle Dunmore", "IMPrioT1", "W"), 0)
end)

test("a test copy never replaces a real copy, and a real copy that comes in drops the test copy for good", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(20)
  eq(bram.db.night.id, "n-7fq2kd91xw")
  local night = deepCopy(bram.db.night)
  jorren.test.prio()
  scene.world.advance(30)
  -- Bram holds both: the night as it was, and the test copy beside it; /im sync says the tab shows the real one
  deep_eq(bram.db.night, night)
  is_true(copyId(bram) ~= nil)
  local line = bram.test.status(scene.server(), true)[1]
  is_true(string.find(line, "a test copy from Jorren Ashvale (expires in 24 h); the Priorities tab shows your real copy.", 1, true) ~= nil)
  -- a newer real copy comes in: the test copy goes everywhere it came, and is not taken again
  scene.world.advance(40)
  scene.paste(jorren, SCOPED)
  scene.world.advance(30)
  eq(tobin.db.night.id, "n-8hr3le02yz")
  eq(copyId(tobin), nil)
  eq(copyId(bram), nil)
  eq(copyId(jorren), nil)
  scene.world.advance(1200)
  eq(copyId(tobin), nil)
  -- the import refuses a test copy pasted as a night
  local text = jorren.ns.Night.encode({ schema = 1, id = "n-zzz", at = BASE, by = "IntrepidManager/0.0.49 test", phase = 1,
    roster = {}, priorities = {} })
  local answer = tobin.exchange.importNight(tobin.ns.Night.read(text))
  eq(answer.ok, false)
  eq(tobin.db.night.id, "n-8hr3le02yz")
end)

test("a real copy that reaches the maker of a test copy clears it everywhere, also where a real copy was held already", function()
  local scene = guild()
  local bram = scene.add("Bram Tollet")
  local tobin = scene.add("Tobin Ashvale")
  local ness = scene.add("Ness Coyle")
  scene.world.advance(70)
  scene.paste(bram, SMALL)
  scene.world.advance(60)
  eq(tobin.db.night.id, "n-7fq2kd91xw")
  eq(ness.db.night.id, "n-7fq2kd91xw")
  -- Jorren logs in with no real copy and makes a test copy at once; everyone takes it before the real copy reaches him
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(2)
  jorren.test.prio()
  scene.world.advance(30)
  eq(jorren.db.night, nil)
  local made = copyId(jorren)
  eq(copyId(ness), made)
  -- Ness logs off holding it
  local saved = deepCopy(ness.db)
  scene.leave(ness)
  scene.world.advance(60)
  eq(jorren.db.night.id, "n-7fq2kd91xw")
  eq(copyId(jorren), nil)
  -- Bram and Tobin held the real copy all along, so no real copy came to them: the tombstone copy takes the test copy away (the
  -- same id as the copy they asked for a moment ago: asked for again within the real sync's waits, a few minutes)
  scene.world.advance(600)
  eq(copyId(bram), nil)
  eq(copyId(tobin), nil)
  is_true(said(tobin, "Test: the test copy of the priorities was cleared, from "))
  eq(#bram.test.status(scene.server(), true), 0)
  eq(jorren.test.clear()[1], "Test: nothing to clear.")
  -- the tombstone copy keeps going round: Ness logs in later still holding the test copy, and drops it too
  local back = scene.add("Ness Coyle", { db = saved })
  eq(copyId(back), made)
  scene.world.advance(120)
  eq(copyId(back), nil)
  eq(back.db.night.id, "n-7fq2kd91xw")
end)

test("a test copy that comes by the real priority sync is refused when read, and the real copies keep coming", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(70)
  -- Bram's night is a test copy (what an older build's import of a test copy's text leaves), dated 4 minutes ahead
  -- (a copy further ahead than 5 minutes is not even asked for: prio_sync_test)
  local Night, sample = bram.ns.Night, bram.ns.UI.Sample.prioritiesNight()
  local future = scene.server() + 4 * 60
  local text = Night.encode({ schema = 1, id = "n-tpu9zz-k3p9", at = future, by = "IntrepidManager/0.0.49 test", phase = 1,
    roster = sample.roster, bosses = sample.bosses, zones = sample.zones, priorities = sample.priorities })
  bram.db.night = { id = "n-tpu9zz-k3p9", at = future, text = text }
  bram.prio.imported()
  scene.world.advance(60)
  eq(tobin.db.night, nil)
  is_true(tobin.prio.stats().refused >= 1)
  -- a real copy, older than that one's time: it still comes in, and nothing waits for a loot session
  scene.paste(jorren, SMALL)
  scene.world.advance(600)
  eq(tobin.db.night and tobin.db.night.id, "n-7fq2kd91xw")
  for _, line in ipairs(tobin.prio.status(scene.server())) do is_true(string.find(line, "waits", 1, true) == nil) end
end)

test("/im sync test clear takes the maker's test awards and test copy away everywhere; anyone can drop what they hold", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.test.awards()
  jorren.test.awards()
  jorren.test.prio()
  scene.world.advance(120)
  eq(testAwards(bram), 6)
  eq(testAwards(jorren), 3)
  is_true(copyId(mirelle) ~= nil)
  is_true(copyId(bram) ~= nil)
  eq(jorren.test.clear()[1], "Test: cleared your 3 test awards, 3 test awards from other addons and your test copy; the other addons "
    .. "drop yours within a few minutes.")
  scene.world.advance(300)
  -- Bram keeps Mirelle's, Jorren's went; the test copy went from both
  local n, held = testAwards(bram)
  eq(n, 3)
  for _, award in pairs(held) do eq(award.master, "Mirelle Dunmore") end
  eq(copyId(bram), nil)
  eq(copyId(mirelle), nil)
  is_true(said(mirelle, "Test: the test copy of the priorities was cleared, from Jorren Ashvale's addon."))
  -- Jorren takes nothing made before his clear again, whoever says hello
  eq(testAwards(jorren), 0)
  mirelle.test.awardSync.hello("j")
  scene.world.advance(300)
  eq(testAwards(jorren), 0)
  -- Bram drops what he holds; nothing of his travels
  eq(bram.test.clear()[1], "Test: cleared 3 test awards from other addons.")
  eq(testAwards(bram), 0)
  eq(bram.test.clear()[1], "Test: nothing to clear.")
  -- the loot master below Officer Alt takes hers back
  eq(mirelle.test.clear()[1], "Test: cleared your 3 test awards; the other addons drop yours within a few minutes.")
  eq(#mirelle.test.list(), 0)
  eq(mirelle.test.clear()[1], "Test: nothing to clear.")
end)

test("a maker's clear never takes away another officer's later test copy", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local ness = scene.add("Ness Coyle")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(70)
  jorren.test.prio()
  scene.world.advance(40)
  ness.test.prio()
  scene.world.advance(40)
  local nessCopy = copyId(ness)
  eq(copyId(tobin), nessCopy)
  jorren.test.clear() -- (Jorren holds Ness's copy now: he drops it, and has no copy of his own to clear)
  scene.world.advance(600)
  eq(copyId(tobin), nessCopy)
  -- Ness clears: her tombstone copy goes round, and takes hers away
  ness.test.clear()
  scene.world.advance(600)
  eq(copyId(tobin), nil)
end)

test("test awards and the test copy go 24 hours after they were made, while running and at login; tombstones a day later", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.test.awards()
  jorren.test.prio()
  scene.world.advance(120)
  eq(testAwards(jorren), 3)
  is_true(copyId(bram) ~= nil)
  local status = jorren.test.status(scene.server() + 3600)
  eq(status[1], "Test: 3 test awards from Mirelle Dunmore, your test copy (the first expires in 23 h).")
  -- a day later, while running: gone at the next look (every 5 minutes)
  scene.shift = DAY
  scene.world.advance(310)
  eq(testAwards(jorren), 0)
  eq(copyId(bram), nil)
  eq(#mirelle.test.list(), 0)
  eq(#jorren.test.status(scene.server()), 0)
  -- an addon that logs in with yesterday's test data drops it at login
  local saved = { synctest = deepCopy(bram.db.synctest) }
  saved.synctest.own = { { id = "t-old-1", rev = BASE, session = "t-old", at = BASE, date = "2026-12-09", itemId = 25, item = "x",
    to = "Ness Coyle", decision = "other", label = "TEST", master = "Ness Coyle", delivery = { state = "assigned" }, test = true } }
  saved.synctest.tombs = { ["t-old-2"] = { session = "t-old", at = BASE, gone = BASE + 60, master = "Ness Coyle" } }
  local ness = scene.add("Ness Coyle", { db = saved })
  eq(#ness.db.synctest.own, 0)
  eq(ness.db.synctest.tombs["t-old-2"] ~= nil, true) -- (a tombstone lives a day longer)
  scene.shift = 2 * DAY
  scene.world.advance(310)
  eq(next(ness.db.synctest.tombs), nil)
end)

test("bounded: three awards a run, 30 held from all senders together, the oldest first; one test copy", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local ness = scene.add("Ness Coyle")
  scene.world.advance(100)
  for _ = 1, 6 do
    mirelle.test.awards()
    ness.test.awards()
    scene.world.advance(2)
  end
  scene.world.advance(300)
  eq(testAwards(jorren), 30)
  local _, held = testAwards(jorren)
  local oldest = mirelle.db.synctest.own[1].session
  for _, award in pairs(held) do is_true(award.session ~= oldest or award.master ~= "Mirelle Dunmore") end
  -- your own (a loot master below Officer Alt holds no others'): past 30, the oldest session is taken back (a tombstone, so it goes
  -- from the officers' addons too)
  for _ = 1, 5 do mirelle.test.awards() end
  eq(#mirelle.db.synctest.own, 30)
  is_true(mirelle.db.synctest.tombs[oldest .. "-1"] ~= nil)
  -- one test copy held: the newest
  jorren.test.prio()
  scene.world.advance(40)
  ness.test.prio()
  scene.world.advance(40)
  eq(copyId(mirelle), copyId(ness))
end)

test("an officer's own test awards count in the 30 with the others': the oldest sessions go first, whosever they are", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local ness = scene.add("Ness Coyle")
  scene.world.advance(100)
  jorren.test.awards()
  local first = jorren.db.synctest.own[1].session
  scene.world.advance(2)
  for _ = 1, 5 do
    mirelle.test.awards()
    ness.test.awards()
    scene.world.advance(2)
  end
  scene.world.advance(300)
  -- 33 made: Jorren's own session was the oldest, so it was taken back, everywhere
  eq(#jorren.test.list(), 30)
  eq(#jorren.db.synctest.own, 0)
  is_true(jorren.db.synctest.tombs[first .. "-1"] ~= nil)
  eq(#ness.test.list(), 30)
  for _, award in ipairs(ness.test.list()) do is_true(award.session ~= first) end
  -- a new run of his: now another addon's oldest session goes from his store
  local _, before = testAwards(jorren)
  local oldest
  for _, award in pairs(before) do
    if not oldest or award.at < oldest.at or (award.at == oldest.at and award.session < oldest.session) then oldest = award end
  end
  jorren.test.awards()
  eq(#jorren.test.list(), 30)
  eq(#jorren.db.synctest.own, 3)
  local n, held = testAwards(jorren)
  eq(n, 27)
  for _, award in pairs(held) do is_true(award.session ~= oldest.session) end
  -- and it stays so after the officers' addons speak again
  scene.world.advance(600)
  eq(#jorren.test.list(), 30)
  eq(#ness.test.list(), 30)
end)

test("the real syncs go first: the test one sends nothing while the real receipts sync sends", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  -- a night of real awards with long notes, and test awards, at the same moment
  for session = 1, 3 do
    scene.world.advance(1) -- (a session of its own: a new second)
    mirelle.key = "k" .. session
    mirelle.exchange.beginSession(mirelle.key)
    for n = 1, 5 do
      local record = scene.award(mirelle, n, "Item " .. session .. "-" .. n, "Tobin Ashvale")
      record.note = string.rep("A long note to make the strings long. ", 10)
    end
  end
  mirelle.test.awards()
  scene.world.advance(300)
  eq(testAwards(jorren), 3)
  eq(#jorren.store.list(), 15)
  local realParts, testParts = sent(scene, "Mirelle Dunmore", "IMAwards1", "P"), sent(scene, "Mirelle Dunmore", "IMAwardsT1", "P")
  is_true(#realParts > 10 and #testParts > 0)
  is_true(realParts[#realParts].t < testParts[1].t)
  -- five a second at most, whatever the prefix
  for _, list in ipairs({ realParts, testParts }) do
    for i = 6, #list do is_true(list[i].t - list[i - 5].t >= 0.99) end
  end
  -- and the real receipts never held a test award, nor the test store a real one
  for _, award in ipairs(jorren.store.list()) do eq(award.test, nil) end
  for _, award in ipairs(jorren.test.list()) do is_true(award.test) end
end)

test("a boss fight and the loot master's own loot session pause the test sending, as they pause the real one", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.open = true
  mirelle.test.awards()
  scene.world.advance(120)
  eq(#sent(scene, "Mirelle Dunmore", "IMAwardsT1"), 0)
  eq(testAwards(jorren), 0)
  mirelle.open = false
  mirelle.client.encounter = true
  scene.world.advance(120)
  eq(#sent(scene, "Mirelle Dunmore", "IMAwardsT1"), 0)
  mirelle.client.encounter = false
  scene.world.advance(60)
  eq(testAwards(jorren), 3)
end)

test("a test copy that comes in during this player's own loot session waits for it to end, as a real copy does", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  mirelle.open = true
  jorren.test.prio()
  scene.world.advance(60)
  eq(copyId(mirelle), nil)
  local waits = false
  for _, line in ipairs(mirelle.test.prioSync.status()) do
    if line == "A newer copy waits for the loot session to end." then waits = true end
  end
  is_true(waits)
  eq(#sent(scene, "Mirelle Dunmore", "IMPrioT1", "W"), 1) -- (it came whole: it is tried again, never asked for again)
  mirelle.open = false
  scene.world.advance(40)
  eq(copyId(mirelle), copyId(jorren))
  is_true(said(mirelle, "Test: a test copy of the priorities from Jorren Ashvale's addon."))
  eq(#sent(scene, "Mirelle Dunmore", "IMPrioT1", "W"), 1)
end)

test("an officer who went quiet is asked again later, the wait doubling, as the real sync does", function()
  local lost = true
  local scene = guild({ world = { drop = function(delivery)
    return lost and delivery.prefix == "IMAwardsT1" and string.sub(delivery.text, 1, 2) == "P~"
  end } })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(100)
  mirelle.test.awards()
  scene.world.advance(3000)
  local asks = #sent(scene, "Jorren Ashvale", "IMAwardsT1", "I")
  is_true(asks >= 3 and asks <= 8)
  eq(testAwards(jorren), 0)
  lost = false
  scene.world.advance(1000)
  eq(testAwards(jorren), 3)
end)

test("odd test messages are ignored, and each sync hears only its own prefix", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(30)
  local test = jorren.test
  for _, text in ipairs({ "H~2~abcdef01~1~j", "H~1~not hex!~1~j", "P~1~b1~1~1~IM1:awards", "W~1~bad id!,,", "I~1~" }) do
    test.awardSync.onMessage("IMAwardsT1", text, "GUILD", "Bram Tollet")
    test.awardSync.onMessage("IMAwardsT1", text, "WHISPER", "Bram Tollet")
  end
  test.prioSync.onMessage("IMPrioT1", "D~1~x~1~1~abc", "WHISPER", "Bram Tollet")
  test.prioSync.onMessage("IMPrioT1", "H~1~x~zz", "GUILD", "")
  -- a real message to the test sync, and a test one to the real sync, change nothing
  test.awardSync.onMessage("IMAwards1", "H~1~abcdef01~1~j", "GUILD", "Bram Tollet")
  jorren.real.onMessage("IMAwardsT1", "H~1~abcdef01~1~j", "GUILD", "Bram Tollet")
  jorren.prio.onMessage("IMPrioT1", "H~1~n-x~" .. BASE, "GUILD", "Bram Tollet")
  scene.world.advance(60)
  eq(testAwards(jorren), 0)
  eq(jorren.db.collected, nil)
  eq(test.awardSync.stats().errors, nil)
  eq(#sent(scene, "Jorren Ashvale", "IMAwards1", "I") + #sent(scene, "Jorren Ashvale", "IMPrio1", "W"), 0)
end)

test("/im sync adds one line about the test data held, and none when there is none", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet")
  local mirelle = scene.add("Mirelle Dunmore")
  eq(#jorren.test.status(scene.server()), 0)
  scene.world.advance(100)
  mirelle.test.awards()
  bram.test.prio()
  scene.world.advance(120)
  eq(jorren.test.status(scene.server())[1], "Test: 3 test awards from Mirelle Dunmore, a test copy from Bram Tollet (the first expires in 24 h).")
  eq(mirelle.test.status(scene.server() + 40 * 60)[1], "Test: your 3 test awards, a test copy from Bram Tollet (the first expires in 24 h).")
  eq(bram.test.status(scene.server() + 23.5 * 3600)[1],
    "Test: 3 test awards from Mirelle Dunmore, your test copy (the first expires in 28 min).")
  local copy = jorren.test.copy()
  eq(jorren.ns.Net.SyncTest.headline(copy, scene.server() + 3600, #copy.night.priorities), "TEST copy, 23 h left: 14 priorities.")
end)

test("the test copy waits for the real copy going out, pauses in a boss fight, and no part is longer than the game takes", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local tobin = scene.add("Tobin Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  -- a real copy pasted and a test copy made at the same moment: every part of the real one goes first
  scene.paste(jorren, SMALL)
  jorren.test.prio()
  scene.world.advance(60)
  eq(tobin.db.night.id, "n-7fq2kd91xw")
  is_true(copyId(tobin) ~= nil)
  is_true(copyId(mirelle) ~= nil)
  local real, test = sent(scene, "Jorren Ashvale", "IMPrio1", "D"), sent(scene, "Jorren Ashvale", "IMPrioT1", "D")
  is_true(#real > 0 and #test > 0)
  is_true(real[#real].t < test[1].t)
  for i = 6, #test do is_true(test[i].t - test[i - 5].t >= 0.99) end
  for _, each in ipairs(scene.sends) do is_true(#each.text <= 255) end
  -- a newer test copy during a boss fight: nothing goes until it ends
  scene.world.advance(40)
  jorren.client.encounter = true
  jorren.test.prio()
  local before = #sent(scene, "Jorren Ashvale", "IMPrioT1")
  scene.world.advance(60)
  eq(#sent(scene, "Jorren Ashvale", "IMPrioT1"), before)
  jorren.client.encounter = false
  scene.world.advance(60)
  eq(copyId(tobin), copyId(jorren))
end)
