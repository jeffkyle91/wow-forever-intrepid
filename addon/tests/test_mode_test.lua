-- Test mode (IntrepidManager/game/TestMode.lua, ui/TestPanel.lua) with one officer who leads and four raiders, each a stand-in game with
-- the real roll code (game/RollTest), talking through a fake server (tests/support/fake_chat.lua). How the real game takes the answers, only the
-- game shows. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = { "core/Names", "net/Outbox", "game/RollTest", "game/TestMode", "ui/Kit", "ui/TestPanel" }
local PEOPLE = { "Jorren Ashvale", "Mirelle Dunmore", "Bram Tollet", "Ness Coyle", "Wren Calloway" }
local OFFICERS = { ["Jorren Ashvale"] = true }

-- options: drop, officers; outsiders ({ [name] = true }: not in the guild; [name] = "unknown": the game has not listed them)
local function party(options)
  options = options or {}
  local world = FakeChat.new({ drop = options.drop })
  local scene = { world = world, players = {}, leader = PEOPLE[1], inside = true, method = 3, items = {}, officers = options.officers or OFFICERS,
    outsiders = options.outsiders or {} }

  local function build(player, game)
    local env, client = game.env, player.client
    local function nameOf(unit) return env.GetUnitName(unit) end
    env.UnitGUID = function(unit) local name = nameOf(unit) return name and ("Player-1-" .. #name .. string.byte(name, 1)) or nil end
    env.UnitIsGroupLeader = function(unit) return client.inGroup and nameOf(unit) == scene.leader end
    env.IsInInstance = function() return scene.inside, scene.inside and "party" or "none" end
    env.GetLootRollItemLink = function(id) return "|cff1eff00|Hitem:" .. id .. "::::::::70:::::|h[Thing]|h|r" end
    -- scene.items[roll id] = { bop, class (the game's item class: 4 armor), asks (it asks before a Need: not tradable later) }
    env.GetLootRollItemInfo = function(id)
      local item = scene.items[id] or {}
      return 1, item.name or "Thing", 1, 2, item.bop == true, true, true, false
    end
    env.C_Item = env.C_Item or {}
    env.C_Item.GetItemInfoInstant = function(id)
      local item = scene.items[id] or {}
      if item.unknown then return nil end
      return id, "Type", "Kind", "", 1, item.class or 4, 0
    end
    env.GetActiveLootRollIDs = function() return {} end
    env.GetLootThreshold = function() return 2 end
    env.Enum.LootMethod = { Group = 3, Needbeforegreed = 4, Masterlooter = 2 }
    env.C_PartyInfo = { GetLootMethod = function() return scene.method end }
    env.RollOnLoot = function(id, kind)
      if player.blocked then return game.send("ADDON_ACTION_BLOCKED", "IntrepidManager", "RollOnLoot()") end
      player.sent[#player.sent + 1] = { id, kind }
      if scene.items[id] and scene.items[id].asks and kind ~= 0 then return game.send("CONFIRM_LOOT_ROLL", id, kind, "Looting it will bind it to you.") end
      if not player.stuck then game.send("CANCEL_LOOT_ROLL", id) end
    end
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local function out(text) player.said[#player.said + 1] = text end
    player.game, player.ns = game, ns
    player.rolls = ns.Game.RollTest.new({ out = out, db = player.db })
    player.rolls.listen()
    player.mode = ns.Game.TestMode.new({
      out = out, db = player.db, rolls = player.rolls,
      members = function()
        local list = {}
        for _, unit in ipairs({ "player", "party1", "party2", "party3", "party4" }) do
          local name = nameOf(unit)
          if name then list[#list + 1] = { name = name, class = "MAGE", connected = true, me = unit == "player", unit = unit } end
        end
        return list
      end,
      officer = function(name) return scene.officers[name] == true end,
      amOfficer = function() return scene.officers[player.name] == true end,
      guildmate = function(name)
        if scene.outsiders[name] == "unknown" then return nil end
        return scene.outsiders[name] ~= true
      end,
    })
    player.errors = {}
    local kit = ns.UI.Kit.new({ onError = function(err) player.errors[#player.errors + 1] = tostring(err) end })
    local mode = player.mode
    player.panel = ns.UI.TestPanel.new(kit, { model = mode.model, on = mode.turnOn, off = mode.turnOff, pass = mode.pass, stop = mode.stop })
    mode.onOpen = function() player.panel.show() end
    mode.onClose = function() player.panel.hide() end
    mode.onChange = function() if player.panel.isShown() then player.panel.update(mode.model()) end end
    mode.listen()
  end

  for i, name in ipairs(PEOPLE) do
    local game = StockTemplates.install(UI.new())
    local player = { name = name, sent = {}, said = {}, db = {} }
    player.client = world.join(game, name)
    build(player, game)
    scene.players[i] = player
  end
  scene.lead = scene.players[1]
  function scene.wait(seconds) world.advance(seconds) end
  function scene.each(fn) for i, player in ipairs(scene.players) do fn(player, i) end end
  function scene.raiders(fn) for i = 2, #scene.players do fn(scene.players[i], i) end end
  function scene.send(...) for _, player in ipairs(scene.players) do player.game.send(...) end end
  function scene.roll(id) scene.send("START_LOOT_ROLL", id, 60000, id) end
  -- a press of the window's one big button, when it may be pressed
  function scene.press(player)
    local main = player.panel.parts.main
    if player.game.visible(main) and player.game.state(main).enabled ~= false then player.game.fire(main, "OnClick", "LeftButton") end
  end
  function scene.label(player) return player.game.state(player.panel.parts.main).text end
  function scene.note(player) return player.game.state(player.panel.parts.note).text end
  function scene.title(player) return player.game.state(player.panel.parts.title).text end
  function scene.reload(player)
    local game = StockTemplates.install(UI.new({ clock = player.game.clock }))
    world.rejoin(player.client, game)
    build(player, game)
    game.send("PLAYER_ENTERING_WORLD", false, true)
  end
  -- everyone passing: the leader's window, on, and a press by each raider
  function scene.start()
    scene.lead.panel.show()
    scene.press(scene.lead)
    scene.wait(1)
    scene.raiders(scene.press)
    scene.wait(1)
  end
  function scene.clean() scene.each(function(player) deep_eq(player.errors, {}) eq(player.db.testModeErrors, nil) end) end
  return scene
end

local function rowText(scene, i) return scene.lead.game.state(scene.lead.panel.parts.rows[i].text).text end

test("one press by the officer opens a window for the four raiders; nobody passes before pressing; off is back to normal for all", function()
  local scene = party()
  scene.lead.panel.show()
  eq(scene.label(scene.lead), "Turn on test mode")
  scene.press(scene.lead)
  scene.wait(1)
  eq(scene.label(scene.lead), "Turn off test mode")
  scene.raiders(function(player)
    is_true(player.panel.isShown())
    eq(scene.title(player), "Jorren Ashvale turned on test mode.")
    eq(scene.label(player), "Pass on my rolls")
  end)
  scene.roll(101)
  scene.wait(1)
  deep_eq(scene.lead.sent, { { 101, 1 } })
  scene.raiders(function(player) eq(#player.sent, 0) end)
  eq(rowText(scene, 2), "not passing")

  scene.raiders(scene.press)
  scene.wait(1)
  scene.roll(102)
  scene.wait(2)
  scene.raiders(function(player)
    deep_eq(player.sent, { { 102, 0 } })
    eq(scene.label(player), "Stop passing")
  end)
  eq(rowText(scene, 1), "Need, 2 sent")
  eq(rowText(scene, 2), "passing, 1 sent")

  scene.press(scene.lead)
  scene.wait(1)
  eq(scene.title(scene.lead), "Test mode is off.")
  eq(rowText(scene, 3), "rolls as usual, 1 sent")
  scene.roll(103)
  scene.wait(5)
  eq(#scene.lead.sent, 2)
  scene.raiders(function(player)
    eq(#player.sent, 1)
    eq(player.panel.isShown(), false)
    eq(player.rolls.isArmed(), false)
  end)
  scene.clean()
end)

test("it stays on past the arm's ten minutes while the leader's addon says so, and can be turned on again", function()
  local scene = party()
  scene.start()
  scene.wait(1900)
  scene.roll(101)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 1) end)
  scene.press(scene.lead)
  scene.wait(1)
  scene.start()
  scene.roll(102)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 2) end)
  scene.clean()
end)

test("a raider who presses Stop passing rolls as usual, alone, and the leader sees it", function()
  local scene = party()
  scene.start()
  scene.press(scene.players[3])
  scene.wait(1)
  scene.roll(101)
  scene.wait(2)
  eq(#scene.players[3].sent, 0)
  eq(#scene.players[2].sent, 1)
  eq(rowText(scene, 3), "not passing")
  scene.clean()
end)

test("a raider's loading screen stops only that raider, who can press again; a /reload brings the window back", function()
  local scene = party()
  scene.start()
  scene.players[2].game.send("PLAYER_ENTERING_WORLD", false, false)
  scene.wait(1)
  eq(scene.note(scene.players[2]), "It stopped: a loading screen.")
  eq(rowText(scene, 2), "not passing")
  scene.press(scene.players[2])
  scene.wait(1)
  eq(rowText(scene, 2), "passing, 0 sent")
  scene.reload(scene.players[4])
  eq(scene.players[4].panel.isShown(), false)
  scene.wait(31)
  is_true(scene.players[4].panel.isShown())
  eq(scene.label(scene.players[4]), "Pass on my rolls")
  scene.clean()
end)

test("when the leader's own Need stops, it goes off for everyone: a loading screen, a /reload, the arm stopped", function()
  for _, how in ipairs({ "screen", "reload", "stopped" }) do
    local scene = party()
    scene.start()
    if how == "screen" then
      scene.lead.game.send("PLAYER_ENTERING_WORLD", false, false)
    elseif how == "reload" then
      scene.reload(scene.lead)
    else
      scene.lead.rolls.disarm()
    end
    scene.wait(5)
    scene.roll(101)
    scene.wait(2)
    scene.each(function(player) eq(#player.sent, 0) end)
    scene.raiders(function(player) eq(player.panel.isShown(), false) end)
    eq(scene.lead.db.testMode, nil)
    scene.clean()
  end
end)

test("somebody joins, or another player leads: it stops for everyone", function()
  local scene = party()
  scene.start()
  scene.leader = PEOPLE[2]
  scene.send("PARTY_LEADER_CHANGED")
  scene.wait(2)
  scene.roll(101)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 0) end)
  scene.raiders(function(player) eq(player.panel.isShown(), false) end)
  scene.clean()
end)

test("only the group's leader, and only an officer, can ask: a raider's or a non-leader's message opens nothing", function()
  local scene = party({ officers = {} })
  scene.lead.panel.show()
  scene.lead.mode.turnOn()
  eq(scene.note(scene.lead), "Only Officer Alt and higher can turn it on.")
  scene.lead.game.env.C_ChatInfo.SendAddonMessage("IMMode1", "N~1~abc1", "PARTY")
  scene.wait(1)
  scene.raiders(function(player) eq(player.panel.isShown(), false) end)

  scene = party({ officers = { [PEOPLE[1]] = true, [PEOPLE[2]] = true } })
  scene.players[2].mode.turnOn() -- (an officer who does not lead)
  scene.players[2].game.env.C_ChatInfo.SendAddonMessage("IMMode1", "N~1~abc1", "PARTY")
  scene.wait(1)
  scene.each(function(player) eq(player.panel.isShown(), false) eq(player.rolls.isArmed(), false) end)
  -- and nobody but the one who turned it on can turn it off
  scene.start()
  local id = scene.lead.db.testMode.id
  scene.players[2].game.env.C_ChatInfo.SendAddonMessage("IMMode1", "F~1~" .. id, "PARTY")
  scene.wait(1)
  is_true(scene.players[3].rolls.isArmed())
  scene.clean()
end)

test("somebody in the group is not in the guild: the leader cannot turn it on, and no player's addon passes (since 0.0.60)", function()
  local scene = party({ outsiders = { ["Ness Coyle"] = true } })
  scene.lead.panel.show()
  scene.press(scene.lead)
  scene.lead.mode.turnOn() -- (not by its button either)
  eq(scene.note(scene.lead), "Ness Coyle is not in your guild.")
  scene.wait(1)
  scene.roll(101)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 0) eq(player.rolls.isArmed(), false) end)
  scene.raiders(function(player) eq(player.panel.isShown(), false) end)
  -- a leader whose addon does not check (an older build) asks: the window says why, and its button does nothing
  scene.lead.game.env.C_ChatInfo.SendAddonMessage("IMMode1", "N~1~abc1", "PARTY")
  scene.wait(1)
  eq(scene.note(scene.players[2]), "Ness Coyle is not in your guild.")
  scene.press(scene.players[2])
  scene.players[2].mode.pass()
  scene.roll(102)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 0) eq(player.rolls.isArmed(), false) end)
  -- once the outsider is gone (here: has joined the guild), the button works, and nothing is left of the note
  scene.outsiders = {}
  scene.lead.game.env.C_ChatInfo.SendAddonMessage("IMMode1", "N~1~abc2", "PARTY")
  scene.wait(0.5)
  scene.send("GROUP_ROSTER_UPDATE")
  eq(scene.title(scene.players[2]), "Jorren Ashvale turned on test mode.")
  eq(scene.note(scene.players[2]), "")
  scene.press(scene.players[2])
  is_true(scene.players[2].rolls.isArmed()) -- (it stops again: the leader's own addon has no such test on)
  -- the game has not listed the guild yet: not now; once it has, the button works
  scene = party({ outsiders = { ["Wren Calloway"] = "unknown" } })
  scene.lead.panel.show()
  scene.press(scene.lead)
  eq(scene.note(scene.lead), "The game has not listed your guild yet. Try again in a moment.")
  eq(scene.lead.rolls.isArmed(), false)
  scene.outsiders = {}
  scene.send("GUILD_ROSTER_UPDATE")
  scene.start()
  scene.roll(103)
  scene.wait(2)
  scene.each(function(player) eq(#player.sent, 1) end)
  scene.clean()
end)

test("outside the dungeon it does not start, and says why; the wrong loot method is said", function()
  local scene = party()
  scene.inside = false
  scene.lead.panel.show()
  scene.press(scene.lead)
  eq(scene.note(scene.lead), "Go into the dungeon first.")
  scene.wait(1)
  scene.raiders(function(player) eq(player.panel.isShown(), false) end)
  scene.inside, scene.method = true, 2
  scene.press(scene.lead)
  eq(scene.note(scene.lead), "The loot method is not Group Loot: nobody rolls.")
  scene.clean()
end)

test("turned off in a boss fight: it goes out when the fight ends; a player who missed it is told again", function()
  local scene = party()
  scene.start()
  scene.each(function(player) player.client.encounter = true end)
  scene.press(scene.lead)
  scene.wait(20)
  is_true(scene.players[2].rolls.isArmed())
  eq(scene.title(scene.lead), "Test mode is off. 4 still passing.")
  scene.each(function(player) player.client.encounter = false end)
  scene.wait(5)
  scene.raiders(function(player) eq(player.rolls.isArmed(), false) end)
  eq(scene.title(scene.lead), "Test mode is off.")
  scene.clean()

  local lose = false
  scene = party({ drop = function(delivery) return lose and delivery.text:sub(1, 2) == "F~" and delivery.chat == "PARTY" end })
  scene.start()
  lose = true
  scene.press(scene.lead)
  scene.wait(1)
  is_true(scene.players[2].rolls.isArmed())
  scene.roll(101) -- (their addon tells of the pass: the leader's answers that it is off)
  scene.wait(4)
  scene.raiders(function(player) eq(player.rolls.isArmed(), false) end)
  scene.clean()
end)

test("the leader is gone without a word: everyone stops by themselves after ten minutes", function()
  local scene = party()
  scene.start()
  scene.lead.client.encounter = true -- (nothing of the leader's comes through)
  scene.wait(640)
  scene.raiders(function(player) eq(player.rolls.isArmed(), false) end)
  scene.clean()
end)

test("a pass the game blocks, or a roll that stays open, shows on both sides", function()
  local scene = party()
  scene.players[2].blocked, scene.players[3].stuck = true, true
  scene.start()
  scene.roll(101)
  scene.wait(8)
  eq(scene.note(scene.players[2]), "The game blocked it. Click Pass yourself.")
  is_true(string.find(rowText(scene, 2), "1 blocked", 1, true) ~= nil)
  eq(rowText(scene, 3), "passing, 1 sent, 1 open")
  scene.clean()
end)

test("a raider's window has no list and no button for the priorities; the officer's has both", function()
  local scene = party()
  scene.start()
  local raider = scene.players[2]
  eq(raider.game.visible(raider.panel.parts.list.frame), false)
  eq(raider.game.visible(raider.panel.parts.prio), false)
  is_true(scene.lead.game.visible(scene.lead.panel.parts.list.frame))
  is_true(scene.lead.game.visible(scene.lead.panel.parts.prio))
  eq(raider.game.visible(raider.panel.parts.awards), false) -- (only what this player needs now)
  is_true(raider.game.visible(raider.panel.parts.results))
  raider.mode.stop()
  raider.panel.hide()
  scene.press(scene.lead)
  scene.wait(1)
  raider.panel.show() -- (by hand, later: no button to turn it on)
  eq(raider.game.visible(raider.panel.parts.main), false)
  eq(scene.title(raider), "Test mode is off.")
  is_true(raider.game.visible(raider.panel.parts.awards))
  scene.clean()
end)

test("an item that binds and is no gear (Corruptor's Scourgestone) is left to everyone's own click: no Need, no pass", function()
  local scene = party()
  scene.items[101] = { name = "Bound Stone", bop = true, class = 12 }
  scene.items[102] = { name = "Bound Helm", bop = true, class = 4 }
  scene.start()
  scene.roll(101)
  scene.roll(102)
  scene.wait(3)
  deep_eq(scene.lead.sent, { { 102, 1 } }) -- (gear that binds can be traded for a while: collected as before)
  scene.raiders(function(player) deep_eq(player.sent, { { 102, 0 } }) end)
  scene.each(function(player) eq(scene.note(player), "Click yourself: Bound Stone.") end)
  scene.send("CANCEL_LOOT_ROLL", 101) -- everyone clicked
  scene.wait(1)
  scene.each(function(player) eq(player.game.state(player.panel.parts.note).text, "") end)
  scene.clean()
end)

test("an item the game asks the leader about cannot be traded later: the leader's Need is not confirmed and nobody's addon passes", function()
  local scene = party()
  scene.items[101] = { name = "Odd Hat", bop = true, class = 4, asks = true }
  local confirmed = 0
  scene.lead.game.env.ConfirmLootRoll = function() confirmed = confirmed + 1 end
  scene.start()
  scene.roll(101)
  scene.wait(3)
  eq(confirmed, 0)
  scene.raiders(function(player) eq(#player.sent, 0) end)
  scene.each(function(player) eq(scene.note(player), "Click yourself: Odd Hat.") end)
  eq(rowText(scene, 1), "Need, 0 sent")
  eq(rowText(scene, 2), "passing, 0 sent")
  -- the same item from the next corpse: held at once
  scene.send("CANCEL_LOOT_ROLL", 101)
  scene.roll(101)
  scene.wait(3)
  scene.raiders(function(player) eq(#player.sent, 0) end)
  -- only the leader's word counts, and only for that item
  scene.items[103] = { name = "Fine Ring", bop = true, class = 4 }
  scene.roll(103)
  scene.wait(0.5)
  scene.players[2].mode.onMessage("IMMode1", "H~1~nope~103", "PARTY", "Jorren Ashvale")
  scene.wait(3)
  scene.raiders(function(player) deep_eq(player.sent, { { 103, 0 } }) end)
  scene.clean()
end)

test("an item the game does not know yet is treated as gear", function()
  local scene = party()
  scene.items[101] = { name = "New Thing", bop = true, unknown = true }
  scene.start()
  scene.roll(101)
  scene.wait(3)
  scene.each(function(player) eq(#player.sent, 1) end)
  scene.clean()
end)

test("an item the leader ignores is left to everyone's own click (since 0.0.58): no Need, no pass; the rest goes on", function()
  local scene = party()
  scene.lead.rolls.ignores = function(id) return id == 101 end -- (only the leader's list has it)
  scene.items[101] = { name = "Old Key" }
  scene.start()
  scene.roll(101)
  scene.roll(102)
  scene.wait(3)
  deep_eq(scene.lead.sent, { { 102, 1 } })
  scene.raiders(function(player) deep_eq(player.sent, { { 102, 0 } }) end)
  scene.each(function(player) eq(scene.note(player), "Click yourself: Old Key.") end)
  is_true(string.find(table.concat(scene.lead.said, "|"), " is on your ignored items. Click its roll yourself.", 1, true) ~= nil)
  is_true(string.find(table.concat(scene.players[2].said, "|"), " is left to every player. Click its roll yourself.", 1, true) ~= nil)
  scene.clean()
end)
