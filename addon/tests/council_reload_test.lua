-- A loot session across a /reload (IntrepidManager/game/CouncilSession.lua with game/Exchange.lua; the loot owner's decisions 2a to 5a
-- of 2026-11-15). Stand-in games exchange the messages through the fake server (tests/support/fake_chat.lua); a /reload is a new
-- stand-in game for the same player, on the saved variables as the game writes and reads them (tests/support/saved_variables.lua),
-- and nothing sent to the player while it is away arrives. The loot master is a Member of the guild, one raider an Officer Alt (on
-- the council), the others Initiates. Invented names, guild and items only.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")
local FakeTrade = dofile("tests/support/fake_trade.lua")
local Saved = dofile("tests/support/saved_variables.lua")

local GUILD = "Test Guild"
local MASTER, OFFICER, RAIDER, QUIET, LATE = "Jorren Ashvale", "Bram Tollet", "Mirelle Dunmore", "Orrin Vale", "Ness Coyle"
local RANKS = { [MASTER] = { "Member", 4 }, [OFFICER] = { "Officer Alt", 2 } }
local HOURS = 3600
local START = 1796866200 -- the stand-in clock at the start: 2026-12-10 01:30 UTC
local RAID = { id = "raid-20261209", date = "2026-12-09", name = "Molten Core" }

local function link(id) return "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[Thing " .. id .. "]|h|r" end

-- The addon of one player in `game` (just joined, or joined again after a /reload), on the saved variables mine.db.
local function boot(scene, mine, game)
  local env = game.env
  env.C_Item = {
    GetItemInfo = function(item)
      local id = tonumber(string.match(item, "item:(%d+)"))
      return "Thing " .. id, link(id)
    end,
  }
  -- (the game's GetTime is the computer's uptime, not the server's clock)
  if mine.uptime then env.GetTime = function() return game.clock - mine.uptime end end
  if mine.bags then mine.trade = FakeTrade.install(game, { bags = mine.bags }) end
  local ns = {}
  load_core(ns, "Names", "Council", "Votes", "Version", "Crc32", "Json", "Envelope", "Ids", "Check", "Night", "Awards", "History")
  for _, file in ipairs({ "net/CouncilWire", "net/Outbox", "game/Bags", "game/Trade", "game/Exchange", "game/CouncilSession" }) do
    game.load("IntrepidManager/" .. file .. ".lua", ns)
  end
  mine.game, mine.ns, mine.said, mine.events = game, ns, {}, {}
  if mine.name == MASTER then
    -- (four random characters a load: each load of the addon has its own)
    mine.exchange = ns.Game.Exchange.new({
      db = mine.db, version = "0.0.31", sessionOpen = function() return mine.council.sessionOpen() end,
      random = function(n)
        scene.rolls = (scene.rolls or 0) + 1
        return (scene.rolls % n) + 1
      end,
    })
  end
  mine.council = ns.Game.CouncilSession.new({
    out = function(text) mine.said[#mine.said + 1] = text end, db = mine.db, version = mine.version or "0.0.31",
    sid = mine.name == MASTER and "ml" or "rd", exchange = mine.exchange,
  })
  for _, hook in ipairs({ "onOffer", "onOfferChanged", "onOpen", "onVotingOpen", "onQueueChanged", "onEnd" }) do
    mine.council.hooks[hook] = function(...) mine.events[#mine.events + 1] = { hook, ... } end
  end
  mine.council.listen()
  return mine
end

-- A player who joins the group now, with a fresh game on the world's clock.
local function join(scene, name, options)
  options = options or {}
  local mine = { name = name, db = {}, bags = options.bags, version = options.version }
  local game = UI.new({ clock = START + scene.world.time })
  mine.joined = scene.world.join(game, name)
  local rank = RANKS[name] or { "Initiate", 6 }
  mine.joined.guild = { name = GUILD, rank = rank[1], index = rank[2] }
  mine.joined.class = options.class
  boot(scene, mine, game)
  scene[name] = mine
  return mine
end

-- The loot master, the officer's alt and a raider in one party (options.quiet: a fourth who never answers; options.alone: nobody in a
-- group), with options.bags in the loot master's bags.
local function group(options)
  options = options or {}
  local scene = { world = FakeChat.new() }
  scene.master = join(scene, MASTER, { bags = options.bags })
  scene.officer = join(scene, OFFICER)
  scene.raider = join(scene, RAIDER, { version = options.raiderVersion })
  if options.quiet then scene.quiet = join(scene, QUIET) end
  if options.alone then
    for _, client in ipairs(scene.world.clients) do client.inGroup = false end
  end
  return scene
end

-- A /reload (or a disconnect and a login) of one player: the game writes the saved variables and that game stops; `away` seconds pass
-- for the others, and what is sent to the player meanwhile is lost (`during()` runs then); the addon loads again on what the game
-- wrote and the player logs in: PLAYER_LOGIN brings the session back, then the loading screen ends (PLAYER_ENTERING_WORLD).
-- options.uptime: the new game's GetTime runs that many seconds behind the server's clock.
local function reload(scene, mine, options)
  options = options or {}
  local saved = Saved.roundTrip(mine.db)
  local gone = UI.new({ clock = mine.game.clock })
  scene.world.rejoin(mine.joined, gone)
  if options.during then options.during() end
  local away = options.away or 0
  if away > 0 then scene.world.advance(away, away > 60 and 10 or nil) end
  mine.db, mine.uptime = options.edit and options.edit(saved) or saved, options.uptime
  local game = UI.new({ clock = gone.clock })
  scene.world.rejoin(mine.joined, game)
  boot(scene, mine, game)
  mine.council.restore()
  game.send("PLAYER_ENTERING_WORLD")
  return mine
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local function count(mine, text)
  local n = 0
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then n = n + 1 end
  end
  return n
end

-- The number right after `text` in a line of the chat, or nil. (The seconds left after a /reload may be one off: GetServerTime has
-- whole seconds only.)
local function numberAfter(mine, text)
  for _, line in ipairs(mine.said) do
    local first, last = string.find(line, text, 1, true)
    if first then return tonumber(string.match(string.sub(line, last + 1), "^(%d+)")) end
  end
end

local function near(actual, expected)
  if type(actual) ~= "number" or math.abs(actual - expected) > 1 then
    error("expected " .. tostring(expected) .. " (or one off), got " .. tostring(actual), 2)
  end
end

local function events(mine, hook)
  local n = 0
  for _, event in ipairs(mine.events) do
    if event[1] == hook then n = n + 1 end
  end
  return n
end

local function start(scene, seconds, ...)
  local text = ""
  for _, id in ipairs({ ... }) do text = text .. link(id) .. " " end
  scene.master.council.command("add " .. text)
  scene.master.council.command("start " .. seconds)
end

-- The rows of item n in the loot master's window, as "who label votes".
local function rows(mine, n)
  local lines = {}
  for _, row in ipairs(mine.council.rowsModel(n)) do
    lines[#lines + 1] = row.who .. " " .. row.label .. " " .. (row.votes or 0) .. (row.note ~= "" and (" (" .. row.note .. ")") or "")
  end
  return lines
end

-- The messages of one kind ("R", "W", "I", "C") that went from `from` to `to` after delivery number `after`, as "kind chat".
local function sent(scene, from, to, kind, after)
  local list = {}
  for i = (after or 0) + 1, #scene.world.delivered do
    local delivery = scene.world.delivered[i]
    if delivery.from == from and delivery.to == to and string.sub(delivery.text, 1, 1) == kind then
      list[#list + 1] = delivery.chat .. " " .. delivery.text
    end
  end
  return list
end

local function liveRecords(log)
  local list = {}
  for _, record in ipairs(log) do
    if record.status ~= "removed" then list[#list + 1] = record end
  end
  return list
end

-- A /reload in two steps, for two players away at once: the game writes the saved variables and that game stops now; the function
-- returned loads the addon again on what the game wrote and logs in (as reload does).
local function leave(scene, mine)
  local saved = Saved.roundTrip(mine.db)
  local gone = UI.new({ clock = mine.game.clock })
  scene.world.rejoin(mine.joined, gone)
  return function()
    mine.db = saved
    local game = UI.new({ clock = gone.clock })
    scene.world.rejoin(mine.joined, game)
    boot(scene, mine, game)
    mine.council.restore()
    game.send("PLAYER_ENTERING_WORLD")
  end
end

test("after the loot master's /reload the whole session comes back: items, answers and notes, votes, council, awards, hand-out list, filed under", function()
  local scene = group()
  local master, officer, raider = scene.master, scene.officer, scene.raider
  master.db.night = { id = "n-test", at = START - 2 * HOURS, phase = 2, raid = RAID, roster = {}, priorities = {} }
  start(scene, 120, 101, 102, 103)
  scene.world.advance(1)
  raider.council.respond("1 up my first ring")
  raider.council.respond("2 bis")
  officer.council.respond("1 bis for my tank set")
  scene.world.advance(1)
  officer.council.vote(1, RAIDER)
  scene.world.advance(1)
  master.council.award(2, RAIDER)
  master.council.award(3, "disenchant")
  master.council.trade("disenchant")
  scene.world.advance(4)
  local before = master.council.masterModel()
  local rowsBefore = rows(master, 1)
  local id = master.council.session().id
  reload(scene, master, { uptime = 50000 })
  near(numberAfter(master, "your loot session of 1:30 AM is back: 3 items, 2 awarded, 1 to hand out, "), 113)
  is_true(said(master, " seconds left to answer."))
  eq(events(master, "onOpen"), 1) -- the main window opens on Loot session
  eq(events(master, "onOffer"), 3) -- and the loot master's own answer window
  local session = master.council.session()
  eq(session.id, id)
  eq(session.state, "running")
  local model = master.council.masterModel()
  near(model.remaining, 113)
  eq(model.pending, 1)
  eq(model.items[2].winner, RAIDER)
  eq(model.items[3].winner, "Disenchant")
  eq(model.items[3].given, true)
  eq(model.councilSize, before.councilSize)
  eq(model.items[1].voted, 1)
  eq(model.hellos, before.hellos)
  eq(model.answers, before.answers)
  eq(model.expected, before.expected)
  deep_eq(model.filed, before.filed)
  eq(model.filed.name, "Molten Core")
  deep_eq(rows(master, 1), rowsBefore)
  deep_eq(rows(master, 1), { "Bram Tollet Best in slot 0 (for my tank set)", "Mirelle Dunmore Upgrade 1 (my first ring)", "(you) Waiting 0" })
  eq(master.council.rowsModel(1)[1].class, nil)
  -- the session goes on: the time runs out, and the awards carry the night's raid and phase
  scene.world.advance(120)
  is_true(said(master, "over (time is up): 2 raiders answered."))
  master.council.award(1, OFFICER)
  local log = master.exchange.log()
  eq(#log, 3)
  for _, record in ipairs(log) do
    eq(record.raid, "raid-20261209")
    eq(record.phase, 2)
  end
  eq(master.db.council.errorCount, nil)
  eq(master.db.council.exchangeErrors, nil)
end)

test("after a /reload Award on an item awarded before changes that award (same id, a higher rev), take-back and Trade work, and numbering goes on", function()
  local scene = group({ bags = { [0] = { [1] = { id = 101, name = "Thing 101" }, [2] = { id = 102, name = "Thing 102" } } } })
  local master, raider = scene.master, scene.raider
  start(scene, 30, 101, 102)
  master.council.respond("2 up") -- (the session asks for "start 30" with no night: it starts under the date only below)
  eq(master.council.session().state, "building")
  master.council.command("start 30 date")
  scene.world.advance(1)
  raider.council.respond("1 bis")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  master.council.award(2, RAIDER)
  scene.world.advance(40) -- the time is up: the hand-out list waits
  eq(master.council.session().state, "closed")
  local log = master.exchange.log()
  eq(#log, 2)
  local first, second = log[1], log[2]
  local firstRev, secondRev = first.rev, second.rev
  is_true(string.find(first.id, "-1$") ~= nil)
  reload(scene, master, { away = 30 })
  is_true(said(master, "your loot session of 1:30 AM is back: 2 items, 2 awarded, 2 to hand out."))
  eq(events(master, "onOpen"), 1)
  log = master.exchange.log()
  first, second = log[1], log[2]
  -- Award again: the award the item had is removed (the same id, a higher rev) and the new one goes on with the session's numbering
  master.council.award(1, MASTER)
  eq(#log, 3)
  eq(first.status, "removed")
  is_true(first.rev > firstRev)
  eq(log[3].session, first.session)
  eq(log[3].id, first.session .. "-3")
  eq(#liveRecords(log), 2)
  -- take-back: the same award again, removed with a higher rev
  master.council.unaward(2)
  eq(second.status, "removed")
  is_true(second.rev > secondRev)
  eq(#liveRecords(log), 1)
  -- awarded again, then traded: that award is marked received
  master.council.award(2, RAIDER)
  eq(log[4].id, first.session .. "-4")
  master.council.trade(RAIDER)
  scene.world.advance(2)
  is_true(master.trade.slots[1] ~= nil and string.find(master.trade.slots[1], "Hitem:102:", 1, true) ~= nil)
  local rev = log[4].rev
  master.trade.accept()
  scene.world.advance(2)
  eq(log[4].delivery.state, "received")
  is_true(log[4].rev > rev)
  eq(master.council.masterModel().items[2].given, true)
  eq(#log, 4)
  eq(#liveRecords(log), 2)
  -- the item kept by the loot master: marked given by hand
  master.council.trade("(you)")
  eq(master.council.masterModel().pending, 0)
  eq(log[3].delivery.state, "received")
  eq(#log, 4)
  -- a new session after it gets a new id of its own (this load's random part)
  master.council.command("new")
  eq(master.db.live, nil)
  start(scene, 30, 101)
  master.council.command("start 30 date")
  is_true(master.council.session().id ~= nil)
  master.council.award(1, RAIDER)
  is_true(log[5].session ~= first.session)
  eq(string.match(log[5].id, "%-(%d+)$"), "1")
end)

test("the countdown goes on across a /reload: offers keep their end in server time, and offers whose time ran out meanwhile are over", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  start(scene, 60, 101, 102)
  master.council.command("start 60 date")
  scene.world.advance(1)
  raider.council.respond("1 up")
  master.council.respond("2 os mine")
  scene.world.advance(9)
  -- a /reload: the game's GetTime is another clock afterwards
  reload(scene, master, { uptime = 123456 })
  near(master.council.session().remaining(), 50)
  local offers = master.council.offerModel().rows
  eq(#offers, 2)
  near(offers[1].remaining, 50)
  eq(offers[2].myCode, "o")
  eq(offers[2].myNote, "mine")
  eq(math.abs(raider.council.offerModel().rows[1].remaining - offers[1].remaining) <= 1, true)
  -- a disconnect of two minutes: the time ran out meanwhile, and the session is over with its answers kept
  reload(scene, master, { away = 120 })
  is_true(said(master, "your loot session of 1:30 AM is back: 2 items, 0 awarded, 0 to hand out, 0 seconds left to answer."))
  scene.world.advance(4)
  is_true(said(master, "over (time is up): 2 raiders answered."))
  eq(master.council.session().state, "closed")
  deep_eq(rows(master, 1), { "Mirelle Dunmore Upgrade 0", "(you) No response 0", "Bram Tollet No response 0" })
  eq(#master.council.offerModel().rows, 2)
  eq(master.council.offerModel().rows[1].state, "closed")
end)

test("after the loot master's /reload the offers go to the group again: answers and votes come again by themselves, nothing counts twice", function()
  local scene = group({ quiet = true })
  local master, officer, raider, quiet = scene.master, scene.officer, scene.raider, scene.quiet
  start(scene, 90, 101, 102)
  master.council.command("start 90 date")
  scene.world.advance(1)
  raider.council.respond("1 up my first ring")
  officer.council.respond("2 bis")
  scene.world.advance(1)
  officer.council.vote(1, RAIDER)
  scene.world.advance(1)
  eq(count(master, "Mirelle Dunmore answered"), 1)
  -- the loot master reloads; what the raiders send meanwhile is lost
  reload(scene, master, { away = 3, during = function()
    raider.council.respond("2 os if nobody needs it")
    scene.world.advance(1)
    officer.council.vote(2, RAIDER)
  end })
  eq(master.council.session().counts(2).total, 1) -- only the officer's answer reached the file
  eq(master.council.masterModel().items[2].voted, 0)
  local quietBefore = quiet.council.offerModel().rows[1].remaining
  local mark = #scene.world.delivered
  scene.world.advance(5)
  is_true(said(master, "the open offers went to the group again (8"))
  -- the raider's client sent both answers again, by whisper, without a click; the officer the votes; the quiet raider nothing
  deep_eq(sent(scene, RAIDER, MASTER, "R", mark), { "WHISPER R~1~ml1~1~u~~~my first ring", "WHISPER R~1~ml1~2~o~~~if nobody needs it" })
  deep_eq(sent(scene, OFFICER, MASTER, "W", mark), { "WHISPER W~1~ml1~1~Mirelle Dunmore", "WHISPER W~1~ml1~2~Mirelle Dunmore" })
  deep_eq(sent(scene, OFFICER, MASTER, "R", mark), { "WHISPER R~1~ml1~2~b~~~" })
  deep_eq(sent(scene, QUIET, MASTER, "R", mark), {})
  eq(count(raider, "offers 2 items"), 1) -- (nothing is said again)
  -- the loot master has everything once
  local session = master.council.session()
  eq(session.counts(1).total, 1)
  eq(session.counts(2).total, 2)
  eq(session.counts(2).o, 1)
  eq(master.council.masterModel().items[1].voted, 1)
  eq(master.council.masterModel().items[2].voted, 1)
  deep_eq(rows(master, 2), { "Bram Tollet Best in slot 0", "Mirelle Dunmore Off-spec 1 (if nobody needs it)", "(you) Waiting 0",
    "Orrin Vale Waiting 0" })
  eq(count(master, "Mirelle Dunmore answered Upgrade"), 0) -- (a repeated answer is not told)
  is_true(said(master, "Mirelle Dunmore answered Off-spec on item 2: if nobody needs it"))
  -- every countdown matches the loot master's
  local left = master.council.session().remaining()
  for _, mine in ipairs({ officer, raider, quiet }) do
    eq(math.abs(mine.council.offerModel().rows[1].remaining - left) <= 1, true)
  end
  is_true(quiet.council.offerModel().rows[1].remaining <= quietBefore)
  eq(quiet.council.offerModel().rows[1].myCode, nil)
  eq(#quiet.said, 2 + 1) -- (offered, items 1 and 2 at the first offer: nothing new was said)
  for _, mine in ipairs({ master, officer, raider, quiet }) do eq(mine.db.council.errorCount, nil) end
end)

test("a raider's /reload brings back the open offers, the answers and notes, and the voting window, for the time left", function()
  local scene = group()
  local master, officer, raider = scene.master, scene.officer, scene.raider
  start(scene, 60, 101, 102)
  master.council.command("start 60 date")
  scene.world.advance(1)
  local sid = raider.council.offerModel().rows[1].sid
  raider.council.respond("1 up my first ring")
  raider.council.setNote(sid, 2, "only if nobody else")
  officer.council.respond("1 bis")
  scene.world.advance(1)
  officer.council.vote(1, RAIDER)
  scene.world.advance(3)
  local raiderRows = raider.council.offerModel().rows
  local officerVoting = officer.council.votingModel()
  local mark = #scene.world.delivered
  reload(scene, raider, { uptime = 7777 })
  near(numberAfter(raider, "the items Jorren Ashvale offers are back: 2 items open, "), 55)
  eq(events(raider, "onOffer"), 1) -- the answer window
  eq(events(raider, "onVotingOpen"), 1) -- and the voting window
  local model = raider.council.offerModel()
  eq(model.master, MASTER)
  eq(#model.rows, 2)
  eq(model.rows[1].myCode, "u")
  eq(model.rows[1].myNote, "my first ring")
  eq(model.rows[1].state, "answered")
  eq(model.rows[2].myCode, nil)
  eq(model.rows[2].note, "only if nobody else")
  near(model.rows[1].remaining, raiderRows[1].remaining)
  -- the officer's voting window comes back as it was
  reload(scene, officer)
  local voting = officer.council.votingModel()
  eq(voting.sid, officerVoting.sid)
  is_true(voting.council)
  eq(voting.state, "running")
  eq(voting.items[1].myVote, RAIDER)
  eq(voting.items[1].voted, 1)
  eq(voting.items[1].candidates, 2)
  eq(#officer.council.votingRows(1), 2)
  -- the answer window works: the draft note goes with the answer, and a changed vote reaches the loot master
  raider.council.answer(2, "o", nil, sid)
  officer.council.vote(1, OFFICER)
  scene.world.advance(4)
  deep_eq(rows(master, 2), { "Mirelle Dunmore Off-spec 0 (only if nobody else)", "(you) Waiting 0", "Bram Tollet Waiting 0" })
  eq(master.council.votingRows(1)[1].votes, 1)
  eq(master.council.votingRows(1)[1].who, OFFICER)
  -- the raider's addon announced itself after the reload: the loot master whispered the open offers, and the answer to item 1 went
  -- again by itself (counted once)
  deep_eq(sent(scene, MASTER, RAIDER, "I", mark), { "WHISPER I~1~ml1~1~2~51~4~item:101::::::::70~Thing 101",
    "WHISPER I~1~ml1~2~2~51~4~item:102::::::::70~Thing 102" })
  deep_eq(sent(scene, RAIDER, MASTER, "R", mark), { "WHISPER R~1~ml1~2~o~~~only if nobody else", "PARTY R~1~ml1~2~o~~~only if nobody else",
    "WHISPER R~1~ml1~1~u~~~my first ring", "WHISPER R~1~ml1~2~o~~~only if nobody else" })
  eq(master.council.session().counts(1).total, 2)
  -- once the time is up, the raider's saved offers go
  scene.world.advance(60)
  eq(raider.db.live, nil)
  eq(officer.db.live, nil)
end)

test("a raider who joins late gets the council and the open offers by whisper as soon as the loot master's addon hears theirs", function()
  local scene = group()
  local master, officer = scene.master, scene.officer
  start(scene, 60, 101, 102)
  master.council.command("start 60 date")
  scene.world.advance(10)
  local mark = #scene.world.delivered
  local late = join(scene, LATE, { class = "PRIEST" })
  late.game.send("PLAYER_ENTERING_WORLD") -- the addon announces itself a moment after joining the group
  scene.world.advance(4)
  deep_eq(sent(scene, MASTER, LATE, "C", mark), { "WHISPER C~1~ml1~Jorren Ashvale,Bram Tollet" })
  deep_eq(sent(scene, MASTER, LATE, "I", mark), {
    "WHISPER I~1~ml1~1~2~46~4~item:101::::::::70~Thing 101", "WHISPER I~1~ml1~2~2~46~4~item:102::::::::70~Thing 102" })
  is_true(said(late, "Jorren Ashvale offers 2 items, 46 seconds to answer."))
  eq(events(late, "onVotingOpen"), 1)
  -- their answer counts, and the council's voting windows see it
  late.council.respond("2 bis my first chance")
  scene.world.advance(1)
  is_true(said(master, "Ness Coyle answered Best in slot on item 2: my first chance"))
  eq(officer.council.votingRows(2)[1].who, LATE)
  -- their hello came for the session: no second round, and a second announce within a few seconds gets nothing either
  mark = #scene.world.delivered
  master.game.send("CHAT_MSG_ADDON", "IMC1", "V~1~0.0.31", "PARTY", LATE)
  scene.world.advance(1)
  deep_eq(sent(scene, MASTER, LATE, "I", mark), {})
  -- an announce from somebody who is not in the group gets nothing
  master.game.send("CHAT_MSG_ADDON", "IMC1", "V~1~0.0.31", "PARTY", "Tavian Holt")
  scene.world.advance(1)
  eq(#sent(scene, MASTER, "Tavian Holt", "I", mark), 0)
  -- a raider who reloads gets them again, and their answer goes again by itself
  scene.world.advance(10)
  mark = #scene.world.delivered
  reload(scene, late)
  scene.world.advance(4)
  eq(#sent(scene, MASTER, LATE, "I", mark), 2)
  deep_eq(sent(scene, LATE, MASTER, "R", mark), { "WHISPER R~1~ml1~2~b~~~my first chance" })
  eq(master.council.session().counts(2).total, 1)
end)

-- The kinds of message `from` sent `to`, in order, after delivery `after` ("CIIAA": the council, two offers, two awards).
local function kinds(scene, from, to, after)
  local text = ""
  for i = (after or 0) + 1, #scene.world.delivered do
    local delivery = scene.world.delivered[i]
    if delivery.from == from and delivery.to == to then text = text .. string.sub(delivery.text, 1, 1) end
  end
  return text
end

test("a raider who joins late or comes back gets the awards already made after the offers, a take-back made while away included", function()
  local scene = group()
  local master, officer = scene.master, scene.officer
  start(scene, 60, 101, 102)
  master.council.command("start 60 date")
  scene.world.advance(2)
  master.council.award(1, RAIDER) -- while the answer time runs
  scene.world.advance(1)
  -- a raider who joins late: the council, the offers, then every item's award (item 2 has none)
  local mark = #scene.world.delivered
  local late = join(scene, LATE, { class = "PRIEST" })
  late.game.send("PLAYER_ENTERING_WORLD")
  scene.world.advance(4)
  eq(kinds(scene, MASTER, LATE, mark), "CIIAA")
  deep_eq(sent(scene, MASTER, LATE, "A", mark), { "WHISPER A~1~ml1~1~Mirelle Dunmore", "WHISPER A~1~ml1~2~" })
  eq(late.council.votingModel().items[1].winner, RAIDER)
  eq(late.council.votingModel().items[2].winner, nil)
  -- the officer's /reload: the award is taken back while they are away, and their saved session still has it; the whisper takes it back
  reload(scene, officer, { away = 3, during = function() master.council.unaward(1) end })
  scene.world.advance(4)
  eq(officer.council.votingModel().items[1].winner, nil)
  -- the award again, then the loot master's own /reload: the offers go to the group again with the awards made (the item awarded only)
  master.council.award(1, RAIDER)
  scene.world.advance(1)
  mark = #scene.world.delivered
  reload(scene, master)
  scene.world.advance(5)
  deep_eq(sent(scene, MASTER, OFFICER, "A", mark), { "PARTY A~1~ml1~1~Mirelle Dunmore" })
  eq(officer.council.votingModel().items[1].winner, RAIDER)
end)

test("an award whispered by anybody but the loot master changes nothing on a raider's client; from the loot master it does", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  start(scene, 60, 101)
  master.council.command("start 60 date")
  scene.world.advance(2)
  -- a whispered award from the officer (not the loot master) is not read
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "A~1~ml1~1~Bram Tollet", "WHISPER", OFFICER)
  eq(raider.council.votingModel().items[1].winner, nil)
  -- from the loot master by whisper it is
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "A~1~ml1~1~Orrin Vale", "WHISPER", MASTER)
  eq(raider.council.votingModel().items[1].winner, "Orrin Vale")
end)

test("the Decided by setting survives a /reload and a new session: it stays until the loot master changes it", function()
  local scene = group()
  local master = scene.master
  master.council.decide("roll")
  reload(scene, master)
  eq(master.council.masterModel().decision, "roll")
  start(scene, 60, 101)
  master.council.command("start 60 date")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  eq(master.exchange.log()[1].decision, "roll")
end)

test("a saved session goes when the loot master is done with it, or after 12 hours: dropped at login with one line, never restored", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  start(scene, 30, 101, 102)
  master.council.command("start 30 date")
  scene.world.advance(1)
  is_true(raider.db.live ~= nil) -- the raider's offers are kept while they are open
  master.council.award(1, RAIDER)
  master.council.command("end")
  scene.world.advance(1)
  eq(raider.db.live, nil) -- the end arrived: the raider's saved offers go
  is_true(master.db.live ~= nil) -- the hand-out list waits
  -- 12 hours and a minute later, at login: dropped with one line; the award stays in the History
  reload(scene, master, { away = 12 * HOURS + 60 })
  is_true(said(master, "a loot session older than 12 hours was dropped (its awards stay in the History)."))
  eq(count(master, "older than 12 hours"), 1)
  eq(master.council.session(), nil)
  eq(master.db.live, nil)
  eq(#master.exchange.log(), 1)
  eq(events(master, "onOpen"), 0)
  -- and never comes back
  reload(scene, master)
  eq(count(master, "is back"), 0)
  eq(master.council.session(), nil)
  -- New session drops it at once (twice while items wait to be handed out)
  start(scene, 30, 103)
  master.council.command("start 30 date")
  master.council.award(1, RAIDER)
  master.council.command("end")
  master.council.command("new")
  is_true(master.db.live ~= nil)
  master.council.command("new")
  eq(master.db.live, nil)
  reload(scene, master)
  eq(master.council.session(), nil)
  -- a new queue after a session with nothing to hand out drops that session
  start(scene, 30, 104)
  master.council.command("start 30 date")
  master.council.command("end")
  is_true(master.db.live ~= nil)
  start(scene, 30, 105)
  eq(master.db.live, nil)
  -- a raider's offers whose time ran out go too
  master.council.command("start 30 date")
  scene.world.advance(1)
  is_true(raider.db.live ~= nil)
  scene.world.advance(40)
  eq(raider.db.live, nil)
end)

test("a saved session that does not read is dropped with a line, never an error; another layout too; another character's waits", function()
  local scene = group()
  local master = scene.master
  start(scene, 60, 101)
  master.council.command("start 60 date")
  scene.world.advance(1)
  reload(scene, master, { edit = function(db)
    db.live.players["jorren ashvale"].master.items[1].responses = "broken"
    return db
  end })
  is_true(said(master, "your saved loot session could not be read and was dropped (its awards stay in the History)."))
  eq(master.council.session(), nil)
  eq(master.db.live, nil)
  eq(master.db.council.errorCount, nil)
  -- a file from another layout
  master.council.command("add " .. link(102))
  master.council.command("start 60 date")
  reload(scene, master, { edit = function(db)
    db.live.schema = 99
    return db
  end })
  is_true(said(master, "a loot session saved by another build of the addon was dropped (its awards stay in the History)."))
  eq(master.db.live, nil)
  -- nonsense where the session should be: still no error
  for _, broken in ipairs({ "text", { schema = 1, players = "x" }, { schema = 1, players = { ["jorren ashvale"] = { master = { savedAt = START + 99999, id = {} }, raider = 5 } } } }) do
    reload(scene, master, { edit = function(db)
      db.live = broken
      return db
    end })
    eq(master.council.session(), nil)
    eq(master.db.live, nil)
  end
  -- the session of another character on this account waits for them (an alt logged in after a raid)
  master.council.command("add " .. link(103))
  master.council.command("start 60 date")
  local alt = Saved.roundTrip(master.db.live)
  alt.players["kell brightwater"] = alt.players["jorren ashvale"]
  alt.players["jorren ashvale"] = nil
  reload(scene, master, { edit = function(db)
    db.live = alt
    return db
  end })
  eq(master.council.session(), nil)
  is_true(master.db.live.players["kell brightwater"] ~= nil)
  eq(count(master, "is back"), 0)
end)

test("a practice comes back after a /reload and still sends nothing and logs nothing in the awards log", function()
  local scene = group({ alone = true })
  local master = scene.master
  start(scene, "60 practice", 101, 102)
  eq(master.council.masterModel().practice, true)
  master.council.respond("1 up")
  master.council.award(1, MASTER)
  local sends = scene.world.sends
  scene.world.advance(5)
  reload(scene, master)
  near(numberAfter(master, "your practice session of 1:30 AM is back: 2 items, 1 awarded, 1 to hand out, "), 55)
  eq(master.council.masterModel().practice, true)
  eq(master.council.masterModel().filed, nil) -- (a practice has no filed line)
  eq(master.council.offerModel().rows[1].myCode, "u")
  master.council.respond("2 pass")
  master.council.award(2, "guild bank")
  master.council.trade(MASTER)
  scene.world.advance(70)
  is_true(said(master, "over (time is up): 1 raider answered."))
  eq(#master.exchange.log(), 0)
  eq(master.exchange.exportModel(true).count, 0)
  eq(scene.world.sends, sends)
  eq(master.db.council.sessions[1].practice, true)
  -- its awards are in the practice log once each: the award before the /reload, and the one after
  local practice = {}
  for _, record in ipairs(master.exchange.practiceLog()) do practice[#practice + 1] = record.to .. " " .. (record.status or "") end
  deep_eq(practice, { MASTER .. " ", "Guild bank " })
end)

test("a practice saved by 0.0.35 (no awards log state, no solo flag) comes back as a practice: its next awards go to the practice log", function()
  local scene = group({ alone = true })
  local master = scene.master
  start(scene, "60 practice", 101, 102)
  master.council.award(1, MASTER)
  master.db.practice = nil -- (0.0.35 kept no practice log)
  reload(scene, master, { edit = function(saved)
    local mine = saved.live.players["jorren ashvale"].master
    mine.exchange, mine.solo = nil, nil
    return saved
  end })
  eq(master.council.masterModel().practice, true)
  master.council.award(2, "guild bank")
  master.council.award(1, "disenchant")
  eq(#master.exchange.log(), 0)
  local list = {}
  for _, record in ipairs(master.exchange.practiceLog()) do list[#list + 1] = record.to end
  deep_eq(list, { "Guild bank", "Disenchant" })
  eq(master.db.council.exchangeErrors, nil)
end)

test("a practice logged from the loot history comes back after a /reload as a logged session: nothing is sent, its awards are logged", function()
  local scene = group({ alone = true })
  local master = scene.master
  start(scene, "60 practice", 101, 102)
  master.council.award(1, MASTER)
  local practiceId = master.exchange.practiceLog()[1].session
  eq(master.council.logPractice(practiceId, "date"), 1)
  local sends = scene.world.sends
  scene.world.advance(5)
  reload(scene, master)
  near(numberAfter(master, "your loot session of 1:30 AM is back: 2 items, 1 awarded, 1 to hand out, "), 55)
  eq(master.council.masterModel().practice, nil)
  master.council.award(2, "guild bank")
  master.council.award(1, "disenchant") -- the award before the /reload is found again: it is taken back, not doubled
  local list = {}
  for _, record in ipairs(master.exchange.log()) do list[#list + 1] = record.to .. " " .. (record.status or "") end
  deep_eq(list, { MASTER .. " removed", "Guild bank ", "Disenchant " })
  eq(#master.exchange.practiceLog(), 0)
  scene.world.advance(70)
  is_true(said(master, "over (time is up): 0 raiders answered."))
  eq(scene.world.sends, sends)
end)

test("an older build reads the group's offers as before and never sees the whispered ones: the loot master's /reload still reaches it", function()
  -- (an older build is a client whose addon does not read an offer or a council by whisper, as before 0.0.31)
  local scene = group({ raiderVersion = "0.0.30" })
  local master, raider = scene.master, scene.raider
  raider.joined.ignore = function(delivery)
    local kind = string.sub(delivery.text, 1, 1)
    return delivery.chat == "WHISPER" and (kind == "I" or kind == "C")
  end
  start(scene, 90, 101)
  master.council.command("start 90 date")
  scene.world.advance(1)
  -- the old raider reloads and loses its offers (it keeps nothing): its announce brings a whisper it does not read
  local mark = #scene.world.delivered
  reload(scene, raider, { edit = function(db)
    db.live = nil
    return db
  end })
  scene.world.advance(4)
  eq(#sent(scene, MASTER, RAIDER, "I", mark), 1) -- sent, and not read
  eq(#raider.council.offerModel().rows, 0)
  -- the loot master's /reload sends the offers to the group again, which every build reads
  reload(scene, master)
  scene.world.advance(5)
  eq(#raider.council.offerModel().rows, 1)
  raider.council.respond("1 up")
  scene.world.advance(1)
  eq(master.council.session().counts(1).total, 1)
  -- the messages are the ones every build reads: version 1 of the wire
  for i = mark + 1, #scene.world.delivered do
    local delivery = scene.world.delivered[i]
    is_true(master.ns.Net.CouncilWire.decode(delivery.text) ~= nil)
  end
  eq(raider.db.council.errorCount, nil)
end)

test("a /reload is no change: the 12 hours count from the session's last change, however often it came back meanwhile", function()
  local scene = group()
  local master = scene.master
  start(scene, 30, 101, 102)
  master.council.command("start 30 date")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  master.council.award(2, RAIDER)
  master.council.command("end")
  scene.world.advance(1)
  local function savedAt() return master.db.live.players["jorren ashvale"].master.savedAt end
  local changed = savedAt()
  -- back after 11 hours: the time of the last change stays
  reload(scene, master, { away = 11 * HOURS })
  is_true(said(master, "your loot session of 1:30 AM is back: 2 items, 2 awarded, 2 to hand out."))
  eq(savedAt(), changed)
  -- a change after the /reload counts from then: back again 11 hours later
  master.council.unaward(2)
  local later = savedAt()
  is_true(later >= changed + 11 * HOURS)
  reload(scene, master, { away = 11 * HOURS })
  is_true(said(master, "is back: 2 items, 1 awarded, 1 to hand out."))
  eq(savedAt(), later)
  -- 11 more hours without a change: 22 since the last one, so it is dropped, though it came back in between
  reload(scene, master, { away = 11 * HOURS })
  is_true(said(master, "a loot session older than 12 hours was dropped (its awards stay in the History)."))
  eq(master.council.session(), nil)
  eq(master.db.live, nil)
  -- a session whose time ran out while the loot master was away changed then, not at the /reload that found it over
  start(scene, 30, 103)
  master.council.command("start 30 date")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  reload(scene, master, { away = 11 * HOURS })
  is_true(said(master, "is back: 1 item, 1 awarded, 1 to hand out, 0 seconds left to answer."))
  scene.world.advance(5)
  is_true(said(master, "over (time is up)"))
  reload(scene, master, { away = HOURS + 60 })
  is_true(said(master, "a loot session older than 12 hours was dropped (its awards stay in the History)."))
  eq(master.council.session(), nil)
  eq(master.db.council.errorCount, nil)
end)

test("a raider whose addon reloads while the loot master's does gets the open offers by whisper after the group's copy went, and nothing counts twice", function()
  local scene = group()
  local master, officer, raider = scene.master, scene.officer, scene.raider
  start(scene, 120, 101, 102)
  master.council.command("start 120 date")
  scene.world.advance(1)
  officer.council.respond("1 bis")
  scene.world.advance(1)
  -- the loot master's game reloads; the raider answers and the officer votes meanwhile (both lost), then the raider's game reloads
  local masterBack = leave(scene, master)
  raider.council.respond("1 up my first ring")
  scene.world.advance(1)
  officer.council.vote(1, RAIDER)
  local raiderBack = leave(scene, raider)
  scene.world.advance(1)
  masterBack()
  scene.world.advance(4)
  is_true(said(master, "the open offers went to the group again"))
  eq(master.council.session().counts(1).total, 1) -- (the officer's answer: the raider was away)
  -- the raider is back a few seconds after the group's copy went: its announce brings the offers by whisper, and its answer comes
  local mark = #scene.world.delivered
  raiderBack()
  scene.world.advance(5)
  eq(#sent(scene, MASTER, RAIDER, "I", mark), 2)
  deep_eq(sent(scene, RAIDER, MASTER, "R", mark), { "WHISPER R~1~ml1~1~u~~~my first ring" })
  eq(master.council.session().counts(1).total, 2)
  is_true(said(master, "Mirelle Dunmore answered Upgrade on item 1: my first ring"))
  eq(master.council.masterModel().items[1].voted, 1)
  -- a member who had the group's copy and answers our announce (another build) gets the whisper too: its answer and its vote come
  -- again, and count once
  mark = #scene.world.delivered
  master.game.send("CHAT_MSG_ADDON", "IMC1", "K~1~0~0.0.30", "WHISPER", OFFICER)
  scene.world.advance(2)
  eq(#sent(scene, MASTER, OFFICER, "I", mark), 2)
  deep_eq(sent(scene, OFFICER, MASTER, "R", mark), { "WHISPER R~1~ml1~1~b~~~" })
  deep_eq(sent(scene, OFFICER, MASTER, "W", mark), { "WHISPER W~1~ml1~1~Mirelle Dunmore" })
  eq(master.council.session().counts(1).total, 2)
  eq(master.council.masterModel().items[1].voted, 1)
  deep_eq(rows(master, 1), { "Bram Tollet Best in slot 0", "Mirelle Dunmore Upgrade 1 (my first ring)", "(you) Waiting 0" })
  eq(count(master, "Mirelle Dunmore answered"), 1)
  eq(count(master, "Bram Tollet answered"), 0)
  for _, mine in ipairs({ master, officer, raider }) do eq(mine.db.council.errorCount, nil) end
end)

test("a raider away when the loot master ended the session is told the end by whisper once its addon is back: the offers it brought back close", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  start(scene, 120, 101, 102)
  master.council.command("start 120 date")
  scene.world.advance(2)
  reload(scene, raider, { away = 5, during = function() master.council.command("end") end })
  is_true(said(raider, "the items Jorren Ashvale offers are back: 2 items open"))
  eq(raider.council.offerModel().rows[1].state, "open")
  -- an end by whisper from anybody but the session's loot master changes nothing
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "X~1~ml1", "WHISPER", OFFICER)
  eq(raider.council.offerModel().rows[1].state, "open")
  -- the raider's addon announces itself: the loot master's addon whispers the end (no offers), and the offers close
  local mark = #scene.world.delivered
  scene.world.advance(5)
  deep_eq(sent(scene, MASTER, RAIDER, "X", mark), { "WHISPER X~1~ml1" })
  deep_eq(sent(scene, MASTER, RAIDER, "I", mark), {})
  is_true(said(raider, "the loot master ended the session."))
  for _, row in ipairs(raider.council.offerModel().rows) do eq(row.state, "closed") end
  eq(raider.db.live, nil)
  -- an answer now is refused by the raider's own client, not silently by the loot master's
  raider.council.respond("1 bis please")
  is_true(said(raider, "item 1 is not on offer (any more)."))
  -- the end goes once in the per-raider gap, and to a member of the group only
  mark = #scene.world.delivered
  master.game.send("CHAT_MSG_ADDON", "IMC1", "V~1~0.0.31", "PARTY", RAIDER)
  master.game.send("CHAT_MSG_ADDON", "IMC1", "V~1~0.0.31", "PARTY", "Tavian Holt")
  scene.world.advance(1)
  deep_eq(sent(scene, MASTER, RAIDER, "X", mark), {})
  deep_eq(sent(scene, MASTER, "Tavian Holt", "X", mark), {})
  eq(raider.db.council.errorCount, nil)
end)

test("a raider away while the loot master ended a session and started the next: the next one's offers close the old ones it brought back", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  start(scene, 120, 101, 102)
  master.council.command("start 120 date")
  scene.world.advance(2)
  reload(scene, raider, { away = 5, during = function()
    master.council.command("end")
    master.council.command("new")
    master.council.command("add " .. link(201, "Thing 201"))
    master.council.command("start 120 date")
  end })
  scene.world.advance(6)
  -- the newer session's offer reached the raider's addon (by whisper, after its announce): the old session's offers are closed, so its
  -- saved copy keeps the new session only
  local saved = raider.db.live and raider.db.live.players and raider.db.live.players["mirelle dunmore"]
  local sids = {}
  for sid in pairs(saved and saved.raider and saved.raider.sessions or {}) do sids[#sids + 1] = sid end
  table.sort(sids)
  deep_eq(sids, { "ml2" })
  -- an answer to item 1 goes to the new session's item 1, which the loot master counts
  raider.council.respond("1 bis")
  scene.world.advance(1)
  local codes = {}
  for _, row in ipairs(master.council.rowsModel(1)) do codes[row.who] = row.code end
  eq(codes[RAIDER], "b")
  eq(raider.db.council.errorCount, nil)
  eq(master.db.council.errorCount, nil)
end)

test("texts are counted in characters, as the night reader counts them: a raid's or an item's name in accented letters never makes the saved session unreadable", function()
  local scene = group()
  local master, raider = scene.master, scene.raider
  local Check = master.ns.Check
  -- a raid's name of 113 characters (215 bytes), within the night reader's 120
  local name = "Zo\195\171 \195\134rinwald " .. string.rep("\195\171", 100)
  is_true(Check.isText(name, 120, true))
  master.db.night = { id = "n-long", at = START - 2 * HOURS, phase = 2, roster = {}, priorities = {},
    raid = { id = "raid-20261209", date = "2026-12-09", name = name } }
  -- items named in 150 accented letters (300 bytes), and in 300 (cut to the 255 characters a session keeps)
  local long, longer = string.rep("\195\170", 150), string.rep("\195\170", 300)
  master.council.command("add |cffa335ee|Hitem:101::::::::70:::::|h[" .. long .. "]|h|r |cffa335ee|Hitem:102::::::::70:::::|h["
    .. longer .. "]|h|r")
  master.council.command("start 60")
  scene.world.advance(1)
  raider.council.respond("1 up")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  reload(scene, master)
  is_true(said(master, "your loot session of 1:30 AM is back: 2 items, 1 awarded, 1 to hand out, "))
  eq(master.council.masterModel().filed.name, name)
  eq(master.council.session().item(1).name, long)
  eq(master.council.session().item(2).name, string.rep("\195\170", 255))
  -- the award's item is cut to the spec's 120 characters, never inside one
  local record = master.exchange.log()[1]
  eq(record.item, string.rep("\195\170", 120))
  eq(record.raid, "raid-20261209")
  eq(master.db.council.errorCount, nil)
end)

test("when the exchange's part of the saved session is missing or does not read, the awards are found again in the log: an item never has two awards", function()
  local scene = group()
  local master = scene.master
  start(scene, 60, 101, 102)
  master.council.command("start 60 date")
  scene.world.advance(1)
  master.council.award(1, RAIDER)
  master.council.award(2, RAIDER)
  master.council.unaward(2)
  -- the exchange's part does not read
  reload(scene, master, { edit = function(db)
    db.live.players["jorren ashvale"].master.exchange = { id = "bad" }
    return db
  end })
  is_true(said(master, "is back: 2 items, 1 awarded, 1 to hand out, "))
  local log = master.exchange.log()
  master.council.award(1, OFFICER)
  eq(log[1].status, "removed")
  eq(log[3].id, log[1].session .. "-3")
  master.council.award(2, OFFICER)
  eq(log[4].id, log[1].session .. "-4")
  eq(#liveRecords(log), 2)
  eq(master.db.live.players["jorren ashvale"].master.exchange.id, log[1].session) -- (kept again with the session)
  -- the exchange's part is missing altogether
  reload(scene, master, { edit = function(db)
    db.live.players["jorren ashvale"].master.exchange = nil
    return db
  end })
  log = master.exchange.log()
  master.council.unaward(1)
  eq(log[3].status, "removed")
  master.council.award(1, RAIDER)
  eq(log[5].id, log[1].session .. "-5")
  eq(#log, 5)
  eq(#liveRecords(log), 2)
  -- the exchange's part reads but lacks an item: that item's award is found in the log too
  reload(scene, master, { edit = function(db)
    db.live.players["jorren ashvale"].master.exchange.current = {}
    return db
  end })
  log = master.exchange.log()
  master.council.award(2, RAIDER)
  eq(log[4].status, "removed")
  eq(log[6].id, log[1].session .. "-6")
  eq(#liveRecords(log), 2)
  -- awards the log does not tie to the session (no session id or item number): the items keep them, and Award and take-back say so
  reload(scene, master, { edit = function(db)
    db.live.players["jorren ashvale"].master.exchange = nil
    for _, record in ipairs(db.awards.log) do record.sid, record.n = nil, nil end
    return db
  end })
  log = master.exchange.log()
  master.council.award(1, OFFICER)
  is_true(said(master, "item 1 was awarded to Mirelle Dunmore before the /reload, and that award could not be found again in the awards log"))
  master.council.unaward(2)
  is_true(said(master, "item 2 was awarded to Mirelle Dunmore before the /reload"))
  eq(master.council.masterModel().items[1].winner, RAIDER)
  eq(master.council.masterModel().items[2].winner, RAIDER)
  eq(#log, 6)
  eq(#liveRecords(log), 2)
  -- the export never carries the session's id in the addon or the item numbers
  local model = master.exchange.exportModel(true)
  local exported = master.exchange.verify(model.text)
  eq(exported, 6)
  eq(master.db.council.errorCount, nil)
end)

test("a session named by Custom, then renamed from the loot history, comes back after a /reload with its new name for its next awards", function()
  local scene = group({ alone = true })
  local master = scene.master
  start(scene, "60 custom First name", 101, 102)
  master.council.award(1, MASTER)
  eq(master.exchange.log()[1].label, "First name")
  eq(master.council.renameGroup({ master.exchange.log()[1].id }, "Second name"), 1)
  reload(scene, master)
  eq(master.council.session().filed.label, "Second name")
  master.council.award(2, "guild bank")
  eq(master.exchange.log()[2].label, "Second name")
  eq(master.db.council.exchangeErrors, nil)
end)

test("the rolls of a session over (Decided by Roll) come back with it after the loot master's /reload, and an award then keeps its roll", function()
  local scene = group()
  local master = scene.master
  master.council.command("decided roll")
  master.council.command("add " .. link(101))
  master.council.command("start 10 custom Roll night")
  scene.world.advance(1)
  scene.officer.council.respond("1 bis")
  scene.raider.council.respond("1 up")
  scene.world.advance(18)
  local before = {}
  for _, row in ipairs(master.council.rowsModel(1)) do
    if row.roll then before[#before + 1] = row.who .. " " .. row.roll end
  end
  eq(#before, 2)
  reload(scene, master)
  local after = {}
  for _, row in ipairs(master.council.rowsModel(1)) do
    if row.roll then after[#after + 1] = row.who .. " " .. row.roll end
  end
  deep_eq(after, before)
  master.council.award(1, OFFICER)
  local log = master.exchange.log()
  eq(log[#log].roll, master.council.rowsModel(1)[1].who == OFFICER and master.council.rowsModel(1)[1].roll
    or master.council.rowsModel(1)[2].roll)
  is_true(log[#log].roll ~= nil)
end)

-- A test session (build 0.0.57, the box Test session).

test("a test session stays one across the loot master's /reload, also when what the exchange knew does not read; no award of it is real", function()
  for _, broken in ipairs({ false, true }) do
    local scene = group()
    local master = scene.master
    master.council.setTests(true)
    eq(master.council.masterModel().test, true)
    start(scene, 60, 101, 102)
    master.council.command("start 60 date")
    scene.world.advance(2)
    eq(#sent(scene, MASTER, RAIDER, "T"), 1)
    if not broken then master.council.award(1, RAIDER) end
    master.council.setTests(false) -- (the box is about the next session only)
    eq(master.council.masterModel().test, true)
    reload(scene, master, { away = 5, edit = broken and function(saved)
      for _, mine in pairs(saved.live.players) do mine.master.exchange = nil end
      return saved
    end or nil })
    is_true(said(master, "your test session of 1:30 AM is back"))
    eq(master.council.masterModel().test, true)
    master.council.award(2, OFFICER)
    eq(#master.exchange.log(), 0)
    local kept = master.exchange.practiceLog()
    eq(#kept, broken and 1 or 2)
    for _, record in ipairs(kept) do deep_eq({ record.trial, record.practice }, { true, nil }) end
    -- a second session after it is a real one
    master.council.command("end")
    master.council.command("new")
    master.council.command("new")
    start(scene, 60, 103)
    master.council.command("start 60 date")
    eq(master.council.masterModel().test, false)
    master.council.award(1, RAIDER)
    eq(#master.exchange.log(), 1)
    eq(master.exchange.log()[1].trial, nil)
  end
end)

test("a raider's addon keeps the test mark in its saved offers, across a /reload; one who joins late is told by whisper", function()
  local scene = group()
  scene.master.council.setTests(true)
  start(scene, 90, 101)
  scene.master.council.command("start 90 date")
  scene.world.advance(2)
  local saved = Saved.roundTrip(scene.raider.db)
  local kept
  for _, mine in pairs(saved.live.players) do
    for _, data in pairs(mine.raider.sessions) do kept = data end
  end
  eq(kept.test, true)
  reload(scene, scene.raider, { away = 1 })
  saved, kept = Saved.roundTrip(scene.raider.db), nil
  for _, mine in pairs(saved.live.players) do
    for _, data in pairs(mine.raider.sessions) do kept = data end
  end
  eq(kept.test, true)
  local late = join(scene, LATE)
  late.game.send("GROUP_ROSTER_UPDATE")
  late.council.announce()
  scene.world.advance(5)
  deep_eq({ #sent(scene, MASTER, LATE, "T"), string.sub(sent(scene, MASTER, LATE, "T")[1] or "", 1, 7) }, { 1, "WHISPER" })
end)

test("the box Test session: it turns itself off after 12 hours, and alone it asks where to file, never Practice", function()
  local scene = group({ alone = true })
  local master = scene.master
  master.council.command("test on")
  is_true(said(master, "the next session you start is a test"))
  -- (Quick Session Mode kept Practice from another day)
  master.db.settings.quickSession = { choice = "practice" }
  local asked
  master.council.hooks.onFilingChoice = function(request) asked = request end
  start(scene, 60, 101)
  eq(master.council.masterModel().state, "building")
  for _, choice in ipairs(asked.question.choices) do is_true(choice.id ~= "practice") end
  asked.choose("date", "Practice Hall")
  master.council.award(1, MASTER)
  deep_eq({ #master.exchange.log(), #master.exchange.practiceLog(), master.exchange.practiceLog()[1].label }, { 0, 1, "Practice Hall" })
  eq(master.council.testsNext(), true)
  master.db.settings.testSession = master.db.settings.testSession - 12 * HOURS
  eq(master.council.testsNext(), false)
  master.db.settings.testSession = "yes"
  eq(master.council.testsNext(), false)
  master.council.command("test ON")
  eq(master.council.testsNext(), true)
  master.council.command("test off")
  eq(master.council.testsNext(), false)
  is_true(said(master, "the next session you start is a real one."))
end)

test("Decided by Roll (since 0.0.58): no voting window after a raider's /reload, nor for one who joins late; set to Council, both get it", function()
  local scene = group()
  scene.master.council.decide("roll")
  start(scene, 90, 101)
  scene.master.council.command("start 90 date")
  scene.world.advance(2)
  eq(events(scene.raider, "onVotingOpen"), 0)
  reload(scene, scene.raider, { away = 1 })
  scene.world.advance(4)
  eq(events(scene.raider, "onOffer"), 1)
  eq(events(scene.raider, "onVotingOpen"), 0)
  local late = join(scene, LATE)
  late.game.send("GROUP_ROSTER_UPDATE")
  late.council.announce()
  scene.world.advance(5)
  deep_eq({ sent(scene, MASTER, LATE, "B")[1], events(late, "onOffer"), events(late, "onVotingOpen") }, { "WHISPER B~1~ml1~r", 1, 0 })
  scene.master.council.decide("council")
  scene.world.advance(1)
  deep_eq({ events(scene.raider, "onVotingOpen"), events(late, "onVotingOpen") }, { 1, 1 })
end)

---------------------------------------------------------------------------------------------------------------
-- The loot master's own answers (since 0.0.59)
---------------------------------------------------------------------------------------------------------------

local OWN = "b=Need,u=Minor upgrade,c=Greed"
local function buttons(mine)
  local list = {}
  for i, choice in ipairs(mine.council.offerModel().choices) do list[i] = choice.short end
  return table.concat(list, ",")
end

test("the loot master's own answers reach every raider before the offers, and the answers come back under those names", function()
  local scene = group()
  scene.master.db.settings = { choices = OWN }
  start(scene, "60 date", 101)
  scene.world.advance(2)
  eq(#sent(scene, MASTER, RAIDER, "L"), 1)
  eq(buttons(scene.raider), "Need,Minor upgrade,Greed,Pass")
  eq(buttons(scene.master), "Need,Minor upgrade,Greed,Pass")
  is_true(said(scene.raider, "answer with /im respond 1 need, minor, greed or pass [note]"))
  scene.raider.council.respond("1 greed for my alt")
  scene.officer.council.respond("1 need")
  scene.world.advance(2)
  is_true(said(scene.raider, "item 1: Greed - for my alt (sent)"))
  is_true(said(scene.master, "Mirelle Dunmore answered Greed on item 1: for my alt"))
  deep_eq(rows(scene.master, 1), { "Bram Tollet Need 0", "Mirelle Dunmore Greed 0 (for my alt)", "(you) Waiting 0" })
  scene.master.council.command("results 1")
  is_true(said(scene.master, "2 answers (Need 1, Minor upgrade 0, Greed 1, Pass 0)"))
  -- the officer's voting window has them too
  local voting = scene.officer.council.votingRows(1)
  eq(voting[1].label, "Need")
  eq(voting[2].label, "Greed")
  -- a change in Settings is for the next session: this one keeps its own
  scene.master.council.editAnswers("rename", "b", "Main spec")
  eq(buttons(scene.master), "Need,Minor upgrade,Greed,Pass")
  eq(scene.master.db.settings.choices, "b=Main spec,u=Minor upgrade,c=Greed")
end)

test("with the usual answers nothing new is sent, so nothing changes for anyone", function()
  local scene = group()
  start(scene, "60 date", 101)
  scene.world.advance(2)
  eq(#sent(scene, MASTER, RAIDER, "L"), 0)
  eq(buttons(scene.raider), "BiS,Upgrade,Off-spec,Pass")
  -- renamed and named back: the setting goes
  eq(scene.master.council.editAnswers("rename", "u", "Greed"), nil)
  eq(scene.master.council.editAnswers("rename", "u", "Upgrade"), nil)
  eq(scene.master.db.settings.choices, nil)
end)

test("own answers survive the loot master's and a raider's /reload, and reach a raider who joins late", function()
  local scene = group()
  scene.master.db.settings = { choices = OWN }
  start(scene, "90 date", 101, 102)
  scene.world.advance(2)
  scene.raider.council.respond("1 greed")
  scene.world.advance(2)
  reload(scene, scene.raider, { away = 3 })
  scene.world.advance(8)
  eq(buttons(scene.raider), "Need,Minor upgrade,Greed,Pass")
  eq(scene.raider.council.offerModel().rows[1].myLabel, "Greed")
  reload(scene, scene.master, { away = 3 })
  scene.world.advance(8)
  eq(rows(scene.master, 1)[1], "Mirelle Dunmore Greed 0")
  scene.raider.council.respond("2 minor")
  local late = join(scene, LATE)
  late.game.send("GROUP_ROSTER_UPDATE")
  scene.world.advance(10)
  eq(buttons(late), "Need,Minor upgrade,Greed,Pass")
  late.council.respond("2 need")
  scene.world.advance(2)
  deep_eq({ rows(scene.master, 2)[1], rows(scene.master, 2)[2] }, { "Ness Coyle Need 0", "Mirelle Dunmore Minor upgrade 0" })
end)

test("a raider with a build before 0.0.59 answers with the usual four: they are fitted, and the loot master is told whose buttons differ", function()
  local scene = group({ raiderVersion = "0.0.58" })
  scene.raider.joined.ignore = function(delivery) return string.sub(delivery.text, 1, 2) == "L~" end
  scene.master.db.settings = { choices = OWN }
  start(scene, "60 date", 101, 102)
  scene.world.advance(6)
  eq(buttons(scene.raider), "BiS,Upgrade,Off-spec,Pass")
  is_true(said(scene.master, "an older build shows its usual buttons (Best in slot, Upgrade, Off-spec, Pass): Bram Tollet, Mirelle Dunmore."))
  scene.raider.council.respond("1 os")
  scene.raider.council.respond("2 bis")
  scene.world.advance(2)
  eq(rows(scene.master, 1)[1], "Mirelle Dunmore Greed 0") -- (their last answer is the set's last one)
  eq(rows(scene.master, 2)[1], "Mirelle Dunmore Need 0")
  eq(scene.officer.council.votingRows(1)[1].label, "Greed")
end)

test("a saved set of answers that does not read never breaks a session: the usual four, or the saved session is dropped with a line", function()
  local scene = group()
  scene.master.db.settings = { choices = "b=Need,b=Greed" }
  start(scene, "60 date", 101)
  scene.world.advance(2)
  eq(buttons(scene.raider), "BiS,Upgrade,Off-spec,Pass")
  scene = group()
  scene.master.db.settings = { choices = OWN }
  start(scene, "60 date", 101)
  scene.world.advance(2)
  reload(scene, scene.master, { edit = function(saved)
    for _, player in pairs(saved.live.players) do player.master.choices = "nonsense" end
    return saved
  end })
  eq(scene.master.council.session(), nil)
end)

test("a sync's settings replace the player's, twice over, and one undo brings the player's own back", function()
  local scene = group()
  local mine = scene.raider
  mine.db.settings = { decision = "roll", ignored = { { id = 5, name = "Old Key", quality = 1 } } }
  mine.council.takeShared({ choices = OWN, decision = "council", ignored = {} }, MASTER)
  deep_eq(mine.council.shared(), { choices = OWN, decision = "council", ignored = {} })
  mine.council.takeShared({ choices = "b=Need", decision = "other", ignored = {} }, MASTER)
  eq(mine.council.answersModel().rows[1].label, "Need")
  eq(mine.council.answersModel().custom, true)
  mine.council.undoShared()
  deep_eq(mine.council.shared(), { choices = "b=Best in slot,u=Upgrade,o=Off-spec", decision = "roll",
    ignored = { { id = 5, name = "Old Key", quality = 1 } } })
  is_true(said(mine, "your settings from before Jorren Ashvale's sync are back."))
  mine.council.undoShared()
  is_true(said(mine, "there are no earlier settings to bring back."))
end)
