-- The Assignments tab on stand-in widgets: ui/AssignWindow, ui/Chooser, ui/AssignEdit and ui/AssignBox over game/Assignments, for an officer, a
-- leader who is none, and a raider. The raid is ui/Sample's: invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")

local FILES = { "core/Crc32", "core/Names", "core/Assign", "core/PriorityView", "net/Outbox", "net/AssignSync", "game/Assignments", "ui/Kit", "ui/Sample",
  "ui/Chooser", "ui/AssignWindow", "ui/AssignEdit", "ui/AssignBox" }
local NOW = 1798500000

-- who: { name, officer, leader }: the player of this client
local function setup(who)
  who = who or { name = "Jorren Ashvale", officer = true, leader = true }
  local game = StockTemplates.install(UI.new())
  local scene = { game = game, said = {}, chat = {}, errors = {}, calls = {}, mine = {} }
  local env = game.env
  env.GetServerTime = function() return NOW + math.floor(game.clock) end
  env.GetUnitName = function(unit) return unit == "player" and who.name or nil end
  env.IsInRaid = function() return scene.alone ~= true end
  env.IsInGroup = function() return scene.alone ~= true end
  env.IsEncounterInProgress = function() return scene.fight == true end
  env.InCombatLockdown = function() return scene.combat == true end
  env.SendChatMessage = function(text, chat) scene.chat[#scene.chat + 1] = { text, chat } end
  env.UnitIsGroupLeader = function(unit) return unit == scene.leaderUnit end
  env.UnitIsGroupAssistant = function() return false end
  env.UnitGroupRolesAssigned = function(unit) return (scene.roles or {})[unit] or "NONE" end
  env.GetGuildRosterInfo = function(i)
    local member = ({ { "Orla Fairwind-Realm", "PRIEST" }, { "Bram Fairwind", "WARRIOR" } })[i]
    if member then return member[1], "Member", 3, 60, "?", nil, nil, nil, true, nil, member[2] end
  end
  local ns = {}
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  scene.ns = ns
  local db, council = ns.UI.Sample.assignments(ns.Assign, NOW - 100)
  scene.members = council.groupMembers()
  for _, member in ipairs(scene.members) do
    member.me = member.name == who.name
    if member.me and who.leader then scene.leaderUnit = member.unit end
  end
  council.groupMembers = function() return scene.alone and { scene.members[1] } or scene.members end
  council.atCouncilRank = function(name) return name == "Jorren Ashvale" or (who.officer and name == who.name) or false end
  scene.db = db
  scene.desk = ns.Game.Assignments.new({ db = db, council = council, out = function(text) scene.said[#scene.said + 1] = text end })
  scene.kit = ns.UI.Kit.new({ onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end })
  local desk = scene.desk
  local function record(name) return function(...) scene.calls[#scene.calls + 1] = { name, ... } end end
  scene.window = ns.UI.AssignWindow.new(scene.kit, {
    model = desk.model, rosterModel = desk.rosterModel, page = desk.page, showPage = desk.showPage, showRaid = desk.showRaid, showTeam = desk.showTeam,
    jobLines = desk.jobLines, setName = desk.setName, playerLines = desk.playerLines, addPlayer = desk.addPlayer, setPlayer = desk.setPlayer,
    leaveTeam = desk.leaveTeam, addGroup = desk.addGroup, undo = desk.undo, removeTeam = desk.removeTeam, setColor = desk.setColor, share = record("share"), post = desk.post,
    edit = record("edit"), addBoss = record("addBoss"), renameTeam = record("renameTeam"), addTeam = record("addTeam"), myJobs = record("myJobs"),
  })
  desk.hooks.onChanged = function() scene.window.repaint() end
  desk.hooks.onMine = function(mine) scene.mine[#scene.mine + 1] = mine end
  scene.window.show()
  scene.window.repaint()
  return scene
end

local function press(scene, button) scene.game.fire(button, "OnClick", "LeftButton") end
local function text(scene, label) return scene.game.state(label).text end
local function visible(scene, widget) return scene.game.visible(widget) end
local function block(scene, id)
  for _, entry in ipairs(scene.window.parts.blocks) do
    if entry.id == id then return entry end
  end
end
local function lines(scene)
  local out = {}
  for i, line in ipairs(scene.window.chooser.shown()) do out[i] = line.text end
  return out
end
local function pick(scene, name)
  for _, row in ipairs(scene.window.chooser.rows) do
    if row.line and row.line.text == name then return press(scene, row.frame) end
  end
  error("not on the list: " .. name, 2)
end
local function clean(scene)
  deep_eq(scene.errors, {})
  deep_eq(scene.game.audit(), {})
end

test("the plan: every boss with its jobs, its players on their class color, and its notes; the officer's buttons show", function()
  local scene = setup()
  local parts = scene.window.parts
  local shown = 0
  for _, entry in ipairs(parts.blocks) do
    if visible(scene, entry.frame) then shown = shown + 1 end
  end
  eq(shown, 9)
  local sonya = block(scene, "sonya")
  eq(text(scene, sonya.name), "Sonya Darkhallow")
  eq(text(scene, sonya.jobs[2].label), "Tank 2, takes the Avatar")
  eq(text(scene, sonya.jobs[2].cell.text), "Bram Tollet")
  deep_eq({ unpack(scene.game.state(sonya.jobs[2].cell.text).textColor, 1, 3) }, { 0, 0, 0 })
  local groups = {}
  for i, label in ipairs(sonya.groups) do groups[i] = text(scene, label) end
  deep_eq(groups, { "Tanks", "Heals", "Raid" })
  is_true(string.find(text(scene, sonya.notes), "Swap tanks after every Shadow Strike", 1, true) ~= nil)
  -- off spec, away, plain words, and nobody
  eq(text(scene, block(scene, "chillhowl").jobs[2].cell.text), "Garrick Vole (off spec)")
  eq(text(scene, block(scene, "tangleclaw").jobs[2].cell.text), "Zorn Quillby (away)")
  eq(text(scene, block(scene, "tangleclaw").jobs[3].cell.text), "Left of the stairs")
  eq(text(scene, block(scene, "umbrinoth").jobs[1].cell.text), "+")
  for _, button in ipairs({ sonya.edit, sonya.post, parts.addBoss, parts.teamMenu, parts.share, parts.mine }) do is_true(visible(scene, button)) end
  eq(visible(scene, parts.undo), false) -- (nothing changed yet)
  -- no block reaches into the next one
  local bottom = 0
  for _, entry in ipairs(parts.blocks) do
    if entry.id then
      eq(entry.top, bottom)
      bottom = entry.top + entry.height
      is_true(entry.height >= #scene.desk.store.boss("barrow", entry.id).jobs * scene.kit.m.itemRow)
    end
  end
  clean(scene)
end)

test("a click on a name offers main specs, off specs and the rest; the pick goes on the job, Clear takes it off, Undo brings it back", function()
  local scene = setup()
  local cell = block(scene, "sonya").jobs[1].cell
  press(scene, cell.frame)
  is_true(scene.window.chooser.isOpen())
  deep_eq(lines(scene), { "Clear", "MAIN SPEC", "Bram Tollet", "Jorren Ashvale", "OFF SPEC", "Garrick Vole", "EVERYONE ELSE", "Mirelle Dunmore",
    "Ness Coyle", "Lysa Thorne", "Bram Marrow", "Orrin Vale", "Wren Calloway", "Zorn Quillby" })
  pick(scene, "Garrick Vole")
  eq(scene.window.chooser.isOpen(), false)
  eq(text(scene, cell.text), "Garrick Vole (off spec)")
  press(scene, cell.frame)
  pick(scene, "Clear")
  eq(text(scene, cell.text), "+")
  is_true(visible(scene, scene.window.parts.undo))
  press(scene, scene.window.parts.undo)
  eq(text(scene, cell.text), "Garrick Vole (off spec)")
  press(scene, scene.window.parts.undo)
  eq(text(scene, cell.text), "Jorren Ashvale")
  eq(visible(scene, scene.window.parts.undo), false)
  clean(scene)
end)

test("typing finds the whole roster and the guild by first or last name; words that are nobody are written as they are; Enter picks the first", function()
  local scene = setup()
  local cell = block(scene, "sonya").jobs[3].cell
  local find = scene.window.chooser.find
  press(scene, cell.frame)
  find:SetText("fairw")
  scene.game.fire(find, "OnTextChanged")
  deep_eq(lines(scene), { "EVERYONE ELSE", "Bram Fairwind", "Orla Fairwind", 'Write "fairw"' })
  scene.game.fire(find, "OnEnterPressed")
  eq(text(scene, cell.text), "Bram Fairwind (away)") -- (his class comes from the guild's roster, and he is not in the raid)
  press(scene, cell.frame)
  find:SetText("Group 2 | left")
  scene.game.fire(find, "OnTextChanged")
  scene.game.fire(find, "OnEnterPressed")
  eq(scene.desk.store.names("blue", "barrow", "sonya").h1, "Group 2 | left")
  eq(text(scene, cell.text), "Group 2 || left")
  press(scene, cell.frame)
  scene.game.fire(find, "OnEscapePressed")
  eq(scene.window.chooser.isOpen(), false)
  -- a click beside the list closes it
  press(scene, cell.frame)
  press(scene, scene.window.chooser.catcher)
  eq(scene.window.chooser.isOpen(), false)
  clean(scene)
end)

test("a raider sees the same plan and can change nothing; their own name has a gold edge", function()
  local scene = setup({ name = "Mirelle Dunmore" })
  local sonya, parts = block(scene, "sonya"), scene.window.parts
  eq(text(scene, sonya.jobs[3].cell.text), "Mirelle Dunmore")
  is_true(visible(scene, sonya.jobs[3].cell.edge))
  eq(visible(scene, sonya.jobs[1].cell.edge), false)
  eq(sonya.jobs[3].cell.frame:IsEnabled(), false)
  eq(text(scene, block(scene, "umbrinoth").jobs[1].cell.text), "")
  for _, button in ipairs({ sonya.edit, sonya.post, parts.addBoss, parts.teamMenu, parts.share, parts.undo }) do eq(visible(scene, button), false) end
  is_true(visible(scene, parts.mine))
  eq(text(scene, parts.status), "This raid uses Blue, Barrow Deeps, shared by Jorren Ashvale.")
  -- (hiding is not the lock: the same calls from anywhere else change nothing)
  eq(scene.desk.setName("sonya", "t1", "Mirelle Dunmore"), false)
  eq(scene.desk.addBoss("Mine"), false)
  eq(scene.desk.setPlayer("Bram Tollet", { main = "Balance" }), false)
  eq(scene.desk.sheet("sonya"), nil)
  local function sheet(name, notes) return { id = "sonya", raid = "barrow", name = name, jobs = {}, notes = "", at = 0, team = { id = "blue", notes = notes, at = 0 } } end
  local forged = sheet("x", "")
  forged.before = sheet("Sonya", "")
  eq(scene.desk.saveSheet(forged, true), false)
  forged = sheet("Sonya", "Mine.")
  forged.before = sheet("Sonya", "")
  eq(scene.desk.saveSheet(forged, true), false)
  eq(scene.desk.setColor("red"), false)
  eq(scene.desk.post("sonya", "all"), false)
  scene.desk.showPage("roster")
  eq(parts.players[1].cells.main.frame:IsEnabled(), false)
  for _, button in ipairs({ parts.addPlayer, parts.addGroup, parts.players[1].remove }) do eq(visible(scene, button), false) end
  eq(#scene.chat, 0)
  clean(scene)
end)

test("a leader who is no officer puts names and team notes in the raid's plan and posts, and changes no sheet, no roster and no other team", function()
  local scene = setup({ name = "Bram Tollet", leader = true })
  local sonya, parts = block(scene, "sonya"), scene.window.parts
  is_true(sonya.jobs[1].cell.frame:IsEnabled())
  is_true(visible(scene, sonya.post))
  is_true(visible(scene, parts.share))
  eq(visible(scene, parts.addBoss), false)
  eq(visible(scene, parts.teamMenu), false)
  -- Edit is the team's notes and nothing else
  is_true(visible(scene, sonya.edit))
  local edit = scene.ns.UI.AssignEdit.new(scene.kit, { save = scene.desk.saveSheet })
  edit.open(scene.desk.sheet("sonya"))
  eq(text(scene, edit.window.title), "Team notes for Sonya Darkhallow")
  for _, part in ipairs({ edit.parts.name, edit.parts.add, edit.parts.notes.region, edit.parts.remove, edit.parts.up, edit.parts.down }) do
    eq(visible(scene, part), false)
  end
  for _, part in ipairs({ edit.parts.teamNotes.region, edit.parts.save, edit.parts.cancel }) do is_true(visible(scene, part)) end
  deep_eq(scene.game.audit(), {})
  edit.parts.teamNotes.edit:SetText("Bram keeps Barkskin for later.")
  press(scene, edit.parts.save)
  eq(edit.isShown(), false)
  eq(text(scene, sonya.teamNotes), "Bram keeps Barkskin for later.")
  eq(scene.desk.store.bossAt("barrow", "sonya"), 0) -- (the sheet is untouched)
  eq(scene.desk.setColor("red"), false)
  scene.desk.showTeam("red")
  eq(block(scene, "sonya").jobs[1].cell.frame:IsEnabled(), false)
  eq(visible(scene, block(scene, "sonya").edit), false)
  eq(scene.desk.sheet("sonya"), nil)
  clean(scene)
end)

test("teams and raids: only the teams of the raid's size; each keeps its own names; the page comes back as it was left", function()
  local scene = setup()
  local parts = scene.window.parts
  local function teams()
    local out = {}
    for _, tab in ipairs(parts.teamTabs) do
      if visible(scene, tab.frame) then out[#out + 1] = text(scene, tab.text) end
    end
    return out
  end
  deep_eq(teams(), { "Blue", "Yellow", "Red", "White" })
  press(scene, parts.teamTabs[3].frame)
  eq(text(scene, block(scene, "sonya").jobs[1].cell.text), "+")
  scene.desk.showRaid("hyjal")
  deep_eq(teams(), { "Green", "Pink" })
  eq(#block(scene, "council").jobs, 19)
  scene.desk.showRaid("barrow")
  eq(select(2, scene.desk.where()).id, "red")
  -- the teams' menu
  press(scene, parts.teamMenu)
  deep_eq(lines(scene), { "Rename Red", "Color of Red", "Add a team", "Remove Red" })
  pick(scene, "Remove Red")
  deep_eq(teams(), { "Blue", "Yellow", "White" })
  press(scene, parts.undo)
  deep_eq(teams(), { "Blue", "Yellow", "Red", "White" })
  clean(scene)
end)

test("the roster: class, main and off spec from lists; Add from group takes the class and the one spec a role leaves; x takes off the team", function()
  local scene = setup()
  local parts = scene.window.parts
  scene.members[#scene.members + 1] = { name = "Orla Fairwind", class = "PALADIN", connected = true, unit = "raid10" }
  scene.members[#scene.members + 1] = { name = "Tamsin Grey", class = "PRIEST", connected = true, unit = "raid11" }
  scene.roles = { raid10 = "TANK", raid11 = "HEALER" }
  press(scene, parts.pageTabs[2].frame)
  eq(text(scene, parts.status), "10 of 10   2 tanks   2 healers   2 melee   4 ranged")
  is_true(visible(scene, parts.addGroup))
  press(scene, parts.addGroup)
  eq(visible(scene, parts.addGroup), false)
  eq(scene.desk.store.player("Orla Fairwind").main, "Protection")
  eq(scene.desk.store.player("Tamsin Grey").main, nil) -- (a priest heals in two specs)
  eq(#scene.desk.store.roster("blue"), 12)
  local function rowOf(name)
    for _, row in ipairs(parts.players) do
      if visible(scene, row.frame) and row.row.name == name then return row end
    end
  end
  press(scene, rowOf("Tamsin Grey").cells.main.frame)
  deep_eq(lines(scene), { "Discipline", "Holy", "Shadow" })
  pick(scene, "Holy")
  eq(text(scene, rowOf("Tamsin Grey").cells.main.text), "Holy")
  press(scene, rowOf("Tamsin Grey").cells.off.frame)
  pick(scene, "Shadow")
  press(scene, rowOf("Tamsin Grey").cells.off.frame)
  deep_eq(lines(scene), { "None", "Discipline", "Holy", "Shadow" })
  pick(scene, "None")
  eq(scene.desk.store.player("Tamsin Grey").off, nil)
  press(scene, rowOf("Tamsin Grey").cells.class.frame)
  eq(#lines(scene), 9)
  pick(scene, "Mage")
  eq(text(scene, rowOf("Tamsin Grey").cells.main.text), "+")
  press(scene, rowOf("Tamsin Grey").remove)
  eq(rowOf("Tamsin Grey"), nil)
  -- Add player: the group and the guild, without who is on the team already
  press(scene, parts.addPlayer)
  deep_eq(lines(scene), { "Bram Fairwind", "Tamsin Grey" })
  pick(scene, "Bram Fairwind")
  eq(scene.desk.store.player("Bram Fairwind").class, "WARRIOR")
  -- one press of Undo takes back all that Add from group added
  local other = setup()
  other.members[#other.members + 1] = { name = "Orla Fairwind", class = "PALADIN", connected = true, unit = "raid10" }
  other.members[#other.members + 1] = { name = "Tamsin Grey", class = "PRIEST", connected = true, unit = "raid11" }
  other.desk.addGroup()
  other.desk.undo()
  eq(#other.desk.store.roster("blue"), 10)
  clean(scene)
  clean(other)
end)

test("Post: the jobs and the notes go to raid chat a line at a time; not during a fight, not alone", function()
  local scene = setup()
  press(scene, block(scene, "sonya").post)
  deep_eq(lines(scene), { "Post jobs and notes", "Post jobs", "Post global notes", "Post team notes" })
  pick(scene, "Post jobs and notes")
  eq(#scene.chat, 1)
  scene.game.advance(10)
  is_true(#scene.chat >= 8)
  eq(scene.chat[1][2], "RAID")
  is_true(string.find(scene.chat[1][1], "Sonya Darkhallow - Tank 1, starts on Sonya: Jorren Ashvale; Tank 2, takes the Avatar: Bram Tollet", 1, true) == 1)
  for _, line in ipairs(scene.chat) do is_true(#line[1] <= 255) end
  eq(scene.chat[#scene.chat][1], "Sonya Darkhallow, Blue - Wren calls the moves on voice.")
  -- one kind of notes alone; a boss without team notes does not offer them
  local count = #scene.chat
  press(scene, block(scene, "sonya").post)
  pick(scene, "Post team notes")
  scene.game.advance(10)
  eq(#scene.chat, count + 2)
  press(scene, block(scene, "sonya").post)
  pick(scene, "Post global notes")
  scene.game.advance(10)
  eq(#scene.chat, count + 9)
  for i = count + 3, count + 9 do eq(string.sub(scene.chat[i][1], 1, 19), "Sonya Darkhallow - ") end
  press(scene, block(scene, "chillhowl").post)
  deep_eq(lines(scene), { "Post jobs and notes", "Post jobs", "Post global notes" })
  scene.window.chooser.close()
  local before = #scene.chat
  scene.fight = true
  eq(scene.desk.post("sonya", "jobs"), false)
  is_true(string.find(scene.said[#scene.said], "during a boss fight", 1, true) ~= nil)
  scene.fight, scene.alone = false, true
  eq(scene.desk.post("sonya", "jobs"), false)
  eq(#scene.chat, before)
  scene.alone = false
  eq(scene.desk.post("umbrinoth", "all"), false)
  is_true(string.find(scene.said[#scene.said], "nothing to post", 1, true) ~= nil)
  clean(scene)
end)

test("the line at the bottom: who has the plan, who does not yet, and that a change waits for the end of a fight", function()
  local scene = setup()
  local parts, desk = scene.window.parts, scene.desk
  is_true(string.find(text(scene, parts.status), "This raid uses Blue, Barrow Deeps: 1 of 9 have it. Not yet: Bram Tollet, Mirelle Dunmore, Ness Coyle", 1, true) == 1)
  for i = 2, 9 do
    desk.sync.onMessage("IMAsn1", "S~1~blue~barrow~" .. desk.store.bookDigest("b.barrow") .. "~" .. desk.store.bookDigest("t.blue.barrow"), "WHISPER", scene.members[i].name)
  end
  eq(text(scene, parts.status), "This raid uses Blue, Barrow Deeps: 9 of 9 have it.")
  scene.alone = true
  scene.window.repaint()
  eq(text(scene, parts.status), "")
  eq(visible(scene, parts.share), false)
  clean(scene)
end)

test("the player's own jobs: told once when they are new, again when they change, after a fight and not in it, never to who shared the plan", function()
  local scene = setup({ name = "Mirelle Dunmore" })
  local desk = scene.desk
  desk.changed()
  desk.changed()
  scene.game.advance(2)
  eq(#scene.mine, 1)
  eq(scene.mine[1].title, "Blue, Barrow Deeps")
  eq(scene.mine[1].bosses[1].boss, "Sonya Darkhallow")
  eq(#scene.mine[1].bosses[1].jobs, 2)
  desk.changed()
  scene.game.advance(2)
  eq(#scene.mine, 1)
  -- another boss for them, in a fight
  scene.combat = true
  local doc = scene.ns.Assign.write("T:blue:barrow:umbrinoth", { names = { mt = "Mirelle Dunmore" } }, "Jorren Ashvale")
  is_true(desk.store.take("T:blue:barrow:umbrinoth", NOW, doc))
  desk.changed()
  scene.game.advance(2)
  eq(#scene.mine, 1)
  scene.combat = false
  desk.changed() -- (what PLAYER_REGEN_ENABLED does)
  scene.game.advance(2)
  eq(#scene.mine, 2)
  eq(#scene.mine[2].bosses, 2)
  -- the small window
  local box = scene.ns.UI.AssignBox.new(scene.kit, {})
  box.update(scene.mine[2])
  box.show()
  local shown = {}
  for _, label in ipairs(box.parts.lines) do
    if visible(scene, label) then shown[#shown + 1] = text(scene, label) end
  end
  deep_eq(shown, { "Sonya Darkhallow", "   Heals the tanks", "   Resurrects Sonya after the kill", "Umbrinoth", "   Main tank" })
  box.update({ title = "", bosses = {} })
  eq(text(scene, box.parts.lines[1]), "No job for you in this plan.")
  -- the leader: nothing opens by itself
  local leader = setup()
  leader.desk.changed()
  leader.game.advance(2)
  eq(#leader.mine, 0)
  clean(scene)
  clean(leader)
end)

test("Edit: jobs are renamed, moved, added and removed, who they are for is picked, and a change somebody made meanwhile is not lost unasked", function()
  local scene = setup()
  local desk, saved = scene.desk, nil
  local edit = scene.ns.UI.AssignEdit.new(scene.kit, {
    save = function(sheet, force)
      saved = sheet
      return desk.saveSheet(sheet, force)
    end,
    remove = function(sheet) desk.removeBoss(sheet.id) end, move = function(sheet, step) desk.moveBoss(sheet.id, step) end,
  })
  local parts = edit.parts
  edit.open(desk.sheet("sonya"))
  is_true(edit.isShown())
  eq(parts.name:GetText(), "Sonya Darkhallow")
  parts.rows[1].label:SetText("Main tank")
  scene.game.fire(parts.rows[1].label, "OnTextChanged")
  press(scene, parts.rows[1].down) -- (now second)
  eq(parts.rows[2].label:GetText(), "Main tank")
  press(scene, parts.rows[3].remove) -- (Heals the tanks)
  press(scene, parts.add)
  parts.rows[6].label:SetText("Decurse")
  scene.game.fire(parts.rows[6].label, "OnTextChanged")
  press(scene, parts.rows[6].who)
  for _, name in ipairs({ "Mage", "Druid", "Mage", "Mage" }) do
    for _, row in ipairs(edit.chooser.rows) do
      if row.line and row.line.text == name then
        press(scene, row.frame)
        break
      end
    end
  end
  is_true(edit.chooser.isOpen()) -- (classes are ticked one after the other)
  edit.chooser.close()
  eq(parts.rows[6].who:GetText(), "Mage, Druid")
  parts.notes.edit:SetText("One note.")
  press(scene, parts.save)
  eq(edit.isShown(), false)
  local boss = desk.store.boss("barrow", "sonya")
  local labels = {}
  for i, job in ipairs(boss.jobs) do labels[i] = job.label end
  deep_eq(labels, { "Tank 2, takes the Avatar", "Main tank", "Heals the raid", "Calls the dark phase moves", "Resurrects Sonya after the kill", "Decurse" })
  eq(boss.jobs[6].who, "MAGE,DRUID")
  eq(boss.notes, "One note.")
  eq(text(scene, block(scene, "sonya").jobs[2].cell.text), "Jorren Ashvale") -- (the name went with its job)
  is_true(saved ~= nil)
  -- somebody else changes it while the window is open
  edit.open(desk.sheet("sonya"))
  local theirs = desk.store.boss("barrow", "sonya")
  theirs.notes = "Theirs."
  is_true(desk.store.take("B:barrow:sonya", scene.game.env.GetServerTime() + 60, scene.ns.Assign.write("B:barrow:sonya", theirs, "Bram Tollet")))
  parts.notes.edit:SetText("Mine.")
  press(scene, parts.save)
  is_true(edit.isShown())
  is_true(string.find(text(scene, parts.message), "Somebody changed this boss", 1, true) ~= nil)
  eq(desk.store.boss("barrow", "sonya").notes, "Theirs.")
  press(scene, parts.save)
  eq(edit.isShown(), false)
  eq(desk.store.boss("barrow", "sonya").notes, "Mine.")
  -- the page moves to another raid while the window is open: Remove and Move still mean the boss that is edited
  edit.open(desk.sheet("sonya"))
  desk.showRaid("hyjal")
  eq(desk.sheet("sonya", "barrow").name, "Sonya Darkhallow")
  is_true(desk.moveBoss("sonya", -1, "barrow") ~= false)
  is_true(desk.removeBoss("sonya", "barrow") ~= false)
  desk.showRaid("barrow")
  eq(block(scene, "sonya"), nil)
  desk.undo()
  is_true(block(scene, "sonya") ~= nil)
  -- Remove boss, and Undo
  edit.open(desk.sheet("sonya"))
  press(scene, parts.remove)
  eq(block(scene, "sonya"), nil)
  desk.undo()
  is_true(block(scene, "sonya") ~= nil)
  clean(scene)
end)

test("the notes on the plan: every team's in white, under them the team's own in its color with a bar; the boss grows with them", function()
  local scene = setup()
  local SHADES, state = scene.ns.UI.AssignWindow.SHADES, scene.game.state
  local sonya = block(scene, "sonya")
  eq(text(scene, sonya.teamNotes), "Ness heals from the left wall, Mirelle from the right.\nWren calls the moves on voice.")
  is_true(visible(scene, sonya.teamNotes) and visible(scene, sonya.bar))
  deep_eq({ unpack(state(sonya.teamNotes).textColor, 1, 3) }, SHADES.blue.notes)
  local _, _, _, _, y = sonya.teamNotes:GetPoint(1)
  is_true(-y >= sonya.notes:GetStringHeight())
  is_true(sonya.height >= -y + sonya.teamNotes:GetStringHeight())
  eq(visible(scene, block(scene, "chillhowl").teamNotes), false)
  eq(visible(scene, block(scene, "chillhowl").bar), false)
  -- team notes alone stand at the top
  scene.desk.store.setTeamNotes("blue", "barrow", "chillhowl", "Left of the |stairs.")
  local chillhowl = block(scene, "chillhowl")
  eq(text(scene, chillhowl.teamNotes), "Left of the ||stairs.")
  eq(select(5, chillhowl.teamNotes:GetPoint(1)), select(5, chillhowl.notes:GetPoint(1)))
  -- another team: its own notes, here none
  scene.desk.showTeam("red")
  eq(visible(scene, block(scene, "sonya").teamNotes), false)
  is_true(string.find(text(scene, block(scene, "sonya").notes), "Swap tanks", 1, true) ~= nil)
  clean(scene)
end)

test("a team's color: every other boss is the darker one; an officer picks another from the teams' menu and the list stays open", function()
  local scene = setup()
  local window = scene.ns.UI.AssignWindow
  local function ground(id)
    local color = scene.game.state(block(scene, id).ground).color
    return { color[1], color[2], color[3] }
  end
  local function shade(id, times)
    local color = window.SHADES[id].ground
    return { color[1] * times, color[2] * times, color[3] * times }
  end
  deep_eq(ground("chillhowl"), shade("blue", 1))
  deep_eq(ground("tangleclaw"), shade("blue", window.DARKER))
  deep_eq(ground("amethrax"), shade("blue", 1))
  for _, color in ipairs(scene.ns.Assign.COLORS) do is_true(window.SHADES[color[1]] ~= nil) end
  press(scene, scene.window.parts.teamMenu)
  pick(scene, "Color of Blue")
  eq(#lines(scene), 10)
  eq(scene.window.chooser.shown()[1].current, true)
  pick(scene, "Pink")
  is_true(scene.window.chooser.isOpen())
  deep_eq(ground("chillhowl"), shade("pink", 1))
  deep_eq(ground("tangleclaw"), shade("pink", window.DARKER))
  deep_eq({ unpack(scene.game.state(block(scene, "sonya").teamNotes).textColor, 1, 3) }, window.SHADES.pink.notes)
  pick(scene, "Teal")
  deep_eq(ground("chillhowl"), shade("teal", 1))
  scene.window.chooser.close()
  scene.desk.showTeam("yellow")
  deep_eq(ground("chillhowl"), shade("yellow", 1))
  scene.desk.showTeam("blue")
  scene.desk.undo()
  scene.desk.undo()
  deep_eq(ground("chillhowl"), shade("blue", 1))
  clean(scene)
end)

test("Edit has the global notes and the team's: only the part that was changed is written, one Undo takes back both, and only a clash in that part asks", function()
  local scene = setup()
  local desk = scene.desk
  local edit = scene.ns.UI.AssignEdit.new(scene.kit, { save = desk.saveSheet })
  local parts = edit.parts
  local function theirs(id, data, seconds)
    is_true(desk.store.take(id, scene.game.env.GetServerTime() + seconds, scene.ns.Assign.write(id, data, "Bram Tollet")))
  end
  edit.open(desk.sheet("sonya"))
  is_true(string.find(text(scene, parts.teamLabel), "TEAM NOTES: ", 1, true) == 1 and string.find(text(scene, parts.teamLabel), "BLUE", 1, true) ~= nil)
  is_true(string.find(parts.teamNotes.edit:GetText(), "Wren calls the moves", 1, true) ~= nil)
  -- saved as it is: nothing is written
  press(scene, parts.save)
  eq(edit.isShown(), false)
  eq(desk.store.bossAt("barrow", "sonya"), 0)
  eq(desk.store.canUndo(), false)
  -- only the team's notes: the sheet stays as somebody else changed it meanwhile, and nobody is asked
  edit.open(desk.sheet("sonya"))
  local sheet = desk.store.boss("barrow", "sonya")
  sheet.notes = "Theirs."
  theirs("B:barrow:sonya", sheet, 10)
  parts.teamNotes.edit:SetText("Ours.")
  press(scene, parts.save)
  eq(edit.isShown(), false)
  eq(desk.store.boss("barrow", "sonya").notes, "Theirs.")
  eq(desk.store.teamNotes("blue", "barrow", "sonya"), "Ours.")
  -- both: one Undo
  edit.open(desk.sheet("sonya"))
  parts.notes.edit:SetText("For everybody.")
  parts.teamNotes.edit:SetText("For Blue.")
  press(scene, parts.save)
  eq(desk.store.boss("barrow", "sonya").notes, "For everybody.")
  eq(text(scene, block(scene, "sonya").teamNotes), "For Blue.")
  desk.undo()
  eq(desk.store.boss("barrow", "sonya").notes, "Theirs.")
  eq(desk.store.teamNotes("blue", "barrow", "sonya"), "Ours.")
  -- a clash in the team's notes asks once; the page may show another team by then
  edit.open(desk.sheet("sonya"))
  theirs("N:blue:barrow:sonya", { notes = "Bram's." }, 60)
  desk.showTeam("red")
  parts.teamNotes.edit:SetText("Mine.")
  press(scene, parts.save)
  is_true(edit.isShown())
  is_true(string.find(text(scene, parts.message), "Somebody changed this boss", 1, true) ~= nil)
  eq(desk.store.teamNotes("blue", "barrow", "sonya"), "Bram's.")
  press(scene, parts.save)
  eq(desk.store.teamNotes("blue", "barrow", "sonya"), "Mine.")
  eq(desk.store.teamNotes("red", "barrow", "sonya"), "")
  -- no team of this size is left: the sheet alone
  for _, id in ipairs({ "blue", "yellow", "red", "white" }) do desk.store.removeTeam(id) end
  edit.open(desk.sheet("sonya"))
  eq(visible(scene, parts.teamNotes.region), false)
  parts.notes.edit:SetText("Still works.")
  press(scene, parts.save)
  eq(desk.store.boss("barrow", "sonya").notes, "Still works.")
  clean(scene)
end)
