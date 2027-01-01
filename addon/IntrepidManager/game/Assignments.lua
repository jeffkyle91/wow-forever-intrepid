-- Intrepid Manager: the assignments in the game (ADDON-007 as proposed). It joins the store (core/Assign), the sync (net/AssignSync) and
-- what the game knows of the group and the guild, builds the models the windows show (ui/AssignWindow, ui/AssignEdit, ui/AssignBox) and
-- does what their buttons ask. No frames but the one that listens.
--
-- Who may do what (the loot owner, 2026-12-28): officers (Officer Alt and higher) change everything; the raid's leader and assistants who
-- are guildmates put names and the team's own notes in the plan their raid uses; everyone sees everything. The buttons a player may not use do not show.
--
--   local assignments = ns.Game.Assignments.new({ db = IntrepidManagerDB, council = getCouncil(), out = out })
--   assignments.hooks.onChanged = function() end      -- something a window shows changed
--   assignments.hooks.onMine = function(mine) end     -- this player's jobs in the raid's plan are new or changed
--   assignments.listen()
--   assignments.model(), rosterModel(), mine()

local _, ns = ...

local Assignments = {}
ns.Game = ns.Game or {}
ns.Game.Assignments = Assignments

Assignments.CHAT_GAP = 0.3 -- seconds between two lines of raid chat
Assignments.MATCHES = 40 -- names a typed word finds at most

local function keyOf(name) return ns.Assign.keyOf(name) end
-- "Bram Tollet" of "Bram Tollet-SomeRealm"
local function plain(name) return string.match(name, "^([^%-]+)") or name end

function Assignments.new(context)
  local Assign = ns.Assign
  local out, council = context.out, context.council
  local self = { hooks = {} }
  local function fire(name, ...)
    local hook = self.hooks[name]
    if hook then
      local ok, err = pcall(hook, ...)
      if not ok then out("window error: " .. tostring(err)) end
    end
  end
  local function me()
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and type(name) == "string" and plain(name) or ""
  end

  local store = Assign.store(context.db, { now = GetServerTime, me = me })
  local saved = context.db.assign
  self.store = store
  -- what the tab shows: view = { page = "plan" or "roster", raid = "barrow", teams = { ["10"] = "blue" } }
  saved.view = type(saved.view) == "table" and saved.view or {}
  local view = saved.view
  view.teams = type(view.teams) == "table" and view.teams or {}

  local function leads(name)
    local key = keyOf(name)
    for _, member in ipairs(council.groupMembers()) do
      if keyOf(member.name) == key then
        local okLeader, leader = pcall(UnitIsGroupLeader, member.unit)
        local okAssist, assist = pcall(UnitIsGroupAssistant, member.unit)
        return (okLeader and leader == true) or (okAssist and assist == true)
      end
    end
    return false
  end

  local sync = ns.Net.AssignSync.new({
    store = store, saved = saved,
    officer = function(name) return council.atCouncilRank(name) end,
    leads = leads,
    guildmate = function(name) return council.guildmate(name) end,
    members = function() return council.groupNames() end,
    changed = function() self.changed() end,
    shared = function(plan) -- (a raid has a plan now: the tab opens on it)
      local raid = Assign.raid(plan.raid)
      if not raid then return end
      local key = plan.team .. "." .. plan.raid
      if view.followed ~= key then
        view.followed, view.raid, view.page = key, plan.raid, "plan"
        view.teams[tostring(raid.size)] = plan.team
      end
    end,
  })
  self.sync = sync

  -------------------------------------------------------------------------------------------------------------
  -- What shows
  -------------------------------------------------------------------------------------------------------------

  -- The raid and the team on the page: those picked last, else the first raid and this player's own team.
  local function where()
    local raid = Assign.raid(view.raid) or Assign.RAIDS[1]
    local size = tostring(raid.size)
    local team = view.teams[size] and store.team(view.teams[size])
    if not team or team.size ~= raid.size then
      local own = store.teamOf(me(), raid.size)
      team = own and store.team(own) or store.teams(raid.size)[1]
    end
    return raid, team
  end
  self.where = where

  function self.page() return view.page == "roster" and "roster" or "plan" end
  function self.showPage(page)
    view.page = page
    fire("onChanged")
  end
  function self.showRaid(id)
    view.raid = id
    fire("onChanged")
  end
  function self.showTeam(id)
    local raid = where()
    view.teams[tostring(raid.size)] = id
    fire("onChanged")
  end

  local function inGroup() return #council.groupMembers() > 1 end

  -- The group by name key: { name, class, me, unit, role ("tank" or "healer", as the group has it) }.
  local function groupByKey()
    local byKey = {}
    for _, member in ipairs(council.groupMembers()) do
      local okRole, role = pcall(UnitGroupRolesAssigned, member.unit)
      byKey[keyOf(member.name)] = { name = plain(member.name), class = Assign.CLASSES[member.class] and member.class or nil, me = member.me,
        role = okRole and (role == "TANK" and "tank" or role == "HEALER" and "healer") or nil }
    end
    return byKey
  end

  -- The guild's roster by name key: { name, class }.
  local classByName = {}
  for token, class in pairs(Assign.CLASSES) do classByName[class.name] = token end
  local function guildByKey()
    local byKey = {}
    for i = 1, 1000 do
      local row = { pcall(GetGuildRosterInfo, i) }
      local name = row[2]
      if not row[1] or type(name) ~= "string" then break end
      -- (the class: its token is the 11th answer, its name the 5th)
      local class = Assign.CLASSES[row[12]] and row[12] or classByName[row[6]]
      byKey[keyOf(name)] = { name = plain(name), class = class }
    end
    return byKey
  end

  -- The plan of the raid and team on the page (ui/AssignWindow says how it is shown).
  function self.model()
    local raid, team = where()
    local plan = sync.active()
    local grouped, here = inGroup(), groupByKey()
    local shownPlan = plan ~= nil and team ~= nil and plan.raid == raid.id and plan.team == team.id
    local myKey = keyOf(me())
    local guild -- (read only when a name is in neither the roster nor the group)
    local model = {
      page = "plan", raid = raid.id, team = team and team.id, color = Assign.colorOf(team), bosses = {},
      raids = {}, teams = {},
      mayName = team ~= nil and sync.mayName(team.id, raid.id), maySheets = sync.maySheets(), canUndo = store.canUndo(),
      mayShare = team ~= nil and grouped and sync.mayShare(), shared = shownPlan, mayPost = grouped and (sync.mayShare() or false),
      myJobs = plan ~= nil and #store.jobsOf(plan.team, plan.raid, me()) > 0,
    }
    for _, entry in ipairs(Assign.RAIDS) do model.raids[#model.raids + 1] = { id = entry.id, text = entry.name, current = entry.id == raid.id } end
    for _, entry in ipairs(store.teams(raid.size)) do
      model.teams[#model.teams + 1] = { id = entry.id, name = entry.name, current = team ~= nil and entry.id == team.id,
        inUse = plan ~= nil and plan.raid == raid.id and plan.team == entry.id }
    end
    for _, boss in ipairs(store.bosses(raid.id)) do
      local names = team and store.names(team.id, raid.id, boss.id) or {}
      local entry = { id = boss.id, name = boss.name, notes = boss.notes, jobs = {},
        teamNotes = team and store.teamNotes(team.id, raid.id, boss.id) or "" }
      for i, job in ipairs(boss.jobs) do
        local row = { id = job.id, label = job.label, who = job.who, group = Assign.group(job.who), name = names[job.id] }
        if row.name then
          local key = keyOf(row.name)
          local player, member = store.player(row.name), here[key]
          row.class = player and player.class or member and member.class
          if not row.class and not player and not member then
            guild = guild or guildByKey()
            row.class = guild[key] and guild[key].class
          end
          local known = player ~= nil or member ~= nil or row.class ~= nil
          row.mine = key == myKey
          row.away = known and grouped and shownPlan and member == nil or nil
          if player and player.off and not Assign.fits(job.who, player.class, Assign.roleOf(player.class, player.main))
            and Assign.fits(job.who, player.class, Assign.roleOf(player.class, player.off)) then
            row.off = player.off
          end
        end
        entry.jobs[i] = row
      end
      model.bosses[#model.bosses + 1] = entry
    end

    -- the line at the bottom: which plan this raid uses, and for the one who shared it, who has it
    if plan and grouped then
      local usedTeam, usedRaid = store.team(plan.team), Assign.raid(plan.raid)
      local name = (usedTeam and usedTeam.name or "?") .. ", " .. (usedRaid and usedRaid.name or "?")
      local summary = sync.summary()
      if summary then
        model.status = "This raid uses " .. name .. ": " .. summary.have .. " of " .. summary.of .. " have it."
        model.shade = summary.have == summary.of and "good" or "warn"
        if #summary.missing > 0 then
          local missing = {}
          for i, who in ipairs(summary.missing) do missing[i] = plain(who) end
          model.status = model.status .. " Not yet: " .. table.concat(missing, ", ")
        end
      else
        model.status, model.shade = "This raid uses " .. name .. ", shared by " .. plain(plan.from) .. ".", "good"
      end
      if sync.held() then model.status = "Changes go out when the fight ends. " .. model.status end
    elseif model.mayShare then
      model.status, model.shade = "This raid has no plan yet.", "muted"
    end
    return model
  end

  -- The roster of the team on the page.
  function self.rosterModel()
    local raid, team = where()
    local here = groupByKey()
    local model = self.model()
    model.page, model.rows, model.mayEdit, model.bosses = "roster", {}, sync.maySheets(), {}
    local counts = {}
    for i, player in ipairs(team and store.roster(team.id) or {}) do
      local role = Assign.roleOf(player.class, player.main)
      counts[role or "?"] = (counts[role or "?"] or 0) + 1
      model.rows[i] = { name = player.name, class = player.class, className = player.class and Assign.CLASSES[player.class].name,
        main = player.main, off = player.off, here = here[keyOf(player.name)] ~= nil }
      here[keyOf(player.name)] = nil
    end
    model.newInGroup = 0
    for _ in pairs(here) do model.newInGroup = model.newInGroup + 1 end
    if #model.rows > 0 then
      local parts = { #model.rows .. " of " .. raid.size }
      for _, entry in ipairs({ { "tank", "tank", "tanks" }, { "healer", "healer", "healers" }, { "melee", "melee", "melee" },
        { "ranged", "ranged", "ranged" }, { "?", "without a main spec", "without a main spec" } }) do
        local n = counts[entry[1]]
        if n then parts[#parts + 1] = n .. " " .. (n == 1 and entry[2] or entry[3]) end
      end
      model.counts = table.concat(parts, "   ")
    end
    return model
  end

  -- This player's jobs in the plan the raid uses: { title = "Blue, Barrow Deeps", bosses = { { boss, id, jobs }, ... } }, or nil.
  function self.mine()
    local plan = sync.active()
    if not plan then return nil end
    local team, raid = store.team(plan.team), Assign.raid(plan.raid)
    local bosses = store.jobsOf(plan.team, plan.raid, me())
    for _, boss in ipairs(bosses) do
      for _, job in ipairs(boss.jobs) do job.group = Assign.group(job.who) end
    end
    return { title = (team and team.name or "?") .. ", " .. (raid and raid.name or "?"), bosses = bosses }
  end

  -------------------------------------------------------------------------------------------------------------
  -- The lists the chooser shows
  -------------------------------------------------------------------------------------------------------------

  local function startsWords(name, typed)
    name = string.lower(name)
    for word in string.gmatch(string.lower(typed), "%S+") do
      if string.sub(name, 1, #word) ~= word and not string.find(name, " " .. word, 1, true) then return false end
    end
    return true
  end

  -- The people for a job: without typed words the team and the group; with them everybody on the roster, in the group and in the guild.
  local function people(typed)
    local _, team = where()
    local list, seen, here = {}, {}, groupByKey()
    local wide = string.find(typed, "%S") ~= nil
    for _, player in ipairs(store.roster(not wide and team and team.id or nil)) do
      local key = keyOf(player.name)
      seen[key] = true
      list[#list + 1] = { name = player.name, class = player.class, main = player.main, off = player.off, here = here[key] ~= nil }
    end
    local function add(byKey, isHere)
      for key, member in pairs(byKey) do
        if not seen[key] then
          seen[key] = true
          local player = store.player(member.name) or {}
          list[#list + 1] = { name = member.name, class = player.class or member.class, main = player.main, off = player.off,
            role = member.role, here = isHere }
        end
      end
    end
    if inGroup() or wide then add(here, true) end
    if wide then add(guildByKey(), false) end
    if not wide then return list end
    local found = {}
    for _, person in ipairs(list) do
      if startsWords(person.name, typed) then found[#found + 1] = person end
    end
    return found
  end

  -- The lines for one job: Clear, the people by main spec, off spec and the rest, and the typed words themselves.
  function self.jobLines(bossId, jobId, typed)
    local raid, team = where()
    local boss = store.boss(raid.id, bossId)
    local names, job = store.names(team.id, raid.id, bossId), nil
    for _, entry in ipairs(boss and boss.jobs or {}) do
      if entry.id == jobId then job = entry end
    end
    if not job then return {} end
    local busy = {}
    for id, name in pairs(names) do
      if id ~= jobId then busy[keyOf(name)] = true end
    end
    local lines, count = {}, 0
    typed = Assign.clean(typed, Assign.MAX_NAME)
    if names[jobId] and typed == "" then lines[1] = { text = "Clear", clear = true } end
    local exact = false
    for _, section in ipairs(Assign.candidates(job.who, people(typed))) do
      if count < Assignments.MATCHES then lines[#lines + 1] = { text = section.title, heading = true } end
      for _, person in ipairs(section.people) do
        exact = exact or keyOf(person.name) == keyOf(typed)
        count = count + 1
        if count <= Assignments.MATCHES then
          lines[#lines + 1] = { text = person.name, name = person.name, class = person.class,
            note = busy[keyOf(person.name)] and "has a job" or person.spec or "", current = keyOf(names[jobId] or "") == keyOf(person.name) }
        end
      end
    end
    if typed ~= "" and not exact then lines[#lines + 1] = { text = 'Write "' .. typed .. '"', name = typed } end
    return lines
  end

  -- The guild and the group, for a new player on the roster.
  function self.playerLines(typed)
    local _, team = where()
    local list = {}
    typed = Assign.clean(typed, Assign.MAX_NAME)
    local pool, seen = {}, {}
    for _, byKey in ipairs({ groupByKey(), guildByKey() }) do
      for key, member in pairs(byKey) do
        if not seen[key] then
          seen[key] = true
          local player = store.player(member.name)
          if not (player and team and player.teams[team.id]) and startsWords(member.name, typed) then pool[#pool + 1] = member end
        end
      end
    end
    table.sort(pool, function(a, b) return keyOf(a.name) < keyOf(b.name) end)
    local exact = false
    for i, member in ipairs(pool) do
      exact = exact or keyOf(member.name) == keyOf(typed)
      if i <= Assignments.MATCHES then list[#list + 1] = { text = member.name, name = member.name, class = member.class } end
    end
    if typed ~= "" and not exact then list[#list + 1] = { text = 'Add "' .. typed .. '"', name = typed } end
    return list
  end

  -------------------------------------------------------------------------------------------------------------
  -- What the buttons do. Each asks again whether this player may; the window only hides the button.
  -------------------------------------------------------------------------------------------------------------

  function self.setName(bossId, jobId, name)
    local raid, team = where()
    if not team or not sync.mayName(team.id, raid.id) then return false end
    return store.setName(team.id, raid.id, bossId, jobId, name)
  end
  function self.undo()
    local raid, team = where()
    if not team or not sync.mayName(team.id, raid.id) then return false end
    local done = store.undo()
    if not done then out("nothing to take back: somebody changed it since.") end
    fire("onChanged")
    return done
  end
  function self.share()
    local raid, team = where()
    if not team then return false end
    local ok, why = sync.share(team.id, raid.id)
    if not ok then out(why) end
    return ok
  end

  -- A boss for the edit window (ui/AssignEdit): its sheet, which is every team's, with `at`, when it last changed, and the page's team with
  -- its own notes: team = { id, name, color, notes, at }, nil without a team. `whole` = false: only the team's notes are theirs to change.
  -- nil for who may change neither.
  function self.sheet(bossId, raidId)
    local raid, team = where()
    raidId = raidId or raid.id
    local boss = store.boss(raidId, bossId)
    if not boss then return nil end
    boss.at, boss.whole = store.bossAt(raidId, bossId), sync.maySheets()
    if team and sync.mayName(team.id, raidId) then
      local notes, at = store.teamNotes(team.id, raidId, bossId)
      boss.team = { id = team.id, name = team.name, color = Assign.colorOf(team), notes = notes, at = at }
    end
    if not boss.whole and not boss.team then return nil end
    return boss
  end
  -- Keep a sheet as it was edited: `sheet` is what self.sheet gave, changed, and sheet.before the same unchanged. Only the part that was
  -- changed is written, the sheet or the team's notes, so the other stays as somebody else has it by now. False and why when somebody
  -- changed that same part meanwhile ("changed"; `force`: keep it all the same).
  function self.saveSheet(sheet, force)
    local raidId, bossId, before, team = sheet.raid, sheet.id, sheet.before, sheet.team
    local newSheet = not Assign.sameSheet(sheet, before)
    local newNotes = team ~= nil and Assign.cleanNotes(team.notes) ~= Assign.cleanNotes(before.team.notes)
    if newSheet and not sync.maySheets() then return false, "Only an officer can change this." end
    if newNotes and not sync.mayName(team.id, raidId) then return false, "Only an officer, the raid's leader or an assistant can change this." end
    if not force and ((newSheet and store.bossAt(raidId, bossId) ~= sheet.at)
      or (newNotes and select(2, store.teamNotes(team.id, raidId, bossId)) ~= team.at)) then
      return false, "changed"
    end
    store.together(function() -- (one press of Undo takes back both)
      if newSheet then store.saveBoss(raidId, bossId, { name = sheet.name, jobs = sheet.jobs, notes = sheet.notes }) end
      if newNotes then store.setTeamNotes(team.id, raidId, bossId, team.notes) end
    end)
    return true
  end
  local function officers(fn)
    return function(...)
      if not sync.maySheets() then return false end
      return fn(...)
    end
  end
  self.addBoss = officers(function(name) return store.addBoss(where().id, name) end)
  self.removeBoss = officers(function(bossId, raidId) return store.removeBoss(raidId or where().id, bossId) end)
  self.moveBoss = officers(function(bossId, step, raidId) return store.moveBoss(raidId or where().id, bossId, step) end)
  self.renameTeam = officers(function(name)
    local _, team = where()
    return team and store.renameTeam(team.id, name)
  end)
  self.setColor = officers(function(color)
    local _, team = where()
    return team and store.setTeamColor(team.id, color)
  end)
  self.addTeam = officers(function(name)
    local raid = where()
    local id = store.addTeam(name, raid.size)
    self.showTeam(id)
    return id
  end)
  self.removeTeam = officers(function()
    local _, team = where()
    return team and store.removeTeam(team.id)
  end)

  -- The roster (officers).
  self.setPlayer = officers(function(name, change) return store.setPlayer(name, change) end)
  self.leaveTeam = officers(function(name)
    local _, team = where()
    return team and store.setPlayer(name, { leave = team.id })
  end)
  local function specOfRole(class, role) -- the one spec of a class with that role, or nil
    local found
    for _, spec in ipairs(role and Assign.CLASSES[class] and Assign.CLASSES[class].specs or {}) do
      if spec[2] == role then
        if found then return nil end
        found = spec[1]
      end
    end
    return found
  end
  self.addPlayer = officers(function(name, class)
    local _, team = where()
    return team and store.setPlayer(name, { class = class, team = team.id })
  end)
  -- Everybody in the group who is not on the team yet: with the class the game says, and the main spec when their role leaves only one.
  self.addGroup = officers(function()
    local _, team = where()
    if not team then return 0 end
    local added = 0
    store.together(function()
      for _, member in pairs(groupByKey()) do
        local known = store.player(member.name)
        if not (known and known.teams[team.id]) then
          store.setPlayer(member.name, { class = not (known and known.class) and member.class or nil,
            main = not (known and known.main) and specOfRole(member.class, member.role) or nil, team = team.id })
          added = added + 1
        end
      end
    end)
    return added
  end)

  -------------------------------------------------------------------------------------------------------------
  -- Raid chat
  -------------------------------------------------------------------------------------------------------------

  local chatLines, chatting = {}, false
  local function sayNext()
    local text = table.remove(chatLines, 1)
    local chat = IsInRaid() and "RAID" or IsInGroup() and "PARTY" or nil
    if not text or not chat then
      chatLines, chatting = {}, false
      return
    end
    pcall(SendChatMessage, text, chat)
    C_Timer.After(Assignments.CHAT_GAP, sayNext)
  end
  -- Post a boss to raid chat: what = "jobs", "notes" (every team's), "team" (the team's own) or "all".
  function self.post(bossId, what)
    local raid, team = where()
    if not (team and inGroup() and sync.mayShare()) then return false end
    if IsEncounterInProgress() then
      out("the game takes no messages from an addon during a boss fight.")
      return false
    end
    local boss = store.boss(raid.id, bossId)
    if not boss or chatting then return false end
    if what == "jobs" or what == "all" then
      for _, line in ipairs(Assign.jobLines(boss, store.names(team.id, raid.id, bossId))) do chatLines[#chatLines + 1] = line end
    end
    if what == "notes" or what == "all" then
      for _, line in ipairs(Assign.noteLines(boss)) do chatLines[#chatLines + 1] = line end
    end
    if what == "team" or what == "all" then
      for _, line in ipairs(Assign.noteLines(boss, team.name, (store.teamNotes(team.id, raid.id, bossId)))) do chatLines[#chatLines + 1] = line end
    end
    if #chatLines == 0 then
      out("nothing to post for " .. boss.name .. " yet.")
      return false
    end
    chatting = true
    sayNext()
    return true
  end

  -------------------------------------------------------------------------------------------------------------
  -- This player's own jobs: they show by themselves when they are new or changed, never during a fight
  -------------------------------------------------------------------------------------------------------------

  local function signature(mine)
    local parts = { mine.title }
    for _, boss in ipairs(mine.bosses) do
      for _, job in ipairs(boss.jobs) do parts[#parts + 1] = boss.id .. ":" .. job.id .. ":" .. job.label end
    end
    return ns.Crc32.hex(table.concat(parts, "\n"))
  end
  local mineToken = 0
  local function checkMine()
    local plan, mine = sync.active(), self.mine()
    if not mine then
      saved.seen = nil
      return
    end
    if plan.mine or (InCombatLockdown and InCombatLockdown()) then return end -- (who shares has the tab; a fight ends first)
    local now = signature(mine)
    if saved.seen == now then return end
    local first = saved.seen == nil
    saved.seen = now
    if #mine.bosses > 0 or not first then fire("onMine", mine) end
  end
  function self.changed()
    fire("onChanged")
    mineToken = mineToken + 1
    local token = mineToken
    -- (several changes come in one after the other: they are told once)
    C_Timer.After(1.5, function()
      if token == mineToken then pcall(checkMine) end
    end)
  end

  function self.listen()
    sync.listen()
    local frame = CreateFrame("Frame")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:SetScript("OnEvent", function() pcall(checkMine) end)
  end

  return self
end
