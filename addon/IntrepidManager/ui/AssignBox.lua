-- Intrepid Manager: the small window with this player's own jobs in the raid's plan. Frames only. It opens by itself when the plan is
-- shared and when the player's jobs change (never during a fight), stays where it was dragged, and closes with Escape or its x.
--
--   local box = ns.UI.AssignBox.new(kit, { open = function() end })   -- open: the Assignments tab
--   box.update({ title = "Blue, Barrow Deeps", bosses = { { boss = "Sonya Darkhallow", id, jobs = { { label, group }, ... } }, ... } })
--   box.show()

local _, ns = ...

local AssignBox = {}
ns.UI = ns.UI or {}
ns.UI.AssignBox = AssignBox

local NAME = "IntrepidManagerMyJobs"
local MAX_LINES = 18 -- lines on screen; more scroll

function AssignBox.new(kit, callbacks)
  callbacks = callbacks or {}
  local m, colors = kit.m, kit.colors
  local self = {}
  local pad, gap = m.pad, m.gap
  local width = m.name == "roomy" and 330 or 270
  local inner = width - 8 - pad * 2
  local rowHeight = m.row
  local window = kit.window({ name = NAME, title = "Your jobs", width = width, height = 120, chrome = "clear", strata = "MEDIUM",
    anchor = { point = "RIGHT", x = -60, y = 120 } })
  local body = window.body
  local list = kit.scrollList(body, inner, rowHeight)
  list.frame:SetPoint("TOPLEFT", pad, -pad)
  local openButton = kit.button(body, "Open plan", { width = 90 })
  openButton:SetPoint("BOTTOMRIGHT", -pad, pad)
  openButton:SetScript("OnClick", kit.safe(function() if callbacks.open then callbacks.open() end end))
  local title = kit.label(body, "", { width = inner - 90 - gap, color = colors.muted })
  title:SetPoint("BOTTOMLEFT", pad, pad + math.floor((m.button - m.header) / 2))

  local lines = {}
  local lineWidth = inner - m.bar - 2
  local function line(index)
    if not lines[index] then
      lines[index] = kit.label(list.content, "", { width = lineWidth })
      lines[index]:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight - 1)
    end
    return lines[index]
  end

  function self.update(mine)
    mine = mine or { title = "", bosses = {} }
    local count = 0
    local function add(text, color, indent)
      count = count + 1
      local label = line(count)
      label:SetText(indent .. kit.fitAround("", text, "", lineWidth - #indent * 4))
      label:SetTextColor(color[1], color[2], color[3])
      label:Show()
    end
    for _, boss in ipairs(mine.bosses) do
      add(boss.boss, colors.gold, "")
      for _, job in ipairs(boss.jobs) do add(job.label, ns.UI.AssignWindow.GROUPS[job.group] or colors.text, "   ") end
    end
    if count == 0 then add("No job for you in this plan.", colors.muted, "") end
    for i = count + 1, #lines do lines[i]:Hide() end
    local shown = math.min(count, MAX_LINES)
    list.setViewHeight(shown * rowHeight)
    list.setContentHeight(count * rowHeight)
    title:SetText(kit.fitAround("", mine.title, "", inner - 90 - gap))
    window.frame:SetHeight(28 + pad * 2 + shown * rowHeight + gap * 2 + m.button)
  end
  function self.show() window.show() end
  function self.hide() window.hide() end
  self.isShown = window.isShown
  window.hide()

  self.window, self.parts = window, { lines = lines, open = openButton, title = title }
  return self
end
