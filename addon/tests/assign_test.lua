-- The assignments (IntrepidManager/core/Assign.lua): sheets, names, teams, the roster, who fits a job, Undo, the text of a document and
-- the lines for raid chat. Invented names only.

local function fresh(db, name)
  local ns = {}
  load_core(ns, "Crc32", "Names", "Assign")
  local clock = { now = 1798500000 }
  local store = ns.Assign.store(db or {}, { now = function() return clock.now end, me = function() return name or "Jorren Ashvale" end })
  return store, ns.Assign, clock
end

local function names(list, field)
  local out = {}
  for i, entry in ipairs(list) do out[i] = entry[field or "name"] end
  return out
end

test("the three raids come with their bosses, and Sonya and the Council with a sheet", function()
  local store, Assign = fresh()
  eq(#store.bosses("barrow"), 9)
  eq(#store.bosses("hyjal"), 13)
  eq(#store.bosses("onyxia"), 1)
  deep_eq(store.bosses("nowhere"), {})
  local sonya = store.boss("barrow", "sonya")
  eq(sonya.name, "Sonya Darkhallow")
  eq(#sonya.jobs, 6)
  eq(#store.boss("hyjal", "council").jobs, 19)
  eq(#store.boss("barrow", "chillhowl").jobs, 2) -- (a main tank and an off tank)
  eq(store.digest(), "0") -- (what comes with the addon is never sent)
  for id, sheet in pairs(Assign.SHEETS) do
    local seen = {}
    for _, job in ipairs(sheet.jobs) do
      eq(seen[job[1]], nil)
      seen[job[1]] = true
      eq(Assign.who(job[3]), job[3])
      is_true(#job[2] <= Assign.MAX_LABEL)
    end
    eq(Assign.cleanNotes(sheet.notes), sheet.notes)
    is_true(id ~= nil)
  end
end)

test("a name on a job belongs to one team, one raid and one boss; an empty name takes it off", function()
  local store = fresh()
  eq(store.setName("blue", "barrow", "sonya", "t1", "  Mirelle Dunmore "), true)
  eq(store.names("blue", "barrow", "sonya").t1, "Mirelle Dunmore")
  eq(store.names("red", "barrow", "sonya").t1, nil)
  eq(store.names("blue", "barrow", "umbrinoth").t1, nil)
  eq(store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore"), false) -- (nothing new: nothing to send)
  eq(store.setName("blue", "barrow", "sonya", "t2", "Group 1: Ballista"), true) -- (any words)
  store.setName("blue", "barrow", "sonya", "t1", "")
  deep_eq(store.names("blue", "barrow", "sonya"), { t2 = "Group 1: Ballista" })
end)

test("the jobs of one player: by the whole name, never the first name alone, in the order of the raid", function()
  local store = fresh()
  store.setName("blue", "barrow", "umbrinoth", "ot", "mirelle  DUNMORE")
  store.setName("blue", "barrow", "sonya", "t2", "Mirelle Dunmore")
  store.setName("blue", "barrow", "sonya", "call", "Mirelle Dunmore")
  store.setName("blue", "barrow", "sonya", "t1", "Mirelle Fairwind")
  local list = store.jobsOf("blue", "barrow", "Mirelle Dunmore")
  deep_eq(names(list, "boss"), { "Sonya Darkhallow", "Umbrinoth" })
  deep_eq(names(list[1].jobs, "label"), { "Tank 2, takes the Avatar", "Calls the dark phase moves" })
  deep_eq(store.jobsOf("red", "barrow", "Mirelle Dunmore"), {})
end)

test("an officer changes a sheet: the jobs keep their ids, so the names stay on them; new jobs get their own", function()
  local store = fresh()
  store.setName("blue", "barrow", "sonya", "h2", "Zo\195\171 \195\134rinwald")
  local boss = store.boss("barrow", "sonya")
  table.remove(boss.jobs, 1)
  boss.jobs[1].label = "Off tank | Avatar ^ 100%; ok~"
  boss.jobs[#boss.jobs + 1] = { label = "Decurse", who = "MAGE,DRUID" }
  boss.jobs[#boss.jobs + 1] = { label = "   ", who = "any" } -- (without a label: left out)
  boss.notes = "First.\n\nThird 50% ~ done; ^\n\n"
  eq(store.saveBoss("barrow", "sonya", boss), true)
  local after = store.boss("barrow", "sonya")
  eq(#after.jobs, 6)
  eq(after.jobs[1].id, "t2")
  eq(after.jobs[1].label, "Off tank | Avatar ^ 100%; ok~")
  eq(after.jobs[6].who, "MAGE,DRUID")
  is_true(string.find(after.jobs[6].id, "^x%w+$") ~= nil)
  eq(after.notes, "First.\n\nThird 50% ~ done; ^")
  eq(store.names("blue", "barrow", "sonya").h2, "Zo\195\171 \195\134rinwald")
  local at, by = store.bossAt("barrow", "sonya")
  eq(at, 1798500000)
  eq(by, "Jorren Ashvale")
  eq(store.saveBoss("barrow", "sonya", after), false)
end)

test("bosses are added, moved and removed; a removed one comes back with Undo", function()
  local store = fresh()
  local id = store.addBoss("barrow", "Trash before Sonya")
  eq(names(store.bosses("barrow"))[10], "Trash before Sonya")
  store.moveBoss("barrow", id, -1)
  store.moveBoss("barrow", id, -1)
  eq(names(store.bosses("barrow"))[8], "Trash before Sonya")
  eq(names(store.bosses("barrow"))[9], "Sonya Darkhallow")
  eq(store.moveBoss("barrow", "chillhowl", -1), false)
  store.undo() -- (one press takes back one move, both bosses of it)
  eq(names(store.bosses("barrow"))[8], "Sonya Darkhallow")
  store.removeBoss("barrow", "chillhowl")
  eq(names(store.bosses("barrow"))[1], "Elder Tangleclaw")
  store.undo()
  eq(names(store.bosses("barrow"))[1], "Chillhowl")
  store.undo()
  store.undo() -- (adding it)
  eq(#store.bosses("barrow"), 9)
  eq(store.canUndo(), false)
  eq(store.undo(), false)
end)

test("Undo takes back this player's own last change, and leaves what somebody else changed since", function()
  local store, Assign, clock = fresh()
  store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  store.setName("blue", "barrow", "sonya", "t1", "Bram Tollet")
  store.undo()
  eq(store.names("blue", "barrow", "sonya").t1, "Mirelle Dunmore")
  local theirs = Assign.write("T:blue:barrow:sonya", { names = { t1 = "Mirelle Dunmore", t2 = "Ness Coyle" } }, "Bram Tollet")
  clock.now = clock.now + 60
  eq(store.take("T:blue:barrow:sonya", clock.now, theirs), true)
  eq(store.undo(), false)
  deep_eq(store.names("blue", "barrow", "sonya"), { t1 = "Mirelle Dunmore", t2 = "Ness Coyle" })
end)

test("the newest change wins, whatever order they arrive in; a change of ours is always newer than what it replaces", function()
  local store, Assign, clock = fresh()
  local id = "T:blue:barrow:sonya"
  local function text(name) return Assign.write(id, { names = { t1 = name } }, "Bram Tollet") end
  eq(store.take(id, clock.now + 100, text("Ness Coyle")), true)
  local ok, why = store.take(id, clock.now + 50, text("Wren Calloway"))
  eq(ok, false)
  eq(why, "older")
  eq(store.take(id, clock.now + 100, text("Ness Coyle")), false)
  store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore") -- (our clock is behind theirs)
  eq(store.get(id).at, clock.now + 101)
  eq(store.names("blue", "barrow", "sonya").t1, "Mirelle Dunmore")
  -- two at the same second: every addon keeps the same one
  local other = fresh()
  local a, b = text("Ness Coyle"), text("Wren Calloway")
  other.take(id, 1798400000, a)
  other.take(id, 1798400000, b)
  local third = fresh()
  third.take(id, 1798400000, b)
  third.take(id, 1798400000, a)
  eq(other.digest(), third.digest())
end)

test("a document that does not read, or is dated in the future, changes nothing", function()
  local store, Assign, clock = fresh()
  local good = Assign.write("B:barrow:sonya", store.boss("barrow", "sonya"), "Bram Tollet")
  for _, bad in ipairs({
    { "B:barrow:sonya", "" }, { "B:barrow:sonya", "Bram^;10;^" }, { "B:barrow:sonya", "Bram^Sonya;x;^" },
    { "B:barrow:sonya", "Bram^Sonya;10;^^t1;Tank;wizard" }, { "B:barrow:sonya", "Bram^Sonya;10;^^t1;Tank;tank^t1;Tank;tank" },
    { "B:barrow:sonya", "Bram^Sonya;10;^^T 1;Tank;tank" }, { "T:blue:barrow:sonya", "Bram^T 1;Ness Coyle" },
    { "P:ness coyle", "Bram^Wren Calloway;PRIEST;;;^blue" }, { "G:blue", "Bram^Blue;11;10;" }, { "X:blue", good }, { "T:blue:barrow", good },
    { "B:barrow:sonya", string.rep("x", 9000) },
  }) do
    local ok, why = store.take(bad[1], clock.now, bad[2])
    eq(ok, false)
    eq(why, "bad")
  end
  local _, why = store.take("B:barrow:sonya", clock.now + 4000, good)
  eq(why, "future")
  eq(select(2, store.take("B:barrow:sonya", clock.now + 0.5, good)), "bad")
  eq(store.digest(), "0")
  -- a saved file somebody damaged: the addon's own sheet shows
  local db = { assign = { docs = { ["B:barrow:sonya"] = { at = 5, text = "??" }, ["T:blue:barrow:sonya"] = 7, [12] = {} } } }
  eq(#fresh(db).boss("barrow", "sonya").jobs, 6)
  eq(fresh(db).digest(), "0")
end)

test("what is kept comes back after a /reload, and two addons with the same documents have the same digest", function()
  local db = {}
  local store = fresh(db)
  store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
  store.setPlayer("Mirelle Dunmore", { class = "WARRIOR", main = "Protection", off = "Fury", team = "blue" })
  store.renameTeam("blue", "Blue Moon")
  local again = fresh(db)
  eq(again.names("blue", "barrow", "sonya").t1, "Mirelle Dunmore")
  eq(again.digest(), store.digest())
  deep_eq(again.index(), store.index())
  local other = fresh()
  for _, book in ipairs({ "t.blue.barrow", "r", "g" }) do
    for _, id in ipairs(store.book(book)) do
      local doc = store.get(id)
      is_true(other.take(id, doc.at, doc.text))
    end
    eq(other.bookDigest(book), store.bookDigest(book))
  end
  eq(other.digest(), store.digest())
  eq(other.team("blue").name, "Blue Moon")
end)

test("teams: those of the raid's size, renamed, added and removed", function()
  local store = fresh()
  deep_eq(names(store.teams(10)), { "Blue", "Yellow", "Red", "White" })
  deep_eq(names(store.teams(20)), { "Green", "Pink" })
  eq(store.renameTeam("blue", "  "), false)
  store.renameTeam("blue", "Moonfall")
  local id = store.addTeam("Sunday", 10)
  deep_eq(names(store.teams(10)), { "Moonfall", "Yellow", "Red", "White", "Sunday" })
  store.removeTeam("yellow")
  deep_eq(names(store.teams(10)), { "Moonfall", "Red", "White", "Sunday" })
  eq(store.team(id).size, 10)
  eq(store.team("yellow"), nil)
end)

test("the roster: class, main spec and off spec; a spec another class has is refused, and a new class clears both", function()
  local store = fresh()
  store.setPlayer("Bram Tollet", { class = "DRUID", main = "Guardian", off = "Restoration", team = "blue" })
  store.setPlayer("Zo\195\171 \195\134rinwald", { class = "MAGE", main = "Frost", team = "blue" })
  store.setPlayer("Ness Coyle", { class = "PRIEST", main = "Holy", team = "blue" })
  store.setPlayer("Wren Calloway", { team = "blue" })
  store.setPlayer("Jorren Ashvale", { class = "PALADIN", team = "green" })
  deep_eq(names(store.roster("blue")), { "Bram Tollet", "Ness Coyle", "Zo\195\171 \195\134rinwald", "Wren Calloway" }) -- (tanks, healers, ranged, unknown)
  eq(#store.roster(), 5)
  eq(store.setPlayer("Ness Coyle", { off = "Fury" }), false)
  store.setPlayer("Ness Coyle", { off = "Shadow" })
  eq(store.player("ness  coyle").off, "Shadow")
  store.setPlayer("Ness Coyle", { off = false })
  eq(store.player("Ness Coyle").off, nil)
  store.setPlayer("Bram Tollet", { class = "WARRIOR" })
  eq(store.player("Bram Tollet").main, nil)
  eq(store.teamOf("Bram Tollet", 10), "blue")
  store.setPlayer("Bram Tollet", { leave = "blue" })
  eq(store.teamOf("Bram Tollet", 10), nil)
  eq(#store.roster("blue"), 3)
  eq(store.setPlayer("", { team = "blue" }), false)
end)

test("who is offered for a job: main spec first, then off spec, then everyone else", function()
  local _, Assign = fresh()
  local people = {
    { name = "Wren Calloway", class = "ROGUE", main = "Combat" }, { name = "Bram Tollet", class = "DRUID", main = "Restoration", off = "Guardian" },
    { name = "Mirelle Dunmore", class = "WARRIOR", main = "Protection", off = "Fury" }, { name = "Ness Coyle", class = "PRIEST" },
    { name = "Orrin Vale", class = "PALADIN", role = "tank" },
  }
  local function shape(who)
    local out = {}
    for _, section in ipairs(Assign.candidates(who, people)) do out[#out + 1] = { section.title, names(section.people) } end
    return out
  end
  deep_eq(shape("tank"), { { "MAIN SPEC", { "Mirelle Dunmore", "Orrin Vale" } }, { "OFF SPEC", { "Bram Tollet" } },
    { "EVERYONE ELSE", { "Wren Calloway", "Ness Coyle" } } })
  deep_eq(shape("dps"), { { "MAIN SPEC", { "Wren Calloway" } }, { "OFF SPEC", { "Mirelle Dunmore" } },
    { "EVERYONE ELSE", { "Orrin Vale", "Bram Tollet", "Ness Coyle" } } })
  deep_eq(shape("ROGUE,WARRIOR"), { { "CAN DO IT", { "Mirelle Dunmore", "Wren Calloway" } },
    { "EVERYONE ELSE", { "Orrin Vale", "Bram Tollet", "Ness Coyle" } } })
  deep_eq(shape("any"), { { "EVERYONE", { "Mirelle Dunmore", "Orrin Vale", "Bram Tollet", "Wren Calloway", "Ness Coyle" } } })
  local off = Assign.candidates("tank", people)[2].people[1]
  eq(off.spec, "Guardian")
  eq(off.offSpec, true)
  eq(Assign.whoText("ROGUE,WARRIOR"), "Rogue, Warrior")
  eq(Assign.whoText("dps"), "DPS")
  eq(Assign.group("tank") .. Assign.group("healer") .. Assign.group("MAGE"), "TanksHealsRaid")
end)

test("raid chat: people with the same job together, nobody's jobs left out, every line short enough and cut between words", function()
  local store, Assign = fresh()
  local council = store.boss("hyjal", "council")
  deep_eq(Assign.jobLines(council, {}), {})
  local who = {}
  for i, job in ipairs(council.jobs) do who[job.id] = "Placeholder Longsurname" .. i end
  who.h5 = nil
  local lines = Assign.jobLines(council, who)
  is_true(#lines > 1)
  local all = table.concat(lines, " ")
  is_true(string.find(all, "Heals the raid: Placeholder Longsurname7, Placeholder Longsurname8;", 1, true) ~= nil)
  for _, line in ipairs(lines) do
    is_true(#line <= 255)
    eq(string.sub(line, 1, 20), "Council of Thorns - ")
  end
  for _, raid in ipairs(Assign.RAIDS) do
    for _, boss in ipairs(store.bosses(raid.id)) do
      for _, line in ipairs(Assign.noteLines(boss)) do is_true(#line <= 255) end
    end
  end
  deep_eq(Assign.noteLines({ name = "A|B", notes = "one | two\n\nthree" }), { "A/B - one / two", "A/B - three" })
  -- twenty healers with the same job: on several lines, each with the job's words, and everybody named once
  local crowd = { name = "Onyxia", jobs = {} }
  who = {}
  for i = 1, 20 do
    crowd.jobs[i] = { id = "h" .. i, label = "Heals the raid" }
    who["h" .. i] = string.format("Placeholder Surname%02d", i)
  end
  lines = Assign.jobLines(crowd, who)
  for _, line in ipairs(lines) do
    is_true(#line <= Assign.CHAT)
    eq(string.sub(line, 1, 25), "Onyxia - Heals the raid: ")
  end
  all = table.concat(lines, " ")
  for i = 1, 20 do eq(select(2, string.gsub(all, string.format("Surname%02d", i), "")), 1) end
end)

test("long text is cut between characters, never inside one", function()
  local _, Assign = fresh()
  eq(Assign.clean(string.rep("\195\169", 30), 11), string.rep("\195\169", 5))
  eq(Assign.clean(" a\tb\n ", 10), "a b")
  is_true(#Assign.cleanNotes(string.rep("word ", 1000)) <= Assign.MAX_NOTES)
end)

test("a team's own notes belong to one team, one raid and one boss, and leave the sheet's notes alone; Undo takes them back", function()
  local store, Assign, clock = fresh()
  local global = store.boss("barrow", "sonya").notes
  eq(store.teamNotes("blue", "barrow", "sonya"), "")
  eq(select(2, store.teamNotes("blue", "barrow", "sonya")), 0)
  eq(store.setTeamNotes("blue", "barrow", "sonya", ""), false) -- (nothing new: nothing to send)
  eq(store.setTeamNotes("blue", "barrow", "sonya", "Ness heals left; 100% ~ ^ |\n\nWren calls.\n\n"), true)
  eq(store.teamNotes("blue", "barrow", "sonya"), "Ness heals left; 100% ~ ^ |\n\nWren calls.")
  eq(select(2, store.teamNotes("blue", "barrow", "sonya")), 1798500000)
  eq(store.teamNotes("red", "barrow", "sonya"), "")
  eq(store.teamNotes("blue", "barrow", "umbrinoth"), "")
  eq(store.boss("barrow", "sonya").notes, global)
  deep_eq(store.book("n.blue.barrow"), { "N:blue:barrow:sonya" })
  deep_eq(store.book("t.blue.barrow"), {}) -- (what 0.0.61 compares does not change with them)
  -- another addon, and a /reload
  local other = fresh(nil, "Bram Tollet")
  local doc = store.get("N:blue:barrow:sonya")
  eq(other.take("N:blue:barrow:sonya", doc.at, doc.text), true)
  eq(other.teamNotes("blue", "barrow", "sonya"), store.teamNotes("blue", "barrow", "sonya"))
  eq(other.digest(), store.digest())
  clock.now = clock.now + 5
  store.setTeamNotes("blue", "barrow", "sonya", "")
  eq(store.teamNotes("blue", "barrow", "sonya"), "")
  store.undo()
  store.undo()
  eq(store.canUndo(), false)
  eq(store.teamNotes("blue", "barrow", "sonya"), "")
  -- too long: cut, and still one document that reads
  store.setTeamNotes("blue", "barrow", "sonya", string.rep("Placeholder line.\n", 200))
  is_true(#store.teamNotes("blue", "barrow", "sonya") <= Assign.MAX_NOTES)
  is_true(Assign.read("N:blue:barrow:sonya", store.get("N:blue:barrow:sonya").text) ~= nil)
  eq(Assign.parseId("N:blue:barrow"), nil)
end)

test("a team's color: the one picked, else the one in its name, else the one it came with, else green", function()
  local store, Assign = fresh()
  local function color(id) return Assign.colorOf(store.team(id)) end
  for _, team in ipairs(Assign.TEAMS) do eq(color(team.id), team.id) end
  eq(Assign.colorOf(nil), "green")
  store.renameTeam("blue", "Night Owls")
  eq(color("blue"), "blue")
  store.renameTeam("blue", "Purple Owls")
  eq(color("blue"), "purple")
  local id = store.addTeam("Late Night", 10)
  eq(color(id), "green")
  eq(store.setTeamColor(id, "teal"), true)
  eq(store.setTeamColor(id, "teal"), false)
  eq(store.setTeamColor(id, "plaid"), false)
  eq(store.setTeamColor("nobody", "teal"), false)
  store.renameTeam(id, "Red Eye")
  eq(color(id), "teal") -- (picked: a new name does not change it)
  eq(store.team(id).name, "Red Eye")
  store.undo()
  store.undo()
  eq(color(id), "green")
  -- 0.0.61 wrote a team without a color, and reads one with a color as before: its first four fields
  eq(Assign.write("G:blue", { name = "Night Owls", size = 10, order = 10 }, "Bram Tollet"), "Bram Tollet^Night Owls;10;10;")
  eq(Assign.write("G:blue", { name = "Night Owls", size = 10, order = 10, color = "red" }, "Bram Tollet"), "Bram Tollet^Night Owls;10;10;;red")
  eq(Assign.read("G:blue", "Bram Tollet^Night Owls;10;10;").color, nil)
  eq(Assign.read("G:blue", "Bram Tollet^Night Owls;10;10;;red").color, "red")
  eq(Assign.read("G:blue", "Bram Tollet^Night Owls;10;10;;plaid").color, nil) -- (a color of a later build)
  eq(Assign.read("G:blue", "Bram Tollet^Night Owls;10;10;;plaid").name, "Night Owls")
end)

test("whether a sheet was changed: its name, jobs and notes count, spaces at the ends and its place in the raid do not", function()
  local store, Assign = fresh()
  local function sonya(change)
    local boss = store.boss("barrow", "sonya")
    if change then change(boss) end
    return boss
  end
  is_true(Assign.sameSheet(sonya(), sonya()))
  is_true(Assign.sameSheet(sonya(), sonya(function(boss) boss.name, boss.notes, boss.order = boss.name .. " ", boss.notes .. "\n", 999 end)))
  for _, change in ipairs({ function(boss) boss.name = "Sonya" end, function(boss) boss.notes = "" end, function(boss) table.remove(boss.jobs) end,
    function(boss) boss.jobs[1].label = "Tank" end, function(boss) boss.jobs[1].who = "any" end,
    function(boss) boss.jobs[1], boss.jobs[2] = boss.jobs[2], boss.jobs[1] end, function(boss) boss.jobs[7] = { label = "Decurse", who = "any" } end }) do
    eq(Assign.sameSheet(sonya(), sonya(change)), false)
  end
end)

test("raid chat: a team's own notes say which team", function()
  local store, Assign = fresh()
  deep_eq(Assign.noteLines(store.boss("barrow", "sonya"), "Blue", "Ness heals left.\nWren | calls."),
    { "Sonya Darkhallow, Blue - Ness heals left.", "Sonya Darkhallow, Blue - Wren / calls." })
  deep_eq(Assign.noteLines(store.boss("barrow", "sonya"), "Blue", ""), {})
  eq(Assign.noteLines(store.boss("barrow", "sonya"))[1], "Sonya Darkhallow - Tank her close to a wall, she kicks. Swap tanks after every Shadow Strike.")
end)
