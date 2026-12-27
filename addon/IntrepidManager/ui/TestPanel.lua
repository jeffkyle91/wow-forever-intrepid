-- Intrepid Manager: the Test mode window (game/TestMode.lua): one button that turns the group loot test on or off, or makes this
-- player's addon pass; for the leader, who is passing; and the sync test's buttons. Frames only: it shows the model it is given and
-- calls the callbacks it was given. A tool of the test builds: it goes with game/TestMode.lua.
--
--   local panel = ns.UI.TestPanel.new(kit, { model = fn, on = fn, off = fn, pass = fn, stop = fn, awards = fn, prio = fn, clear = fn,
--     results = fn })
--   panel.update(model); panel.show(); panel.hide(); panel.isShown()
--
-- model: { title, tone, note, action = "on", "off", "pass", "stop" or nil, enabled, rows = { { who, class, text, tone } }, officer,
-- asked = true (somebody else leads the test: the sync test's buttons do not show) }

local _, ns = ...

local TestPanel = {}
ns.UI = ns.UI or {}
ns.UI.TestPanel = TestPanel

local NAME = "IntrepidManagerTestPanel"
local VISIBLE = 8 -- lines of the leader's list without scrolling
TestPanel.ACTIONS = { on = "Turn on test mode", off = "Turn off test mode", pass = "Pass on my rolls", stop = "Stop passing" }

function TestPanel.new(kit, callbacks)
  local m, colors = kit.m, kit.colors
  local Kit = ns.UI.Kit
  local self = {}
  local pad, gap, header = m.pad, m.gap, m.header
  local roomy = m.name == "roomy"
  local width = roomy and 430 or 350
  local inner = width - pad * 2 - 10
  local rowHeight = m.row
  local textHeight = header * 2 + 2 -- (the title and the note: up to two lines each)

  local window = kit.window({ name = NAME, title = "Test mode", width = width, height = 200, anchor = { point = "TOPLEFT", x = 40, y = -140 } })
  local body = window.body

  local function call(name)
    if callbacks[name] then callbacks[name]() end
    self.update(callbacks.model())
  end

  local title = kit.label(body, "", { width = inner, wrap = true })
  title:SetJustifyV("TOP")
  title:SetMaxLines(2)
  title:SetPoint("TOPLEFT", pad, -pad)
  local action
  local main = kit.button(body, "", { primary = true, width = roomy and 170 or 140 })
  main:SetPoint("TOPLEFT", pad, -(pad + textHeight))
  main:SetScript("OnClick", kit.safe(function() if action then call(action) end end))
  local note = kit.label(body, "", { width = inner, wrap = true, color = colors.warn })
  note:SetJustifyV("TOP")
  note:SetMaxLines(2)
  local listTop = pad + textHeight + m.button + gap + textHeight
  note:SetPoint("TOPLEFT", pad, -(pad + textHeight + m.button + gap))
  local list = kit.scrollList(body, inner, rowHeight * VISIBLE)
  list.frame:SetPoint("TOPLEFT", pad, -listTop)

  local syncHead = kit.label(body, "SYNC TEST", { font = "gold", width = inner })
  local half = math.floor((inner - gap) / 2)
  local function tool(text, name)
    local button = kit.button(body, text, { width = half })
    button:SetScript("OnClick", kit.safe(function() call(name) end))
    return button
  end
  local awards, clear = tool("Send test awards", "awards"), tool("Clear test data", "clear")
  local prio, results = tool("Send test priorities", "prio"), tool("My roll results", "results")

  local rows = {}
  local nameWidth = roomy and 170 or 130
  local stateWidth = inner - m.bar - 2 - nameWidth - gap * 3
  local function rowAt(i)
    if rows[i] then return rows[i] end
    local row = { frame = CreateFrame("Frame", nil, list.content) }
    row.frame:SetSize(inner - m.bar - 2, rowHeight)
    row.frame:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
    kit.fill(row.frame, i % 2 == 1 and colors.panel or colors.panelAlt)
    row.name = kit.label(row.frame, "", { width = nameWidth })
    row.name:SetPoint("LEFT", gap, 0)
    row.text = kit.label(row.frame, "", { width = stateWidth })
    row.text:SetPoint("LEFT", row.name, "RIGHT", gap, 0)
    rows[i] = row
    return row
  end

  -- What is below the list moves up when there is none, or a short one.
  local function place(shown, asked)
    local y = listTop + (shown > 0 and shown * rowHeight + gap * 2 or 0)
    results:ClearAllPoints()
    results:SetPoint("TOPLEFT", pad, -y)
    y = y + m.button + gap * 2
    for _, region in ipairs({ syncHead, awards, clear }) do region:SetShown(not asked) end
    if not asked then
      syncHead:ClearAllPoints()
      syncHead:SetPoint("TOPLEFT", pad, -y)
      y = y + header + gap
      for i, button in ipairs({ awards, clear, prio }) do
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", pad + ((i - 1) % 2) * (half + gap), -(y + math.floor((i - 1) / 2) * (m.button + gap)))
      end
      y = y + (prio:IsShown() and 2 or 1) * (m.button + gap)
    end
    window.frame:SetHeight(y + pad + 28)
  end

  local function paint(region, tone)
    local color = colors[tone] or colors.text
    region:SetTextColor(color[1], color[2], color[3])
  end

  function self.update(model)
    title:SetText(model.title or "")
    paint(title, model.tone)
    action = model.action
    main:SetShown(action ~= nil)
    main:SetText(TestPanel.ACTIONS[action] or "")
    main:SetEnabled(model.enabled == true)
    note:SetText(model.note or "")
    local count = #model.rows
    list.frame:SetShown(count > 0)
    for i, line in ipairs(model.rows) do
      local row = rowAt(i)
      row.frame:Show()
      row.name:SetText(kit.fit(line.who, nameWidth))
      local color = Kit.classColor(line.class)
      row.name:SetTextColor(color[1], color[2], color[3])
      row.text:SetText(kit.fit(line.text, stateWidth))
      paint(row.text, line.tone)
    end
    for i = count + 1, #rows do rows[i].frame:Hide() end
    list.setContentHeight(count * rowHeight)
    prio:SetShown(model.officer == true and not model.asked)
    place(math.min(count, VISIBLE), model.asked)
  end

  self.window = window
  self.parts = { title = title, main = main, note = note, list = list, rows = rows, awards = awards, clear = clear, prio = prio, results = results }
  function self.show()
    self.update(callbacks.model())
    window.show()
  end
  self.hide, self.isShown = window.hide, window.isShown
  place(0)
  window.frame:Hide()
  return self
end
