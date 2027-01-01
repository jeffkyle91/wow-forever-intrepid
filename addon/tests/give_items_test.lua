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
        return { hyperlink = FakeTrade.link(entry.id, entry.name, nil, entry.suffix), itemID = entry.id, quality = 3, isBound = entry.bound == true,
          stackCount = entry.count or 1 }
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
      out = function(text) client.said[#client.said + 1] = text end, db = client.db, version = "0.0.57",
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
    client.joined.guild = { name = "Test Guild", rank = "Member", index = 4 }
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
  eq(scene.council().masterModel().wonWaiting, 0)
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

---------------------------------------------------------------------------------------------------------------
-- What the review of build 0.0.54 found
---------------------------------------------------------------------------------------------------------------

test("a stack never goes into a trade for one award; every win of it has its own line, and split off it is given", function()
  local scene = party({ bags = { { id = 301, name = "Test Rune", count = 3 } }, decision = "council" })
  scene.council().wonItem(301, "Test Rune")
  scene.wait(3)
  scene.bags[0][1].count = 4
  scene.council().wonItem(301, "Test Rune")
  scene.wait(13)
  eq(scene.items(), "301 301")
  scene.council().command("start 30")
  scene.wait(1)
  scene.council().command("end")
  scene.wait(1)
  scene.council().award(1, "Mirelle Dunmore")
  scene.council().giveItems()
  scene.wait(4)
  eq(scene.inWindow(), "") -- (4 would have gone for the one that was awarded)
  is_true(scene.said("is a stack of 4: split one off into its own bag slot, or hand it over yourself."))
  eq(scene.items(), "301:Mirelle 301")
  scene.trade.cancel()
  scene.wait(2)
  scene.bags[0][1].count = 3
  scene.bags[0][5] = { id = 301, name = "Test Rune" }
  scene.trade.openWindow()
  scene.wait(3)
  eq(scene.inWindow(), "301")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "301:Mirelle+ 301")
  eq(scene.bags[0][1].count, 3) -- (the stack stayed)
  eq(scene.bags[0][5], nil)
end)

test("two items of one id with other suffixes are two things: each is listed, and each winner gets the one they rolled on", function()
  local bear, owl = "Test Cloak of the Bear", "Test Cloak of the Owl"
  local scene = party({ bags = { [3] = { id = 301, name = bear, suffix = 11, bound = true, line = true } }, decision = "council" })
  local function names()
    local list = {}
    for i, entry in ipairs(scene.council().session().items()) do list[i] = string.match(entry.name, "%a+$") end
    return table.concat(list, " ")
  end
  scene.council().wonItem(301, bear)
  scene.wait(3)
  scene.bags[0][1] = { id = 301, name = owl, suffix = 12, bound = true, line = true } -- (an earlier bag slot)
  scene.council().wonItem(301, owl)
  scene.wait(13)
  eq(names(), "Bear Owl")
  scene.council().command("start 30")
  scene.wait(1)
  scene.council().command("end")
  scene.wait(1)
  scene.council().award(1, "Mirelle Dunmore")
  scene.council().award(2, "Bram Tollet")
  scene.council().giveItems()
  scene.wait(3)
  eq(scene.initiated(), "Mirelle Dunmore")
  is_true(string.find(scene.trade.slots[1], bear, 1, true) ~= nil)
  eq(scene.trade.slots[2], nil)
  scene.trade.accept()
  scene.wait(5)
  eq(scene.initiated(), "Mirelle Dunmore, Bram Tollet")
  is_true(string.find(scene.trade.slots[1], owl, 1, true) ~= nil)
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "301:Mirelle+ 301:Bram+")

  -- the loot master's own one of the other name is never offered for the one that was won, nor traded for it
  local own = party({ bags = { { id = 301, name = bear, suffix = 11 } }, decision = "council" })
  own.council().wonItem(301, owl)
  own.wait(13)
  eq(own.items(), "")
  own.bags[0][4] = { id = 301, name = owl, suffix = 12, bound = true, line = true }
  own.master.game.send("BAG_UPDATE_DELAYED")
  own.wait(2)
  eq(own.council().session().item(1).name, owl)
  own.council().command("start 30")
  own.wait(1)
  own.council().command("end")
  own.wait(1)
  own.council().award(1, "Mirelle Dunmore")
  own.bags[0][4] = nil -- (gone meanwhile)
  own.council().giveItems()
  own.wait(5)
  eq(own.inWindow(), "")
  is_true(own.bags[0][1] ~= nil)
end)

test("an item the game refuses does not hold back the winner's other items", function()
  local scene = party({ bags = three(), decision = "council", trade = { refuse = { [101] = true } } })
  scene.run({})
  for n = 1, 3 do scene.council().award(n, "Mirelle Dunmore") end
  scene.council().giveItems()
  scene.wait(5)
  eq(scene.inWindow(), "102 103")
  scene.trade.accept()
  scene.wait(4)
  eq(scene.items(), "101:Mirelle 102:Mirelle+ 103:Mirelle+")
  is_true(scene.giving() ~= nil) -- (one is still owed)
end)

test("a win that reaches the bags late is listed when it comes, also beside an old bound one; until then the panel counts it", function()
  local scene = party({ bags = { { id = 301, name = "Thing 301", bound = true } } }) -- (an old one, bound for good)
  scene.council().wonItem(301, "Thing 301")
  scene.council().wonItem(302, "Thing 302")
  scene.wait(8)
  scene.bags[0][2] = { id = 301, name = "Thing 301", bound = true, line = true }
  scene.wait(6)
  eq(scene.items(), "301")
  eq(scene.council().masterModel().wonWaiting, 1)
  scene.wait(600)
  scene.bags[0][3] = { id = 302, name = "Thing 302" }
  scene.master.game.send("BAG_UPDATE_DELAYED")
  scene.master.game.send("BAG_UPDATE_DELAYED")
  scene.wait(2)
  eq(scene.items(), "301 302")
  eq(scene.council().masterModel().wonWaiting, 0)
  -- one added by hand, and a second win of it that comes after the first look: both are there
  scene.bags[0][4] = { id = 303, name = "Thing 303" }
  scene.council().bags("")
  for i, row in ipairs(scene.council().scanBags()) do
    if row.itemId == 303 then scene.council().bag(tostring(i)) end
  end
  eq(scene.items(), "301 302 303")
  scene.council().wonItem(303, "Thing 303")
  scene.wait(4)
  scene.bags[0][5] = { id = 303, name = "Thing 303" }
  scene.wait(12)
  eq(scene.items(), "301 302 303 303")
end)

test("a slow server that shows the item in the trade late: it is still marked as given", function()
  for _, seconds in ipairs({ 0.8, 2.5, 5 }) do
    local scene = party({ bags = three(), decision = "council", trade = { slow = seconds } })
    scene.run({})
    scene.council().award(1, "Mirelle Dunmore")
    scene.council().giveItems()
    scene.wait(12)
    eq(scene.inWindow(), "101")
    scene.trade.accept()
    scene.wait(4)
    eq(scene.items(), "101:Mirelle+ 102 103")
    eq(scene.initiated(), "Mirelle Dunmore")
  end
end)

test("an award taken back is not made again by Give items; Award does", function()
  local scene = party({ bags = three(), decision = "roll" })
  scene.run({ [2] = { "1 bis", "2 pass", "3 pass" }, [3] = { "1 off", "2 bis", "3 pass" } })
  scene.near["Mirelle Dunmore"], scene.near["Bram Tollet"] = false, false
  scene.council().giveItems()
  eq(scene.items(), "101:Mirelle 102:Bram 103")
  scene.council().unaward(1)
  scene.council().giveItems() -- (off)
  scene.council().giveItems()
  scene.wait(3)
  eq(scene.items(), "101 102:Bram 103")
  scene.council().award(1, "Bram Tollet")
  scene.near["Bram Tollet"] = true
  scene.wait(4)
  eq(scene.inWindow(), "101 102")
end)

test("Add what I win turned off: what waits is not listed until it is on again", function()
  local scene = party({ bags = three(), decision = "council" })
  scene.run({})
  scene.bags[0][4] = { id = 104, name = "Thing 104", bound = true, line = true }
  scene.council().wonItem(104, "Thing 104")
  scene.wait(13)
  scene.council().setAddWon(false)
  eq(scene.council().masterModel().wonWaiting, 0)
  scene.council().reset()
  scene.wait(3)
  eq(scene.items(), "")
  scene.council().setAddWon(true)
  eq(scene.items(), "104")
end)

---------------------------------------------------------------------------------------------------------------
-- Everyone answered: the loot master sees it, and may end the session early
---------------------------------------------------------------------------------------------------------------

local function answeredLines(scene)
  local count = 0
  for _, line in ipairs(scene.master.said) do
    if string.find(line, "everyone answered.", 1, true) then count = count + 1 end
  end
  return count
end

test("the panel names who still has to answer, and says when everyone has; the chat says it once", function()
  local scene = party({ bags = three(), decision = "roll" })
  local council = scene.council()
  council.bags("")
  council.bag("1 2")
  eq(council.masterModel().waiting, nil) -- (not started)
  council.command("start 60")
  scene.wait(2)
  local model = council.masterModel()
  deep_eq(model.waiting, { "you", "Mirelle Dunmore", "Bram Tollet", "Ness Coyle" })
  eq(model.allAnswered, false)
  eq(model.hellos, 4) -- (the loot master's own addon counts)
  for _, i in ipairs({ 1, 2, 3 }) do
    scene.clients[i].council.respond("1 bis")
    scene.clients[i].council.respond("2 pass")
  end
  scene.clients[4].council.respond("1 pass") -- (one of two)
  scene.wait(4)
  model = council.masterModel()
  deep_eq(model.waiting, { "Ness Coyle" })
  eq(model.allAnswered, false)
  eq(answeredLines(scene), 0)
  scene.clients[4].council.respond("2 os")
  scene.wait(2)
  model = council.masterModel()
  deep_eq(model.waiting, {})
  eq(model.allAnswered, true)
  eq(answeredLines(scene), 1)
  scene.clients[3].council.respond("1 pass") -- a changed answer is still an answer
  scene.wait(2)
  eq(council.masterModel().allAnswered, true)
  eq(answeredLines(scene), 1)
  eq(council.session().state, "running") -- (the loot master ends it)
  council.command("end")
  scene.wait(1)
  eq(council.masterModel().allAnswered, nil)
  eq(council.masterModel().waiting, nil)
end)

test("the loot master's own answer may be the last one", function()
  local scene = party({ bags = three(), decision = "roll" })
  scene.council().bags("")
  scene.council().bag("1")
  scene.council().command("start 60")
  scene.wait(2)
  for i = 2, 4 do scene.clients[i].council.respond("1 pass") end
  scene.wait(2)
  deep_eq(scene.council().masterModel().waiting, { "you" })
  scene.council().respond("1 bis")
  eq(scene.council().masterModel().allAnswered, true)
  eq(answeredLines(scene), 1)
end)

test("a raider who is offline, or without the addon, holds nobody up; nothing is said before the hellos had their time", function()
  local scene = party({ bags = three(), decision = "roll" })
  local council = scene.council()
  scene.clients[4].joined.connected = false
  council.bags("")
  council.bag("1")
  council.command("start 60")
  scene.wait(2)
  deep_eq(council.masterModel().waiting, { "you", "Mirelle Dunmore", "Bram Tollet" })
  for i = 1, 3 do scene.clients[i].council.respond("1 pass") end
  scene.wait(1)
  eq(council.masterModel().allAnswered, true)
  eq(answeredLines(scene), 1)

  -- nobody's addon hears anything: the loot master's own answer says "everyone" only after the hellos' time
  local alone = party({ bags = three(), decision = "roll" })
  for i = 2, 4 do alone.clients[i].joined.ignore = function() return true end end
  alone.council().bags("")
  alone.council().bag("1")
  alone.council().command("start 60")
  alone.council().respond("1 pass")
  alone.wait(3)
  eq(alone.council().masterModel().allAnswered, false)
  eq(answeredLines(alone), 0)
  alone.wait(4)
  eq(alone.council().masterModel().allAnswered, true)
  eq(answeredLines(alone), 1)
  eq(alone.council().masterModel().hellos, 1)
end)

-- Ignored items (since 0.0.58): the Ignore button of the list, /im ignore, Settings.

test("Ignore on the list: every one of that item goes off it and never comes back by itself; added by hand it does; Settings takes it off", function()
  local scene = party({})
  local council = scene.council()
  for i, id in ipairs({ 201, 202, 201 }) do
    scene.bags[0][i] = { id = id, name = "Thing " .. id, bound = true, line = true }
    council.wonItem(id)
  end
  scene.wait(13)
  eq(scene.items(), "201 202 201")
  council.ignoreItem(1)
  eq(scene.items(), "202")
  is_true(scene.said("is ignored from now on. Settings lists what you ignore."))
  -- won again, and once more after a /reload: never listed, and nothing waits
  scene.bags[0][4] = { id = 201, name = "Thing 201", bound = true, line = true }
  council.wonItem(201)
  scene.wait(13)
  eq(scene.items(), "202")
  eq(council.masterModel().wonWaiting, 0)
  scene.reload()
  council = scene.council()
  council.wonItem(201)
  scene.wait(13)
  eq(string.find(scene.items(), "201", 1, true), nil)
  deep_eq(council.ignoredModel(), { { id = 201, name = "Thing 201", quality = 3, icon = "Interface\\Icons\\INV_Misc_QuestionMark" } })
  -- by hand it goes on as any other
  council.bags("")
  council.bag("all")
  is_true(string.find(scene.items(), "201", 1, true) ~= nil)
  -- off the ignored items: the next win is listed again
  council.unignore(201)
  deep_eq(council.ignoredModel(), {})
  eq(council.isIgnored(201), false)
end)

test("ignored while a session is on: a win that waits for the next list is dropped; the items on offer stay", function()
  local scene = party({ bags = three(), decision = "council" })
  local council = scene.council()
  council.bags("")
  council.bag("all")
  council.command("start 60")
  scene.wait(3)
  scene.bags[0][4] = { id = 101, name = "Thing 101", bound = true, line = true }
  council.wonItem(101)
  eq(council.masterModel().wonWaiting, 1)
  council.ignoreItem(1) -- (the button is not there once it started)
  eq(council.isIgnored(101), false)
  council.ignoreCommand("|cff0070dd|Hitem:101::::::::70:::::|h[Thing 101]|h|r")
  eq(council.masterModel().wonWaiting, 0)
  eq(scene.items(), "101 102 103")
end)

test("/im ignore: several links at once, the list A to Z, and remove by its number; the same item twice is one", function()
  local scene = party({})
  local council = scene.council()
  council.ignoreCommand("")
  is_true(scene.said("no item is ignored."))
  local function link(id, name) return "|cff0070dd|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end
  council.ignoreCommand(link(302, "Zinc Bar") .. " " .. link(301, "Amber Key"))
  council.ignoreCommand(link(302, "Zinc Bar"))
  is_true(scene.said("is ignored already."))
  local names = {}
  for i, row in ipairs(council.ignoredModel()) do names[i] = row.name end
  deep_eq(names, { "Amber Key", "Zinc Bar" })
  council.ignoreCommand("remove 1")
  is_true(scene.said("Amber Key is no longer ignored."))
  deep_eq({ council.isIgnored(301), council.isIgnored(302) }, { false, true })
  -- a saved list that does not read is no list
  scene.master.db.settings.ignored = "x"
  deep_eq(council.ignoredModel(), {})
  eq(council.isIgnored(302), false)
end)
