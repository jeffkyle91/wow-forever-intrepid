-- Intrepid Manager: the version window. Frames only: it shows the model it is given and calls the callbacks it was given;
-- game/CouncilSession keeps what is known (it asks the group and hears the answers).
--
-- One line for each member of the group: the class picture, the name in the color of the class, the version of the addon, and a word
-- for how it stands to yours: the same, older, newer (then yours is the old one), "waiting" while the answers come in, "not installed"
-- when a member did not answer the question, "offline". Below the list one line counts them, and a line asks for an update when
-- somebody has a newer version. SETTINGS and PRIORITIES say whether the settings a group shares and the copy of the priorities are the
-- same as yours ("-" for a build before 0.0.59, which does not say), and a line counts who is in sync. Sync group (the loot master's
-- only) sends yours to the group. The heading says "asking the group" until the answers are in. "Check again" asks the group once more.
-- While the window is shown it reads the model again every second.
--
-- The model (read only; the session builds it, see CouncilSession.versionsModel):
--   model = {
--     mine = "0.0.15", checked = true, waiting = false,
--     summary = { same = 5, older = 1, newer = 0, other = 0, waiting = 0, missing = 2, offline = 0, unchecked = 0 },
--     rows = { { who, class, me, status, version, kind, settings, priorities }, ... },
--   }
--
-- The callbacks (each in pcall):
--   model()    the model as it is now
--   check()    "Check again" was pressed: ask the group
--   sync()     "Sync group" was pressed: send the settings to the group
--   maySync()  whether this player has the Sync group button
--
-- options.dock (optional): build it in a page of the main window instead of a window of its own (kit.window's dock).
--
-- VersionWindow.statusText(model), stateText(row), syncText(model) and syncWord(row, field) are the sentences, for the tests.

local _, ns = ...

local VersionWindow = {}
ns.UI = ns.UI or {}
ns.UI.VersionWindow = VersionWindow

local NAME = "IntrepidManagerVersions"
local VISIBLE = 14
local ORDER = { "same", "older", "newer", "other", "waiting", "missing", "offline", "unchecked" }
local COUNT_WORDS = {
  same = "same", older = "older", newer = "newer", other = "other", waiting = "waiting", missing = "not installed", offline = "offline",
  unchecked = "not asked",
}
local STATE_WORDS = {
  same = "same version", older = "older", newer = "newer - update", other = "other", waiting = "waiting...",
  missing = "not installed", offline = "offline", unchecked = "not asked yet",
}
local SHADES = { same = "good", older = "warn", newer = "gold", other = "muted", waiting = "muted", missing = "bad", offline = "muted", unchecked = "muted" }

-- "5 same - 1 older - 2 not installed", or why there is nothing to count.
function VersionWindow.statusText(model)
  local rows = #((model and model.rows) or {})
  if rows <= 1 then return "Nobody else is in your group." end
  local parts = {}
  for _, kind in ipairs(ORDER) do
    local n = model.summary and model.summary[kind] or 0
    if n > 0 then parts[#parts + 1] = n .. " " .. COUNT_WORDS[kind] end
  end
  return table.concat(parts, " - ")
end

-- The word in the last column of a row.
function VersionWindow.stateText(row)
  if row.me then return "you" end
  return STATE_WORDS[row.kind or row.status] or ""
end

-- The word of a row in the column SETTINGS or PRIORITIES (`field`), and its shade.
local SYNC_WORDS = {
  settings = { same = { "in sync", "good" }, other = { "out of sync", "bad" } },
  priorities = { same = { "in sync", "good" }, older = { "older", "warn" }, newer = { "newer", "gold" }, none = { "none", "bad" } },
}
function VersionWindow.syncWord(row, field)
  if row.me then return "yours", "good" end
  local word = SYNC_WORDS[field][row[field] or ""]
  if word then return word[1], word[2] end
  return "-", "muted"
end

-- "Settings: 4 of 6 in sync. Priorities: 3 of 6 in sync." (this player counts), or "" while nobody else has said what they hold.
function VersionWindow.syncText(model)
  local rows = (model and model.rows) or {}
  local heard = false
  for _, row in ipairs(rows) do heard = heard or (row.settings ~= nil and not row.me) end
  if not heard then return "" end
  local function count(field)
    local n = 0
    for _, row in ipairs(rows) do
      if row.me or row[field] == "same" then n = n + 1 end
    end
    return n .. " of " .. #rows .. " in sync"
  end
  return "Settings: " .. count("settings") .. ". Priorities: " .. count("priorities") .. "."
end

function VersionWindow.new(kit, callbacks, options)
  callbacks, options = callbacks or {}, options or {}
  local m, colors = kit.m, kit.colors
  local self = {}

  local function call(name, ...)
    local callback = callbacks[name]
    if callback then return callback(...) end
  end

  -- the numbers everything else is placed by
  local pad, gap, header = m.pad, m.gap, m.header
  local roomy = m.name == "roomy"
  local width = roomy and 650 or 540
  local inner = width - 10 - pad * 2
  local rowHeight = m.row
  local rowWidth = inner - m.bar - 2
  local classSize = m.icon
  local nameWidth, versionWidth, syncWidth = 150, roomy and 74 or 60, roomy and 96 or 78
  local stateWidth = rowWidth - classSize - nameWidth - versionWidth - syncWidth * 2 - gap * 7
  local headsTop = pad + header + gap
  local listTop = headsTop + header
  local listHeight = rowHeight * VISIBLE
  local statusTop = listTop + listHeight + gap
  local syncTop = statusTop + header + 2
  local warnTop = syncTop + header + 2
  local barTop = warnTop + header + gap
  local height = barTop + m.button + pad + 28

  local window = kit.window({ name = NAME, title = "Versions", width = width, height = height, chrome = "clear", dock = options.dock })
  local body = window.body

  local groupHead = kit.label(body, "YOUR GROUP", { font = "gold", width = 190 })
  groupHead:SetPoint("TOPLEFT", pad, -pad - 2)
  local mine = kit.label(body, "", { width = inner - 190 - gap, justify = "RIGHT", color = colors.muted })
  mine:SetPoint("TOPRIGHT", -pad, -pad - 2)
  local headWho = kit.label(body, "PLAYER", { color = colors.muted, width = nameWidth })
  headWho:SetPoint("TOPLEFT", pad + gap + classSize + gap, -headsTop)
  local headVersion = kit.label(body, "VERSION", { color = colors.muted, width = versionWidth })
  headVersion:SetPoint("TOPLEFT", pad + gap + classSize + gap + nameWidth + gap, -headsTop)
  local headState = kit.label(body, "", { color = colors.muted, width = stateWidth })
  headState:SetPoint("TOPLEFT", pad + gap + classSize + gap + nameWidth + gap + versionWidth + gap, -headsTop)
  local syncX = pad + gap + classSize + gap + nameWidth + gap + versionWidth + gap + stateWidth + gap
  local headSettings = kit.label(body, "", { color = colors.muted, width = syncWidth })
  headSettings:SetPoint("TOPLEFT", syncX, -headsTop)
  local headPriorities = kit.label(body, "", { color = colors.muted, width = syncWidth })
  headPriorities:SetPoint("TOPLEFT", syncX + syncWidth + gap, -headsTop)
  local list = kit.scrollList(body, inner, listHeight)
  list.frame:SetPoint("TOPLEFT", pad, -listTop)
  local status = kit.label(body, "", { width = inner })
  status:SetPoint("TOPLEFT", pad, -statusTop)
  local syncLine = kit.label(body, "", { width = inner, color = colors.muted })
  syncLine:SetPoint("TOPLEFT", pad, -syncTop)
  local warning = kit.label(body, "Somebody has a newer version than yours. Please update.", { width = inner, color = colors.gold })
  warning:SetPoint("TOPLEFT", pad, -warnTop)
  local checkButton = kit.button(body, "Check again", { primary = true, width = 110 })
  checkButton:SetPoint("TOPRIGHT", -pad, -barTop)
  local syncButton = kit.button(body, "Sync group", { primary = true, width = 110 })
  syncButton:SetPoint("TOPRIGHT", -pad - 110 - gap, -barTop)
  syncButton:Hide()

  local rows = {}
  local current = { rows = {}, summary = {} }

  local function makeRow(index)
    local row = {}
    local frame = CreateFrame("Frame", nil, list.content)
    frame:SetSize(rowWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    row.classIcon = frame:CreateTexture(nil, "ARTWORK")
    row.classIcon:SetSize(classSize, classSize)
    row.classIcon:SetPoint("LEFT", gap, 0)
    row.who = kit.label(frame, "", { width = nameWidth })
    row.who:SetPoint("LEFT", row.classIcon, "RIGHT", gap, 0)
    row.version = kit.label(frame, "", { width = versionWidth })
    row.version:SetPoint("LEFT", row.who, "RIGHT", gap, 0)
    row.state = kit.label(frame, "", { width = stateWidth })
    row.state:SetPoint("LEFT", row.version, "RIGHT", gap, 0)
    row.settings = kit.label(frame, "", { width = syncWidth })
    row.settings:SetPoint("LEFT", row.state, "RIGHT", gap, 0)
    row.priorities = kit.label(frame, "", { width = syncWidth })
    row.priorities:SetPoint("LEFT", row.settings, "RIGHT", gap, 0)
    row.frame = frame
    rows[index] = row
    return row
  end

  function self.update(model)
    current = model or { rows = {}, summary = {} }
    current.rows = current.rows or {}
    groupHead:SetText(current.waiting and "ASKING THE GROUP..." or "YOUR GROUP")
    mine:SetText(current.mine and kit.fit("You have " .. current.mine, inner - 190 - gap) or "")
    local others = #current.rows > 1
    headState:SetText(others and "STATE" or "")
    headSettings:SetText(others and "SETTINGS" or "")
    headPriorities:SetText(others and "PRIORITIES" or "")
    syncButton:SetShown(others and call("maySync") == true)
    for i, data in ipairs(current.rows) do
      local row = rows[i] or makeRow(i)
      row.frame:Show()
      local color = ns.UI.Kit.classColor(data.class)
      row.who:SetText(kit.fit(data.who or "?", nameWidth))
      row.who:SetTextColor(color[1], color[2], color[3])
      local file = ns.UI.Kit.classIconFile(data.class)
      if file then row.classIcon:SetTexture(file) end
      row.classIcon:SetShown(file ~= nil)
      row.version:SetText(data.version and kit.fit(data.version, versionWidth) or "-")
      local shade = colors[SHADES[data.kind or data.status] or "text"]
      row.version:SetTextColor(shade[1], shade[2], shade[3])
      row.state:SetText(VersionWindow.stateText(data))
      row.state:SetTextColor(shade[1], shade[2], shade[3])
      for _, field in ipairs({ "settings", "priorities" }) do
        local word, tint = VersionWindow.syncWord(data, field)
        row[field]:SetText(others and word or "")
        row[field]:SetTextColor(colors[tint][1], colors[tint][2], colors[tint][3])
      end
    end
    for i = #current.rows + 1, #rows do rows[i].frame:Hide() end
    list.setContentHeight(#current.rows * rowHeight)
    status:SetText(kit.fit(VersionWindow.statusText(current), inner))
    syncLine:SetText(kit.fit(VersionWindow.syncText(current), inner))
    warning:SetShown(((current.summary or {}).newer or 0) > 0)
  end

  checkButton:SetScript("OnClick", kit.safe(function()
    call("check")
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))

  syncButton:SetScript("OnClick", kit.safe(function() call("sync") end))

  -- A second at a time while the window is shown, the answers are read again.
  local ticking = 0
  local function tick(token)
    if token ~= ticking or not window.isShown() then return end
    local fresh = call("model")
    if fresh then self.update(fresh) end
    C_Timer.After(1, function() tick(token) end)
  end
  window.frame:SetScript("OnShow", kit.safe(function()
    ticking = ticking + 1
    tick(ticking)
  end))
  window.frame:SetScript("OnHide", function() ticking = ticking + 1 end)

  window.hide()

  function self.show() window.show() end
  function self.hide() window.hide() end
  function self.isShown() return window.isShown() end
  self.frame = window.frame
  self.parts = {
    window = window, groupHead = groupHead, mine = mine, status = status, warning = warning, check = checkButton, list = list, rows = rows,
    headState = headState, headSettings = headSettings, headPriorities = headPriorities, syncLine = syncLine, sync = syncButton,
  }
  self.metrics = { width = width, height = height, rowHeight = rowHeight, visible = VISIBLE }
  return self
end
