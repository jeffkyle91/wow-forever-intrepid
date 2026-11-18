-- /im rolltest (IntrepidManager/game/RollTest.lua) on a stand-in game that plays Group Loot rolls the way the Forever client's own
-- interface code describes them (Blizzard's GroupLootFrame and its API documentation, 1.60.1): START_LOOT_ROLL with the roll id and
-- time, GetLootRollItemInfo's thirteen answers, RollOnLoot, the bind-on-pickup question (CONFIRM_LOOT_ROLL, ConfirmLootRoll) and
-- CANCEL_LOOT_ROLL when the roll leaves the screen. How the real game answers is what the test build is for. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")

local NAMES = { "Jorren Ashvale", "Mirelle Dunmore", "Bram Tollet" }

local function link(id, name) return "|cff1eff00|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end

-- options: bop (the items bind on pickup), canNeed, canGreed, canTransmog (default true, true, false), raises (RollOnLoot raises it),
-- leader (default true), bags (the rows Bags.scan gives), optout (the game's Pass on Loot at the start)
local function setup(options)
  options = options or {}
  local game = UI.new()
  local env = game.env
  local scene = { game = game, said = {}, db = {}, sent = {}, confirmed = {}, rolls = {}, optout = options.optout or false, methods = {} }
  local canNeed = options.canNeed ~= false
  local canGreed = options.canGreed ~= false
  local canTransmog = options.canTransmog == true
  env.GetLootRollItemLink = function(rollId) return scene.rolls[rollId] and scene.rolls[rollId].link end
  env.GetLootRollItemInfo = function(rollId)
    local roll = scene.rolls[rollId]
    if not roll then return nil end
    return 132000, roll.name, 1, 2, options.bop == true, canNeed, canGreed, false, nil, nil, nil, 0, canTransmog
  end
  env.RollOnLoot = function(rollId, rollType)
    if options.raises then error(options.raises) end
    scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType, at = game.clock }
    if options.bop and (rollType == 1 or rollType == 2) then
      game.send("CONFIRM_LOOT_ROLL", rollId, rollType, "LOOT_NO_DROP")
    else
      game.send("CANCEL_LOOT_ROLL", rollId)
    end
  end
  env.ConfirmLootRoll = function(rollId, rollType)
    scene.confirmed[#scene.confirmed + 1] = { rollId = rollId, type = rollType }
    game.send("CANCEL_LOOT_ROLL", rollId)
  end
  env.C_Loot = { GetLootRollDuration = function() return 60000 end }
  env.GetOptOutOfLoot = function() return scene.optout end
  env.SetOptOutOfLoot = function(value) scene.optout = value end
  env.GetLootThreshold = function() return 2 end
  env.GetNumGroupMembers = function() return 3 end
  env.IsInInstance = function() return true, "party" end
  env.UnitIsGroupLeader = function() return options.leader ~= false end
  env.UnitName = function(unit) if unit == "player" then return "Jorren" end end
  env.Enum = { LootMethod = { Freeforall = 0, Roundrobin = 1, Masterlooter = 2, Group = 3, Needbeforegreed = 4, Personal = 5 } }
  scene.method = 3
  env.C_PartyInfo = {
    GetLootMethod = function() return scene.method end,
    SetLootMethod = function(method, master)
      scene.methods[#scene.methods + 1] = { method = method, master = master }
      scene.method = method
      return true
    end,
  }
  -- the game's own format strings for the roll lines of the loot chat
  env.LOOT_ROLL_PASSED = "%s passed on: %s"
  env.LOOT_ROLL_PASSED_AUTO = "%s automatically passed on: %s because he cannot loot that item."
  env.LOOT_ROLL_NEED = "%s has selected Need for: %s"
  env.LOOT_ROLL_WON = "%s won: %s"
  env.LOOT_ROLL_YOU_WON = "You won: %s"
  env.LOOT_ROLL_ROLLED_NEED = "Need Roll - %d for %s by %s"
  env.LOOT_ROLL_ALL_PASSED = "Everyone passed on: %s"
  local ns = {}
  game.load("IntrepidManager/game/RollTest.lua", ns)
  scene.ns = ns
  local bags = { scan = function() return options.bags or {} end }
  scene.test = ns.Game.RollTest.new({ out = function(text) scene.said[#scene.said + 1] = text end, db = scene.db, bags = bags })
  scene.test.listen()
  -- A roll starts for every client of the group: the game gives its id and time (60 seconds, in milliseconds).
  function scene.start(rollId, id, name)
    scene.rolls[rollId] = { link = link(id, name), name = name }
    game.send("START_LOOT_ROLL", rollId, 60000, 7001)
  end
  return scene
end

local function said(scene, text)
  for _, line in ipairs(scene.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local function contains(value, text)
  if type(value) == "string" then return string.find(value, text, 1, true) ~= nil end
  if type(value) == "table" then
    for k, v in pairs(value) do
      if contains(k, text) or contains(v, text) then return true end
    end
  end
  return false
end

test("every roll is recorded with what the game offers, and nothing is answered without a command", function()
  local scene = setup()
  scene.game.send("PLAYER_REGEN_ENABLED")
  scene.game.advance(4)
  scene.start(11, 101, "Thing 101")
  scene.game.advance(70)
  eq(#scene.sent, 0)
  local roll = scene.db.rolltest.rolls[1]
  deep_eq({ roll.rollId, roll.itemId, roll.name, roll.quality, roll.bop, roll.canNeed, roll.canGreed, roll.canTransmog },
    { 11, 101, "Thing 101", 2, false, true, true, false })
  deep_eq({ roll.rollTime, roll.duration, roll.handle, roll.optout, roll.method, roll.threshold, roll.members, roll.instance, roll.leader },
    { 60000, 60000, 7001, false, 3, 2, 3, "party", true })
  eq(roll.sinceCombat, 4)
  eq(roll.sinceOpened, nil)
end)

test("typed: need sends Need where the game offers it, else transmog, else greed; pass sends Pass; what is not offered is not sent", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("need")
  deep_eq(scene.sent, { { rollId = 11, type = 1, at = scene.game.clock } })
  local greedOnly = setup({ canNeed = false })
  greedOnly.start(12, 102, "Thing 102")
  greedOnly.test.command("need")
  eq(greedOnly.sent[1].type, 2)
  local transmog = setup({ canNeed = false, canTransmog = true })
  transmog.start(13, 103, "Thing 103")
  transmog.test.command("need")
  eq(transmog.sent[1].type, 4)
  local nothing = setup({ canNeed = false, canGreed = false })
  nothing.start(14, 104, "Thing 104")
  nothing.test.command("greed")
  eq(#nothing.sent, 0)
  is_true(said(nothing, "the game does not offer greed on it, so nothing was sent."))
  eq(nothing.db.rolltest.actions[1].result, "not offered")
  nothing.test.command("pass")
  eq(nothing.sent[1].type, 0)
  local action = nothing.db.rolltest.actions[2]
  deep_eq({ action.how, action.type, action.ok, action.kind }, { "typed", 0, true, "pass" })
end)

test("typed with no open roll says so; a roll answered and ended is open no more", function()
  local scene = setup()
  scene.test.command("pass")
  is_true(said(scene, "no roll is open."))
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.test.command("pass")
  eq(#scene.sent, 1)
  eq(scene.db.rolltest.rolls[1].ended, 0)
  eq(scene.db.rolltest.rolls[1].answered, "pass")
end)

test("armed: the rolls that start get the answer after the delay (or at once with 0), for ten minutes, then the arm runs out", function()
  local scene = setup()
  scene.test.command("arm pass 0.5")
  is_true(scene.test.isArmed())
  scene.start(11, 101, "Thing 101")
  eq(#scene.sent, 0)
  scene.game.advance(0.4)
  eq(#scene.sent, 0)
  scene.game.advance(0.2)
  eq(#scene.sent, 1)
  deep_eq({ scene.db.rolltest.actions[2].how, scene.db.rolltest.actions[2].delay }, { "armed", 0.5 })
  local now = setup()
  now.test.command("arm pass 0")
  now.start(21, 101, "Thing 101")
  eq(#now.sent, 1)
  eq(now.db.rolltest.actions[2].delay, 0)
  scene.game.advance(601)
  scene.start(12, 102, "Thing 102")
  scene.game.advance(5)
  eq(#scene.sent, 1)
  is_true(said(scene, "the arm ran out"))
  eq(scene.test.isArmed(), false)
end)

test("armed: off stops it; a delay is kept between 0 and 10 seconds; an arm needs a roll type", function()
  local scene = setup()
  scene.test.command("arm need 99")
  eq(scene.db.rolltest.actions[1].delay, 10)
  scene.test.command("off")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(20)
  eq(#scene.sent, 0)
  scene.test.command("off")
  is_true(said(scene, "nothing is armed."))
  scene.test.command("arm disenchant")
  is_true(said(scene, "use /im rolltest arm <pass, need, greed or transmog>"))
  eq(scene.test.isArmed(), false)
end)

test("bind on pickup: armed with confirm presses OK on the game's question; without it the question waits for a typed confirm", function()
  local scene = setup({ bop = true })
  scene.test.command("arm need 0 confirm")
  scene.start(11, 101, "Thing 101")
  deep_eq(scene.confirmed, { { rollId = 11, type = 1 } })
  local question = scene.db.rolltest.confirms[1]
  deep_eq({ question.rollId, question.type, question.reason, question.ours }, { 11, 1, "LOOT_NO_DROP", true })
  eq(question.confirmed, "armed")
  eq(scene.db.rolltest.rolls[1].asked, true)
  local waiting = setup({ bop = true })
  waiting.test.command("arm need 0")
  waiting.start(12, 102, "Thing 102")
  eq(#waiting.confirmed, 0)
  waiting.test.command("confirm")
  deep_eq(waiting.confirmed, { { rollId = 12, type = 1 } })
  eq(waiting.db.rolltest.confirms[1].confirmed, "typed")
  waiting.test.command("confirm")
  is_true(said(waiting, "the game is not asking about any roll now."))
end)

test("a call the game refuses is recorded with its error, and so are the game's blocked-action events and error texts", function()
  local scene = setup({ raises = "blocked: RollOnLoot is protected" })
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  local action = scene.db.rolltest.actions[1]
  eq(action.ok, false)
  is_true(string.find(action.error, "RollOnLoot is protected", 1, true) ~= nil)
  is_true(said(scene, "the game raised an error"))
  scene.game.send("ADDON_ACTION_BLOCKED", "IntrepidManager", "RollOnLoot()")
  scene.game.send("ADDON_ACTION_FORBIDDEN", "SomeOtherAddon", "Thing()")
  deep_eq(scene.db.rolltest.blocked[1], { t = scene.db.rolltest.blocked[1].t, e = "ADDON_ACTION_BLOCKED", ours = true, fn = "RollOnLoot()" })
  eq(scene.db.rolltest.blocked[2].ours, nil)
  scene.game.advance(1)
  scene.game.send("UI_ERROR_MESSAGE", 51, "You can't do that right now.")
  scene.game.advance(5)
  scene.game.send("UI_ERROR_MESSAGE", 52, "Later text")
  eq(#scene.db.rolltest.uiErrors, 1)
  deep_eq({ scene.db.rolltest.uiErrors[1].type, scene.db.rolltest.uiErrors[1].text, scene.db.rolltest.uiErrors[1].after }, { 51, "You can't do that right now.", 1 })
end)

test("a second later the record says whether the roll is still open and whether the game's own roll frame still shows it", function()
  local scene = setup()
  scene.game.env.RollOnLoot = function(rollId, rollType) scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType } end -- the game says nothing
  scene.game.env.GroupLootFrame1 = { rollID = 11, IsShown = function() return true end }
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.game.advance(1.1)
  local action = scene.db.rolltest.actions[1]
  eq(action.stillOpen, true)
  eq(action.frameShown, true)
end)

test("a win: the bags are read two seconds later for the item's trade time", function()
  local scene = setup({ bags = { { itemId = 101, minutes = 239, tradeLine = true, bound = true }, { itemId = 5, minutes = 10, tradeLine = true } } })
  scene.game.send("LOOT_ITEM_ROLL_WON", link(101, "Thing 101"), 1, 1, 87, false)
  local won = scene.db.rolltest.won[1]
  deep_eq({ won.itemId, won.quantity, won.type, won.roll, won.upgraded, won.inBags }, { 101, 1, 1, 87, false, nil })
  scene.game.advance(2.1)
  deep_eq({ won.inBags, won.minutes, won.tradeLine, won.bound }, { 1, 239, true, true })
  scene.test.command("report")
  is_true(said(scene, "won item 101: 239 min left to trade."))
end)

test("the loot chat: which roll line it was and the item, never who; the longest format wins over a shorter one it contains", function()
  local scene = setup()
  local item = link(101, "Thing 101")
  scene.game.send("CHAT_MSG_LOOT", "Mirelle Dunmore passed on: " .. item)
  scene.game.send("CHAT_MSG_LOOT", "Mirelle Dunmore automatically passed on: " .. item .. " because he cannot loot that item.")
  scene.game.send("CHAT_MSG_LOOT", "Need Roll - 87 for " .. item .. " by Bram Tollet")
  scene.game.send("CHAT_MSG_LOOT", "You won: " .. item)
  scene.game.send("CHAT_MSG_LOOT", "Bram Tollet receives loot: " .. item)
  local keys = {}
  for _, row in ipairs(scene.db.rolltest.chat) do keys[#keys + 1] = row.key .. " " .. tostring(row.itemId) end
  deep_eq(keys, { "LOOT_ROLL_PASSED 101", "LOOT_ROLL_PASSED_AUTO 101", "LOOT_ROLL_ROLLED_NEED 101", "LOOT_ROLL_YOU_WON 101" })
  for _, name in ipairs(NAMES) do eq(contains(scene.db.rolltest, name), false) end
end)

test("patternOf turns the game's format strings into anchored patterns, positional ones too", function()
  local RollTest = setup().ns.Game.RollTest
  eq(RollTest.patternOf("%s passed on: %s"), "^(.-) passed on: (.-)$")
  is_true(string.find("A B passed on: [x]", RollTest.patternOf("%s passed on: %s")) ~= nil)
  is_true(string.find("Need Roll - 87 for [x] by A", RollTest.patternOf("Need Roll - %d for %s by %s")) ~= nil)
  eq(string.find("Need Roll - xx for [x] by A", RollTest.patternOf("Need Roll - %d for %s by %s")), nil)
  is_true(string.find("[x] went to A (100%)", RollTest.patternOf("%2$s went to %1$s (100%%)")) ~= nil)
end)

test("the loot history: per drop the states counted, the player's own state and whether the player won, never a name", function()
  local scene = setup()
  scene.game.env.C_LootHistory = {
    GetSortedInfoForDrop = function()
      return {
        lootListKey = 3, itemHyperlink = link(101, "Thing 101"), playerRollState = 4, allPassed = false, isTied = false, duration = 60,
        winner = { playerName = NAMES[2], isSelf = false, state = 0 },
        rollInfos = {
          { playerName = NAMES[1], isSelf = true, state = 4 },
          { playerName = NAMES[2], isSelf = false, state = 0, roll = 87 },
          { playerName = NAMES[3], isSelf = false, state = 5 },
        },
      }
    end,
  }
  scene.game.send("LOOT_HISTORY_UPDATE_DROP", 2001, 3)
  scene.game.send("LOOT_HISTORY_UPDATE_DROP", 2001, 3)
  local drop = scene.db.rolltest.drops["2001:3"]
  deep_eq({ drop.itemId, drop.allPassed, drop.hasWinner, drop.winnerSelf, drop.selfState, drop.players, drop.updates },
    { 101, false, true, false, "noRoll", 3, 2 })
  deep_eq(drop.states, { noRoll = 1, needMain = 1, pass = 1 })
  eq(scene.db.rolltest.drops[1], "2001:3")
  for _, name in ipairs(NAMES) do eq(contains(scene.db.rolltest, name), false) end
end)

test("an item of an ended roll seen again in a loot window is noted, with how long after the roll ended; opening sets sinceOpened", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.game.advance(30)
  scene.game.env.GetNumLootItems = function() return 2 end
  scene.game.env.GetLootSlotLink = function(slot) return slot == 1 and link(101, "Thing 101") or link(999, "Other") end
  scene.game.send("LOOT_OPENED", false, false)
  deep_eq({ scene.db.rolltest.corpse[1].itemId, scene.db.rolltest.corpse[1].afterEnd }, { 101, 30 })
  scene.game.advance(5)
  scene.start(12, 102, "Thing 102")
  eq(scene.db.rolltest.rolls[2].sinceOpened, 5)
  scene.test.command("report")
  is_true(said(scene, "1 items of ended rolls were seen again in a loot window."))
end)

test("Pass on Loot: on, off and read, each recorded with what the game says afterwards; logins record it too", function()
  local scene = setup()
  scene.test.command("optout on")
  eq(scene.optout, true)
  deep_eq({ scene.db.rolltest.optout[1].set, scene.db.rolltest.optout[1].ok, scene.db.rolltest.optout[1].after }, { true, true, true })
  scene.test.command("optout")
  is_true(said(scene, "the game's Pass on Loot is on."))
  scene.test.command("optout off")
  eq(scene.optout, false)
  scene.game.send("PLAYER_ENTERING_WORLD", false, true)
  deep_eq({ scene.db.rolltest.logins[1].login, scene.db.rolltest.logins[1].reload, scene.db.rolltest.logins[1].optout }, { false, true, false })
end)

test("method: the leader may ask for group or master loot; the record keeps the method before and after, never the name", function()
  local scene = setup()
  scene.method = 2
  scene.test.command("method group")
  deep_eq(scene.methods, { { method = 3 } })
  scene.game.advance(2.1)
  deep_eq({ scene.db.rolltest.methods[1].before, scene.db.rolltest.methods[1].after, scene.db.rolltest.methods[1].ok }, { 2, 3, true })
  scene.test.command("method master")
  deep_eq(scene.methods[2], { method = 2, master = "Jorren" })
  eq(contains(scene.db.rolltest, "Jorren"), false)
  scene.test.command("method")
  is_true(said(scene, "use /im rolltest method group"))
  local notLeader = setup({ leader = false })
  notLeader.test.command("method group")
  -- (the game decides: the test asks anyway and records the answer)
  eq(#notLeader.methods, 1)
end)

test("status lists the open rolls and the commands; report sums up; clear empties the record", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("")
  is_true(said(scene, "not armed, 1 roll open, 1 recorded. Commands: /im rolltest pass"))
  is_true(said(scene, "open: " .. link(101, "Thing 101")))
  scene.test.command("arm pass 0")
  scene.start(12, 102, "Thing 102")
  scene.test.command("report")
  is_true(said(scene, "2 rolls seen; this client answered 0 typed and 1 armed; 0 calls raised an error; 0 blocked by the game"))
  is_true(said(scene, link(102, "Thing 102") .. ", pass (armed), ended after 0 s"))
  is_true(said(scene, "Type /reload to save the record to a file."))
  scene.test.command("clear")
  eq(#scene.db.rolltest.rolls, 0)
end)

test("an error inside the recording is kept in the record and never reaches the player", function()
  local scene = setup()
  scene.game.env.GetLootRollItemLink = function() error("boom") end
  scene.game.env.GetLootRollItemInfo = function() error("boom") end
  scene.game.send("START_LOOT_ROLL", 11, 60000)
  eq(scene.db.rolltest.rolls[1].infoError, true)
  scene.game.env.GetServerTime = function() error("worse") end
  scene.game.send("START_LOOT_ROLL", 12, 60000)
  eq(scene.db.rolltest.errorCount, 1)
  is_true(string.find(scene.db.rolltest.lastError, "worse", 1, true) ~= nil)
  eq(#scene.said, 0)
end)
