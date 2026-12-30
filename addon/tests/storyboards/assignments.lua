-- The Assignments tab (ui/AssignWindow, ui/Chooser, ui/AssignEdit, ui/AssignBox, game/Assignments): the addon's real code on an invented raid of
-- ten. Invented names only.

local FILES = { "core/Crc32", "core/Names", "core/Assign", "core/PriorityView", "net/Outbox", "net/AssignSync", "game/Assignments", "ui/Kit", "ui/Sample",
  "ui/Confirm", "ui/Chooser", "ui/AssignWindow", "ui/AssignEdit", "ui/AssignBox", "ui/MainWindow" }
local NOW = 1798500000

return function(story)
  story.describe("Assignments", "Who does what on each boss, for each raid team, laid out as the guild's own sheet, on the team's color: the boss, Tanks / Heals / Raid, "
    .. "the job, the player on the color of their class, the notes for every team and under them the team's own. The leader presses Share with raid once; every change after that reaches "
    .. "everybody's addon about a second later.")

  -- who: "officer" (the leader who shared the plan) or a raider's name
  local function open(raider)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local env = game.env
    env.GetServerTime = function() return NOW end
    env.GetUnitName = function(unit) return unit == "player" and (raider or "Jorren Ashvale") or nil end
    env.IsInRaid = function() return true end
    env.IsInGroup = function() return true end
    env.IsEncounterInProgress = function() return false end
    env.UnitIsGroupLeader = function(unit) return unit == "raid1" end
    env.UnitIsGroupAssistant = function() return false end
    env.UnitGroupRolesAssigned = function(unit) return unit == "raid1" and "TANK" or "NONE" end
    env.GetGuildRosterInfo = function(i)
      if i == 1 then return "Bram Fairwind", "Member", 3, 60, "Warrior" end
    end
    local db, council = ns.UI.Sample.assignments(ns.Assign, NOW)
    if raider then
      council.atCouncilRank = function(name) return name == "Jorren Ashvale" end
      for _, member in ipairs(council.groupMembers()) do member.me = member.name == raider end
    end
    local desk = ns.Game.Assignments.new({ db = db, council = council, out = print })
    if not raider then
      for i = 2, 8 do
        desk.sync.onMessage("IMAsn1", "S~1~blue~barrow~" .. desk.store.bookDigest("b.barrow") .. "~" .. desk.store.bookDigest("t.blue.barrow"), "WHISPER",
          council.groupMembers()[i].name)
      end
    end
    local kit = ns.UI.Kit.new({})
    local windows = {}
    local main = ns.UI.MainWindow.new(kit, {
      refresh = { assign = function() windows.assign.repaint() end },
      audience = function() return { lootMaster = not raider } end,
    }, { settings = {} })
    windows.assign = ns.UI.AssignWindow.new(kit, {
      model = desk.model, rosterModel = desk.rosterModel, page = desk.page, showPage = desk.showPage, showRaid = desk.showRaid, showTeam = desk.showTeam,
      jobLines = desk.jobLines, setName = desk.setName, playerLines = desk.playerLines, setColor = desk.setColor,
      edit = function(id) windows.edit.open(desk.sheet(id)) end,
    }, { dock = main.dock("assign") })
    windows.edit = ns.UI.AssignEdit.new(kit, {})
    windows.box = ns.UI.AssignBox.new(kit, {})
    desk.hooks.onChanged = windows.assign.repaint
    main.ready()
    return game, windows, main, desk
  end

  local function block(windows, id)
    for _, entry in ipairs(windows.assign.parts.blocks) do
      if entry.id == id then return entry end
    end
  end

  local game, windows, main, desk = open()
  main.open("assign")
  story.snap("The plan, top of the page, as the leader sees it")
  windows.assign.reveal("sonya")
  story.snap("Sonya Darkhallow")
  local sonya = block(windows, "sonya")
  game.fire(sonya.jobs[1].cell.frame, "OnClick", "LeftButton")
  story.snap("A click on a name: who fits a tank's job, main spec first, then off spec")
  windows.assign.chooser.close()
  game.fire(sonya.edit, "OnClick", "LeftButton")
  main.hide() -- (the edit window by itself: in the game it stands beside the plan)
  story.snap("Edit: an officer changes a boss's jobs, the notes for every team and this team's own")
  windows.edit.open({ id = "sonya", raid = "barrow", name = "Sonya Darkhallow", jobs = {}, notes = "", at = 0, whole = false, team = desk.sheet("sonya").team })
  story.snap("Edit for the raid's leader who is no officer: this team's notes")
  windows.edit.close()
  main.open("assign")
  windows.assign.reveal("chillhowl")
  game.fire(windows.assign.parts.teamMenu, "OnClick", "LeftButton")
  windows.assign.chooser.pick(windows.assign.chooser.shown()[2])
  story.snap("The team's color, from the menu beside the teams")
  windows.assign.chooser.close()
  desk.showPage("roster")
  story.snap("The roster of a team: class, main spec and off spec")

  local raiderGame, raiderWindows, raiderMain, raiderDesk = open("Mirelle Dunmore")
  raiderMain.open("assign")
  raiderWindows.assign.reveal("sonya")
  story.snap("A raider's window: the same plan, nothing to click, their own name with a gold edge")
  raiderMain.hide()
  raiderWindows.box.update(raiderDesk.mine())
  raiderWindows.box.show()
  story.snap("What a raider sees by itself when the plan is shared")
  assert(raiderGame)
end
