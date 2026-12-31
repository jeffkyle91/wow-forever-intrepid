-- The sync of the assignments (IntrepidManager/net/AssignSync.lua): stand-in games in raids and in one guild pass plans and sheets
-- through the fake server (tests/support/fake_chat.lua). Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = { "core/Crc32", "core/Names", "core/Assign", "net/Outbox", "net/AssignSync" }
local SERVER = 1798500000

-- scene.add(name, how): how = { officer, leads, guild = false (not in the guild), group, alone, db, client (a /reload) }
local function scene_(options)
  options = options or {}
  local scene = { world = FakeChat.new(options), clients = {}, leaders = {}, officers = {}, strangers = {} }
  function scene.add(name, how)
    how = how or {}
    local game = UI.new({ clock = scene.world.time })
    game.env.GetServerTime = function() return SERVER + math.floor(game.clock) end
    local ns, mine = {}, { name = name, game = game, db = how.db or {}, shared = 0, repaints = 0 }
    if how.client then
      mine.joined = scene.world.rejoin(how.client, game)
    else
      mine.joined = scene.world.join(game, name)
      mine.joined.raid, mine.joined.group, mine.joined.inGroup = true, how.group, not how.alone
      mine.joined.guild = how.guild ~= false and { name = "Test Guild", rank = "Member", index = 3 } or nil
    end
    scene.officers[name] = how.officer or scene.officers[name]
    scene.leaders[name] = how.leads or scene.leaders[name]
    scene.strangers[name] = how.guild == false or nil
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    mine.ns = ns
    mine.store = ns.Assign.store(mine.db, { now = game.env.GetServerTime, me = function() return name end })
    mine.sync = ns.Net.AssignSync.new({
      store = mine.store, saved = mine.db.assign,
      officer = function(who) return scene.officers[who] == true and not scene.strangers[name] end,
      leads = function(who) return scene.leaders[who] == true end,
      guildmate = function(who)
        if scene.unlisted then return nil end -- (as after a login: the game has not listed the guild yet)
        return not scene.strangers[who] and not scene.strangers[name]
      end,
      members = function()
        local names = {}
        for _, client in ipairs(scene.world.clients) do
          if client.inGroup and client.group == mine.joined.group then names[#names + 1] = client.name end
        end
        return names
      end,
      changed = function() mine.repaints = mine.repaints + 1 end,
      shared = function() mine.shared = mine.shared + 1 end,
    })
    mine.sync.listen()
    game.send("PLAYER_ENTERING_WORLD")
    scene.clients[#scene.clients + 1] = mine
    return mine
  end
  function scene.clean() -- nothing went wrong in anybody's addon
    for _, mine in ipairs(scene.clients) do
      local stats = mine.sync.stats()
      if stats.errors ~= 0 then error(mine.name .. ": " .. stats.errors .. " errors " .. tostring(stats.lastError), 2) end
    end
  end
  return scene
end

local function t1(mine, team) return mine.store.names(team or "blue", "barrow", "sonya").t1 end

test("Share: everybody in the raid has the plan and says so; a change after that reaches them within seconds", function()
  local scene = scene_()
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  local raiders = {}
  for i = 1, 9 do raiders[i] = scene.add("Raider Placeholder" .. i) end
  scene.world.advance(6)
  leader.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  scene.world.advance(3)
  eq(t1(raiders[1]), nil) -- (not shared yet)
  eq(leader.sync.summary(), nil)
  eq(leader.sync.share("blue", "barrow"), true)
  scene.world.advance(8)
  for _, mine in ipairs(raiders) do
    eq(t1(mine), "Mirelle Dunmore")
    deep_eq(mine.sync.active(), { team = "blue", raid = "barrow", from = "Jorren Ashvale", mine = false })
    is_true(mine.shared > 0)
    eq(mine.sync.summary(), nil)
  end
  deep_eq(leader.sync.summary(), { have = 10, of = 10, missing = {} })
  leader.store.setName("blue", "barrow", "sonya", "t1", "Bram Tollet")
  leader.store.setName("blue", "barrow", "sonya", "t2", "Ness Coyle")
  eq(leader.sync.summary().have, 1)
  scene.world.advance(1.5)
  for _, mine in ipairs(raiders) do eq(t1(mine), "Bram Tollet") end
  scene.world.advance(3)
  eq(leader.sync.summary().have, 10)
  scene.clean()
end)

test("two raids at the same boss at the same time: neither hears the other's plan, and both reach the guild's officers", function()
  local scene = scene_()
  local blue = scene.add("Jorren Ashvale", { officer = true, leads = true, group = "a" })
  local blueRaider = scene.add("Mirelle Dunmore", { group = "a" })
  local red = scene.add("Bram Tollet", { officer = true, leads = true, group = "b" })
  local redRaider = scene.add("Ness Coyle", { group = "b" })
  scene.world.advance(6)
  blue.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  red.store.setName("red", "barrow", "sonya", "t1", "Ness Coyle")
  blue.sync.share("blue", "barrow")
  red.sync.share("red", "barrow")
  scene.world.advance(8)
  eq(t1(blueRaider), "Mirelle Dunmore")
  eq(blueRaider.sync.active().team, "blue")
  eq(redRaider.store.names("red", "barrow", "sonya").t1, "Ness Coyle")
  eq(redRaider.sync.active().team, "red")
  eq(blue.sync.summary().of, 2)
  eq(red.sync.summary().have, 2)
  -- the guild: a while later everybody can look up both teams, and each raid still uses its own
  scene.world.advance(180)
  for _, mine in ipairs(scene.clients) do
    eq(t1(mine, "blue"), "Mirelle Dunmore")
    eq(t1(mine, "red"), "Ness Coyle")
  end
  eq(blueRaider.sync.active().team, "blue")
  eq(blue.store.digest(), red.store.digest())
  scene.clean()
end)

test("what an officer changes at home reaches the guild; who was offline gets it at the next login; then it is quiet", function()
  local scene = scene_()
  local officer = scene.add("Jorren Ashvale", { officer = true, alone = true })
  local member = scene.add("Mirelle Dunmore", { alone = true })
  scene.world.advance(100)
  officer.store.saveBoss("barrow", "sonya", { name = "Sonya Darkhallow", jobs = { { id = "t1", label = "Main tank", who = "tank" } }, notes = "Spread out." })
  officer.store.setPlayer("Mirelle Dunmore", { class = "WARRIOR", main = "Protection", off = "Fury", team = "blue" })
  officer.store.setName("green", "hyjal", "council", "t4", "Mirelle Dunmore")
  scene.world.advance(60)
  eq(#member.store.boss("barrow", "sonya").jobs, 1)
  eq(member.store.player("Mirelle Dunmore").off, "Fury")
  eq(member.store.names("green", "hyjal", "council").t4, "Mirelle Dunmore")
  eq(member.store.digest(), officer.store.digest())
  local late = scene.add("Bram Tollet", { alone = true })
  scene.world.advance(150)
  eq(late.store.digest(), officer.store.digest())
  local sends = scene.world.sends
  scene.world.advance(600)
  eq(scene.world.sends, sends)
  scene.clean()
end)

test("two officers who each changed something while the other was offline end up with both changes", function()
  local scene = scene_()
  local one = scene.add("Jorren Ashvale", { officer = true, alone = true })
  one.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  local two = scene.add("Bram Tollet", { officer = true, alone = true })
  two.store.setName("red", "barrow", "sonya", "t1", "Ness Coyle")
  scene.world.advance(240)
  eq(one.store.digest(), two.store.digest())
  eq(t1(two, "blue"), "Mirelle Dunmore")
  eq(t1(one, "red"), "Ness Coyle")
  local sends = scene.world.sends
  scene.world.advance(600)
  eq(scene.world.sends, sends)
  scene.clean()
end)

test("from whom: a raider's changes and a stranger's are refused; a leader who is no officer changes only the plan of the raid", function()
  local scene = scene_()
  local officer = scene.add("Bram Tollet", { officer = true })
  local leader = scene.add("Jorren Ashvale", { leads = true })
  local raider = scene.add("Mirelle Dunmore")
  local stranger = scene.add("Orrin Vale", { guild = false, leads = true })
  scene.world.advance(6)
  eq(select(2, raider.sync.share("blue", "barrow")), "Only the raid's leader, an assistant or an officer can share it.")
  eq(leader.sync.mayName("blue", "barrow"), true)
  leader.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  eq(leader.sync.share("blue", "barrow"), true)
  scene.world.advance(8)
  eq(t1(raider), "Mirelle Dunmore")
  eq(t1(officer), "Mirelle Dunmore")
  eq(leader.sync.summary().have, 3) -- (the stranger's addon takes nothing from a guild it is not in)
  eq(leader.sync.mayName("red", "barrow"), false)
  eq(leader.sync.maySheets(), false)
  -- another team's names, a sheet and a player from the leader's addon: refused by everybody
  leader.store.setName("red", "barrow", "sonya", "t1", "Wren Calloway")
  leader.store.saveBoss("barrow", "sonya", { name = "Sonya Darkhallow", jobs = {}, notes = "" })
  leader.store.setPlayer("Wren Calloway", { class = "ROGUE", team = "blue" })
  scene.world.advance(60)
  eq(t1(raider, "red"), nil)
  eq(#raider.store.boss("barrow", "sonya").jobs, 6)
  eq(raider.store.player("Wren Calloway"), nil)
  is_true(raider.sync.stats().refused > 0)
  -- a raider's and a stranger's addon made to send all the same
  for _, sender in ipairs({ raider, stranger }) do
    sender.store.setName("blue", "barrow", "sonya", "t1", "Wren Calloway")
    local doc = sender.store.get("T:blue:barrow:sonya")
    sender.game.env.C_ChatInfo.SendAddonMessage("IMAsn1", "D~1~T:blue:barrow:sonya~" .. doc.at .. "~" .. doc.sum .. "~1~1~" .. doc.text, "RAID")
    sender.game.env.C_ChatInfo.SendAddonMessage("IMAsn1", "A~1~red~barrow~0~0", "RAID")
  end
  scene.world.advance(6)
  eq(t1(officer), "Mirelle Dunmore")
  eq(officer.sync.active().team, "blue")
  scene.clean()
end)

test("somebody who joins later, or reloads, gets the plan by themself", function()
  local scene = scene_()
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  scene.world.advance(6)
  leader.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  leader.sync.share("blue", "barrow")
  scene.world.advance(10)
  local late = scene.add("Bram Tollet")
  scene.world.advance(14)
  eq(t1(late), "Mirelle Dunmore")
  eq(leader.sync.summary().have, 2)
  -- the leader reloads: still their plan, and the raid hears from them again
  local again = scene.add("Jorren Ashvale", { db = leader.db, client = leader.joined })
  scene.world.advance(12)
  eq(again.sync.active().mine, true)
  eq(again.sync.summary().have, 2)
  -- a raider reloads
  local back = scene.add("Bram Tollet", { db = late.db, client = late.joined })
  scene.world.advance(12)
  eq(back.sync.active().team, "blue")
  -- the raid is over
  back.joined.inGroup = false
  back.game.send("GROUP_ROSTER_UPDATE")
  eq(back.sync.active(), nil)
  eq(t1(back), "Mirelle Dunmore") -- (the plan itself stays for next week)
  scene.clean()
end)

test("messages lost on the way are asked for again, and the leader sees who does not have the plan yet", function()
  local lose = true
  local scene = scene_({ drop = function(delivery) return lose and delivery.to == "Mirelle Dunmore" and string.sub(delivery.text, 1, 1) == "D" end })
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  local raider = scene.add("Mirelle Dunmore")
  scene.world.advance(6)
  leader.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  leader.sync.share("blue", "barrow")
  scene.world.advance(9)
  eq(t1(raider), nil)
  deep_eq(leader.sync.summary(), { have = 1, of = 2, missing = { "Mirelle Dunmore" } })
  lose = false
  leader.store.setName("blue", "barrow", "umbrinoth", "mt", "Bram Tollet")
  scene.world.advance(12)
  eq(t1(raider), "Mirelle Dunmore")
  eq(leader.sync.summary().have, 2)
  scene.clean()
end)

test("a boss fight: a change waits for its end, and says so", function()
  local scene = scene_()
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  local raider = scene.add("Mirelle Dunmore")
  scene.world.advance(6)
  leader.sync.share("blue", "barrow")
  scene.world.advance(6)
  for _, mine in ipairs(scene.clients) do mine.joined.encounter = true end
  leader.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  scene.world.advance(30)
  eq(t1(raider), nil)
  eq(leader.sync.held(), true)
  eq(select(2, leader.sync.share("blue", "barrow")), "A boss fight is on. Share it when it ends.")
  for _, mine in ipairs(scene.clients) do mine.joined.encounter = false end
  scene.world.advance(8)
  eq(t1(raider), "Mirelle Dunmore")
  eq(leader.sync.held(), false)
  scene.clean()
end)

test("a raid of 20 with nothing yet: every council job, the sheets and a roster of 60 arrive, within what the game allows", function()
  local scene = scene_({ burst = 10, perPrefix = true })
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  for i = 1, 19 do scene.add("Raider Longplaceholder" .. i) end
  scene.world.advance(6)
  for _, boss in ipairs(leader.store.bosses("hyjal")) do
    boss.notes = string.rep("Placeholder words about this boss. ", 20)
    leader.store.saveBoss("hyjal", boss.id, boss)
    for _, job in ipairs(boss.jobs) do leader.store.setName("green", "hyjal", boss.id, job.id, "Raider Longplaceholder7") end
  end
  for i = 1, 60 do leader.store.setPlayer("Member Placeholder" .. i, { class = "MAGE", main = "Frost", off = "Fire", team = "green" }) end
  leader.sync.share("green", "hyjal")
  local seconds = 0
  while leader.sync.summary().have < 20 and seconds < 600 do
    scene.world.advance(5)
    seconds = seconds + 5
  end
  is_true(seconds <= 240)
  scene.world.advance(400)
  for _, mine in ipairs(scene.clients) do eq(mine.store.digest(), leader.store.digest()) end
  local longest = 0
  for _, delivery in ipairs(scene.world.delivered) do longest = math.max(longest, #delivery.text) end
  is_true(longest <= 255)
  scene.clean()
end)

local function notes(mine, team) return (mine.store.teamNotes(team or "blue", "barrow", "sonya")) end

test("a team's own notes go out with Share and by themselves when they change; the leader sees who has them; who joins later gets them", function()
  local scene = scene_()
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  local raider = scene.add("Mirelle Dunmore")
  scene.world.advance(6)
  leader.store.setTeamNotes("blue", "barrow", "sonya", "Ness heals from the left wall.")
  leader.store.setTeamColor("blue", "purple")
  leader.sync.share("blue", "barrow")
  scene.world.advance(8)
  eq(notes(raider), "Ness heals from the left wall.")
  eq(leader.sync.summary().have, 2)
  leader.store.setTeamNotes("blue", "barrow", "sonya", "Ness heals from the right wall.")
  leader.store.setTeamColor("blue", "red")
  eq(leader.sync.summary().have, 1)
  scene.world.advance(1.5)
  eq(notes(raider), "Ness heals from the right wall.")
  eq(raider.store.team("blue").color, "red")
  scene.world.advance(3)
  eq(leader.sync.summary().have, 2)
  local late = scene.add("Bram Tollet")
  scene.world.advance(16)
  eq(notes(late), "Ness heals from the right wall.")
  eq(leader.sync.summary().have, 3)
  -- more than Share sends to the group: asked for by whisper
  for _, boss in ipairs(leader.store.bosses("barrow")) do
    leader.store.setTeamNotes("red", "barrow", boss.id, string.rep("Placeholder words. ", 60))
  end
  leader.sync.share("red", "barrow")
  scene.world.advance(40)
  for _, mine in ipairs({ raider, late }) do eq(mine.store.bookDigest("n.red.barrow"), leader.store.bookDigest("n.red.barrow")) end
  eq(leader.sync.summary().have, 3)
  scene.clean()
end)

test("team notes: a leader who is no officer writes those of the plan the raid uses and no others; a raider writes none", function()
  local scene = scene_()
  local officer = scene.add("Bram Tollet", { officer = true })
  local leader = scene.add("Jorren Ashvale", { leads = true })
  local raider = scene.add("Mirelle Dunmore")
  scene.world.advance(6)
  leader.store.setTeamNotes("blue", "barrow", "sonya", "Ours.")
  leader.sync.share("blue", "barrow")
  scene.world.advance(8)
  eq(notes(officer), "Ours.")
  eq(notes(raider), "Ours.")
  eq(leader.sync.summary().have, 3)
  leader.store.setTeamNotes("red", "barrow", "sonya", "Theirs.")
  leader.store.setTeamColor("blue", "red")
  raider.store.setTeamNotes("blue", "barrow", "sonya", "Mine.")
  local doc = raider.store.get("N:blue:barrow:sonya")
  raider.game.env.C_ChatInfo.SendAddonMessage("IMAsn1", "D~1~N:blue:barrow:sonya~" .. doc.at .. "~" .. doc.sum .. "~1~1~" .. doc.text, "RAID")
  scene.world.advance(60)
  eq(notes(officer, "red"), "")
  eq(notes(officer), "Ours.")
  eq(officer.store.team("blue").color, nil)
  is_true(officer.sync.stats().refused > 0)
  scene.clean()
end)

test("beside 0.0.61, which knows no team notes: it gets the plan as before, counts as having it, and the guild goes quiet", function()
  -- (the client of 0.0.61: it says no N message, and one that reaches it, or an N document, does nothing)
  local function unknown(text) return string.sub(text, 1, 2) == "N~" or string.find(text, "^D~1~N:") ~= nil end
  for _, oldLeads in ipairs({ false, true }) do
    local scene = scene_({ drop = function(delivery) return (delivery.to == "Orrin Vale" or delivery.from == "Orrin Vale") and unknown(delivery.text) end })
    local officer = scene.add("Jorren Ashvale", { officer = true, leads = not oldLeads })
    local raider = scene.add("Mirelle Dunmore")
    local old = scene.add("Orrin Vale", { officer = true, leads = oldLeads })
    scene.world.advance(6)
    officer.store.setTeamNotes("blue", "barrow", "sonya", "Ness heals from the left wall.")
    officer.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
    local sharer = oldLeads and old or officer
    if oldLeads then scene.world.advance(150) end -- (the guild's sync brings the name to the old one first)
    sharer.sync.share("blue", "barrow")
    scene.world.advance(12)
    eq(t1(old), "Mirelle Dunmore")
    eq(t1(raider), "Mirelle Dunmore")
    eq(notes(old), "")
    eq(sharer.sync.summary().have, 3)
    officer.store.setName("blue", "barrow", "sonya", "t1", "Bram Tollet")
    scene.world.advance(8)
    eq(t1(old), "Bram Tollet")
    eq(sharer.sync.summary().have, 3)
    scene.world.advance(400)
    eq(notes(raider), "Ness heals from the left wall.")
    local sends = scene.world.sends
    scene.world.advance(900)
    eq(scene.world.sends, sends)
    scene.clean()
  end
end)

test("what 0.0.61 reads of a shared plan is unchanged: the same A and S messages, with one more before each", function()
  local scene = scene_()
  local leader = scene.add("Jorren Ashvale", { officer = true, leads = true })
  scene.add("Mirelle Dunmore")
  scene.world.advance(6)
  leader.store.setTeamNotes("blue", "barrow", "sonya", "Ness heals from the left wall.")
  leader.sync.share("blue", "barrow")
  scene.world.advance(8)
  local seen = {}
  for _, delivery in ipairs(scene.world.delivered) do
    local kind = string.sub(delivery.text, 1, 1)
    if kind == "A" or kind == "S" then
      is_true(string.find(delivery.text, "^[AS]~1~[a-z0-9]+~[a-z0-9]+~%x+~%x+$") ~= nil)
      eq(seen.last, "N")
      seen[kind] = true
    end
    seen.last = kind
  end
  is_true(seen.A and seen.S)
  scene.clean()
end)

test("everybody who logs in with the same old copy gets the plans, one after the other, a new officer too; then it is quiet", function()
  local scene = scene_()
  local officer = scene.add("Jorren Ashvale", { officer = true, alone = true })
  officer.store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  officer.store.setPlayer("Mirelle Dunmore", { class = "WARRIOR", main = "Protection", team = "blue" })
  scene.world.advance(300)
  local late = {}
  for i, name in ipairs({ "Mirelle Dunmore", "Bram Tollet", "Ness Coyle", "Wren Calloway", "Orrin Vale" }) do -- (all with nothing)
    late[i] = scene.add(name, { alone = true, officer = i >= 4 })
    scene.world.advance(200)
    eq(t1(late[i]), "Mirelle Dunmore")
    eq(late[i].store.digest(), officer.store.digest())
  end
  -- several at once: the officers say it a few times at most, not once for each
  local hellos = 0
  for _, mine in ipairs(scene.clients) do hellos = hellos + mine.sync.stats().hellos end
  local many = {}
  for i = 1, 20 do many[i] = scene.add("Raider Placeholder" .. i, { alone = true }) end
  scene.world.advance(400)
  for _, mine in ipairs(many) do eq(mine.store.digest(), officer.store.digest()) end
  local after = 0
  for _, mine in ipairs(scene.clients) do after = after + mine.sync.stats().hellos end
  is_true(after - hellos - #many <= 9) -- (three officers, one each half a minute at most)
  -- one who comes back with the old copy gets it again
  local back = scene.add("Bram Tollet", { client = late[2].joined, alone = true })
  scene.world.advance(200)
  eq(back.store.digest(), officer.store.digest())
  local sends = scene.world.sends
  scene.world.advance(1800)
  eq(scene.world.sends, sends)
  scene.clean()
end)

test("while the game has not listed the guild, nobody is sent the plans; a guildmate gets them once it has", function()
  local scene = scene_()
  local officer = scene.add("Jorren Ashvale", { officer = true })
  scene.add("Mirelle Dunmore")
  scene.add("Tavian Holt", { guild = false })
  scene.world.advance(100)
  officer.store.setName("blue", "barrow", "sonya", "t1", "Bram Tollet")
  officer.store.setTeamNotes("blue", "barrow", "sonya", "Ours alone")
  scene.world.advance(100)
  local function ask(name)
    local from = #scene.world.delivered
    for _, text in ipairs({ "Q~1", "W~1~t.blue.barrow", "W~1~n.blue.barrow" }) do officer.game.send("CHAT_MSG_ADDON", "IMAsn1", text, "WHISPER", name) end
    return function()
      local got = 0
      for i = from + 1, #scene.world.delivered do
        local delivery = scene.world.delivered[i]
        if delivery.to == name and string.find(delivery.text, "^[DI]~") then got = got + 1 end
      end
      return got
    end
  end
  scene.unlisted = true
  local guildmate, stranger = ask("Mirelle Dunmore"), ask("Tavian Holt")
  scene.world.advance(4)
  eq(guildmate(), 0)
  eq(stranger(), 0)
  scene.unlisted = false
  scene.world.advance(20)
  eq(guildmate(), 3)
  eq(stranger(), 0)
  -- never listed: they are never answered
  scene.unlisted = true
  guildmate = ask("Mirelle Dunmore")
  scene.world.advance(60)
  scene.unlisted = false
  scene.world.advance(60)
  eq(guildmate(), 0)
  scene.clean()
end)
