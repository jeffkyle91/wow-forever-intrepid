-- Groups that are not the guild's: the whole addon, every file of the TOC, for five players of different guilds, with every call that can
-- answer one of the game's loot rolls counted. What must hold (the loot owner's question of 2026-12-27): the addon never passes or rolls
-- for anyone in such a group, whoever leads it, and a stranger's loot session opens nothing. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local NAMES = { "Jorren Ashvale", "Mirelle Dunmore", "Bram Tollet", "Ness Coyle", "Wren Calloway" }
local RANK_NAMES = { "Guild Master", "Officer", "Officer Alt", "Member", "Initiate" }
local OTHER = { name = "Other Guild", rank = "Officer", index = 1 }
local ITEM = "|cff1eff00|Hitem:5001::::::::70:::::|h[Odd Ring]|h|r"

local function tocFiles()
  local files = {}
  for line in string.gmatch(read_file("IntrepidManager/IntrepidManager.toc"), "[^\r\n]+") do
    if not string.find(line, "^#") and string.find(line, "%.lua$") then files[#files + 1] = (string.gsub(line, "\\", "/")) end
  end
  return files
end

-- Five players in one dungeon group, the first one leading. guilds = { [name] = guild, or false for none }; the others are in Test Guild,
-- where the first is an Officer and the rest are Members.
local function group(guilds)
  guilds = guilds or {}
  local world = FakeChat.new()
  world.rankNames = RANK_NAMES
  local scene = { world = world, leader = NAMES[1], inside = true }
  for i, name in ipairs(NAMES) do
    local game = StockTemplates.install(UI.new({ known = UI.full_known() }))
    local player = { name = name, game = game, calls = {} }
    player.client = world.join(game, name)
    if guilds[name] ~= false then
      player.client.guild = guilds[name] or { name = "Test Guild", rank = i == 1 and "Officer" or "Member", index = i == 1 and 1 or 3 }
    end
    local env = game.env
    local function nameOf(unit) return env.GetUnitName(unit) end
    env.UnitName = nameOf
    env.UnitGUID = function(unit) local who = nameOf(unit) return who and ("Player-1-" .. string.byte(who, 1) .. #who) or nil end
    env.UnitClass = function() return "Mage", "MAGE" end
    env.UnitIsGroupLeader = function(unit) return nameOf(unit) == scene.leader end
    env.IsInInstance = function() return scene.inside, scene.inside and "party" or "none" end
    env.InCombatLockdown = function() return false end
    env.GetBuildInfo = function() return "1.60.1", "70425", "Oct 15 2026", 16001 end
    env.C_AddOns = { GetAddOnMetadata = function() return "0.0.66" end }
    env.GetLootRollItemLink = function() return ITEM end
    env.GetLootRollItemInfo = function() return 1, "Odd Ring", 1, 2, false, true, true, false end
    env.GetLootThreshold = function() return 2 end
    env.GetOptOutOfLoot = function() return false end
    env.C_Item = env.C_Item or {}
    env.C_Item.GetItemInfoInstant = function(id) return id, "Type", "Kind", "", 1, 4, 0 end
    env.C_Item.GetItemIconByID = function(id) return 133000 + id end
    env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
    env.C_PartyInfo = env.C_PartyInfo or {}
    env.C_PartyInfo.GetLootMethod = function() return 3 end
    local function counted(what) return function(first, second) player.calls[#player.calls + 1] = what .. " " .. tostring(second == nil and first or second) end end
    env.RollOnLoot, env.ConfirmLootRoll, env.SetOptOutOfLoot = counted("roll"), counted("confirm"), counted("optout")
    env.GiveMasterLoot, env.C_PartyInfo.SetLootMethod = counted("give"), counted("method")
    local ns = {}
    for _, file in ipairs(tocFiles()) do game.load("IntrepidManager/" .. file, ns) end
    game.send("ADDON_LOADED", "IntrepidManager")
    game.send("PLAYER_ENTERING_WORLD", true, false)
    player.ns = ns
    function player.say(text) env.SlashCmdList.INTREPIDMANAGER(text) end
    function player.output() return table.concat(game.printed, "\n") end
    -- presses the visible button with these words
    function player.press(words)
      for _, widget in ipairs(game.frames) do
        local state = game.state(widget)
        if state.kind == "Button" and state.text == words and state.enabled ~= false and game.visible(widget) then
          game.fire(widget, "OnClick", "LeftButton")
          return true
        end
      end
      return false
    end
    function player.sees(window) local frame = game.named[window] return frame ~= nil and game.visible(frame) == true end
    scene[i] = player
  end
  local nextRoll = 0
  function scene.wait(seconds) world.advance(seconds) end
  function scene.rolls(n)
    for _ = 1, n do
      nextRoll = nextRoll + 1
      for _, player in ipairs(scene) do player.game.send("START_LOOT_ROLL", nextRoll, 60000, nextRoll) end
      scene.wait(3)
    end
  end
  function scene.calls()
    local counts = {}
    for _, player in ipairs(scene) do counts[#counts + 1] = #player.calls end
    return table.concat(counts, ",")
  end
  -- which of the four others see this window
  function scene.see(window)
    local seen = {}
    for i = 2, 5 do seen[#seen + 1] = scene[i].sees(window) and "yes" or "no" end
    return table.concat(seen, ",")
  end
  -- the leader's loot session of one item, by the buttons; returns true when it runs
  function scene.offer()
    scene[1].say("session add " .. ITEM)
    scene[1].say("session")
    return scene[1].press("Start session") and scene[1].press("Custom") and scene[1].press("Start")
      and string.find(scene[1].output(), "started: 1 item", 1, true) ~= nil
  end
  function scene.clean()
    for _, player in ipairs(scene) do
      eq(string.find(string.gsub(player.output(), "calls raised an error", ""), "error", 1, true), nil)
      eq(player.game.env.IntrepidManagerDB.testModeErrors, nil)
    end
  end
  scene.wait(5)
  return scene
end

-- An officer of another guild leads two of Test Guild, one of a third guild and one with no guild.
local function strangers()
  return { [NAMES[1]] = OTHER, [NAMES[4]] = { name = "Third Guild", rank = "Member", index = 3 }, [NAMES[5]] = false }
end

local TEST_WINDOW, OFFERS = "IntrepidManagerTestPanel", "IntrepidManagerOffers"
local LINE = "Jorren Ashvale offers loot, but is not in your guild. Tell them what you want."

local function times(player, text)
  local n = 0
  for _, line in ipairs(player.game.printed) do
    if string.find(line, text, 1, true) then n = n + 1 end
  end
  return n
end

test("a pickup group, everyone with the addon: nobody's addon answers a roll, and its officer cannot turn Test mode on", function()
  local scene = group(strangers())
  scene.rolls(10)
  eq(scene.calls(), "0,0,0,0,0")
  scene[1].say("testmode")
  is_true(scene[1].sees(TEST_WINDOW))
  scene[1].press("Turn on test mode")
  scene.wait(20)
  scene.rolls(10)
  eq(scene.calls(), "0,0,0,0,0") -- (the officer's own addon does not roll Need on everything either)
  eq(scene.see(TEST_WINDOW), "no,no,no,no")
  -- the officer's own guildmate in the group is asked nothing either
  scene = group({ [NAMES[1]] = OTHER, [NAMES[2]] = { name = "Other Guild", rank = "Member", index = 3 } })
  scene[1].say("testmode")
  scene[1].press("Turn on test mode")
  scene.wait(5)
  scene.rolls(5)
  eq(scene.calls(), "0,0,0,0,0")
  eq(scene.see(TEST_WINDOW), "no,no,no,no")
  scene.clean()
end)

test("a stranger's loot session opens no window, says once who offers loot, sends nothing back and answers no roll", function()
  local scene = group(strangers())
  is_true(scene.offer())
  scene.wait(10)
  eq(scene.see(OFFERS), "no,no,no,no")
  for i = 2, 5 do eq(times(scene[i], LINE), 1) end
  for _, delivery in ipairs(scene.world.delivered) do
    local kind, sid = string.match(delivery.text, "^(%u)~1~([^~]*)")
    is_true(not (delivery.prefix == "IMC1" and kind == "K" and sid ~= "0")) -- (no hello to the session)
  end
  scene.rolls(5)
  eq(scene.calls(), "0,0,0,0,0")
  -- the item given and the session over: still nothing
  scene.wait(120)
  eq(scene.see(OFFERS), "no,no,no,no")
  for i = 2, 5 do eq(times(scene[i], LINE), 1) end
  -- a mixed group: only the loot master's guildmate gets the window
  scene = group({ [NAMES[1]] = OTHER, [NAMES[3]] = { name = "Other Guild", rank = "Member", index = 3 }, [NAMES[5]] = false })
  is_true(scene.offer())
  scene.wait(10)
  eq(scene.see(OFFERS), "no,yes,no,no")
  eq(times(scene[3], "is not in your guild"), 0)
  scene.rolls(5)
  is_true(scene[3].press("Pass")) -- (an answer to the loot master, not to the game's roll)
  scene.wait(2)
  eq(scene.calls(), "0,0,0,0,0")
  scene.clean()
end)

test("the same in the guild's own group: the session opens for all, and Test mode passes only for who pressed", function()
  local scene = group()
  is_true(scene.offer())
  scene.wait(10)
  eq(scene.see(OFFERS), "yes,yes,yes,yes")
  scene = group()
  scene[1].say("testmode")
  is_true(scene[1].press("Turn on test mode"))
  scene.wait(3)
  eq(scene.see(TEST_WINDOW), "yes,yes,yes,yes")
  scene.rolls(2)
  eq(scene.calls(), "2,0,0,0,0")
  is_true(scene[2].press("Pass on my rolls"))
  scene.wait(2)
  scene.rolls(2)
  eq(scene.calls(), "4,2,0,0,0")
  deep_eq(scene[2].calls, { "roll 0", "roll 0" })
  scene.clean()
end)

test("a pass does not follow a player out of the run: a loading screen, a new leader, outside the dungeon, a stranger who joins", function()
  for _, how in ipairs({ "loading", "leader", "outside", "stranger" }) do
    local scene = group()
    scene[1].say("testmode")
    scene[1].press("Turn on test mode")
    scene.wait(3)
    is_true(scene[2].press("Pass on my rolls"))
    scene.wait(2)
    if how == "loading" then
      scene[2].game.send("PLAYER_ENTERING_WORLD", false, false)
    elseif how == "leader" then
      scene.leader = NAMES[4]
      for _, player in ipairs(scene) do player.game.send("PARTY_LEADER_CHANGED") end
    elseif how == "outside" then
      scene.inside = false
      for _, player in ipairs(scene) do player.game.send("ZONE_CHANGED_NEW_AREA") end
    else
      scene[5].client.inGroup = false -- (one leaves, a stranger takes the place)
      scene.world.join(UI.new(), "Tavian Holt")
      for _, player in ipairs(scene) do player.game.send("GROUP_ROSTER_UPDATE") end
    end
    scene.wait(2)
    scene.rolls(5)
    eq(#scene[2].calls, 0)
  end
end)

-- the leader's plan of a boss with Mirelle on the first job, shared with the group by its button
local MY_JOBS = "IntrepidManagerMyJobs"
local function plan(scene)
  local env = scene[1].game.env
  local store = scene[1].ns.Assign.store(env.IntrepidManagerDB, { now = env.GetServerTime, me = function() return NAMES[1] end })
  is_true(store.setName("blue", "barrow", "sonya", "t1", NAMES[2]))
  is_true(store.setTeamNotes("blue", "barrow", "sonya", "Ours alone"))
  scene[1].say("assign")
  return scene[1].press("Share with raid")
end
local function docs(player)
  local n = 0
  for _ in pairs(player.game.env.IntrepidManagerDB.assign.docs or {}) do n = n + 1 end
  return n
end

test("a stranger's boss plan opens no window and is not kept, and a stranger gets none of the guild's", function()
  local scene = group(strangers())
  is_true(plan(scene))
  scene.wait(60)
  eq(scene.see(MY_JOBS), "no,no,no,no")
  for i = 2, 5 do
    eq(docs(scene[i]), 0)
    eq(scene[i].game.env.IntrepidManagerDB.assign.active, nil)
  end
  -- the others ask for all of it by whisper: only the officer's own guildmates would get an answer
  local before = #scene.world.delivered
  for i = 2, 5 do
    for _, text in ipairs({ "Q~1", "W~1~t.blue.barrow", "W~1~n.blue.barrow", "W~1~b.barrow", "J~1" }) do
      scene[1].game.send("CHAT_MSG_ADDON", "IMAsn1", text, text == "J~1" and "PARTY" or "WHISPER", NAMES[i])
    end
  end
  scene.wait(20)
  for i = before + 1, #scene.world.delivered do
    local delivery = scene.world.delivered[i]
    is_true(not (delivery.prefix == "IMAsn1" and string.find(delivery.text, "^[DI]")))
  end
  eq(scene.calls(), "0,0,0,0,0")
  scene.clean()
  -- the same in the guild's own group: everyone has the plan, and the one with a job sees it
  scene = group()
  is_true(plan(scene))
  scene.wait(60)
  eq(scene.see(MY_JOBS), "yes,no,no,no")
  for i = 2, 5 do is_true(docs(scene[i]) > 0) end
  scene.clean()
end)

test("messages a stranger makes up open nothing and answer nothing, in every channel", function()
  local scene = group(strangers())
  for _, text in ipairs({ "N~1~abc1", "S~1~abc1~P~1~0~0", "H~1~abc1~5001", "F~1~abc1" }) do
    for _, chat in ipairs({ "PARTY", "RAID", "WHISPER" }) do
      for i = 2, 5 do scene[i].game.send("CHAT_MSG_ADDON", "IMMode1", text, chat, NAMES[1]) end
    end
  end
  for _, text in ipairs({ "C~1~zz1~Jorren Ashvale", "T~1~zz1", "B~1~zz1~r", "L~1~zz1~b=Need,p=Pass", "I~1~zz1~1~1~60~4~item:5001~Odd Ring", "A~1~zz1~1~Mirelle Dunmore",
    "D~1~zz1~1=Mirelle Dunmore:b:55", "X~1~zz1", "I~1~zz2~1~1~60~4~item:5001~Odd Ring" }) do
    for _, chat in ipairs({ "PARTY", "WHISPER" }) do
      for i = 2, 5 do scene[i].game.send("CHAT_MSG_ADDON", "IMC1", text, chat, NAMES[1]) end
    end
  end
  scene.wait(10)
  scene.rolls(5)
  eq(scene.calls(), "0,0,0,0,0")
  eq(scene.see(TEST_WINDOW), "no,no,no,no")
  eq(scene.see(OFFERS), "no,no,no,no")
  for i = 2, 5 do eq(times(scene[i], LINE), 1) end -- (the session that ended at once is not named)
  scene.clean()
end)

test("the game lists the guild late, just after a login: the session waits and opens with the time that is left; a guild never listed is said", function()
  local scene = group()
  local late, never = scene[2], scene[3]
  local listed = false
  for _, player in ipairs({ late, never }) do
    local info, roster = player.game.env.GetGuildInfo, player.game.env.GetGuildRosterInfo
    local function told() return player == late and listed end
    player.game.env.GetGuildInfo = function(unit) if told() then return info(unit) end end
    player.game.env.GetGuildRosterInfo = function(index) if told() then return roster(index) end end
  end
  is_true(scene.offer())
  scene.wait(6)
  eq(scene.see(OFFERS), "no,no,yes,yes")
  listed = true
  late.game.send("GUILD_ROSTER_UPDATE")
  eq(scene.see(OFFERS), "yes,no,yes,yes")
  -- the same seconds left as on the others' clocks
  local mine, theirs = string.match(late.output(), "offers 1 item, (%d+) seconds"), string.match(scene[4].output(), "offers 1 item, (%d+) seconds")
  is_true(mine ~= nil and theirs ~= nil)
  is_true(tonumber(theirs) - tonumber(mine) >= 5 and tonumber(theirs) - tonumber(mine) <= 8)
  eq(times(late, "offers loot, but"), 0)
  is_true(late.press("Pass"))
  scene.wait(1)
  eq(scene.calls(), "0,0,0,0,0")
  scene.wait(15)
  eq(times(never, "Jorren Ashvale offers loot, but the game has not listed your guild yet. Tell them what you want."), 1)
  scene.clean()
end)

test("the addon's files: no call that changes the game's Pass on Loot or the loot method or presses OK on a roll, and one place that answers rolls", function()
  local answering = {}
  for _, file in ipairs(tocFiles()) do
    local text = read_file("IntrepidManager/" .. file)
    for _, name in ipairs({ "SetOptOutOfLoot", "SetLootMethod", "ConfirmLootRoll", "ConfirmLootSlot" }) do
      if string.find(text, name, 1, true) then error(file .. " names " .. name) end
    end
    if string.find(text, "RollOnLoot", 1, true) then answering[#answering + 1] = file end
    if string.find(text, "%.arm%(") and file ~= "game/TestMode.lua" and file ~= "game/RollTest.lua" then error(file .. " arms rolls") end
  end
  deep_eq(answering, { "game/RollTest.lua" })
end)
