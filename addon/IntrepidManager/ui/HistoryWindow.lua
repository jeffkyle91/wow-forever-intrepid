-- Intrepid Manager: the loot history window (/im history, and History in the loot session window). Frames only: it shows the
-- history it was given (core/History.lua builds it from the awards log and the awards this client saw), filters it as the player
-- types and picks, and calls the callbacks it was given.
--
-- Since 0.0.33 everyone has it (the loot owner's decision of 2026-11-16): a raider's history is the awards announced in the loot
-- sessions they were in, a loot master's is their own awards and those. Export is the loot master's alone (vm.exporter): a raider's
-- window has no Export button, and a loot master's Export copies only the awards they made, so it is off for a night or raid of
-- awards they only saw.
--
-- Top: the search box (a player, an item, a dungeon or raid, or a date), the Raider dropdown (one winner, with a find box) and the
-- Dates dropdown (the last 7, 30 or 90 days, or one month). Left, the nights, newest first: an evening of loot wherever it was, with
-- its raids under it when it had more than one (Molten Core, then Onyxia's Lair). "All raids" is first; with a filter, only the
-- nights and raids with an award that passes it are listed. Right, the awards of the night or raid picked, newest first: when, the
-- item, the winner, the raid, and whether it was given or taken back. Hovering an award shows the item's tooltip and the award in
-- full (winner, time, raid, boss, how decided, how given). Export, bottom right, asks the engine for the awards string of the night
-- or raid picked: all of its awards, whatever the filters, for the Raid Desk.
--
-- Both lists draw only the lines on screen, so ten thousand awards cost no more frames than twenty.
--
-- Since 0.0.48 an officer's window lists the receipts too (other loot masters' awards their addons passed on, core/Collected), as the
-- loot master's own awards are listed, their loot master in the tooltip; Export holds them, and they have no menu (only their loot
-- master changes them), and Rename and Delete this session leave them as they are.
--
-- The loot master's practice awards (since 0.0.36) are listed with the state Practice, in orange; Export never holds them. A right
-- click on one of the loot master's own awards (never on one only seen or a receipt, and never in a raider's window) opens its menu
-- (HistoryWindow.menu): Change winner (a list of names with a find box), Decided by, Take back, and for a practice award Log this
-- practice, Delete and Delete this practice. The engine asks before what cannot be undone. The award right-clicked is marked (the
-- picked color) until the menu, the name list or the engine's question closes.
--
-- Since 0.0.37 a right click on a night or a raid on the left (the loot master's only) picks it and opens its menu
-- (HistoryWindow.groupMenu): Rename (a raid, or a night of one raid) and Delete this session.
--
-- The sync test's awards (build 0.0.49, net/SyncTest; vm.history.tests, made by History.tests) show only in TEST nights of their
-- own, listed after the real nights (none while the Raider or Dates dropdown picks something: those are the real history's), their
-- day in orange: pick one to see its awards, with the state Test in orange. They are never under All raids, never counted in the
-- count at the top right, the line under the lists, the Raider or Dates dropdowns; they have no menu, and Export is off for them.
--
-- The view-model (read only; the engine builds it):
--   vm = {
--     history = History.build(log, clock),   -- the rows, the raids and the nights (history.tests: History.tests, the sync test's)
--     year    = 2026,                        -- this year: older rows show their year instead of the time
--     today   = 20796,                       -- History.dayNumber of today, for "the last 7 days"
--     limit   = 10000,                       -- how many awards the log keeps
--     search  = "dec 9",                     -- optional: put in the search box when the window opens
--     exporter = false,                      -- optional: false for a raider (no Export button, no menu); default true
--   }
--
-- The callbacks (each in kit.safe):
--   export(pick)   Export was pressed; pick = { kind = "night" or "raid", key = its key, label = its label }
--   edit(action, row, value, done)   a menu choice: "winner" (value: the name picked), "decision" (value: "council", "roll" or
--                  "other"), "takeback", "log", "delete" or "deleteAll" (row.session: the practice); done(): call it when the
--                  question asked about it closes (the mark goes)
--   group(action, pick, done)   a choice of the menu of a night or a raid: "rename" or "deleteGroup"; pick = { kind, key, name
--                  (what it is called now), ids (its awards, every one listed but the receipts), count, others (its receipts) };
--                  done as edit's
--   names()        the names Change winner offers: { "Bram Tollet", ... } (the engine adds Disenchant and Guild bank)
--
-- options.dock (optional): build it in a page of the main window instead of a window of its own (kit.window's dock).

local _, ns = ...

local HistoryWindow = {}
ns.UI = ns.UI or {}
ns.UI.HistoryWindow = HistoryWindow

local NAME = "IntrepidManagerHistory"
local VISIBLE = 20 -- award lines on screen; the night list shows half as many, two lines each
local CHOICES = 12 -- lines of a dropdown's list
local EMPTY = "No awards yet."
HistoryWindow.EMPTY = EMPTY
-- (no award yet, but test awards of the sync test are listed on the left)
local EMPTY_TESTS = "No awards yet. Test awards: pick the TEST night."
HistoryWindow.EMPTY_TESTS = EMPTY_TESTS
local NOTHING = "Nothing matches."

local function number(n)
  local text = string.format("%.0f", n or 0)
  local before
  repeat
    before = text
    text = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
  until text == before
  return text
end

local function awards(n) return n == 1 and "1 award" or (number(n) .. " awards") end

-- The line under the lists: how many awards are kept and since when ("" with none: the list says so).
function HistoryWindow.status(vm)
  local rows = vm.history and vm.history.rows or {}
  if #rows == 0 then return "" end
  return awards(#rows) .. " since " .. (rows[#rows].day or "?") .. "."
end

-- The count at the top right: "24 of 1,234 awards", or "1,234 awards" when nothing narrows the list.
function HistoryWindow.countText(shown, total)
  if shown == total then return awards(total) end
  return number(shown) .. " of " .. awards(total)
end

-- A test session's awards (the box Test session, since 0.0.57; History.trials) are in TEST nights too, marked trial: Export copies
-- those the loot master made, in a string of their own, and Delete this session deletes them.

-- The count at the top right while a TEST night or raid is picked: "3 test awards".
function HistoryWindow.testCountText(shown)
  return shown == 1 and "1 test award" or (number(shown) .. " test awards")
end

-- The second line of a raid in the raid list: "Molten Core, 8:05 PM".
function HistoryWindow.raidLine(raid)
  return raid.placeText .. (raid.time and (", " .. raid.time) or "")
end

-- Where an award stands, in full: "Given in a trade, 9:47 PM", "Awarded, not given yet" or "Taken back"; a practice award's begins
-- "Practice: ". An award this client only saw is "Awarded" (whether it was given, only the loot master knows).
function HistoryWindow.stateText(row)
  if row.test and not row.trial then return row.state end
  if row.removed then return "Taken back" end
  if row.seen then return "Awarded" end
  local text
  if not row.received then
    text = "Awarded, not given yet"
  else
    text = "Given"
    if row.givenHow then text = text .. " " .. row.givenHow end
    if row.givenWhen then text = text .. ", " .. row.givenWhen end
  end
  return row.practice and ("Practice: " .. text) or row.trial and ("Test: " .. text) or text
end

-- The color of an award's state: taken back red, practice orange, given green, else muted.
function HistoryWindow.stateColor(row, colors)
  if row.removed then return colors.bad end
  if row.practice or row.test then return colors.warn end
  return row.received and colors.good or colors.muted
end

HistoryWindow.DECISIONS = { { "council", "Council" }, { "roll", "Roll" }, { "other", "Other" } }

-- The menu of one of the loot master's awards (a right click), or nil: none for an award only seen or a receipt, nor for one taken
-- back unless it is a practice award (which can still be deleted). `count`: how many awards its practice has. Each entry is { id,
-- text, value, checked } or { heading = true, text }.
function HistoryWindow.menu(row, count)
  if row.seen or row.collected or (row.test and not row.trial) then return nil end
  local entries = {}
  local function add(entry) entries[#entries + 1] = entry end
  if not row.removed then
    if row.practice then add({ id = "log", text = "Log this practice" }) end
    add({ id = "winner", text = "Change winner" })
    add({ heading = true, text = "Decided by" })
    for _, pair in ipairs(HistoryWindow.DECISIONS) do
      add({ id = "decision", value = pair[1], text = pair[2], checked = row.decision == pair[1] })
    end
    if not row.practice then add({ id = "takeback", text = "Take back" }) end
  end
  if row.practice or row.trial then
    add({ id = "delete", text = "Delete" })
    if (count or 0) > 1 then
      add({ id = "deleteAll", text = "Delete this " .. (row.trial and "test" or "practice") .. " (" .. string.format("%.0f", count) .. ")" })
    end
  end
  return #entries > 0 and entries or nil
end

-- The menu of an entry of the list on the left ({ night = n } or { raid = r }, as HistoryWindow.entries makes them), or nil (All
-- raids, a night or raid of receipts only: `receiptsOnly`, or a TEST night or raid of the sync test): Rename for a raid or a night of
-- one raid (its raid; not a test's), then Delete this session.
function HistoryWindow.groupMenu(entry, receiptsOnly)
  local group = entry and (entry.raid or entry.night)
  if not group or receiptsOnly or (group.test and not group.trial) then return nil end
  local entries = {}
  if not group.trial and HistoryWindow.renamed(entry) then entries[#entries + 1] = { id = "rename", text = "Rename" } end
  entries[#entries + 1] = { id = "deleteGroup", text = "Delete this session" }
  return entries
end

-- The raid a Rename of the entry names: the raid, or the one raid of a night; nil for a night of more raids.
function HistoryWindow.renamed(entry)
  if entry.raid then return entry.raid end
  local raids = entry.night and entry.night.raids or {}
  if #raids == 1 then return raids[1] end
  return nil
end

-- The lines of an award's tooltip under the item: { label, value } pairs, then the note (nil when there is none).
function HistoryWindow.details(row)
  local lines = {}
  local function add(label, value)
    if value and value ~= "" then lines[#lines + 1] = { label, value } end
  end
  add("Winner", row.to)
  add("When", row.when)
  add("Raid", row.raid and row.raid.label or row.placeText)
  add("Boss", row.encounter)
  add("Decided by", row.how)
  add("Roll", row.roll and string.format("%.0f", row.roll) or nil)
  add("Loot master", row.master)
  add("State", HistoryWindow.stateText(row))
  return lines, row.note
end

-- Who voted for whom on an award, one line per raider voted for, the most votes first: "Mirelle Dunmore (2): Bram Tollet, Ness
-- Coyle". Empty when the session had no votes on it. The votes stay in the game (the export leaves them out).
function HistoryWindow.votesLines(row)
  local lines = {}
  for _, vote in ipairs(row.votes or {}) do
    local by = vote.by or {}
    lines[#lines + 1] = tostring(vote.to) .. " (" .. #by .. "): " .. table.concat(by, ", ")
  end
  return lines
end

-- Does the game know the item? An item it doesn't know (the demo's invented ones, an id the game never had) gets the award's own
-- title instead of the game's item tooltip, which would be empty.
function HistoryWindow.knownItem(itemId)
  if type(itemId) ~= "number" then return false end
  local instant = C_Item and C_Item.GetItemInfoInstant -- the probe saw it answer on this client
  if not instant then return true end -- no way to ask: try the item's link
  return instant(itemId) ~= nil
end

-- The tooltip of one award: the game's tooltip of the item when it knows the item (else the item's name), then the award.
function HistoryWindow.showTooltip(tip, owner, row, colors)
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  if HistoryWindow.knownItem(row.itemId) then
    tip:SetHyperlink("item:" .. string.format("%.0f", row.itemId))
    tip:AddLine(" ")
  else
    local gold = colors.gold
    tip:SetText(row.item, gold[1], gold[2], gold[3])
  end
  local lines, note = HistoryWindow.details(row)
  local label, value = colors.muted, colors.text
  for _, pair in ipairs(lines) do
    local right = value
    if pair[1] == "State" then right = HistoryWindow.stateColor(row, colors) end
    tip:AddDoubleLine(pair[1], pair[2], label[1], label[2], label[3], right[1], right[2], right[3])
  end
  if note then tip:AddLine(note, value[1], value[2], value[3], true) end
  local votes = HistoryWindow.votesLines(row)
  if #votes > 0 then
    tip:AddLine("Votes", label[1], label[2], label[3])
    for _, line in ipairs(votes) do tip:AddLine(line, value[1], value[2], value[3], true) end
  end
  tip:Show()
end

-- The second line of a raid under its night, or of a night: "8:05 PM to 10:40 PM", "8:05 PM" for a single time, "" with no time.
function HistoryWindow.raidSpan(raid)
  if not raid.time then return "" end
  if raid.lastTime and raid.lastTime ~= raid.time then return raid.time .. " to " .. raid.lastTime end
  return raid.time
end

-- The second line of a night in the list: its raid ("Molten Core, 8:05 PM"), or, as its raids are listed under it, how many and
-- when ("2 raids, 8:05 PM to 11:40 PM").
function HistoryWindow.nightLine(night)
  local raids = night.raids or {}
  if #raids == 1 then return HistoryWindow.raidLine(raids[1]) end
  local span = HistoryWindow.raidSpan(night)
  return string.format("%.0f", #raids) .. " raids" .. (span ~= "" and (", " .. span) or "")
end

-- The list on the left: All raids, then every night with an award in `counts` (or picked) and, under a night of more than one
-- raid, those of its raids with an award in `counts` (or picked); then the same of the TEST nights (history.tests) with an award in
-- `testCounts`. Each entry is { all = true }, { night = n } or { raid = r }, with its count. `counts` is History.raidCounts of the
-- awards that pass the filters, `total` their number; `testCounts` the same of the test awards (nil: none listed unless picked).
function HistoryWindow.entries(history, counts, total, selected, testCounts)
  local list = { { all = true, count = total } }
  local function add(nights, found)
    for _, night in ipairs(nights or {}) do
      local n = found[night] or 0
      local picked = selected ~= nil and (selected == night or selected.night == night)
      if n > 0 or picked then
        list[#list + 1] = { night = night, count = n }
        if #night.raids > 1 then
          for _, raid in ipairs(night.raids) do
            local count = found[raid] or 0
            if count > 0 or raid == selected then list[#list + 1] = { raid = raid, count = count } end
          end
        end
      end
    end
  end
  add(history.nights, counts)
  add(history.tests and history.tests.nights, testCounts or {})
  return list
end

-- Does `entry` (a night or a raid of `history`) hold an award this account made as loot master and logged, or a receipt, not only
-- awards it saw or practice awards? Export copies only those.
function HistoryWindow.hasOwn(history, entry)
  local from = entry.test and (history.tests or {}) or history
  if entry.test and not entry.trial then return false end
  for _, row in ipairs(from.rows or {}) do
    if (row.night == entry or row.raid == entry) and not row.seen and not row.practice then return true end
  end
  return false
end

-- Does every word start a word of `text`? (The dropdown's find box: "jor" finds Jorren Ashvale, "ash" too.)
function HistoryWindow.startsWords(text, words)
  local hay = " " .. table.concat(ns.History.words(text), " ")
  for _, word in ipairs(words) do
    if not string.find(hay, " " .. word, 1, true) then return false end
  end
  return true
end

function HistoryWindow.new(kit, callbacks, options)
  callbacks, options = callbacks or {}, options or {}
  local m, colors = kit.m, kit.colors
  local History = ns.History
  local self = {}

  local function call(name, ...)
    local callback = callbacks[name]
    if callback then return callback(...) end
  end

  -- the numbers everything else is placed by
  local scale = m.name == "roomy" and 1.2 or 1
  local pad, gap, header = m.pad, m.gap, m.header
  local width = math.floor(920 * scale)
  local inner = width - 10 - pad * 2
  local leftWidth = math.floor(230 * scale)
  local rightX = pad + leftWidth + gap * 2
  local rightWidth = inner - leftWidth - gap * 2
  local rowHeight = m.row
  local listHeight = rowHeight * VISIBLE
  local searchTop = pad
  local headsTop = searchTop + math.max(m.input, m.button) + gap * 2
  local listTop = headsTop + header
  local statusTop = listTop + listHeight + gap
  local statusHeight = math.max(header, m.button)
  local height = statusTop + statusHeight + pad + 28
  local rowWidth = rightWidth - m.bar - 2
  local leftRowWidth = leftWidth - m.bar - 2
  local whenWidth, whoWidth, raidWidth, stateWidth = math.floor(104 * scale), math.floor(110 * scale), math.floor(120 * scale), math.floor(66 * scale)
  local rollWidth = math.floor(32 * scale)
  local itemWidth = rowWidth - whenWidth - whoWidth - rollWidth - raidWidth - stateWidth - gap * 7
  local countWidth = 44
  local indent = gap * 3 -- a raid under its night
  local dayWidth = leftRowWidth - countWidth - gap * 3
  local placeWidth = leftRowWidth - gap * 2
  local searchWidth, raiderWidth, datesWidth = math.floor(190 * scale), math.floor(170 * scale), math.floor(150 * scale)
  local exportWidth = math.floor(110 * scale)

  local window = kit.window({ name = NAME, title = "Loot history", width = width, height = height, dock = options.dock })
  local body = window.body

  -- the lists' frames, as the Loot session's (the loot owner, 2026-11-17): the award list's takes in its heads
  local leftWell = kit.well(body, pad, listTop, leftWidth, listHeight)
  local rightWell = kit.well(body, rightX, headsTop - 4, rightWidth, listTop + listHeight - headsTop + 4)

  -- the heads
  local raidsHead = kit.label(body, "NIGHTS AND RAIDS", { font = "gold", width = leftWidth })
  raidsHead:SetPoint("TOPLEFT", pad, -headsTop)
  local heads = {}
  local x = rightX + gap
  for _, column in ipairs({ { "WHEN", whenWidth }, { "ITEM", itemWidth }, { "WINNER", whoWidth }, { "ROLL", rollWidth }, { "RAID", raidWidth },
    { "STATE", stateWidth } }) do
    local head = kit.label(body, column[1], { color = colors.muted, width = column[2] })
    head:SetPoint("TOPLEFT", x, -headsTop)
    heads[#heads + 1] = head
    x = x + column[2] + gap
  end

  local status = kit.label(body, "", { width = inner - exportWidth - gap * 2 })
  status:SetPoint("TOPLEFT", pad, -statusTop - math.floor((statusHeight - header) / 2))
  local exportButton = kit.button(body, "Export", { width = exportWidth })
  exportButton:SetPoint("TOPRIGHT", -pad, -statusTop)

  -- A list that draws only the lines on screen: `lines` frames, filled by paint(frame, index) with index nil for a line past the end.
  -- The mouse wheel moves it three lines at a time; a thin bar shows where it is.
  local function pagedList(parent, listWidth, lineHeight, lines, make, paint)
    local list = { offset = 0, total = 0, lines = {} }
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(listWidth, lineHeight * lines)
    frame:EnableMouseWheel(true)
    local track = frame:CreateTexture(nil, "BORDER")
    track:SetPoint("TOPRIGHT", 0, 0)
    track:SetPoint("BOTTOMRIGHT", 0, 0)
    track:SetWidth(m.bar)
    track:SetColorTexture(colors.track[1], colors.track[2], colors.track[3], 1)
    local thumb = frame:CreateTexture(nil, "ARTWORK")
    thumb:SetWidth(m.bar)
    thumb:SetColorTexture(colors.thumb[1], colors.thumb[2], colors.thumb[3], 1)
    for index = 1, lines do list.lines[index] = make(frame, index) end
    list.frame = frame

    local function range() return math.max(0, list.total - lines) end

    function list.paint()
      list.offset = math.min(math.max(list.offset, 0), range())
      for index = 1, lines do
        local at = list.offset + index
        paint(list.lines[index], at <= list.total and at or nil)
      end
      local scrolls = range() > 0
      track:SetShown(scrolls)
      thumb:SetShown(scrolls)
      if scrolls then
        local view = lineHeight * lines
        local size = math.max(12, view * lines / list.total)
        thumb:SetHeight(size)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", 0, -(view - size) * list.offset / range())
      end
    end

    function list.set(total, keepPlace)
      list.total = total
      if not keepPlace then list.offset = 0 end
      list.paint()
    end

    frame:SetScript("OnMouseWheel", kit.safe(function(_, delta)
      list.offset = list.offset - delta * 3
      list.paint()
    end))
    return list
  end

  local shownRows, shownRaids = {}, {} -- what the lists show now
  local current = { history = { rows = {}, raids = {}, nights = {} }, year = 0, limit = 0, exporter = true }
  local selected -- the night or the raid picked, or nil for all of them
  local raider, period -- the filters picked: a winner as the rows write it, a choice of History.periods; nil for all
  local paintAll
  local markedId -- the award right-clicked, marked until its menu, its name list or the engine's question closes
  local repaintAwards -- (below: the award list again, as it is scrolled)
  local function unmark()
    if markedId == nil then return end
    markedId = nil
    if repaintAwards then repaintAwards() end
  end
  -- (the engine's question about award `id` closed: its mark goes, never another award's marked since)
  local function unmarkFor(id)
    return function()
      if markedId == id then unmark() end
    end
  end

  -- The popups: the dropdowns' lists, the name list of Change winner and the menu of an award. One is open at a time; picking,
  -- the dropdown's button again, Clear, a click elsewhere in the window (the menu and the name list), and opening the window close
  -- it. Each has close().
  local dropdowns = {}
  -- (under the menu and the name list: a click on the window elsewhere closes them)
  local catcher = CreateFrame("Button", nil, window.frame)
  catcher:SetFrameStrata("DIALOG")
  catcher:SetAllPoints(window.frame)
  catcher:Hide()
  local function closeDropdowns()
    for _, each in ipairs(dropdowns) do each.close() end
  end
  catcher:SetScript("OnClick", kit.safe(function()
    closeDropdowns()
    unmark()
  end))

  -- A popup with a list to pick from, with a find box when `spec.find`; `spec.caught`: a click elsewhere in the window closes it.
  -- spec = { popupWidth, find, caught, choices(typed) -> { { text, count, value, current, always } }, pick(choice) }
  local function popupList(spec)
    local pl = {}
    local popupWidth = spec.popupWidth
    local listWidth = popupWidth - gap * 2
    local lineWidth = listWidth - m.bar - 2
    local textWidth = lineWidth - countWidth - gap * 3
    local findHeight = spec.find and (m.input + gap * 2) or 0
    local popup = CreateFrame("Frame", nil, window.frame)
    popup:SetFrameStrata("FULLSCREEN_DIALOG")
    popup:SetSize(popupWidth, findHeight + CHOICES * rowHeight + gap * 2)
    popup:EnableMouse(true) -- a click on it never reaches the window under it
    kit.fill(popup, colors.thumb)
    local inside = popup:CreateTexture(nil, "BORDER")
    inside:SetPoint("TOPLEFT", 1, -1)
    inside:SetPoint("BOTTOMRIGHT", -1, 1)
    inside:SetColorTexture(colors.window[1], colors.window[2], colors.window[3], 1)

    local find
    if spec.find then
      local findLabel = kit.label(popup, "Find", { width = 30, color = colors.muted })
      findLabel:SetPoint("TOPLEFT", gap * 2, -gap - 2)
      find = kit.input(popup, { width = popupWidth - 30 - gap * 7, maxLetters = 40 })
      find:SetPoint("TOPLEFT", gap * 3 + 30, -gap)
    end

    local shown = {}
    local list = pagedList(popup, listWidth, rowHeight, CHOICES, function(parent, index)
      local line = {}
      local frame = CreateFrame("Button", nil, parent)
      frame:SetSize(lineWidth, rowHeight)
      frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
      kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
      line.selected = frame:CreateTexture(nil, "ARTWORK")
      line.selected:SetAllPoints()
      line.selected:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
      line.text = kit.label(frame, "", { width = textWidth })
      line.text:SetPoint("LEFT", gap, 0)
      line.count = kit.label(frame, "", { width = countWidth, justify = "RIGHT", color = colors.muted })
      line.count:SetPoint("RIGHT", -gap, 0)
      frame:SetScript("OnClick", kit.safe(function()
        local choice = line.choice
        if not choice then return end
        pl.close()
        spec.pick(choice)
      end))
      line.frame = frame
      return line
    end, function(line, index)
      local choice = index and shown[index]
      line.choice = choice
      line.frame:SetShown(choice ~= nil)
      if not choice then return end
      line.text:SetText(kit.fit(choice.text, textWidth))
      line.count:SetText(choice.count and number(choice.count) or "")
      line.selected:SetShown(choice.current == true)
    end)
    list.frame:SetPoint("TOPLEFT", gap, -(gap + findHeight))

    local function refresh()
      local typed = find and find:GetText() or ""
      local words = History.words(typed)
      shown = {}
      for _, choice in ipairs(spec.choices(typed)) do
        if choice.always or HistoryWindow.startsWords(choice.text, words) then shown[#shown + 1] = choice end
      end
      -- as tall as its choices, up to CHOICES lines (then it scrolls)
      local lines = math.max(1, math.min(CHOICES, #shown))
      list.frame:SetHeight(lines * rowHeight)
      popup:SetHeight(findHeight + lines * rowHeight + gap * 2)
      list.set(#shown)
    end

    function pl.close()
      popup:Hide()
      if spec.caught then catcher:Hide() end
    end
    function pl.open()
      for _, other in ipairs(dropdowns) do
        if other ~= pl then other.close() end
      end
      if find then find:SetText("") end
      refresh()
      if spec.caught then catcher:Show() end
      popup:Show()
      if find then find:SetFocus() end
    end
    function pl.isOpen() return popup:IsShown() end
    if find then find:SetScript("OnTextChanged", kit.safe(function() refresh() end)) end
    popup:Hide()
    pl.popup, pl.find, pl.list = popup, find, list
    dropdowns[#dropdowns + 1] = pl
    return pl
  end

  -- A dropdown: a button that says what is picked and, under it, a popupList.
  -- spec = { title, width, popupWidth, find, choices() -> { { text, count, value, current, always } }, pick(choice) }
  local function dropdown(spec)
    local dd = popupList(spec)
    local button = kit.button(body, spec.title, { width = spec.width })
    dd.popup:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -2)
    function dd.say(text) button:SetText(kit.fit(spec.title .. ": " .. text, spec.width - 14)) end
    button:SetScript("OnClick", kit.safe(function()
      if dd.popup:IsShown() then dd.close() else dd.open() end
    end))
    dd.button = button
    return dd
  end

  -- top: the search and the filters
  local searchLabel = kit.label(body, "Search", { width = 46 })
  searchLabel:SetPoint("TOPLEFT", pad, -searchTop - 1)
  local searchBox = kit.input(body, { width = searchWidth, maxLetters = 60 })
  searchBox:SetPoint("TOPLEFT", pad + 46 + gap * 2, -searchTop)
  local raiderDrop = dropdown({
    title = "Raider", width = raiderWidth, popupWidth = math.floor(240 * scale), find = true,
    choices = function()
      local list = { { text = "All raiders", count = #current.history.rows, always = true, current = raider == nil } }
      for _, winner in ipairs(History.winners(current.history)) do
        list[#list + 1] = { text = winner.name, value = winner.name, count = winner.count, current = winner.name == raider }
      end
      return list
    end,
    pick = function(choice)
      raider = choice.value
      paintAll()
    end,
  })
  raiderDrop.button:SetPoint("TOPLEFT", searchBox, "TOPRIGHT", gap * 3, 1)
  local datesDrop = dropdown({
    title = "Dates", width = datesWidth, popupWidth = math.floor(180 * scale),
    choices = function()
      local list, now = {}, period and period.label or "Any date"
      for _, choice in ipairs(History.periods(current.history)) do
        list[#list + 1] = { text = choice.label, value = (choice.days or choice.year) and choice or nil, current = choice.label == now }
      end
      return list
    end,
    pick = function(choice)
      period = choice.value
      paintAll()
    end,
  })
  datesDrop.button:SetPoint("TOPLEFT", raiderDrop.button, "TOPRIGHT", gap * 2, 0)
  local clearButton = kit.button(body, "Clear", { width = 56 })
  clearButton:SetPoint("TOPLEFT", datesDrop.button, "TOPRIGHT", gap * 2, 0)
  local count = kit.label(body, "", { width = 180, justify = "RIGHT", color = colors.muted })
  count:SetPoint("TOPRIGHT", -pad, -searchTop - 1)

  local function setColor(label, color) label:SetTextColor(color[1], color[2], color[3]) end

  -- Change winner: the names the engine offers (and Disenchant and Guild bank), with a find box; a name typed that is not listed is
  -- offered first, for a player the addon has never seen.
  local pickerRow, pickerNames
  local picker = popupList({
    popupWidth = math.floor(240 * scale), find = true, caught = true,
    choices = function(typed)
      local list = {}
      local wanted = string.match(typed or "", "^%s*(.-)%s*$")
      local listed = false
      for _, name in ipairs(pickerNames or {}) do
        if string.lower(name) == string.lower(wanted) then listed = true end
      end
      if string.len(wanted) >= 2 and not listed then list[1] = { text = wanted, value = wanted, always = true } end
      for _, name in ipairs(pickerNames or {}) do
        list[#list + 1] = { text = name, value = name, current = pickerRow ~= nil and name == pickerRow.to }
      end
      return list
    end,
    pick = function(choice)
      if pickerRow then call("edit", "winner", pickerRow, choice.value, unmarkFor(pickerRow.id)) end
      unmark()
    end,
  })

  -- The menu of an award (HistoryWindow.menu), at the line right-clicked: a line each, a heading muted, the choices under it set in,
  -- the current one marked.
  local MENU_LINES = 10
  local menuWidth = math.floor(200 * scale)
  local menu = { lines = {} }
  local menuFrame = CreateFrame("Frame", nil, window.frame)
  menuFrame:SetFrameStrata("FULLSCREEN_DIALOG")
  menuFrame:EnableMouse(true)
  kit.fill(menuFrame, colors.thumb)
  local menuInside = menuFrame:CreateTexture(nil, "BORDER")
  menuInside:SetPoint("TOPLEFT", 1, -1)
  menuInside:SetPoint("BOTTOMRIGHT", -1, 1)
  menuInside:SetColorTexture(colors.window[1], colors.window[2], colors.window[3], 1)
  for index = 1, MENU_LINES do
    local line = {}
    local frame = CreateFrame("Button", nil, menuFrame)
    frame:SetSize(menuWidth - gap * 2, rowHeight)
    frame:SetPoint("TOPLEFT", gap, -(gap + (index - 1) * rowHeight))
    line.selected = frame:CreateTexture(nil, "ARTWORK")
    line.selected:SetAllPoints()
    line.selected:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
    line.text = kit.label(frame, "", { width = menuWidth - gap * 6 })
    frame:SetScript("OnClick", kit.safe(function()
      local entry = line.entry
      if entry and not entry.heading then menu.pick(entry) end
    end))
    line.frame = frame
    menu.lines[index] = line
  end
  menuFrame:Hide()

  function menu.close()
    menuFrame:Hide()
    catcher:Hide()
  end
  function menu.isOpen() return menuFrame:IsShown() end

  -- Show `entries` at `anchor` (the line right-clicked): under it, or above it when `above` (so it stays on the window), `inset` in.
  local function showMenu(entries, anchor, above, inset)
    menu.entries = entries
    for i, line in ipairs(menu.lines) do
      local entry = entries[i]
      line.entry = entry
      line.frame:SetShown(entry ~= nil)
      if entry then
        line.text:ClearAllPoints()
        line.text:SetPoint("LEFT", entry.value and gap * 4 or gap, 0)
        line.text:SetText(kit.fit(entry.text, menuWidth - gap * 6))
        setColor(line.text, entry.heading and colors.muted or colors.text)
        line.selected:SetShown(entry.checked == true)
      end
    end
    menuFrame:SetSize(menuWidth, math.min(#entries, MENU_LINES) * rowHeight + gap * 2)
    menuFrame:ClearAllPoints()
    if above then
      menuFrame:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", inset, 0)
    else
      menuFrame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", inset, 0)
    end
    catcher:Show()
    menuFrame:Show()
  end

  -- The history a row, a night or a raid is in: the real one, or the TEST nights' (history.tests).
  local function listsOf(entry) return entry.test and (current.history.tests or {}) or current.history end

  -- Open the menu of `row` at `anchor` (the line right-clicked, the `index`th on screen), and mark the row. Nothing for an award
  -- with no menu.
  function menu.open(row, anchor, index)
    closeDropdowns()
    unmark()
    local inPractice = 0
    if row.practice or row.trial then
      for _, other in ipairs(listsOf(row).rows or {}) do
        if (other.practice or other.trial) and other.session == row.session then inPractice = inPractice + 1 end
      end
    end
    local entries = HistoryWindow.menu(row, inPractice)
    if not entries then return end
    menu.group, menu.row, menu.anchor, menu.index = nil, row, anchor, index
    markedId = row.id
    if repaintAwards then repaintAwards() end
    -- (under the line, or above it in the lower half of the list)
    showMenu(entries, anchor, index > VISIBLE / 2, whenWidth + gap)
  end

  -- Open the menu of a night or a raid of the list on the left (`entry`, the `index`th line on screen).
  function menu.openGroup(entry, anchor, index)
    closeDropdowns()
    unmark()
    local group, receiptsOnly = entry.raid or entry.night, true
    for _, row in ipairs(listsOf(group).rows or {}) do
      if (row.raid == group or row.night == group) and not row.collected then receiptsOnly = false end
    end
    local entries = HistoryWindow.groupMenu(entry, receiptsOnly)
    if not entries then return end
    menu.group, menu.row, menu.anchor, menu.index = entry, nil, anchor, index
    showMenu(entries, anchor, index > VISIBLE / 4, gap * 4)
  end

  -- The night or the raid `group` is in the history on screen now (the history may have been built again since the menu opened: a new
  -- award, a raider's, a repaint), found by its key, or a raid renamed by the award it begins with; nil when it is gone.
  local function groupNow(group)
    local from = listsOf(group)
    local list = (group.kind == "night" and from.nights or from.raids) or {}
    for _, each in ipairs(list) do
      if each.key == group.key then return each end
    end
    for _, each in ipairs(list) do
      if group.first and each.first == group.first and each.day == group.day then return each end
    end
  end

  -- What a choice of the menu of a night or a raid hands the engine: its awards (every one listed, the filters aside) and its name.
  local function groupPick(entry)
    local group = groupNow(entry.raid or entry.night)
    if not group then return nil end
    entry = group.kind == "raid" and { raid = group } or { night = group }
    local ids, others = {}, 0
    for _, row in ipairs(listsOf(group).rows or {}) do
      if row.raid == group or row.night == group then
        if row.collected then others = others + 1 else ids[#ids + 1] = row.id end
      end
    end
    local raid = HistoryWindow.renamed(entry)
    return { kind = group.kind, key = group.key, name = raid and raid.placeText or group.label, ids = ids, count = #ids, others = others,
      test = group.trial }
  end

  function menu.pick(entry)
    local row, anchor, index, group = menu.row, menu.anchor, menu.index, menu.group
    menu.close()
    if group then
      local pick = groupPick(group)
      if pick then call("group", entry.id, pick, function() end) end
      return
    end
    if entry.id == "winner" then
      pickerRow, pickerNames = row, call("names") or {}
      picker.popup:ClearAllPoints()
      if index > VISIBLE / 2 then
        picker.popup:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", whenWidth + gap, 0)
      else
        picker.popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", whenWidth + gap, 0)
      end
      picker.open()
      return
    end
    if entry.id == "decision" then
      call("edit", entry.id, row, entry.value, unmarkFor(row.id))
      unmark()
      return
    end
    -- (the engine asks first: the mark stays until its question closes)
    call("edit", entry.id, row, entry.value, unmarkFor(row.id))
  end
  dropdowns[#dropdowns + 1] = menu

  -- the list on the left: "All raids", then each night (and the raids of a night of more than one) on two lines
  local raidLines = math.floor(VISIBLE / 2)
  local raidList
  raidList = pagedList(body, leftWidth, rowHeight * 2, raidLines, function(parent, index)
    local line = {}
    local frame = CreateFrame("Button", nil, parent)
    frame:SetSize(leftRowWidth, rowHeight * 2)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight * 2)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    line.selected = frame:CreateTexture(nil, "ARTWORK")
    line.selected:SetAllPoints()
    line.selected:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
    line.day = kit.label(frame, "", { font = "gold", width = dayWidth })
    line.day:SetPoint("TOPLEFT", gap, -1)
    line.count = kit.label(frame, "", { width = countWidth, justify = "RIGHT", color = colors.muted })
    line.count:SetPoint("TOPRIGHT", -gap, -1)
    line.place = kit.label(frame, "", { width = placeWidth })
    line.place:SetPoint("TOPLEFT", gap, -rowHeight + 1)
    -- a click picks it; a right click (the loot master's) picks it and opens its menu
    frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    frame:SetScript("OnClick", kit.safe(function(self_, button)
      local entry = line.entry
      if not entry then return end
      for _, each in ipairs(dropdowns) do each.close() end
      unmark()
      selected = entry.night or entry.raid -- nil for All raids
      paintAll(false, true)
      if button == "RightButton" and current.exporter and not entry.all then
        -- (the list was painted again: the entry may be on another line now)
        local anchor, at = self_, index
        for i, other in ipairs(raidList.lines) do
          local shownEntry = other.entry
          if shownEntry and not shownEntry.all and (shownEntry.night or shownEntry.raid) == (entry.night or entry.raid) then
            anchor, at = other.frame, i
          end
        end
        menu.openGroup(entry, anchor, at)
      end
    end))
    line.frame = frame
    return line
  end, function(line, index)
    local entry = index and shownRaids[index]
    line.entry = entry
    line.frame:SetShown(entry ~= nil)
    if not entry then return end
    local shift = entry.raid and indent or 0
    line.day:ClearAllPoints()
    line.day:SetPoint("TOPLEFT", gap + shift, -1)
    line.day:SetWidth(dayWidth - shift)
    line.place:ClearAllPoints()
    line.place:SetPoint("TOPLEFT", gap + shift, -rowHeight + 1)
    line.place:SetWidth(placeWidth - shift)
    if entry.all then
      line.selected:SetShown(selected == nil)
      line.day:SetText("All raids")
      line.place:SetText(kit.fit(awards(entry.count), placeWidth))
      line.count:SetText("")
      setColor(line.day, colors.gold)
      setColor(line.place, colors.text)
    elseif entry.night then
      line.selected:SetShown(entry.night == selected)
      line.day:SetText(kit.fit(entry.night.day, dayWidth))
      line.place:SetText(kit.fit(HistoryWindow.nightLine(entry.night), placeWidth))
      line.count:SetText(number(entry.count))
      setColor(line.day, entry.night.test and colors.warn or colors.gold)
      setColor(line.place, colors.text)
    else
      line.selected:SetShown(entry.raid == selected)
      line.day:SetText(kit.fit(entry.raid.placeText, dayWidth - shift))
      line.place:SetText(kit.fit(HistoryWindow.raidSpan(entry.raid), placeWidth - shift))
      line.count:SetText(number(entry.count))
      setColor(line.day, colors.text)
      setColor(line.place, colors.muted)
    end
  end)
  raidList.frame:SetPoint("TOPLEFT", pad, -listTop)

  -- the award list (right)
  local awardList = pagedList(body, rightWidth, rowHeight, VISIBLE, function(parent, index)
    local line = {}
    local frame = CreateFrame("Button", nil, parent)
    frame:SetSize(rowWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    line.marked = frame:CreateTexture(nil, "ARTWORK")
    line.marked:SetAllPoints()
    line.marked:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
    line.marked:Hide()
    local left = gap
    local function cell(cellWidth, options_)
      local label = kit.label(frame, "", options_ or { width = cellWidth })
      label:SetPoint("LEFT", left, 0)
      left = left + cellWidth + gap
      return label
    end
    line.when = cell(whenWidth)
    line.item = cell(itemWidth, { width = itemWidth, font = "gold" })
    line.who = cell(whoWidth)
    line.roll = cell(rollWidth)
    line.raid = cell(raidWidth)
    line.state = cell(stateWidth)
    frame:SetScript("OnEnter", kit.safe(function(self_)
      if line.row then HistoryWindow.showTooltip(GameTooltip, self_, line.row, colors) end
    end))
    frame:SetScript("OnLeave", kit.safe(function() GameTooltip:Hide() end))
    -- a right click opens the award's menu, for the loot master
    frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    frame:SetScript("OnClick", kit.safe(function(self_, button)
      if button == "RightButton" and line.row and current.exporter then
        if GameTooltip then GameTooltip:Hide() end
        menu.open(line.row, self_, index)
      else
        closeDropdowns()
        unmark()
      end
    end))
    line.frame = frame
    return line
  end, function(line, index)
    local row = index and shownRows[index]
    line.row = row
    line.frame:SetShown(row ~= nil)
    if not row then return end
    line.marked:SetShown(markedId ~= nil and row.id == markedId)
    line.when:SetText(kit.fit(History.shortWhen(row, current.year), whenWidth))
    line.item:SetText(kit.fit(row.item, itemWidth))
    line.who:SetText(kit.fit(row.to, whoWidth))
    line.roll:SetText(row.roll and string.format("%.0f", row.roll) or "")
    line.raid:SetText(kit.fit(row.placeText, raidWidth))
    line.state:SetText(row.state)
    local text = row.removed and colors.muted or colors.text
    setColor(line.when, text)
    setColor(line.who, text)
    setColor(line.roll, text)
    setColor(line.raid, text)
    setColor(line.item, row.removed and colors.muted or colors.gold)
    setColor(line.state, HistoryWindow.stateColor(row, colors))
  end)
  awardList.frame:SetPoint("TOPLEFT", rightX, -listTop)
  repaintAwards = function() awardList.paint() end

  local emptyLine = kit.label(body, "", { width = rightWidth - gap * 2, color = colors.muted })
  emptyLine:SetPoint("TOPLEFT", rightX + gap, -listTop - 2)

  -- Filter, list the nights and raids that have a match, and paint both lists. `keepPlace`: a repaint, not a new filter (both
  -- lists stay where they were scrolled to); `keepLeft`: a night or raid was picked (the list on the left stays where it was).
  paintAll = function(keepPlace, keepLeft)
    local history = current.history
    local tests = history.tests or { rows = {}, raids = {}, nights = {} }
    local filter = { text = searchBox:GetText() or "", to = raider, period = period, today = current.today }
    local all = History.filter(history, filter)
    -- (the TEST nights: the search applies, the Raider and Dates dropdowns are the real history's, so none is listed, or stays
    -- picked, with them)
    local testAll = {}
    if raider == nil and period == nil then
      testAll = History.filter(tests, { text = filter.text })
    elseif selected and selected.test then
      selected = nil
    end
    local testPicked = selected ~= nil and selected.test == true
    if selected then
      filter.raid = selected.kind == "raid" and selected or nil
      filter.night = selected.kind == "night" and selected or nil
      if testPicked then
        shownRows = History.filter(tests, { text = filter.text, raid = filter.raid, night = filter.night })
      else
        shownRows = History.filter(history, filter)
      end
    else
      shownRows = all
    end
    shownRaids = HistoryWindow.entries(history, History.raidCounts(all), #all, selected, History.raidCounts(testAll))
    raidList.set(#shownRaids, keepPlace or keepLeft)
    awardList.set(#shownRows, keepPlace)
    count:SetText(testPicked and HistoryWindow.testCountText(#shownRows) or HistoryWindow.countText(#shownRows, #history.rows))
    raiderDrop.say(raider or "All")
    datesDrop.say(period and period.label or "Any")
    if selected then
      exportButton:SetText(selected.kind == "night" and "Export night" or "Export raid")
      if HistoryWindow.hasOwn(history, selected) then exportButton:Enable() else exportButton:Disable() end
    else
      exportButton:SetText("Export")
      exportButton:Disable()
    end
    if testPicked then
      emptyLine:SetText(#shownRows == 0 and NOTHING or "")
    elseif #history.rows == 0 then
      emptyLine:SetText(#testAll > 0 and EMPTY_TESTS or EMPTY)
    elseif #shownRows == 0 then
      emptyLine:SetText(NOTHING)
    else
      emptyLine:SetText("")
    end
  end

  searchBox:SetScript("OnTextChanged", kit.safe(function() paintAll() end))
  clearButton:SetScript("OnClick", kit.safe(function()
    selected, raider, period = nil, nil, nil
    closeDropdowns()
    unmark()
    searchBox:SetText("")
    searchBox:ClearFocus()
    paintAll()
  end))
  exportButton:SetScript("OnClick", kit.safe(function()
    if not selected or not current.exporter then return end
    closeDropdowns()
    call("export", { kind = selected.kind, key = selected.key, label = selected.label, test = selected.trial })
  end))

  -- Show this history. The search text and the filters stay, and so does the night or raid picked when the new history still has it.
  function self.update(vm)
    vm = vm or {}
    current = {
      history = vm.history or { rows = {}, raids = {}, nights = {} }, year = vm.year or 0, limit = vm.limit or 0, today = vm.today,
      exporter = vm.exporter ~= false,
    }
    exportButton:SetShown(current.exporter)
    if selected then
      local kind, key, first, day = selected.kind, selected.key, selected.first, selected.day
      local from = selected.test and (current.history.tests or {}) or current.history
      selected = nil
      local list = (kind == "night" and from.nights or from.raids) or {}
      for _, entry in ipairs(list) do
        if entry.key == key then selected = entry end
      end
      -- (a raid renamed has a new key: the raid that begins with the same award is the one)
      if not selected and kind == "raid" and first then
        for _, entry in ipairs(list) do
          if entry.first == first and entry.day == day then selected = entry end
        end
      end
    end
    status:SetText(HistoryWindow.status(current))
    paintAll(true)
  end

  -- Open with this history: a search given in the view-model replaces the one in the box, and the night or raid picked is forgotten.
  function self.open(vm)
    vm = vm or {}
    selected = nil
    closeDropdowns()
    markedId = nil
    if vm.search ~= nil then searchBox:SetText(vm.search) end
    self.update(vm)
    raidList.set(#shownRaids)
    awardList.set(#shownRows)
    window.show()
  end

  -- What the lists show (for the tests and the pictures): the rows, the entries on the left, the night or raid picked, and the
  -- filters (the raider's name, the period).
  function self.shown() return shownRows, shownRaids, selected, raider, period end
  -- The award marked now (its id), or nil.
  function self.marked() return markedId end

  function self.show() window.show() end
  function self.hide() window.hide() end
  function self.toggle() window.toggle() end
  function self.isShown() return window.isShown() end
  self.window = window
  self.parts = {
    searchLabel = searchLabel, searchBox = searchBox, clearButton = clearButton, count = count, raidsHead = raidsHead, heads = heads,
    status = status, raidList = raidList, awardList = awardList, emptyLine = emptyLine, exportButton = exportButton,
    raiderButton = raiderDrop.button, raiderPopup = raiderDrop.popup, raiderFind = raiderDrop.find, raiderList = raiderDrop.list,
    datesButton = datesDrop.button, datesPopup = datesDrop.popup, datesList = datesDrop.list,
    menu = menuFrame, menuLines = menu.lines, picker = picker.popup, pickerFind = picker.find, pickerList = picker.list,
    catcher = catcher, leftWell = leftWell, rightWell = rightWell,
  }

  self.update({})
  window.hide()
  return self
end
