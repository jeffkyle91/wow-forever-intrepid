-- Intrepid Manager: the window a boss is changed in (the Assignments tab's Edit): its name, its jobs, the global notes, and under them the
-- notes of the team on the page. Frames only. All but the team's notes is the same for every team; the names on the jobs are not in it, and
-- stay with their job when it is renamed or moved. The raid's leader and assistants who are no officers see the team's notes alone.
--
--   local edit = ns.UI.AssignEdit.new(kit, {
--     save = function(sheet, force) return true end,   -- or false and why: "changed" when somebody changed the boss meanwhile
--     remove = function(sheet) end, move = function(sheet, step) end,
--   })
--   edit.open(sheet)   -- (game/Assignments.sheet; kept as a copy) sheet = { id, raid, name, jobs = { { id, label, who }, ... }, notes, at,
--     whole = false (only the team's notes), team = { id, name, color, notes, at } or nil }. save gets it changed, with `before`, the
--     same as it was opened.

local _, ns = ...

local AssignEdit = {}
ns.UI = ns.UI or {}
ns.UI.AssignEdit = AssignEdit

local NAME = "IntrepidManagerAssignEdit"
local VISIBLE = 6

function AssignEdit.new(kit, callbacks)
  callbacks = callbacks or {}
  local m, colors = kit.m, kit.colors
  local Assign, Kit = ns.Assign, ns.UI.Kit
  local self = {}
  local pad, gap = m.pad, m.gap
  local width = m.name == "roomy" and 680 or 560
  local inner = width - 10 - pad * 2
  local rowHeight = m.input + gap
  local listTop = pad + m.input + gap * 2 + m.header
  local listHeight = rowHeight * VISIBLE
  local addTop = listTop + listHeight + gap
  local notesHead = addTop + m.button + gap * 2
  local notesTop = notesHead + m.header
  local notesHeight = m.name == "roomy" and 140 or 112
  local teamHead = notesTop + notesHeight + gap * 2
  -- the parts under the global notes, by the line the team's heading is on; the window's height
  local function below(head)
    local messageTop = head + m.header + notesHeight + gap
    local barTop = messageTop + m.header + gap
    return { notes = head + m.header, message = messageTop, bar = barTop, height = barTop + m.button + pad + 28 }
  end
  local height = below(teamHead).height

  local window = kit.window({ name = NAME, title = "Edit boss", width = width, height = height, strata = "DIALOG" })
  local body = window.body
  local chooser = ns.UI.Chooser.new(kit, window.frame, { width = 170, lines = 16 })
  local draft, force

  local nameLabel = kit.label(body, "Name", { color = colors.muted, width = 40 })
  nameLabel:SetPoint("TOPLEFT", pad, -pad - 3)
  local nameBox = kit.input(body, { width = inner - 60 - gap * 2, maxLetters = Assign.MAX_NAME })
  nameBox:SetPoint("TOPLEFT", pad + 46, -pad)

  local whoWidth, small = m.name == "roomy" and 130 or 110, 24
  local labelWidth = inner - m.bar - 2 - whoWidth - small * 3 - gap * 7
  local jobHead = kit.label(body, "JOB", { color = colors.muted, width = labelWidth })
  jobHead:SetPoint("TOPLEFT", pad + gap, -listTop + m.header)
  local whoHead = kit.label(body, "FOR", { color = colors.muted, width = whoWidth })
  whoHead:SetPoint("TOPLEFT", pad + gap * 3 + labelWidth, -listTop + m.header)
  local list = kit.scrollList(body, inner, listHeight)
  list.frame:SetPoint("TOPLEFT", pad, -listTop)

  local rows = {}
  local paint
  local function swap(index, step)
    local jobs = draft.jobs
    if jobs[index + step] then
      jobs[index], jobs[index + step] = jobs[index + step], jobs[index]
      paint()
    end
  end

  -- Who a job is for: one of the roles, or classes, which are ticked one after the other.
  local function whoLines(job)
    local lines = {}
    for _, entry in ipairs(Assign.WHO) do lines[#lines + 1] = { text = entry[2], value = entry[1], current = job.who == entry[1] } end
    for _, token in ipairs(Assign.CLASS_ORDER) do
      local on = string.find("," .. job.who .. ",", "," .. token .. ",", 1, true) ~= nil
      lines[#lines + 1] = { text = Assign.CLASSES[token].name, token = token, keep = true, current = on, color = ns.UI.Kit.classColor(token) }
    end
    return lines
  end
  local function pickWho(job, line)
    if line.value then
      job.who = line.value
    else
      local tokens, found = {}, false
      for _, token in ipairs(Assign.CLASS_ORDER) do
        local on = string.find("," .. job.who .. ",", "," .. token .. ",", 1, true) ~= nil
        if token == line.token then
          on, found = not on, true
        end
        if on then tokens[#tokens + 1] = token end
      end
      job.who = found and #tokens > 0 and table.concat(tokens, ",") or "any"
    end
    paint()
  end

  local function row(index)
    local entry = rows[index]
    if entry then return entry end
    entry = {}
    local frame = CreateFrame("Frame", nil, list.content)
    frame:SetSize(inner - m.bar - 2, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    entry.label = kit.input(frame, { width = labelWidth, maxLetters = Assign.MAX_LABEL })
    entry.label:SetPoint("LEFT", gap + 4, 0)
    entry.label:SetScript("OnTextChanged", kit.safe(function(box)
      if entry.job then entry.job.label = box:GetText() or "" end
    end))
    entry.who = kit.button(frame, "", { width = whoWidth })
    entry.who:SetPoint("LEFT", gap * 3 + labelWidth, 0)
    entry.who:SetScript("OnClick", kit.safe(function()
      local job = entry.job
      chooser.open(entry.who, { lines = function() return whoLines(job) end, pick = function(line) pickWho(job, line) end })
    end))
    local x = gap * 4 + labelWidth + whoWidth
    for i, spec in ipairs({ { "up", "^" }, { "down", "v" }, { "remove", "x" } }) do
      local button = kit.button(frame, spec[2], { width = small })
      button:SetPoint("LEFT", x + (i - 1) * (small + 1), 0)
      button:SetScript("OnClick", kit.safe(function()
        if spec[1] == "remove" then
          table.remove(draft.jobs, index)
          paint()
        else
          swap(index, spec[1] == "up" and -1 or 1)
        end
      end))
      entry[spec[1]] = button
    end
    entry.frame = frame
    rows[index] = entry
    return entry
  end

  local addButton = kit.button(body, "Add job", { width = 90 })
  addButton:SetPoint("TOPLEFT", pad, -addTop)
  local notesLabel = kit.label(body, "GLOBAL NOTES", { color = colors.muted, width = 200 })
  notesLabel:SetPoint("TOPLEFT", pad + gap, -notesHead)
  local notes = kit.textArea(body, inner, notesHeight)
  notes.region:SetPoint("TOPLEFT", pad, -notesTop)
  notes.edit:SetMaxLetters(Assign.MAX_NOTES)
  local teamLabel = kit.label(body, "", { color = colors.muted, width = inner - gap * 2 })
  local teamNotes = kit.textArea(body, inner, notesHeight)
  teamNotes.edit:SetMaxLetters(Assign.MAX_NOTES)
  local message = kit.label(body, "", { width = inner, color = colors.warn })
  local saveButton = kit.button(body, "Save", { primary = true, width = 90 })
  local cancelButton = kit.button(body, "Cancel", { width = 80 })
  local removeButton = kit.button(body, "Remove boss", { width = 100 })
  local upButton = kit.button(body, "Move up", { width = 76 })
  local downButton = kit.button(body, "Move down", { width = 86 })
  local officers = { nameLabel, nameBox, jobHead, whoHead, list.frame, addButton, notesLabel, notes.region, removeButton, upButton, downButton }

  -- The whole window, or only the team's notes.
  local function place(whole)
    local head = whole and teamHead or pad
    local at = below(head)
    for _, part in ipairs(officers) do part:SetShown(whole) end
    teamLabel:SetPoint("TOPLEFT", pad + gap, -head)
    teamNotes.region:SetPoint("TOPLEFT", pad, -at.notes)
    message:SetPoint("TOPLEFT", pad, -at.message)
    saveButton:SetPoint("TOPRIGHT", -pad, -at.bar)
    cancelButton:SetPoint("TOPRIGHT", -pad - 90 - gap, -at.bar)
    removeButton:SetPoint("TOPLEFT", pad, -at.bar)
    upButton:SetPoint("TOPLEFT", pad + 100 + gap, -at.bar)
    downButton:SetPoint("TOPLEFT", pad + 176 + gap * 2, -at.bar)
    window.frame:SetHeight(at.height)
  end

  function paint()
    for index, job in ipairs(draft.jobs) do
      local entry = row(index)
      entry.job = nil -- (so that setting the text changes nothing)
      entry.label:SetText(job.label)
      entry.job = job
      entry.who:SetText(kit.fit(Assign.whoText(job.who), whoWidth - 12))
      entry.up:SetEnabled(index > 1)
      entry.down:SetEnabled(index < #draft.jobs)
      entry.frame:Show()
    end
    for index = #draft.jobs + 1, #rows do
      rows[index].job = nil
      rows[index].frame:Hide()
    end
    addButton:SetEnabled(#draft.jobs < Assign.MAX_JOBS)
    list.setContentHeight(#draft.jobs * rowHeight)
  end

  local function copy(sheet)
    local mine = { id = sheet.id, raid = sheet.raid, name = sheet.name, notes = sheet.notes, at = sheet.at, jobs = {} }
    for i, job in ipairs(sheet.jobs) do mine.jobs[i] = { id = job.id, label = job.label, who = job.who } end
    local team = sheet.team
    mine.team = team and { id = team.id, name = team.name, notes = team.notes, at = team.at } or nil
    return mine
  end
  function self.open(sheet)
    local team, whole = sheet.team, sheet.whole ~= false
    draft = copy(sheet)
    draft.before = copy(sheet)
    force = false
    chooser.close()
    place(whole)
    window.setTitle((whole and "Edit " or "Team notes for ") .. (string.gsub(sheet.name, "|", "||")))
    nameBox:SetText(sheet.name)
    notes.edit:SetText(sheet.notes)
    teamLabel:SetShown(team ~= nil)
    teamNotes.region:SetShown(team ~= nil)
    teamNotes.edit:SetText(team and team.notes or "")
    if team then
      local shade = ns.UI.AssignWindow.SHADES[team.color] or ns.UI.AssignWindow.SHADES.green
      teamLabel:SetText("TEAM NOTES: " .. Kit.colored(shade.notes, (string.gsub(string.upper(team.name), "|", "||"))))
    end
    message:SetText("")
    paint()
    list.scrollTo(0)
    window.show()
    window.frame:Raise()
  end
  function self.close() window.hide() end

  addButton:SetScript("OnClick", kit.safe(function()
    draft.jobs[#draft.jobs + 1] = { label = "", who = "any" }
    paint()
    list.scrollTo(#draft.jobs * rowHeight)
    rows[#draft.jobs].label:SetFocus()
  end))
  saveButton:SetScript("OnClick", kit.safe(function()
    draft.name, draft.notes = nameBox:GetText() or "", notes.edit:GetText() or ""
    if draft.team then draft.team.notes = teamNotes.edit:GetText() or "" end
    local done, why = callbacks.save(draft, force)
    if done then
      window.hide()
    elseif why == "changed" then
      force = true
      message:SetText("Somebody changed this boss while you were editing. Save again to keep yours.")
    else
      message:SetText(why or "")
    end
  end))
  cancelButton:SetScript("OnClick", function() window.hide() end)
  removeButton:SetScript("OnClick", kit.safe(function()
    window.hide()
    callbacks.remove(draft)
  end))
  upButton:SetScript("OnClick", kit.safe(function() callbacks.move(draft, -1) end))
  downButton:SetScript("OnClick", kit.safe(function() callbacks.move(draft, 1) end))
  window.frame:HookScript("OnHide", function() chooser.close() end)
  window.hide()

  self.window, self.chooser, self.isShown = window, chooser, window.isShown
  self.parts = { name = nameBox, rows = rows, add = addButton, notes = notes, teamLabel = teamLabel, teamNotes = teamNotes, message = message, save = saveButton, cancel = cancelButton,
    remove = removeButton, up = upButton, down = downButton }
  return self
end
