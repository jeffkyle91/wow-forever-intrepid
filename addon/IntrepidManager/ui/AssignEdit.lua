-- Intrepid Manager: the window an officer changes a boss's sheet in (the Assignments tab's Edit): its name, its jobs and its notes. Frames
-- only. The sheet is the same for every team; the names on the jobs are not in it, and stay with their job when it is renamed or moved.
--
--   local edit = ns.UI.AssignEdit.new(kit, {
--     save = function(sheet, force) return true end,   -- or false and why: "changed" when somebody changed the boss meanwhile
--     remove = function(sheet) end, move = function(sheet, step) end,
--   })
--   edit.open(sheet)   -- sheet = { id, raid, name, jobs = { { id, label, who }, ... }, notes, at } (game/Assignments.sheet): kept as a copy

local _, ns = ...

local AssignEdit = {}
ns.UI = ns.UI or {}
ns.UI.AssignEdit = AssignEdit

local NAME = "IntrepidManagerAssignEdit"
local VISIBLE = 9

function AssignEdit.new(kit, callbacks)
  callbacks = callbacks or {}
  local m, colors = kit.m, kit.colors
  local Assign = ns.Assign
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
  local notesHeight = m.name == "roomy" and 170 or 130
  local messageTop = notesTop + notesHeight + gap
  local barTop = messageTop + m.header + gap
  local height = barTop + m.button + pad + 28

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
  local notesLabel = kit.label(body, "NOTES", { color = colors.muted, width = 200 })
  notesLabel:SetPoint("TOPLEFT", pad + gap, -notesHead)
  local notes = kit.textArea(body, inner, notesHeight)
  notes.region:SetPoint("TOPLEFT", pad, -notesTop)
  notes.edit:SetMaxLetters(Assign.MAX_NOTES)
  local message = kit.label(body, "", { width = inner, color = colors.warn })
  message:SetPoint("TOPLEFT", pad, -messageTop)
  local saveButton = kit.button(body, "Save", { primary = true, width = 90 })
  saveButton:SetPoint("TOPRIGHT", -pad, -barTop)
  local cancelButton = kit.button(body, "Cancel", { width = 80 })
  cancelButton:SetPoint("TOPRIGHT", -pad - 90 - gap, -barTop)
  local removeButton = kit.button(body, "Remove boss", { width = 100 })
  removeButton:SetPoint("TOPLEFT", pad, -barTop)
  local upButton = kit.button(body, "Move up", { width = 76 })
  upButton:SetPoint("TOPLEFT", pad + 100 + gap, -barTop)
  local downButton = kit.button(body, "Move down", { width = 86 })
  downButton:SetPoint("TOPLEFT", pad + 176 + gap * 2, -barTop)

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

  function self.open(sheet)
    draft = { id = sheet.id, raid = sheet.raid, name = sheet.name, order = sheet.order, notes = sheet.notes, at = sheet.at, jobs = {} }
    for i, job in ipairs(sheet.jobs) do draft.jobs[i] = { id = job.id, label = job.label, who = job.who } end
    force = false
    chooser.close()
    window.setTitle("Edit " .. (string.gsub(sheet.name, "|", "||")))
    nameBox:SetText(sheet.name)
    notes.edit:SetText(sheet.notes)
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
  self.parts = { name = nameBox, rows = rows, add = addButton, notes = notes, message = message, save = saveButton, cancel = cancelButton,
    remove = removeButton, up = upButton, down = downButton }
  return self
end
