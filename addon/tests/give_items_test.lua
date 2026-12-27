-- What the loot master wins goes on the list by itself, and Give items trades every winner their items one after another
-- (IntrepidManager/game/CouncilSession.lua's wonItem, listWon and giveItems with the real game/Trade.lua and game/Bags.lua): a loot
-- master and three raiders, each a stand-in game, a fake server and a fake trade window. Invented names and items only.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")
local FakeTrade = dofile("tests/support/fake_trade.lua")

local PEOPLE = { "Jorren Ashvale", "Mirelle Dunmore", "Bram Tollet", "Ness Coyle" }
local LINE = "You may trade this item with players that were also eligible to loot this item for the next 3 hrs 59 min (including time offline)"

-- options.bags: the loot master's ({ [slot] = { id, name, bound = true, line = true } }), options.trade: FakeTrade's options,
-- options.rolls: what math.random gives for the rolls, options.decision
local function party(options)
  options = options or {}
  local world = FakeChat.new()
  local scene = { world = world, clients = {}, near = {}, bags = { [0] = options.bags or {} }, guid = true }
  for _, name in ipairs(PEOPLE) do scene.near[name] = true end

  local function build(client, game)
    local env, first = game.env, client.name == PEOPLE[1]
    env.C_Item = {
      GetItemInfo = function(item) return "Thing", FakeTrade.link(tonumber(string.match(item, "item:(%d+)")), "Thing " .. string.match(item, "item:(%d+)")) end,
      GetItemQualityByID = function() return 4 end,
    }
    if first then
      local settings = options.trade or {}
      settings.bags = scene.bags
      scene.trade = FakeTrade.install(game, settings)
      local open = env.InitiateTrade
      env.InitiateTrade = function(unit)
        scene.trade.partner = env.GetUnitName(unit)
        return open(unit)
      end
      env.CheckInteractDistance = function(unit, index)
        if client.joined.combat then error("not in combat") end
        return index == 2 and scene.near[env.GetUnitName(unit)] == true
      end
      env.C_Container.GetContainerItemInfo = function(bag, slot)
        local entry = scene.bags[bag] and scene.bags[bag][slot]
        if not entry then return nil end
        return { hyperlink = FakeTrade.link(entry.id, entry.name), itemID = entry.id, quality = 3, isBound = entry.bound == true }
      end
      env.C_TooltipInfo = { GetBagItem = function(bag, slot)
        local entry = scene.bags[bag] and scene.bags[bag][slot]
        return { lines = { { leftText = entry and entry.name }, entry and entry.line and { leftText = LINE } or nil } }
      end }
      env.UnitIsGroupLeader = function(unit) return unit == "player" and scene.notLeader ~= true end
    end
    env.UnitExists = function(unit) return env.GetUnitName(unit) ~= nil end
    local ns = {}
    load_core(ns, "Names", "Council", "Votes", "Version")
    for _, file in ipairs({ "net/CouncilWire", "net/Outbox", "game/Bags", "game/Trade", "game/CouncilSession" }) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    client.game, client.said = game, client.said or {}
    local at = 0
    client.council = ns.Game.CouncilSession.new({
      out = function(text) client.said[#client.said + 1] = text end, db = client.db, version = "0.0.54",
      sid = first and not client.council and "ml" or nil,
      random = function(low, high)
        at = at + 1
        return (options.rolls or {})[at] or math.max(low or 1, (high or 100) - at)
      end,
    })
    client.council.audience = function() return { byRank = first, lootMaster = first } end
    client.council.listen()
  end

  for i, name in ipairs(PEOPLE) do
    local game = UI.new()
    local client = { name = name, db = { settings = { decision = options.decision } } }
    client.joined = world.join(game, name)
    build(client, game)
    scene.clients[i] = client
  end
  scene.master = scene.clients[1]
  scene.council = function() return scene.master.council end
  function scene.wait(seconds) world.advance(seconds) end
  function scene.reload()
    local game = UI.new({ clock = scene.master.game.clock })
    world.rejoin(scene.master.joined, game)
    build(scene.master, game)
    scene.master.council.entered(false, true)
  end
  function scene.items()
    local list = {}
    for i, entry in ipairs(scene.council().session() and scene.council().session().items() or {}) do
      list[i] = string.match(entry.item, "item:(%d+)") .. (entry.winner and (":" .. string.match(entry.winner, "%S+")) or "") .. (entry.given and "+" or "")
    end
    return table.concat(list, " ")
  end
  function scene.initiated()
    local list = {}
    for _, call in ipairs(scene.trade.calls) do
      if call[1] == "initiate" then list[#list + 1] = scene.master.game.env.GetUnitName(call[2]) end
    end
    return table.concat(list, ", ")
  end
  function scene.inWindow()
    local list = {}
    for slot = 1, 6 do
      local link = scene.trade.slots[slot]
      if link then list[#list + 1] = string.match(link, "item:(%d+)") end
    end
    return table.concat(list, " ")
  end
  function scene.said(text)
    for _, line in ipairs(scene.master.said) do
      if string.find(line, text, 1, true) then return true end
    end
    return false
  end
  function scene.giving() return scene.council().masterModel().giving end
  -- a session of the bags' items, over, with everyone's answers ({ [client index] = "1 bis 2 pass" ... })
  function scene.run(answers)
    scene.council().setAddWon(true)
    scene.council().bags("")
    scene.council().bag("all")
    scene.council().command("start 30")
    scene.wait(3)
    for i, lines in pairs(answers) do
      for _, line in ipairs(lines) do scene.clients[i].council.respond(line) end
    end
    scene.wait(2)
    scene.council().command("end")
    scene.wait(3)
  end
  return scene
end

local function three()
  return {
    { id = 101, name = "Thing 101", bound = true, line = true }, { id = 102, name = "Thing 102", bound = true, line = true },
    { id = 103, name = "Thing 103", bound = true, line = true },
  }
end

test("Decided by Roll: one press gives each item to its top roll, one trade after another, with only the game's Trade left to press", function()
  local scene = party({ bags = three(), decision = "roll" })
  scene.run({ [2] = { "1 bis", "2 pass", "3 bis" }, [3] = { "1 off", "2 bis", "3 pass" }, [4] = { "1 pass", "2 pass", "3 pass" } })
  eq(scene.items(), "101 102 103")
  eq(scene.council().masterModel().canGive, true)
  eq(scene.trade.open, false)
  scene.council().giveItems()
  eq(scene.items(), "101:Mirelle 102:Bram 103:Mirelle")
  scene.wait(3)
  eq(scene.initiated(), "Mirelle Dunmore")
  eq(scene.inWindow(), "101 103")
  eq(scene.giving(), "Giving to Mirelle Dunmore. Both of you press Trade.")
  scene.wait(20) -- (nothing goes on before both have pressed Trade)
  eq(scene.items(), "101:Mirelle 102:Bram 103:Mirelle")
  scene.trade.accept()
  scene.wait(5)
  eq(scene.items(), "101:Mirelle+ 102:Bram 103:Mirelle+")
  eq(scene.initiated(), "Mirelle Dunmore, Bram Tollet")
  eq(scene.inWindow(), "102")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "101:Mirelle+ 102:Bram+ 103:Mirelle+")
  eq(scene.giving(), nil)
  eq(scene.council().masterModel().canGive, false)
  is_true(scene.said("every item is given."))
end)

test("Decided by Council: only what was awarded is given; the loot master's own item stays, Disenchant is left alone", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({ [2] = { "1 bis", "2 bis", "3 bis" } })
  eq(scene.council().masterModel().canGive, false) -- (nobody was awarded anything)
  scene.council().giveItems()
  is_true(scene.said("nobody waits for an item."))
  eq(scene.items(), "101 102 103")
  scene.council().award(1, "Ness Coyle")
  scene.council().award(2, "Jorren Ashvale")
  scene.council().award(3, "Disenchant")
  scene.council().giveItems()
  scene.wait(3)
  eq(scene.initiated(), "Ness Coyle")
  eq(scene.inWindow(), "101")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "101:Ness+ 102:(you)+ 103:Disenchant")
  eq(scene.giving(), nil)
end)

test("a winner out of reach waits while the next one gets theirs; nobody is asked while a fight is on", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({})
  scene.council().award(1, "Mirelle Dunmore")
  scene.council().award(2, "Bram Tollet")
  scene.near["Mirelle Dunmore"], scene.near["Bram Tollet"] = false, false
  scene.council().giveItems()
  scene.wait(5)
  eq(scene.initiated(), "")
  eq(scene.giving(), "Come close to trade: Mirelle Dunmore, Bram Tollet.")
  scene.master.joined.combat = true
  scene.near["Bram Tollet"] = true
  scene.wait(5)
  eq(scene.initiated(), "")
  eq(scene.giving(), "Giving goes on after the fight.")
  scene.master.joined.combat = false
  scene.wait(3)
  eq(scene.initiated(), "Bram Tollet")
  scene.trade.accept()
  scene.near["Mirelle Dunmore"] = true
  scene.wait(5)
  eq(scene.initiated(), "Bram Tollet, Mirelle Dunmore")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "101:Mirelle+ 102:Bram+ 103")
end)

test("a winner who opens the trade gets their items put in; somebody who won nothing gets nothing", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({})
  scene.council().award(2, "Bram Tollet")
  scene.near["Bram Tollet"] = false
  scene.council().giveItems()
  scene.wait(2)
  scene.trade.partner = "Ness Coyle"
  scene.trade.openWindow()
  scene.wait(5)
  eq(scene.inWindow(), "")
  scene.trade.cancel()
  scene.wait(2)
  scene.trade.partner = "Bram Tollet"
  scene.trade.openWindow()
  scene.wait(3)
  eq(scene.inWindow(), "102")
  eq(scene.initiated(), "")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "101 102:Bram+ 103")
end)

test("a winner who closes the window twice is not asked again, and can open the trade themselves; Stop giving stops", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({})
  scene.council().award(1, "Mirelle Dunmore")
  scene.council().giveItems()
  scene.wait(3)
  scene.trade.cancel()
  scene.wait(5)
  eq(scene.initiated(), "Mirelle Dunmore") -- (not at once)
  scene.wait(15)
  eq(scene.initiated(), "Mirelle Dunmore, Mirelle Dunmore")
  scene.trade.cancel()
  scene.wait(60)
  eq(scene.initiated(), "Mirelle Dunmore, Mirelle Dunmore")
  eq(scene.giving(), "Ask them to open a trade with you: Mirelle Dunmore.")
  scene.trade.partner = "Mirelle Dunmore"
  scene.trade.openWindow()
  scene.wait(3)
  eq(scene.inWindow(), "101")
  scene.trade.cancel()
  scene.wait(3)
  scene.council().giveItems()
  eq(scene.giving(), nil)
  scene.trade.openWindow()
  scene.wait(5)
  eq(scene.inWindow(), "")
end)

test("a client that opens no trade without a key press: each press of Next trade is one", function()
  local scene = party({ bags = three(), decision = "council", trade = { opens = "never" } })
  scene.run({})
  scene.council().award(1, "Mirelle Dunmore")
  scene.council().award(2, "Bram Tollet")
  scene.council().giveItems()
  scene.wait(30)
  eq(scene.initiated(), "Mirelle Dunmore")
  eq(scene.council().masterModel().giveByHand, true)
  eq(scene.giving(), "Press Next trade.")
  scene.council().giveItems()
  scene.wait(5)
  eq(scene.initiated(), "Mirelle Dunmore, Bram Tollet")
  scene.council().tradeCommand("stop")
  eq(scene.giving(), nil)
end)

test("what the loot master wins goes on the list once it is in the bags; what is bound for good, and with the box off or not leading, nothing", function()
  local scene = party({})
  local council = scene.council()
  council.wonItem(201)
  council.wonItem(202)
  scene.wait(1)
  scene.bags[0][1] = { id = 201, name = "Thing 201", bound = true, line = true }
  scene.bags[0][2] = { id = 202, name = "Bound Stone", bound = true }
  scene.wait(2)
  eq(scene.items(), "201")
  council.wonItem(203) -- (slow to arrive)
  scene.wait(4)
  scene.bags[0][3] = { id = 203, name = "Thing 203" }
  scene.wait(2)
  eq(scene.items(), "201 203")
  scene.wait(10)
  eq(scene.items(), "201 203")
  -- the same item again: a second one, not the first twice
  scene.bags[0][4] = { id = 201, name = "Thing 201", bound = true, line = true }
  council.wonItem(201)
  scene.wait(13)
  eq(scene.items(), "201 203 201")
  -- added by hand before the addon does: once
  scene.bags[0][5] = { id = 204, name = "Thing 204", bound = true, line = true }
  council.wonItem(204)
  council.bags("")
  local n
  for i, row in ipairs(council.scanBags()) do if row.itemId == 204 then n = i end end
  council.bag(tostring(n))
  scene.wait(13)
  eq(scene.items(), "201 203 201 204")
  -- taken off the list: it stays off
  council.removeItem(4)
  council.listWon()
  eq(scene.items(), "201 203 201")
  -- the box off, or not the leader
  scene.bags[1] = { { id = 205, name = "Thing 205" } }
  council.setAddWon(false)
  council.wonItem(205)
  council.setAddWon(true)
  scene.notLeader = true
  council.wonItem(205)
  scene.wait(13)
  eq(scene.items(), "201 203 201")
end)

test("won while a session is on: they wait, and New session starts with them; a /reload keeps a list that was not started", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({})
  scene.bags[0][4] = { id = 104, name = "Thing 104", bound = true, line = true }
  scene.council().wonItem(104)
  scene.wait(13)
  eq(scene.items(), "101 102 103")
  eq(scene.council().session().state, "closed") -- (never thrown away: its items may not be awarded yet)
  eq(scene.council().masterModel().wonWaiting, 1)
  scene.council().reset()
  eq(scene.items(), "104")
  eq(scene.council().masterModel().wonWaiting, nil)
  scene.reload()
  eq(scene.items(), "")
  scene.wait(6)
  eq(scene.items(), "104")
  scene.council().command("start 30")
  scene.wait(1)
  eq(#scene.master.db.council.won, 0)
  scene.council().command("end")
  scene.wait(1)
  scene.council().reset()
  eq(scene.items(), "") -- (offered once)
end)
