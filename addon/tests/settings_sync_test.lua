-- The group sync (IntrepidManager/net/SettingsSync.lua): stand-in games in one group pass a loot master's settings through the fake
-- server (tests/support/fake_chat.lua), and each says what it holds. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = { "core/Crc32", "core/Names", "core/Council", "net/Outbox", "net/SettingsSync" }
local USUAL = "b=Best in slot,u=Upgrade,o=Off-spec"
local OFFICERS = { ["Jorren Ashvale"] = true, ["Bram Tollet"] = true }

local function party()
  local scene = { world = FakeChat.new(), clients = {} }
  function scene.add(name, how)
    how = how or {}
    local game = UI.new({ clock = scene.world.time })
    local ns = {}
    local mine = { name = name, game = game, said = {}, repaints = 0, busy = false, priorities = how.priorities,
      settings = how.settings or { choices = USUAL, decision = "council", ignored = {} } }
    mine.joined = scene.world.join(game, name)
    if how.alone then mine.joined.inGroup = false end
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    mine.ns = ns
    mine.sync = ns.Net.SettingsSync.new({
      out = function(text) mine.said[#mine.said + 1] = text end,
      shared = function() return mine.settings end,
      take = function(shared, from) mine.settings, mine.from = shared, from end,
      busy = function() return mine.busy end,
      priorities = function() return mine.priorities end,
      officer = function(who) return OFFICERS[who] end,
      members = function()
        local names = {}
        for _, client in ipairs(scene.world.clients) do
          if client.inGroup then names[#names + 1] = client.name end
        end
        return names
      end,
      changed = function() mine.repaints = mine.repaints + 1 end,
    })
    mine.sync.listen()
    game.send("PLAYER_ENTERING_WORLD")
    scene.clients[#scene.clients + 1] = mine
    return mine
  end
  return scene
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local OWN = { choices = "b=Need,c=Minor upgrade,o=Greed", decision = "roll",
  ignored = { { id = 12811, quality = 1, name = "Some Item" }, { id = 520, quality = 2, name = "Cl\195\169: d'Or\195\169e~|" } } }

test("the settings as text and back; two settings are the same when their answers, Decided by and ignored items are", function()
  local scene = party()
  local Sync = scene.add("Jorren Ashvale").ns.Net.SettingsSync
  local text = Sync.write(OWN)
  eq(text, "b=Need,c=Minor upgrade,o=Greed~roll~12811:1:Some Item;520:2:Cl\195\169  d'Or\195\169e  ")
  local back = Sync.read(text)
  eq(back.choices, OWN.choices)
  eq(back.ignored[2].id, 520)
  eq(Sync.id(back), Sync.id(OWN))
  eq(Sync.id({ choices = OWN.choices, decision = "roll", ignored = { { id = 520 }, { id = 12811 } } }), Sync.id(OWN)) -- (any order or name)
  is_true(Sync.id({ choices = OWN.choices, decision = "council", ignored = OWN.ignored }) ~= Sync.id(OWN))
  is_true(Sync.id({ choices = USUAL, decision = "roll", ignored = OWN.ignored }) ~= Sync.id(OWN))
  is_true(Sync.id({ choices = OWN.choices, decision = "roll", ignored = {} }) ~= Sync.id(OWN))
  for _, bad in ipairs({ "", "b=Need~roll", "b=Need~often~", "b=Need,b=Greed~roll~", "b=Need~roll~x:1:A", "b=Need~roll~5:9:A", "b=Need~roll~5:1:A;5:1:A",
    "b=Need~roll~0:1:A", "b=Need~roll~5:1:A~more" }) do eq(Sync.read(bad), nil) end
end)

test("Sync group: everyone in the group takes the loot master's settings, says so, and the list shows them in sync", function()
  local scene = party()
  local master = scene.add("Jorren Ashvale", { settings = OWN })
  local raider, officer = scene.add("Mirelle Dunmore"), scene.add("Bram Tollet")
  scene.world.advance(8)
  eq(master.sync.state("Mirelle Dunmore").settings, "other") -- (said when they joined)
  eq(raider.sync.state("Bram Tollet").settings, "same")
  eq(raider.sync.state("Jorren Ashvale").settings, "other")
  eq(master.sync.state("Orrin Vale"), nil)
  eq(master.sync.push(), true)
  scene.world.advance(6)
  for _, mine in ipairs({ raider, officer }) do
    eq(mine.settings.choices, OWN.choices)
    eq(mine.settings.decision, "roll")
    eq(#mine.settings.ignored, 2)
    is_true(said(mine, "settings updated from Jorren Ashvale's addon."))
    eq(master.sync.state(mine.name).settings, "same")
    is_true(mine.repaints > 0)
  end
  eq(raider.sync.state("Bram Tollet").settings, "same")
  -- pressed again: nobody is told of anything new
  local lines = #raider.said
  master.sync.push()
  scene.world.advance(6)
  eq(#raider.said, lines)
  -- the loot master changes something: out of sync until the next Sync group
  master.settings = { choices = USUAL, decision = "roll", ignored = {} }
  master.sync.tell()
  scene.world.advance(4)
  eq(master.sync.state("Mirelle Dunmore").settings, "other")
  eq(raider.sync.state("Jorren Ashvale").settings, "other")
end)

test("a long list of ignored items goes in parts within the game's limit and arrives whole", function()
  local scene = party()
  local ignored = {}
  for i = 1, 200 do ignored[i] = { id = 1000 + i, quality = i % 5, name = "\195\137l\195\169gant Thing of the Placeholder " .. i } end
  local master = scene.add("Jorren Ashvale", { settings = { choices = USUAL, decision = "council", ignored = ignored } })
  local raider = scene.add("Mirelle Dunmore")
  scene.world.advance(8)
  master.sync.push()
  scene.world.advance(70)
  eq(#raider.settings.ignored, 200)
  eq(raider.settings.ignored[200].name, ignored[200].name)
  eq(master.sync.state("Mirelle Dunmore").settings, "same")
  eq(master.sync.stats().dropped, 0)
end)

test("settings are taken from Officer Alt and higher only: a raider's button says so, and settings sent all the same are refused", function()
  local scene = party()
  local master, raider = scene.add("Jorren Ashvale"), scene.add("Mirelle Dunmore", { settings = OWN })
  scene.world.advance(8)
  local ok, why = raider.sync.push()
  eq(ok, false)
  eq(why, "only the guild rank Officer Alt and higher can sync their settings to the group.")
  -- (an addon made to send anyway)
  local text = raider.ns.Net.SettingsSync.write(OWN)
  raider.game.env.C_ChatInfo.SendAddonMessage("IMSet1", "P~1~" .. raider.ns.Crc32.hex(text) .. "~1~1~" .. text, "PARTY")
  scene.world.advance(3)
  eq(master.settings.choices, USUAL)
  eq(master.sync.stats().refused, 1)
  -- damaged on the way: refused too
  local officer = scene.add("Bram Tollet")
  officer.game.env.C_ChatInfo.SendAddonMessage("IMSet1", "P~1~00000000~1~1~" .. text, "PARTY")
  scene.world.advance(3)
  eq(master.settings.choices, USUAL)
  eq(master.sync.stats().refused, 2)
end)

test("the button says why nothing goes out: outside a group, and during a boss fight", function()
  local scene = party()
  local master = scene.add("Jorren Ashvale", { alone = true })
  local ok, why = master.sync.push()
  eq(ok, false)
  is_true(string.find(why, "join a group first", 1, true) ~= nil)
  master.joined.inGroup, master.joined.encounter = true, true
  ok, why = master.sync.push()
  eq(ok, false)
  is_true(string.find(why, "a boss fight is on", 1, true) ~= nil)
end)

test("while a loot session of their own is open, another loot master's settings wait for its end", function()
  local scene = party()
  local master, officer = scene.add("Jorren Ashvale", { settings = OWN }), scene.add("Bram Tollet")
  scene.world.advance(8)
  officer.busy = true
  master.sync.push()
  scene.world.advance(30)
  eq(officer.settings.choices, USUAL)
  eq(officer.sync.waiting(), true)
  eq(master.sync.state("Bram Tollet").settings, "other")
  officer.busy = false
  scene.world.advance(15)
  eq(officer.settings.choices, OWN.choices)
  eq(master.sync.state("Bram Tollet").settings, "same")
end)

test("a raider who joins after Sync group gets the settings by themself, once; not after the loot master changed or left", function()
  local scene = party()
  local master = scene.add("Jorren Ashvale", { settings = OWN })
  scene.add("Mirelle Dunmore")
  scene.world.advance(8)
  master.sync.push()
  scene.world.advance(5)
  local late = scene.add("Ness Coyle")
  scene.world.advance(12)
  eq(late.settings.choices, OWN.choices)
  eq(master.sync.state("Ness Coyle").settings, "same")
  -- they change theirs on purpose and reload: it is not pushed on them again
  late.settings = { choices = USUAL, decision = "council", ignored = {} }
  late.game.send("PLAYER_ENTERING_WORLD")
  scene.world.advance(12)
  eq(late.settings.choices, USUAL)
  -- the loot master changed since: a new raider waits for the next Sync group
  master.settings = { choices = "b=Need", decision = "roll", ignored = {} }
  local last = scene.add("Orrin Vale")
  scene.world.advance(12)
  eq(last.settings.choices, USUAL)
end)

test("the copy of the priorities each member holds stands beside: the same, older, newer or none", function()
  local scene = party()
  local master = scene.add("Jorren Ashvale", { priorities = { id = "n-2", at = 2000 } })
  scene.add("Mirelle Dunmore", { priorities = { id = "n-2", at = 2000 } })
  scene.add("Ness Coyle", { priorities = { id = "n-1", at = 1000 } })
  scene.add("Bram Tollet", { priorities = { id = "n-3", at = 3000 } })
  local none = scene.add("Orrin Vale")
  scene.world.advance(10)
  eq(master.sync.state("Mirelle Dunmore").priorities, "same")
  eq(master.sync.state("Ness Coyle").priorities, "older")
  eq(master.sync.state("Bram Tollet").priorities, "newer")
  eq(master.sync.state("Orrin Vale").priorities, "none")
  eq(none.sync.state("Mirelle Dunmore").priorities, "newer")
  -- the copy comes in: everyone hears it
  none.priorities = { id = "n-2", at = 2000 }
  none.sync.tell()
  scene.world.advance(4)
  eq(master.sync.state("Orrin Vale").priorities, "same")
  -- the version check asks everyone again, and forgets what was heard before
  master.sync.ask()
  eq(master.sync.state("Mirelle Dunmore"), nil)
  scene.world.advance(4)
  eq(master.sync.state("Mirelle Dunmore").priorities, "same")
end)

test("messages that are not from the group, or do not read, change nothing", function()
  local scene = party()
  local master, outside = scene.add("Jorren Ashvale"), scene.add("Bram Tollet", { alone = true, settings = OWN })
  scene.world.advance(8)
  local text = outside.ns.Net.SettingsSync.write(OWN)
  local send = outside.game.env.C_ChatInfo.SendAddonMessage
  send("IMSet1", "P~1~" .. outside.ns.Crc32.hex(text) .. "~1~1~" .. text, "WHISPER", "Jorren Ashvale")
  send("IMSet1", "S~1~j~abcd1234~n-1~1000", "WHISPER", "Jorren Ashvale")
  scene.world.advance(3)
  eq(master.settings.choices, USUAL)
  eq(master.sync.state("Bram Tollet"), nil)
  outside.joined.inGroup = true
  for _, bad in ipairs({ "", "S", "S~1", "S~1~j", "S~2~j~abcd1234~n-1~1000", "S~1~j~xyz~n-1~1000", "P~1~abcd~0~1~x", "P~1~abcd~2~1~x", "P~1~abcd~1~999~x", "Z~1~x" }) do
    send("IMSet1", bad, "PARTY")
  end
  scene.world.advance(3)
  eq(master.sync.state("Bram Tollet"), nil)
  eq(master.sync.stats().errors, 0)
end)
