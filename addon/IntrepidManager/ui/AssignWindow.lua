-- Intrepid Manager: the Assignments tab. Frames only: it shows the model it is given and calls the callbacks it was given
-- (game/Assignments builds the one and does the other).
--
-- The Plan page looks like the guild's own sheet (the loot owner, 2026-12-28): every boss of the raid on one page, one under the other
-- on alternating green grounds: the boss | Tanks, Heals or Raid | the job | who does it, on the color of their class | the notes. A click
-- on a name (or on the empty cell) opens the list of who fits the job: main spec first, then off spec, then everyone else, and a box to
-- type in. Words that are no player ("Group 2, left side") stay plain. A name is dim while its player is not in the raid.
-- The Roster page has the team's players with their class, main spec and off spec: that is where the list comes from.
--
-- What a player may not do does not show: Share with raid, Post and the cells that open for the raid's leader and assistants; Edit, Add
-- boss, the teams' menu and the whole Roster's cells for officers.
--
-- The callbacks (each in pcall):
--   model(), rosterModel()           what to show (game/Assignments), page() "plan" or "roster"
--   showPage(id), showRaid(id), showTeam(id), share(), undo(), myJobs()
--   jobLines(boss, job, typed)       the lines of the list for a job; setName(boss, job, name)
--   edit(boss), post(boss, what)     the sheet's window; "jobs", "notes" or "both" to raid chat
--   addBoss(), renameTeam(), addTeam()   ask for a name first (the owner opens the box); removeTeam()
--   playerLines(typed), addPlayer(name, class), addGroup(), setPlayer(name, change), leaveTeam(name)
--
-- options.dock: the page of the main window it is built in.

local _, ns = ...

local AssignWindow = {}
ns.UI = ns.UI or {}
ns.UI.AssignWindow = AssignWindow

local NAME = "IntrepidManagerAssignments"
-- The grounds of the bosses, one after the other, and the colors of the second column, as in the guild's sheet.
AssignWindow.GROUNDS = { { 0.075, 0.175, 0.085 }, { 0.185, 0.215, 0.095 } }
AssignWindow.GROUPS = { Tanks = { 1, 0.5, 0.22 }, Heals = { 0.38, 0.62, 1 }, Raid = { 0.56, 0.83, 0.32 } }
AssignWindow.HEIGHT = 520 -- of the page

local BLACK, WHITE = { 0, 0, 0 }, { 1, 1, 1 }

function AssignWindow.new(kit, callbacks, options)
  callbacks, options = callbacks or {}, options or {}
  local m, colors = kit.m, kit.colors
  local Kit = ns.UI.Kit
  local self = {}
  local function call(name, ...)
    local callback = callbacks[name]
    if callback then return callback(...) end
  end

  -- the numbers everything else is placed by
  local scale = m.name == "roomy" and 1.2 or 1
  local pad, gap = m.pad, m.gap
  local width = math.floor(1064 * scale) -- (as wide as the main window's bar of tabs)
  local inner = width - 10 - pad * 2
  local height = math.floor(AssignWindow.HEIGHT * scale) + 28
  local bodyHeight = height - 28
  local barTop = pad
  local headsTop = barTop + m.button + gap * 2
  local listTop = headsTop + m.header
  local footTop = bodyHeight - pad - m.button
  local listHeight = footTop - gap * 2 - listTop
  local rowWidth = inner - m.bar - 2
  local rowHeight = m.itemRow
  local bossWidth, groupWidth = math.floor(150 * scale), math.floor(48 * scale)
  local jobWidth, nameWidth = math.floor(206 * scale), math.floor(176 * scale)
  local groupX = bossWidth
  local jobX = groupX + groupWidth
  local nameX = jobX + jobWidth + gap * 2
  local notesX = nameX + nameWidth + gap * 3
  local notesWidth = rowWidth - notesX - gap * 2
  local smallButton = math.floor(46 * scale)

  local window = kit.window({ name = NAME, title = "Assignments", width = width, height = height, dock = options.dock })
  local body = window.body
  local chooser = ns.UI.Chooser.new(kit, window.frame, { width = math.floor(250 * scale) })
  local model = { bosses = {}, teams = {}, raids = {}, rows = {} }

  -- a flat cell that can be clicked: ground, text, hover
  local function cell(parent, cellWidth, cellHeight, justify)
    local entry = {}
    local frame = CreateFrame("Button", nil, parent)
    frame:SetSize(cellWidth, cellHeight)
    entry.edge = kit.fill(frame, colors.gold, "BACKGROUND") -- (a gold edge: this player's own)
    entry.ground = frame:CreateTexture(nil, "BORDER")
    entry.ground:SetPoint("TOPLEFT", 1, -1)
    entry.ground:SetPoint("BOTTOMRIGHT", -1, 1)
    entry.hover = kit.fill(frame, colors.hover, "HIGHLIGHT")
    entry.text = kit.label(frame, "", { width = cellWidth - gap * 2 - 2, justify = justify })
    entry.text:SetPoint("LEFT", gap + 1, 0)
    entry.frame, entry.width = frame, cellWidth - gap * 2 - 2
    -- show `text` in `color` on `ground` ({ r, g, b, a } or nil: none); `mine`: with the gold edge; `on`: it can be clicked; `suffix`:
    -- after the text, kept when a long text is cut
    function entry.set(text, color, ground, mine, on, suffix)
      entry.edge:SetShown(mine == true)
      entry.ground:SetShown(ground ~= nil)
      if ground then entry.ground:SetColorTexture(ground[1], ground[2], ground[3], ground[4] or 1) end
      entry.text:SetText(kit.fitAround("", text, suffix or "", entry.width))
      entry.text:SetTextColor(color[1], color[2], color[3])
      entry.text:SetShadowColor(0, 0, 0, color == BLACK and 0 or 1) -- (a shadow under black text only blurs it)
      frame:SetEnabled(on == true)
    end
    return entry
  end

  local function flatTab(tabWidth)
    local tab = cell(body, tabWidth, m.button, "CENTER")
    function tab.paint(text, picked, inUse)
      tab.set(text, picked and colors.gold or inUse and colors.good or colors.text, picked and colors.selected or colors.panelAlt, false, true)
      tab.edge:SetShown(picked)
    end
    return tab
  end

  -------------------------------------------------------------------------------------------------------------
  -- The bar at the top
  -------------------------------------------------------------------------------------------------------------

  local pageTabs = {}
  for i, entry in ipairs({ { "plan", "Plan" }, { "roster", "Roster" } }) do
    local tab = flatTab(math.floor(60 * scale))
    tab.frame:SetPoint("TOPLEFT", pad + (i - 1) * (math.floor(60 * scale) + 2), -barTop)
    tab.frame:SetScript("OnClick", kit.safe(function()
      chooser.close()
      call("showPage", entry[1])
    end))
    tab.id, tab.title = entry[1], entry[2]
    pageTabs[i] = tab
  end
  local raidX = pad + 2 * (math.floor(60 * scale) + 2) + gap * 3
  local raidWidth = math.floor(140 * scale)
  local raids = kit.dropdown(body, { width = raidWidth, lines = 8, pick = function(choice) call("showRaid", choice.id) end })
  raids.button:SetPoint("TOPLEFT", raidX, -barTop)

  local shareButton = kit.button(body, "Share with raid", { primary = true, width = math.floor(112 * scale) })
  shareButton:SetPoint("TOPRIGHT", -pad, -barTop)
  shareButton:SetScript("OnClick", kit.safe(function() call("share") end))
  local mineButton = kit.button(body, "My jobs", { width = math.floor(70 * scale) })
  mineButton:SetScript("OnClick", kit.safe(function() call("myJobs") end))
  local undoButton = kit.button(body, "Undo", { width = math.floor(56 * scale) })
  undoButton:SetScript("OnClick", kit.safe(function()
    chooser.close()
    call("undo")
  end))

  local teamsX = raidX + raidWidth + gap * 3
  local teamsRoom = inner + pad - teamsX - math.floor((112 + 70 + 56 + 28) * scale) - gap * 6
  local teamTabs = {}
  local teamMenu = kit.button(body, "...", { width = math.floor(26 * scale) })
  teamMenu:SetScript("OnClick", kit.safe(function()
    local current
    for _, team in ipairs(model.teams) do
      if team.current then current = team.name end
    end
    chooser.open(teamMenu, {
      lines = function()
        local lines = {}
        if current then lines[1] = { text = "Rename " .. current, action = "renameTeam" } end
        lines[#lines + 1] = { text = "Add a team", action = "addTeam" }
        if current then lines[#lines + 1] = { text = "Remove " .. current, action = "removeTeam" } end
        return lines
      end,
      pick = function(line) call(line.action) end,
    })
  end))

  local function paintBar()
    local page = model.page
    for _, tab in ipairs(pageTabs) do tab.paint(tab.title, tab.id == page) end
    raids.set(model.raids)
    local count = #model.teams
    local tabWidth = math.min(math.floor(100 * scale), math.floor(teamsRoom / math.max(count, 1)) - 2)
    for i, team in ipairs(model.teams) do
      local tab = teamTabs[i]
      if not tab then
        tab = flatTab(tabWidth)
        teamTabs[i] = tab
        tab.frame:SetScript("OnClick", kit.safe(function()
          chooser.close()
          call("showTeam", tab.id)
        end))
      end
      tab.id = team.id
      tab.frame:SetSize(tabWidth, m.button)
      tab.frame:SetPoint("TOPLEFT", teamsX + (i - 1) * (tabWidth + 2), -barTop)
      tab.width = tabWidth - gap * 2 - 2
      tab.text:SetWidth(tab.width)
      tab.paint(team.name, team.current, team.inUse)
      tab.frame:Show()
    end
    for i = count + 1, #teamTabs do teamTabs[i].frame:Hide() end
    teamMenu:SetPoint("TOPLEFT", teamsX + count * (tabWidth + 2) + gap, -barTop)
    teamMenu:SetShown(model.maySheets == true)

    shareButton:SetShown(model.mayShare == true)
    shareButton:SetText(model.shared and "Share again" or "Share with raid")
    local right = pad + (model.mayShare and math.floor(112 * scale) + gap or 0)
    mineButton:SetShown(model.myJobs == true)
    mineButton:ClearAllPoints()
    mineButton:SetPoint("TOPRIGHT", -right, -barTop)
    if model.myJobs then right = right + math.floor(70 * scale) + gap end
    undoButton:SetShown(model.canUndo == true and model.mayName == true)
    undoButton:ClearAllPoints()
    undoButton:SetPoint("TOPRIGHT", -right, -barTop)
  end

  -------------------------------------------------------------------------------------------------------------
  -- The heads, the list and the line at the bottom
  -------------------------------------------------------------------------------------------------------------

  local heads = {}
  for i = 1, 5 do heads[i] = kit.label(body, "", { color = colors.muted }) end
  local function paintHeads(entries) -- { { text, x, width, justify }, ... }
    for i, head in ipairs(heads) do
      local entry = entries[i]
      head:SetShown(entry ~= nil)
      if entry then
        head:SetText(entry[1])
        head:SetWidth(entry[3])
        head:SetJustifyH(entry[4] or "LEFT")
        head:ClearAllPoints()
        head:SetPoint("TOPLEFT", pad + entry[2], -headsTop)
      end
    end
  end

  kit.well(body, pad, listTop, inner, listHeight)
  local list = kit.scrollList(body, inner, listHeight)
  list.frame:SetPoint("TOPLEFT", pad, -listTop)
  local planPane = CreateFrame("Frame", nil, list.content)
  planPane:SetPoint("TOPLEFT", 0, 0)
  planPane:SetSize(rowWidth, 1)
  local rosterPane = CreateFrame("Frame", nil, list.content)
  rosterPane:SetPoint("TOPLEFT", 0, 0)
  rosterPane:SetSize(rowWidth, 1)

  local buttonWidth = math.floor(110 * scale)
  local addBoss = kit.button(body, "Add boss", { width = buttonWidth })
  addBoss:SetPoint("TOPRIGHT", -pad, -footTop)
  addBoss:SetScript("OnClick", kit.safe(function() call("addBoss") end))
  local addPlayer = kit.button(body, "Add player", { width = buttonWidth })
  addPlayer:SetPoint("TOPRIGHT", -pad, -footTop)
  local addGroup = kit.button(body, "Add from group", { primary = true, width = buttonWidth })
  addGroup:SetPoint("TOPRIGHT", -pad - buttonWidth - gap, -footTop)
  addGroup:SetScript("OnClick", kit.safe(function() call("addGroup") end))
  addPlayer:SetScript("OnClick", kit.safe(function()
    chooser.open(addPlayer, { find = "Find", lines = function(typed) return call("playerLines", typed) end,
      pick = function(line) call("addPlayer", line.name, line.class) end })
  end))
  local status = kit.label(body, "", { width = inner - buttonWidth * 2 - gap * 3 })
  status:SetPoint("TOPLEFT", pad, -footTop - math.floor((m.button - m.header) / 2))

  -------------------------------------------------------------------------------------------------------------
  -- The plan
  -------------------------------------------------------------------------------------------------------------

  local blocks = {}

  local function makeBlock(index)
    local block = { jobs = {}, groups = {} }
    local frame = CreateFrame("Frame", nil, planPane)
    frame:SetWidth(rowWidth)
    local ground = AssignWindow.GROUNDS[(index - 1) % 2 + 1]
    block.ground = kit.fill(frame, ground)
    block.name = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    block.name:SetWidth(bossWidth - gap * 4)
    block.name:SetJustifyH("CENTER")
    block.name:SetTextColor(1, 1, 1)
    block.edit = kit.button(frame, "Edit", { width = smallButton })
    block.edit:SetScript("OnClick", kit.safe(function()
      chooser.close()
      call("edit", block.id)
    end))
    block.post = kit.button(frame, "Post", { width = smallButton })
    block.post:SetScript("OnClick", kit.safe(function()
      local id = block.id
      chooser.open(block.post, {
        lines = function() return { { text = "Post jobs and notes", what = "both" }, { text = "Post jobs", what = "jobs" }, { text = "Post notes", what = "notes" } } end,
        pick = function(line) call("post", id, line.what) end,
      })
    end))
    block.notes = kit.label(frame, "", { width = notesWidth, wrap = true })
    block.notes:SetPoint("TOPLEFT", notesX, -gap - 2)
    block.notes:SetJustifyV("TOP")
    block.notes:SetSpacing(3)
    block.frame = frame
    blocks[index] = block
    return block
  end

  local function openPicker(entry)
    local boss, job = entry.boss, entry.job
    chooser.open(entry.cell.frame, {
      find = "Find",
      lines = function(typed) return call("jobLines", boss, job, typed) end,
      pick = function(line) call("setName", boss, job, line.name or "") end,
    })
  end

  local function jobRow(block, index)
    local entry = block.jobs[index]
    if entry then return entry end
    entry = {}
    entry.label = kit.label(block.frame, "", { width = jobWidth, justify = "RIGHT", color = { 0.84, 0.86, 0.8 } })
    entry.cell = cell(block.frame, nameWidth, rowHeight)
    entry.cell.frame:SetPoint("TOPLEFT", nameX, -gap - (index - 1) * rowHeight)
    entry.label:SetPoint("RIGHT", entry.cell.frame, "LEFT", -gap * 2, 0)
    entry.cell.frame:SetScript("OnClick", kit.safe(function() openPicker(entry) end))
    block.jobs[index] = entry
    return entry
  end

  -- The cell of a name: a player on the color of their class (dim while they are not in the raid), plain words white, nobody "+".
  local function paintName(target, job)
    local may = model.mayName == true
    if not job.name then
      target.set(may and "+" or "", colors.muted, { 0, 0, 0, 0.35 }, false, may)
    elseif job.class then
      local color = Kit.classColor(job.class)
      if job.away then
        target.set(job.name, color, { color[1], color[2], color[3], 0.18 }, job.mine, may, " (away)")
      else
        target.set(job.name, BLACK, { color[1], color[2], color[3], 1 }, job.mine, may, job.off and " (off spec)" or "")
      end
    else
      target.set(job.name, WHITE, nil, job.mine, may)
    end
  end

  local function paintPlan()
    local y = 0
    for index, boss in ipairs(model.bosses) do
      local block = blocks[index] or makeBlock(index)
      block.id = boss.id
      block.name:SetText((string.gsub(boss.name, "|", "||")))
      block.notes:SetText((string.gsub(boss.notes, "|", "||")))
      local runs = {}
      for i, job in ipairs(boss.jobs) do
        local entry = jobRow(block, i)
        entry.boss, entry.job = boss.id, job.id
        entry.label:SetText(kit.fitAround("", job.label, "", jobWidth))
        entry.label:Show()
        paintName(entry.cell, job)
        entry.cell.frame:Show()
        local run = runs[#runs]
        if run and run.group == job.group then run.last = i else runs[#runs + 1] = { group = job.group, first = i, last = i } end
      end
      for i = #boss.jobs + 1, #block.jobs do
        block.jobs[i].label:Hide()
        block.jobs[i].cell.frame:Hide()
      end
      -- Tanks, Heals or Raid, once for the jobs that follow each other, in their middle
      for i, run in ipairs(runs) do
        local label = block.groups[i]
        if not label then
          label = kit.label(block.frame, "", { width = groupWidth, justify = "CENTER" })
          block.groups[i] = label
        end
        local color = AssignWindow.GROUPS[run.group]
        label:SetText(run.group)
        label:SetTextColor(color[1], color[2], color[3])
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", groupX, -gap - math.floor(((run.first + run.last - 1) * rowHeight - m.header) / 2))
        label:Show()
      end
      for i = #runs + 1, #block.groups do block.groups[i]:Hide() end

      local mayEdit, mayPost = model.maySheets == true, model.mayPost == true
      local nameHeight = math.ceil(block.name:GetStringHeight())
      local buttonsHeight = (mayEdit or mayPost) and m.button + gap or 0
      local blockHeight = math.max(#boss.jobs * rowHeight, math.ceil(block.notes:GetStringHeight()) + 4, nameHeight + buttonsHeight + 4) + gap * 2
      block.frame:SetHeight(blockHeight)
      block.frame:SetPoint("TOPLEFT", 0, -y)
      block.name:ClearAllPoints()
      block.name:SetPoint("TOPLEFT", gap * 2, -math.floor((blockHeight - nameHeight - buttonsHeight) / 2))
      local buttonY = -(math.floor((blockHeight - nameHeight - buttonsHeight) / 2) + nameHeight + gap)
      local both = mayEdit and mayPost
      block.edit:SetShown(mayEdit)
      block.edit:ClearAllPoints()
      block.edit:SetPoint("TOPLEFT", math.floor(bossWidth / 2) - (both and smallButton + 1 or math.floor(smallButton / 2)), buttonY)
      block.post:SetShown(mayPost)
      block.post:ClearAllPoints()
      block.post:SetPoint("TOPLEFT", math.floor(bossWidth / 2) + (both and 1 or -math.floor(smallButton / 2)), buttonY)
      block.frame:Show()
      block.top, block.height = y, blockHeight
      y = y + blockHeight
    end
    for i = #model.bosses + 1, #blocks do
      blocks[i].id = nil
      blocks[i].frame:Hide()
    end
    return y
  end

  -------------------------------------------------------------------------------------------------------------
  -- The roster
  -------------------------------------------------------------------------------------------------------------

  local players = {}
  local rosterName, rosterCell = math.floor(200 * scale), math.floor(130 * scale)
  local function rosterX(column) return rosterName + gap * 2 + (column - 1) * (rosterCell + gap) end

  local function specLines(row, field)
    local lines = {}
    if row[field] then lines[1] = { text = "None", value = false } end
    for _, spec in ipairs(row.class and ns.Assign.CLASSES[row.class].specs or {}) do
      lines[#lines + 1] = { text = spec[1], value = spec[1], note = ns.Assign.whoText(spec[2]), current = row[field] == spec[1] }
    end
    return lines
  end

  local function makePlayer(index)
    local entry = {}
    local frame = CreateFrame("Frame", nil, rosterPane)
    frame:SetSize(rowWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    entry.name = cell(frame, rosterName, rowHeight)
    entry.name.frame:SetPoint("TOPLEFT", 0, 0)
    entry.name.frame:SetEnabled(false)
    entry.cells = {}
    for column, field in ipairs({ "class", "main", "off" }) do
      local target = cell(frame, rosterCell, rowHeight)
      target.frame:SetPoint("TOPLEFT", rosterX(column), 0)
      target.frame:SetScript("OnClick", kit.safe(function()
        local row = entry.row
        chooser.open(target.frame, {
          lines = function()
            if field ~= "class" then return specLines(row, field) end
            local lines = {}
            for i, token in ipairs(ns.Assign.CLASS_ORDER) do
              lines[i] = { text = ns.Assign.CLASSES[token].name, class = token, value = token, current = row.class == token }
            end
            return lines
          end,
          pick = function(line) call("setPlayer", row.name, { [field] = line.value }) end,
        })
      end))
      entry.cells[field] = target
    end
    entry.remove = kit.button(frame, "x", { width = 22 })
    entry.remove:SetPoint("TOPLEFT", rosterX(4) + gap, 0)
    entry.remove:SetScript("OnClick", kit.safe(function() call("leaveTeam", entry.row.name) end))
    entry.here = kit.label(frame, "", { width = 100, color = colors.good })
    entry.here:SetPoint("LEFT", rosterX(4) + gap * 4 + 22, 0)
    entry.frame = frame
    players[index] = entry
    return entry
  end

  local function paintRoster()
    local may = model.mayEdit == true
    for index, row in ipairs(model.rows) do
      local entry = players[index] or makePlayer(index)
      entry.row = row
      local class = row.class and Kit.classColor(row.class)
      entry.name.set(row.name, class and BLACK or WHITE, class or nil, false, false)
      for field, text in pairs({ class = row.className or "", main = row.main or "", off = row.off or "" }) do
        local on = may and (field == "class" or row.class ~= nil)
        entry.cells[field].set(text ~= "" and text or on and "+" or "", text ~= "" and colors.text or colors.muted, on and { 0, 0, 0, 0.35 } or nil, false, on)
      end
      entry.remove:SetShown(may)
      entry.here:SetText(row.here and "in the group" or "")
      entry.frame:Show()
    end
    for i = #model.rows + 1, #players do players[i].frame:Hide() end
    return #model.rows * rowHeight
  end

  -------------------------------------------------------------------------------------------------------------

  local lastShown -- the page, raid and team on screen: the list starts at the top when it is another
  function self.update(fresh)
    model = fresh or model
    model.bosses, model.rows, model.teams, model.raids = model.bosses or {}, model.rows or {}, model.teams or {}, model.raids or {}
    local roster = model.page == "roster"
    paintBar()
    planPane:SetShown(not roster)
    rosterPane:SetShown(roster)
    local contentHeight
    if roster then
      paintHeads({ { "PLAYER", gap, rosterName }, { "CLASS", rosterX(1) + gap, rosterCell }, { "MAIN SPEC", rosterX(2) + gap, rosterCell },
        { "OFF SPEC", rosterX(3) + gap, rosterCell } })
      contentHeight = paintRoster()
    else
      paintHeads({ { "BOSS", 0, bossWidth, "CENTER" }, { "JOB", jobX, jobWidth, "RIGHT" }, { "PLAYER", nameX + gap, nameWidth },
        { "NOTES", notesX, notesWidth } })
      contentHeight = paintPlan()
    end
    addBoss:SetShown(not roster and model.maySheets == true)
    addPlayer:SetShown(roster and model.mayEdit == true)
    addGroup:SetShown(roster and model.mayEdit == true and (model.newInGroup or 0) > 0)
    list.setContentHeight(contentHeight)
    local text = roster and model.counts or not roster and model.status or ""
    local shade = colors[not roster and model.shade or "text"] or colors.text
    status:SetText(kit.fitAround("", text or "", "", inner - buttonWidth * 2 - gap * 3))
    status:SetTextColor(shade[1], shade[2], shade[3])
    local now = tostring(model.page) .. "/" .. tostring(model.raid) .. "/" .. tostring(model.team)
    if now ~= lastShown then
      lastShown = now
      list.scrollTo(0)
      chooser.close()
    else
      chooser.refresh()
    end
  end

  -- Read the model again and show it, when the page is on screen.
  function self.repaint()
    self.update(call("page") == "roster" and call("rosterModel") or call("model"))
  end

  -- Scroll to a boss.
  function self.reveal(id)
    for _, block in ipairs(blocks) do
      if block.id == id then list.scrollTo(block.top) end
    end
  end

  window.frame:HookScript("OnHide", function() chooser.close() end)

  self.window, self.chooser, self.isShown, self.show = window, chooser, window.isShown, window.show
  self.parts = { blocks = blocks, players = players, teamTabs = teamTabs, pageTabs = pageTabs, raids = raids, share = shareButton, undo = undoButton,
    mine = mineButton, teamMenu = teamMenu, addBoss = addBoss, addPlayer = addPlayer, addGroup = addGroup, status = status, list = list }
  return self
end
