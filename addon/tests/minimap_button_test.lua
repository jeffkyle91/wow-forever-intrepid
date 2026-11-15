-- The minimap button (IntrepidManager/ui/MinimapButton.lua) on the strict stand-in widgets: the angle math, the saved angle, dragging,
-- the hidden setting, the click and the tooltip, and a game without a minimap. Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")

-- A game with the button's file loaded. options.minimap = false leaves the minimap out; options.width sets its width (default 140).
local function setup(options)
  options = options or {}
  local game = UI.new()
  local scene = { game = game, toggles = 0, tips = {}, settings = options.settings or {} }
  game.env.GameTooltip = {
    SetOwner = function(_, owner, anchor) scene.tips[#scene.tips + 1] = { "owner", owner, anchor } end,
    SetText = function(_, words) scene.tips[#scene.tips + 1] = { "title", words } end,
    AddLine = function(_, words) scene.tips[#scene.tips + 1] = { "line", words } end,
    Show = function() scene.tips[#scene.tips + 1] = { "show" } end,
    Hide = function() scene.tips[#scene.tips + 1] = { "hide" } end,
  }
  if options.minimap ~= false then
    scene.minimap = game.env.CreateFrame("Frame", "Minimap", game.env.UIParent)
    scene.minimap:SetSize(options.width or 140, options.width or 140)
    scene.minimap:SetPoint("TOPRIGHT", -40, -40)
  end
  local ns = {}
  game.load("IntrepidManager/ui/MinimapButton.lua", ns)
  scene.ns = ns
  scene.Button = ns.UI.MinimapButton
  return scene
end

local function make(scene)
  scene.button = scene.Button.new({ settings = scene.settings, toggle = function() scene.toggles = scene.toggles + 1 end })
  return scene.button
end

local function near(actual, expected)
  if math.abs(actual - expected) > 0.001 then error("expected " .. expected .. ", got " .. tostring(actual), 2) end
end

test("the angle math: where the button goes for an angle, and the angle of a point around the center", function()
  local B = setup({ minimap = false }).Button
  local x, y = B.offset(0, 80)
  near(x, 80)
  near(y, 0)
  x, y = B.offset(90, 80)
  near(x, 0)
  near(y, 80)
  x, y = B.offset(225, 80)
  near(x, -56.5685)
  near(y, -56.5685)
  x, y = B.offset(nil, 80) -- no angle saved yet: the default, bottom left
  near(x, -56.5685)
  near(y, -56.5685)
  eq(B.DEFAULT_ANGLE, 225)
  near(B.angleOf(10, 0, 0, 0), 0)
  near(B.angleOf(0, 10, 0, 0), 90)
  near(B.angleOf(-10, 0, 0, 0), 180)
  near(B.angleOf(0, -10, 0, 0), 270)
  near(B.angleOf(110, 110, 100, 100), 45)
  eq(B.angleOf(5, 5, 5, 5), 225) -- the center itself has no angle
  near(B.normalize(-90), 270)
  near(B.normalize(720), 0)
  near(B.normalize(405), 45)
  eq(B.normalize("left"), 225)
  eq(B.normalize(0 / 0), 225)
  eq(B.normalize(math.huge), 225)
  -- round trip: the angle of the place an angle gives is that angle
  for _, angle in ipairs({ 0, 30, 135, 200, 359 }) do
    local px, py = B.offset(angle, 80)
    near(B.angleOf(px, py, 0, 0), angle)
  end
end)

test("without a minimap there is no button and nothing is raised", function()
  local scene = setup({ minimap = false })
  local button, why = scene.Button.new({ settings = scene.settings, toggle = function() end })
  eq(button, nil)
  eq(why, "the game has no minimap")
  eq(#scene.game.frames, 1) -- only UIParent
end)

test("a round button on the minimap's edge at the saved angle, made of the game's own textures by path", function()
  local scene = setup({ settings = { minimapAngle = 90 } })
  local button = make(scene)
  local mine = scene.game.state(button.button)
  eq(mine.kind, "Button")
  eq(mine.name, "IntrepidManagerMinimapButton")
  eq(mine.parent, scene.minimap)
  deep_eq({ mine.width, mine.height }, { 31, 31 })
  local point = mine.points[1]
  deep_eq({ point.point, point.relativeTo, point.relativePoint }, { "CENTER", scene.minimap, "CENTER" })
  near(point.x, 0)
  near(point.y, 80) -- 140 wide: 70 to the edge and 10 beyond
  eq(button.angle(), 90)
  for _, texture in pairs(button.parts) do
    is_true(string.find(scene.game.state(texture).texture, "^Interface\\") ~= nil)
  end
  is_true(string.find(mine.highlightTexture, "^Interface\\") ~= nil)
  is_true(scene.game.visible(button.button))
  deep_eq(scene.game.audit(), {})
  -- a wider minimap puts it further out
  local wide = setup({ width = 200, settings = { minimapAngle = 0 } })
  make(wide)
  near(wide.game.state(wide.button.button).points[1].x, 110)
end)

test("a left click opens or closes the main window; the tooltip says what clicking and dragging do", function()
  local scene = setup()
  local button = make(scene)
  scene.game.fire(button.button, "OnClick", "LeftButton")
  scene.game.fire(button.button, "OnClick", "LeftButton")
  eq(scene.toggles, 2)
  scene.game.fire(button.button, "OnEnter")
  deep_eq(scene.tips, {
    { "owner", button.button, "ANCHOR_LEFT" }, { "title", "Intrepid Manager" }, { "line", "Click: open or close the window." },
    { "line", "Drag: move this button around the minimap." }, { "show" },
  })
  scene.game.fire(button.button, "OnLeave")
  deep_eq(scene.tips[#scene.tips], { "hide" })
end)

test("dragging moves it around the edge after the pointer, and the angle is kept in the settings", function()
  local scene = setup()
  local button = make(scene)
  eq(scene.settings.minimapAngle, nil)
  near(button.angle(), 225)
  local cx, cy = scene.minimap:GetCenter()
  local pointer = { cx - 50, cy } -- left of the center
  scene.game.env.GetCursorPosition = function() return pointer[1], pointer[2] end
  scene.game.fire(button.button, "OnDragStart", "LeftButton")
  is_true(scene.game.state(button.button).scripts.OnUpdate ~= nil)
  scene.game.update(0.02)
  near(scene.settings.minimapAngle, 180)
  near(scene.game.state(button.button).points[1].x, -80)
  pointer = { cx, cy + 30 } -- above it
  scene.game.update(0.02)
  near(scene.settings.minimapAngle, 90)
  pointer = { cx + 20, cy - 20 }
  scene.game.fire(button.button, "OnDragStop")
  near(scene.settings.minimapAngle, 315)
  eq(scene.game.state(button.button).scripts.OnUpdate, nil)
  local point = scene.game.state(button.button).points[1]
  near(point.x, 80 * math.cos(math.rad(315)))
  near(point.y, 80 * math.sin(math.rad(315)))
  -- made again (a /reload), it is where it was left
  local again = setup({ settings = { minimapAngle = scene.settings.minimapAngle } })
  make(again)
  near(again.game.state(again.button.button).points[1].x, 80 * math.cos(math.rad(315)))
end)

test("hidden while settings.minimapHidden is true; setHidden changes it and keeps the choice", function()
  local scene = setup({ settings = { minimapHidden = true } })
  local button = make(scene)
  eq(scene.game.visible(button.button), false)
  button.setHidden(false)
  is_true(scene.game.visible(button.button))
  eq(scene.settings.minimapHidden, nil)
  button.setHidden(true)
  eq(scene.game.visible(button.button), false)
  eq(scene.settings.minimapHidden, true)
end)

test("no library: the file names no LibStub, LibDBIcon or other outside code", function()
  local source = read_file("IntrepidManager/ui/MinimapButton.lua")
  eq(string.find(source, "LibStub", 1, true), nil)
  eq(string.find(source, "LibDBIcon", 1, true), nil)
  eq(string.find(source, "LibDataBroker", 1, true), nil)
end)
