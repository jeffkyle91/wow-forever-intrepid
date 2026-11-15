-- Intrepid Manager: the confirmation before a give, and the question of a few answers (Confirm.newChoice, below). Small dialogs
-- above everything else. Escape or Cancel closes them; Enter does nothing, so a give is never one stray key press.
--
-- confirm.ask(spec, onConfirm)
--   spec.item        the item as text (usually colored by its quality)
--   spec.quality     item quality number, spec.icon the icon texture
--   spec.recipient   who gets it, as text (usually colored by class)
--   spec.lines       extra lines in the muted color (the decision, the note, "replaces ...")
--   spec.warnings    lines in the warning color
--   spec.confirm     the label of the confirm button (default "Give")

local _, ns = ...

local Confirm = {}
ns.UI = ns.UI or {}
ns.UI.Confirm = Confirm

local NAME = "IntrepidManagerConfirm"
local MAX_LINES = 4 -- extra lines and warnings that fit; more are dropped

function Confirm.new(kit)
  local m, colors = kit.m, kit.colors
  local self = {}
  local window = kit.window({ name = NAME, title = "Give this item?", width = m.popupWidth, height = 140, strata = "FULLSCREEN_DIALOG" })
  local body = window.body

  local icon = kit.icon(body, m.headIcon, 4, nil)
  icon:SetPoint("TOPLEFT", m.pad, -m.pad)
  local textWidth = m.popupWidth - m.headIcon - m.pad * 3 - 12
  local itemLabel = kit.label(body, "", { font = "title", width = textWidth })
  itemLabel:SetPoint("TOPLEFT", m.pad + m.headIcon + 8, -m.pad)
  local recipientLabel = kit.label(body, "", { width = textWidth })
  recipientLabel:SetPoint("TOPLEFT", m.pad + m.headIcon + 8, -(m.pad + m.header + 2))
  local extra = {}
  for i = 1, MAX_LINES * 2 do
    extra[i] = kit.label(body, "", { width = m.popupWidth - m.pad * 2 - 12 })
  end

  local confirmButton = kit.button(body, "Give", { primary = true, width = 90 })
  local cancelButton = kit.button(body, "Cancel", { width = 90 })
  local onConfirm

  confirmButton:SetScript("OnClick", kit.safe(function()
    local callback = onConfirm -- hiding the window forgets it, so take it first
    onConfirm = nil
    window.hide()
    if callback then callback() end
  end))
  cancelButton:SetScript("OnClick", function()
    onConfirm = nil
    window.hide()
  end)
  window.frame:HookScript("OnHide", function() onConfirm = nil end)
  window.frame:Hide()

  function self.ask(spec, confirmed)
    kit.setIcon(icon, spec.quality, spec.icon)
    itemLabel:SetText(spec.item or "")
    recipientLabel:SetText("to " .. (spec.recipient or "?"))
    local texts = {}
    for _, line in ipairs(spec.warnings or {}) do texts[#texts + 1] = { line, colors.warn } end
    for _, line in ipairs(spec.lines or {}) do texts[#texts + 1] = { line, colors.muted } end
    local top = m.pad + m.headIcon + 6
    for i, label in ipairs(extra) do
      local entry = texts[i]
      if entry and i <= MAX_LINES * 2 then
        label:SetText(entry[1])
        label:SetTextColor(entry[2][1], entry[2][2], entry[2][3])
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", m.pad, -(top + (i - 1) * m.header))
        label:Show()
      else
        label:Hide()
      end
    end
    local shown = math.min(#texts, #extra)
    local buttonTop = top + shown * m.header + m.gap
    confirmButton:ClearAllPoints()
    confirmButton:SetPoint("TOPLEFT", (m.popupWidth - 12) / 2 - 90 - m.gap / 2, -buttonTop)
    cancelButton:ClearAllPoints()
    cancelButton:SetPoint("TOPLEFT", (m.popupWidth - 12) / 2 + m.gap / 2, -buttonTop)
    confirmButton:SetText(spec.confirm or "Give")
    window.frame:SetHeight(24 + buttonTop + m.button + m.pad + 6)
    onConfirm = confirmed
    window.show()
  end

  function self.hide() window.hide() end
  function self.isShown() return window.isShown() end
  self.window = window
  self.parts = {
    confirmButton = confirmButton, cancelButton = cancelButton, itemLabel = itemLabel, recipientLabel = recipientLabel,
    icon = icon, extra = extra,
  }
  return self
end

-- A question with a few answers, one button each, then Cancel (the start of a loot session asks what its awards are filed under).
-- Above everything else, the main window included. Escape or Cancel closes it and answers nothing.
--
-- choice.ask(spec, onChoice)
--   spec.title     the title
--   spec.warnings  one line each, in the warning color; spec.lines one line each, in the muted color
--   spec.choices   { { id, label } or { id, before, name, after }, ... }: a button each, in order (at most Confirm.MAX_CHOICES);
--                  a label in three parts has its `name` (text from the Raid Desk) cut first when it is too long for the button
--   onChoice(id)   the id of the button pressed, once the dialog has closed
local CHOICE_NAME = "IntrepidManagerChoice"
Confirm.MAX_CHOICES = 4

function Confirm.newChoice(kit)
  local m, colors = kit.m, kit.colors
  local self = {}
  local width = m.popupWidth
  local window = kit.window({ name = CHOICE_NAME, title = "", width = width, height = 160, strata = "FULLSCREEN_DIALOG" })
  local body = window.body
  local inner = width - 10 - m.pad * 2
  local texts, buttons = {}, {}
  for i = 1, MAX_LINES do texts[i] = kit.label(body, "", { width = inner }) end
  local onChoice
  for i = 1, Confirm.MAX_CHOICES do
    local button = kit.button(body, "", { width = inner })
    button:SetScript("OnClick", kit.safe(function()
      local callback, id = onChoice, button.choiceId -- hiding the window forgets the callback, so take it first
      onChoice = nil
      window.hide()
      if callback then callback(id) end
    end))
    buttons[i] = button
  end
  local cancelButton = kit.button(body, "Cancel", { width = 90 })
  cancelButton:SetScript("OnClick", function()
    onChoice = nil
    window.hide()
  end)
  window.frame:HookScript("OnHide", function() onChoice = nil end)
  window.frame:Hide()

  function self.ask(spec, chosen)
    spec = spec or {}
    window.setTitle(spec.title or "")
    local lines = {}
    for _, line in ipairs(spec.warnings or {}) do lines[#lines + 1] = { line, colors.warn } end
    for _, line in ipairs(spec.lines or {}) do lines[#lines + 1] = { line, colors.muted } end
    local y = m.pad
    for i, label in ipairs(texts) do
      local entry = lines[i]
      if entry then
        label:SetText(kit.fit(entry[1], inner))
        label:SetTextColor(entry[2][1], entry[2][2], entry[2][3])
        label:ClearAllPoints()
        label:SetPoint("TOPLEFT", m.pad, -y)
        label:Show()
        y = y + m.header
      else
        label:Hide()
      end
    end
    y = y + m.gap
    local choices = spec.choices or {}
    for i, button in ipairs(buttons) do
      local choice = choices[i]
      if choice then
        button.choiceId = choice.id
        local room = inner - 16
        button:SetText(choice.label and kit.fit(choice.label, room) or kit.fitAround(choice.before, choice.name, choice.after, room))
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", m.pad, -y)
        button:Show()
        y = y + m.button + m.gap
      else
        button.choiceId = nil
        button:Hide()
      end
    end
    cancelButton:ClearAllPoints()
    cancelButton:SetPoint("TOPRIGHT", -m.pad, -(y + m.gap))
    window.frame:SetHeight(24 + y + m.gap + m.button + m.pad + 6)
    onChoice = chosen
    window.show()
    window.frame:Raise()
  end

  function self.hide() window.hide() end
  function self.isShown() return window.isShown() end
  self.window = window
  self.parts = { texts = texts, buttons = buttons, cancelButton = cancelButton }
  return self
end
