-- Intrepid Manager: one popup list for many cells (the Assignments tab: who does a job, a class, a spec, a boss's menu). Frames only.
--
-- kit.dropdown has a button and a list of its own; a page with 60 cells needs one list that opens under whichever cell was clicked.
-- It can hold headings, a name on its class color, a word at the right, and a box to type in that filters it. A click beside it, Escape
-- in its box, or the window closing closes it.
--
--   local chooser = ns.UI.Chooser.new(kit, window.frame, { width = 240, lines = 14 })
--   chooser.open(cell, {
--     find = "Find",                      -- the label of the box to type in; nil: no box
--     lines = function(typed) return { { text = "MAIN SPEC", heading = true }, { text = "Bram Tollet", class = "DRUID", note = "Guardian" },
--       { text = "Clear", color = colors.muted, current = false, keep = true } } end,   -- keep: the list stays open after the pick
--       (swatch = { r, g, b }, darker = 0.56: at the right that color, and beside it that times it)
--     pick = function(line, typed) end,
--   })
--   Enter in the box picks the first line that is not a heading.

local _, ns = ...

local Chooser = {}
ns.UI = ns.UI or {}
ns.UI.Chooser = Chooser

function Chooser.new(kit, parent, options)
  options = options or {}
  local m, colors = kit.m, kit.colors
  local gap, rowHeight = m.gap, m.row + 2
  local width, maxLines = options.width or 230, options.lines or 14
  local noteWidth = options.noteWidth or 84
  local self = { rows = {} }
  local spec, shown = nil, {}

  local catcher = CreateFrame("Button", nil, parent)
  catcher:SetFrameStrata("FULLSCREEN")
  catcher:SetAllPoints(parent)
  catcher:Hide()

  local popup = CreateFrame("Frame", nil, parent)
  popup:SetFrameStrata("FULLSCREEN_DIALOG")
  popup:SetClampedToScreen(true)
  popup:EnableMouse(true) -- a click on it never reaches the window under it
  kit.fill(popup, colors.thumb)
  local inside = popup:CreateTexture(nil, "BORDER")
  inside:SetPoint("TOPLEFT", 1, -1)
  inside:SetPoint("BOTTOMRIGHT", -1, 1)
  inside:SetColorTexture(colors.window[1], colors.window[2], colors.window[3], 1)

  local findLabel = kit.label(popup, "", { width = 34, color = colors.muted })
  findLabel:SetPoint("TOPLEFT", gap * 2, -gap - 3)
  local find = kit.input(popup, { width = width - 34 - gap * 6, maxLetters = ns.Assign and ns.Assign.MAX_NAME or 48 })
  find:SetPoint("TOPLEFT", gap * 3 + 34, -gap)
  local findHeight = m.input + gap * 2

  local listWidth = width - gap * 2
  local lineWidth = listWidth - m.bar - 2
  local list = kit.scrollList(popup, listWidth, rowHeight)

  local function row(index)
    local entry = self.rows[index]
    if entry then return entry end
    entry = {}
    local frame = CreateFrame("Button", nil, list.content)
    frame:SetSize(lineWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    entry.ground = kit.fill(frame, colors.panel)
    entry.class = frame:CreateTexture(nil, "BORDER") -- a name on its class color, as in the plan
    entry.class:SetPoint("TOPLEFT", 0, -1)
    entry.class:SetSize(lineWidth - noteWidth - gap * 2, rowHeight - 2)
    entry.swatch = {}
    for i = 1, 2 do
      local part = frame:CreateTexture(nil, "BORDER")
      part:SetSize(math.floor(lineWidth * 0.3), rowHeight - 2)
      part:SetPoint("TOPRIGHT", -(2 - i) * math.floor(lineWidth * 0.3) - 1, -1)
      entry.swatch[i] = part
    end
    kit.fill(frame, colors.hover, "HIGHLIGHT")
    entry.text = kit.label(frame, "", {})
    entry.text:SetPoint("LEFT", gap, 0)
    entry.note = kit.label(frame, "", { width = noteWidth, justify = "RIGHT", color = colors.muted })
    entry.note:SetPoint("RIGHT", -gap, 0)
    frame:SetScript("OnClick", kit.safe(function()
      if entry.line then self.pick(entry.line) end
    end))
    entry.frame = frame
    self.rows[index] = entry
    return entry
  end

  local function refresh()
    if not spec then return end
    shown = spec.lines(spec.find and find:GetText() or "") or {}
    for index, line in ipairs(shown) do
      local entry = row(index)
      entry.line = not line.heading and line or nil
      entry.frame:Show()
      local ground = line.current and colors.selected or colors.panel
      entry.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
      local class = line.class and ns.UI.Kit.classColor(line.class)
      entry.class:SetShown(class ~= nil)
      if class then entry.class:SetColorTexture(class[1], class[2], class[3], 1) end
      for i, part in ipairs(entry.swatch) do
        local times = i == 2 and line.darker or 1
        part:SetShown(line.swatch ~= nil)
        if line.swatch then part:SetColorTexture(line.swatch[1] * times, line.swatch[2] * times, line.swatch[3] * times, 1) end
      end
      local textWidth = line.note and lineWidth - noteWidth - gap * 3 or lineWidth - gap * 2
      entry.text:SetWidth(textWidth)
      entry.text:SetText(kit.fitAround("", tostring(line.text or ""), "", textWidth))
      local color = class and { 0, 0, 0 } or line.heading and colors.gold or line.color or colors.text
      entry.text:SetTextColor(color[1], color[2], color[3])
      entry.text:SetShadowColor(0, 0, 0, class and 0 or 1) -- (a shadow under black text only blurs it)
      entry.note:SetText(line.note and kit.fit(line.note, noteWidth) or "")
    end
    for index = #shown + 1, #self.rows do
      self.rows[index].frame:Hide()
      self.rows[index].line = nil
    end
    local count = math.max(1, math.min(maxLines, #shown))
    list.setViewHeight(count * rowHeight)
    list.setContentHeight(#shown * rowHeight)
    popup:SetSize(width, (spec.find and findHeight or gap) + count * rowHeight + gap)
  end

  function self.close()
    spec = nil
    find:ClearFocus()
    popup:Hide()
    catcher:Hide()
  end

  function self.pick(line)
    local picked, typed = spec, spec and spec.find and find:GetText() or ""
    if not picked then return end
    if not line.keep then self.close() end
    picked.pick(line, typed)
    if line.keep then refresh() end
  end

  function self.open(anchor, options_)
    spec = nil -- (setting the box's text asks for no list yet)
    find:SetText("")
    spec = options_
    findLabel:SetText(spec.find or "")
    findLabel:SetShown(spec.find ~= nil)
    find:SetShown(spec.find ~= nil)
    list.frame:ClearAllPoints()
    list.frame:SetPoint("TOPLEFT", gap, -(spec.find and findHeight or gap))
    popup:ClearAllPoints()
    popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -1)
    refresh()
    list.scrollTo(0)
    catcher:Show()
    popup:Show()
    if spec.find then find:SetFocus() end
  end

  function self.isOpen() return popup:IsShown() end
  function self.refresh() if popup:IsShown() then refresh() end end
  function self.shown() return shown end -- the lines on the list now (for the tests)

  find:SetScript("OnTextChanged", kit.safe(function()
    if not spec then return end
    refresh()
    list.scrollTo(0)
  end))
  find:SetScript("OnEscapePressed", kit.safe(function() self.close() end))
  find:SetScript("OnEnterPressed", kit.safe(function()
    for _, line in ipairs(shown) do
      if not line.heading then return self.pick(line) end
    end
  end))
  catcher:SetScript("OnClick", kit.safe(function() self.close() end))
  popup:Hide()

  self.popup, self.find, self.list, self.catcher = popup, find, list, catcher
  return self
end
