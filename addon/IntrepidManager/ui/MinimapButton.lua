-- Intrepid Manager: the minimap button. A round button on the edge of the minimap: a left click opens or closes the main window, and
-- dragging it moves it around the edge. The tooltip says both. Its place is an angle around the minimap's center, kept in
-- settings.minimapAngle (degrees, 0 to the right and counted against the clock, as on a math drawing); it is hidden while
-- settings.minimapHidden is true (the box "Show the minimap button" in the Settings tab). Made of the game's own textures by their
-- paths: no art of ours, no library.
--
--   local button = ns.UI.MinimapButton.new({ settings = IntrepidManagerDB.settings, toggle = function() ... end })
--   -- nil and the reason when the game has no minimap to put it on (nothing is raised)
--   button.setHidden(true)
--
-- MinimapButton.offset(angle, radius) and MinimapButton.angleOf(x, y, centerX, centerY) are the math, for the tests: where the button's
-- center goes for an angle, and the angle of a point (the pointer, while dragging) around the minimap's center.

local _, ns = ...

local MinimapButton = {}
ns.UI = ns.UI or {}
ns.UI.MinimapButton = MinimapButton

local NAME = "IntrepidManagerMinimapButton"
MinimapButton.DEFAULT_ANGLE = 225 -- bottom left of the minimap
MinimapButton.SIZE = 31
MinimapButton.RADIUS = 80 -- from the minimap's center to the button's, when the minimap's width cannot be read (it is 140 wide)

-- The game's own textures (paths of the standard interface files; a missing file draws nothing and the button still works).
MinimapButton.TEXTURES = {
  background = "Interface\\Minimap\\UI-Minimap-Background",
  icon = "Interface\\Icons\\INV_Misc_Coin_01",
  border = "Interface\\Minimap\\MiniMap-TrackingBorder",
  highlight = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight",
}

-- An angle in degrees from 0 up to 360, or the default angle when it is not a number.
function MinimapButton.normalize(angle)
  if type(angle) ~= "number" or angle ~= angle or angle == math.huge or angle == -math.huge then return MinimapButton.DEFAULT_ANGLE end
  angle = math.fmod(angle, 360)
  if angle < 0 then angle = angle + 360 end
  return angle
end

-- Where the button's center goes for `angle`: x to the right and y up from the minimap's center, `radius` away.
function MinimapButton.offset(angle, radius)
  local r = math.rad(MinimapButton.normalize(angle))
  return math.cos(r) * radius, math.sin(r) * radius
end

-- The angle of the point (x, y) around (centerX, centerY), in degrees from 0 up to 360 (straight right is 0, straight up 90).
function MinimapButton.angleOf(x, y, centerX, centerY)
  if x == centerX and y == centerY then return MinimapButton.DEFAULT_ANGLE end
  return MinimapButton.normalize(math.deg(math.atan2(y - centerY, x - centerX)))
end

function MinimapButton.new(context)
  context = context or {}
  local settings = context.settings or {}
  local minimap = context.minimap or Minimap
  if type(minimap) ~= "table" then return nil, "the game has no minimap" end
  local tooltip = context.tooltip or GameTooltip
  local self = {}

  local button = CreateFrame("Button", NAME, minimap)
  button:SetSize(MinimapButton.SIZE, MinimapButton.SIZE)
  button:SetFrameStrata("MEDIUM")
  button:SetFrameLevel(8) -- above the minimap's own art
  button:RegisterForClicks("LeftButtonUp")
  button:RegisterForDrag("LeftButton")
  button:SetMovable(true) -- (it is never moved by the game: the drag only tells where the pointer is)
  button:SetHighlightTexture(MinimapButton.TEXTURES.highlight)

  local background = button:CreateTexture(nil, "BACKGROUND")
  background:SetTexture(MinimapButton.TEXTURES.background)
  background:SetSize(20, 20)
  background:SetPoint("TOPLEFT", 7, -5)
  local icon = button:CreateTexture(nil, "ARTWORK")
  icon:SetTexture(MinimapButton.TEXTURES.icon)
  icon:SetSize(17, 17)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- (an icon file has a thin frame of its own)
  local border = button:CreateTexture(nil, "OVERLAY")
  border:SetTexture(MinimapButton.TEXTURES.border)
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT", 0, 0)

  -- How far from the minimap's center the button sits: just outside its round edge.
  local function radius()
    local ok, width = pcall(function() return minimap:GetWidth() end)
    if ok and type(width) == "number" and width > 0 then return width / 2 + 10 end
    return MinimapButton.RADIUS
  end

  local function place()
    local x, y = MinimapButton.offset(settings.minimapAngle, radius())
    button:ClearAllPoints()
    button:SetPoint("CENTER", minimap, "CENTER", x, y)
  end

  -- While dragging, the button follows the pointer around the edge, and the angle is kept as it goes.
  local function follow()
    local x, y = GetCursorPosition() -- in the screen's pixels: divided by the minimap's scale, they are in its units
    local scale = minimap:GetEffectiveScale()
    if type(scale) ~= "number" or scale <= 0 then scale = 1 end
    local centerX, centerY = minimap:GetCenter()
    if type(x) ~= "number" or type(y) ~= "number" or type(centerX) ~= "number" or type(centerY) ~= "number" then return end
    settings.minimapAngle = MinimapButton.angleOf(x / scale, y / scale, centerX, centerY)
    place()
  end

  local function report(err)
    if context.onError then pcall(context.onError, err) end
  end
  local function safe(fn)
    return function(...)
      local ok, err = pcall(fn, ...)
      if not ok then report(err) end
    end
  end

  button:SetScript("OnClick", safe(function()
    if context.toggle then context.toggle() end
  end))
  button:SetScript("OnDragStart", safe(function()
    if tooltip then tooltip:Hide() end
    button:SetScript("OnUpdate", safe(follow))
  end))
  button:SetScript("OnDragStop", safe(function()
    button:SetScript("OnUpdate", nil)
    follow()
  end))
  button:SetScript("OnEnter", safe(function()
    if not tooltip then return end
    tooltip:SetOwner(button, "ANCHOR_LEFT")
    tooltip:SetText("Intrepid Manager", 1, 0.82, 0)
    tooltip:AddLine("Click: open or close the window.", 1, 1, 1)
    tooltip:AddLine("Drag: move this button around the minimap.", 1, 1, 1)
    tooltip:Show()
  end))
  button:SetScript("OnLeave", safe(function()
    if tooltip then tooltip:Hide() end
  end))

  -- Hide or show the button; the choice is kept in settings.minimapHidden.
  function self.setHidden(hidden)
    settings.minimapHidden = hidden and true or nil
    button:SetShown(not hidden)
  end

  function self.angle() return MinimapButton.normalize(settings.minimapAngle) end

  place()
  button:SetShown(not settings.minimapHidden)
  self.button = button
  self.place = place
  self.parts = { background = background, icon = icon, border = border }
  return self
end
