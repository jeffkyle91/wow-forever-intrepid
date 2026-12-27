-- The loot history window (IntrepidManager/ui/HistoryWindow.lua) on the strict stand-in widgets, with histories made by the real
-- core/History.lua. Invented names, items and places only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Intact = dofile("tests/support/intact.lua")

local FILES = { "core/History", "ui/Kit", "ui/HistoryWindow" }
local WED = 1796846700 -- 2026-12-09 20:05:00 UTC, a Wednesday
local HOUR, DAY = 3600, 86400

local function setup(options)
  options = options or {}
  local game = StockTemplates.install(UI.new({ setTextFires = options.setTextFires }))
  local scene = { game = game, errors = {}, tips = {} }
  game.env.GameTooltip = {
    SetOwner = function(_, owner, anchor) scene.tips[#scene.tips + 1] = { "owner", owner, anchor } end,
    SetHyperlink = function(_, link) scene.tips[#scene.tips + 1] = { "link", link } end,
    SetText = function(_, words, r, g, b) scene.tips[#scene.tips + 1] = { "title", words, r, g, b } end,
    AddLine = function(_, words, r, g, b, wrap) scene.tips[#scene.tips + 1] = { "line", words, r, g, b, wrap } end,
    AddDoubleLine = function(_, left, right, lr, lg, lb, rr, rg, rb)
      scene.tips[#scene.tips + 1] = { "pair", left, right, { lr, lg, lb }, { rr, rg, rb } }
    end,
    Show = function() scene.tips[#scene.tips + 1] = { "show" } end,
    Hide = function() scene.tips[#scene.tips + 1] = { "hide" } end,
  }
  local ns = {}
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  scene.ns = ns
  scene.kit = ns.UI.Kit.new({
    density = options.density, chrome = options.chrome, onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end,
  })
  scene.calls, scene.edits, scene.groups = {}, {}, {}
  scene.names = { "Bram Tollet", "Jorren Ashvale", "Mirabel Quint", "Disenchant", "Guild bank" }
  scene.window = ns.UI.HistoryWindow.new(scene.kit, {
    export = function(pick) scene.calls[#scene.calls + 1] = pick end,
    edit = function(action, row, value, done)
      scene.edits[#scene.edits + 1] = { action, row.id, value }
      scene.done = done
    end,
    group = function(action, pick, done)
      scene.groups[#scene.groups + 1] = { action, pick }
      scene.done = done
    end,
    names = function() return scene.names end,
  })
  scene.parts = scene.window.parts
  return scene
end

local function clock(at) return os.date("!*t", at) end

local function award(n, options)
  options = options or {}
  local at = options.at or (WED + n * 60)
  return {
    id = "s-tpt2u0-q4tz-" .. n, rev = 1, at = at, date = os.date("!%Y-%m-%d", at), itemId = 900000 + n,
    item = options.item or ("Test Blade " .. n), to = options.to or "Jorren Ashvale", decision = "council",
    delivery = { state = options.received and "received" or "assigned" }, place = options.place or "Molten Test Core",
    status = options.removed and "removed" or nil, practice = options.practice, session = options.session or "s-tpt2u0-q4tz",
  }
end

-- A night in Molten Test Core (3 awards), one in Onyx Test Lair the week after (2 awards).
local function twoRaids()
  return {
    award(1, { to = "Jorren Ashvale", item = "Cloak of Fixtures", received = true }),
    award(2, { to = "Mirabel Quint", item = "Test Blade of Ages", removed = true }),
    award(3, { to = "Mirabel Quint", item = "Helm of Samples" }),
    award(4, { place = "Onyx Test Lair", at = WED + 7 * DAY, item = "Cloak of Fixtures", to = "Bram Tollet" }),
    award(5, { place = "Onyx Test Lair", at = WED + 7 * DAY + HOUR, item = "Ring of Stand-ins", to = "Jorren Ashvale" }),
  }
end

local function vm(scene, log, change)
  local model = { history = scene.ns.History.build(log, clock), year = 2026, limit = 10000 }
  for key, value in pairs(change or {}) do model[key] = value end
  return model
end

local function text(scene, widget) return scene.game.state(widget).text end
local function shown(scene, widget)
  local up = widget
  while up do
    local s = scene.game.state(up)
    if s.shown == false then return false end
    up = s.parent
  end
  return true
end
local function press(scene, widget) scene.game.fire(widget, "OnClick", "LeftButton") end
local function typeSearch(scene, words)
  scene.game.state(scene.parts.searchBox).text = words
  scene.game.fire(scene.parts.searchBox, "OnTextChanged", true)
end

-- The words of the award lines on screen, top to bottom: "WHEN | ITEM | WINNER | RAID | STATE".
local function awardLines(scene)
  local lines = {}
  for _, line in ipairs(scene.parts.awardList.lines) do
    if shown(scene, line.frame) then
      lines[#lines + 1] = table.concat({ text(scene, line.when), text(scene, line.item), text(scene, line.who), text(scene, line.raid), text(scene, line.state) }, " | ")
    end
  end
  return lines
end

-- The raid lines on screen: "first line / second line / count".
local function raidLines(scene)
  local lines = {}
  for _, line in ipairs(scene.parts.raidList.lines) do
    if shown(scene, line.frame) then
      lines[#lines + 1] = text(scene, line.day) .. " / " .. text(scene, line.place) .. " / " .. text(scene, line.count)
    end
  end
  return lines
end

test("the status line, the count and the raid's second line, in words", function()
  local W = setup().ns.UI.HistoryWindow
  eq(W.countText(5, 5), "5 awards")
  eq(W.countText(1, 1), "1 award")
  eq(W.countText(24, 1234), "24 of 1,234 awards")
  eq(W.countText(0, 10000), "0 of 10,000 awards")
  eq(W.status({ history = { rows = {} }, limit = 10000 }), "")
  eq(W.raidLine({ placeText = "Molten Test Core", time = "8:05 PM" }), "Molten Test Core, 8:05 PM")
  eq(W.raidLine({ placeText = "Molten Test Core" }), "Molten Test Core")
end)

test("opened: every award newest first, the raids newest first under All raids, the count and the status", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaids()))
  eq(scene.window.isShown(), true)
  deep_eq(awardLines(scene), {
    "Dec 16, 9:05 PM | Ring of Stand-ins | Jorren Ashvale | Onyx Test Lair | Awarded",
    "Dec 16, 8:05 PM | Cloak of Fixtures | Bram Tollet | Onyx Test Lair | Awarded",
    "Dec 9, 8:08 PM | Helm of Samples | Mirabel Quint | Molten Test Core | Awarded",
    "Dec 9, 8:07 PM | Test Blade of Ages | Mirabel Quint | Molten Test Core | Taken back",
    "Dec 9, 8:06 PM | Cloak of Fixtures | Jorren Ashvale | Molten Test Core | Given",
  })
  deep_eq(raidLines(scene), {
    "All raids / 5 awards / ",
    "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 2",
    "Wed, Dec 9, 2026 / Molten Test Core, 8:06 PM / 3",
  })
  eq(text(scene, scene.parts.count), "5 awards")
  eq(text(scene, scene.parts.status), "5 awards since Wed, Dec 9, 2026.")
  eq(text(scene, scene.parts.emptyLine), "")
  deep_eq(scene.errors, {})
end)

test("a taken-back award is muted with its state in red; a given one says Given in green", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaids()))
  local colors = scene.kit.colors
  local lines = scene.parts.awardList.lines
  local taken, given = lines[4], lines[5]
  deep_eq({ scene.game.state(taken.item).textColor[1], scene.game.state(taken.item).textColor[2] }, { colors.muted[1], colors.muted[2] })
  deep_eq({ scene.game.state(taken.state).textColor[1], scene.game.state(taken.state).textColor[2] }, { colors.bad[1], colors.bad[2] })
  deep_eq({ scene.game.state(given.state).textColor[1], scene.game.state(given.state).textColor[2] }, { colors.good[1], colors.good[2] })
  deep_eq({ scene.game.state(given.item).textColor[1], scene.game.state(given.item).textColor[2] }, { colors.gold[1], colors.gold[2] })
end)

test("picking a raid shows only its awards; All raids shows them all again", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaids()))
  local raidLine = scene.parts.raidList.lines[3]
  press(scene, raidLine.frame)
  eq(#awardLines(scene), 3)
  eq(text(scene, scene.parts.count), "3 of 5 awards")
  eq(scene.game.state(raidLine.selected).shown ~= false, true)
  eq(scene.game.state(scene.parts.raidList.lines[2].selected).shown, false)
  press(scene, scene.parts.raidList.lines[1].frame)
  eq(#awardLines(scene), 5)
  local _, _, picked = scene.window.shown()
  eq(picked, nil)
end)

-- Every test of the search box runs twice: the game may or may not run OnTextChanged for SetText.
local function both(name, fn)
  test(name, function() fn({}) end)
  test(name .. " (SetText runs OnTextChanged)", function() fn({ setTextFires = true }) end)
end

both("typing narrows the awards and the raids; Clear brings everything back", function(options)
  local scene = setup(options)
  scene.window.open(vm(scene, twoRaids()))
  typeSearch(scene, "cloak")
  deep_eq(awardLines(scene), {
    "Dec 16, 8:05 PM | Cloak of Fixtures | Bram Tollet | Onyx Test Lair | Awarded",
    "Dec 9, 8:06 PM | Cloak of Fixtures | Jorren Ashvale | Molten Test Core | Given",
  })
  deep_eq(raidLines(scene), {
    "All raids / 2 awards / ",
    "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 1",
    "Wed, Dec 9, 2026 / Molten Test Core, 8:06 PM / 1",
  })
  eq(text(scene, scene.parts.count), "2 of 5 awards")
  typeSearch(scene, "dec 16")
  eq(#awardLines(scene), 2)
  deep_eq(raidLines(scene), { "All raids / 2 awards / ", "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 2" })
  typeSearch(scene, "nobody by this name")
  eq(#awardLines(scene), 0)
  eq(text(scene, scene.parts.emptyLine), "Nothing matches.")
  press(scene, scene.parts.clearButton)
  eq(text(scene, scene.parts.searchBox), "")
  eq(#awardLines(scene), 5)
  eq(text(scene, scene.parts.emptyLine), "")
end)

both("a raid picked and a search together; the raid stays listed when nothing in it matches", function(options)
  local scene = setup(options)
  scene.window.open(vm(scene, twoRaids()))
  press(scene, scene.parts.raidList.lines[3].frame) -- Molten Test Core
  typeSearch(scene, "mirabel")
  eq(#awardLines(scene), 2)
  typeSearch(scene, "bram")
  eq(#awardLines(scene), 0)
  deep_eq(raidLines(scene), {
    "All raids / 1 award / ",
    "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 1",
    "Wed, Dec 9, 2026 / Molten Test Core, 8:06 PM / 0",
  })
end)

both("opened with words: they go in the search box", function(options)
  local scene = setup(options)
  scene.window.open(vm(scene, twoRaids(), { search = "jorren" }))
  eq(text(scene, scene.parts.searchBox), "jorren")
  eq(#awardLines(scene), 2)
end)

test("an empty history says so, once", function()
  local scene = setup()
  scene.window.open(vm(scene, {}))
  eq(#awardLines(scene), 0)
  deep_eq(raidLines(scene), { "All raids / 0 awards / " })
  eq(text(scene, scene.parts.emptyLine), "No awards yet.")
  eq(text(scene, scene.parts.status), "")
end)

-- The tooltip's calls without the colors: "link item:1", "title Cloak", "pair Winner: Jorren", "line  ", "show".
local function tipWords(scene)
  local words = {}
  for _, call in ipairs(scene.tips) do
    if call[1] == "link" or call[1] == "title" or call[1] == "line" then
      words[#words + 1] = call[1] .. " " .. call[2]
    elseif call[1] == "pair" then
      words[#words + 1] = "pair " .. call[2] .. ": " .. call[3]
    elseif call[1] ~= "owner" then
      words[#words + 1] = call[1]
    end
  end
  return words
end

local function findCall(scene, kind, first)
  for _, call in ipairs(scene.tips) do
    if call[1] == kind and call[2] == first then return call end
  end
  return nil
end

test("hovering an award the game knows: the item's tooltip, then the award in full; leaving hides it", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaids()))
  local line = scene.parts.awardList.lines[1]
  scene.game.fire(line.frame, "OnEnter")
  eq(scene.tips[1][1], "owner")
  eq(scene.tips[1][2], line.frame)
  deep_eq(tipWords(scene), {
    "link item:900005", "line  ",
    "pair Winner: Jorren Ashvale",
    "pair When: Wed, Dec 16, 2026, 9:05 PM",
    "pair Raid: Onyx Test Lair - Wed, Dec 16, 2026, 8:05 PM",
    "pair Decided by: Council",
    "pair State: Awarded, not given yet",
    "show",
  })
  scene.game.fire(line.frame, "OnLeave")
  eq(scene.tips[#scene.tips][1], "hide")
  deep_eq(scene.errors, {})
end)

test("hovering an award of an item the game doesn't know: the item's name as the title, in gold", function()
  local scene = setup()
  scene.game.env.C_Item = { GetItemInfoInstant = function(id) return id < 900000 and id or nil end }
  scene.window.open(vm(scene, twoRaids()))
  scene.game.fire(scene.parts.awardList.lines[1].frame, "OnEnter")
  local title = scene.tips[2]
  eq(title[1], "title")
  eq(title[2], "Ring of Stand-ins")
  deep_eq({ title[3], title[4], title[5] }, { 1, 0.82, 0 })
  is_true(findCall(scene, "link", "item:900005") == nil)
  eq(tipWords(scene)[2], "pair Winner: Jorren Ashvale")
  deep_eq(scene.errors, {})
end)

test("the tooltip's state: given (green) with how and when, taken back (red)", function()
  local scene = setup()
  local log = twoRaids()
  log[1].delivery = { state = "received", at = WED + 60 + 5 * 60, how = "trade" }
  scene.window.open(vm(scene, log))
  local lines = scene.parts.awardList.lines
  scene.game.fire(lines[5].frame, "OnEnter") -- award 1, the oldest
  local state = findCall(scene, "pair", "State")
  eq(state[3], "Given in a trade, 8:11 PM")
  deep_eq(state[5], { scene.kit.colors.good[1], scene.kit.colors.good[2], scene.kit.colors.good[3] })
  scene.tips = {}
  scene.game.fire(lines[4].frame, "OnEnter") -- award 2, taken back
  state = findCall(scene, "pair", "State")
  eq(state[3], "Taken back")
  deep_eq(state[5], { scene.kit.colors.bad[1], scene.kit.colors.bad[2], scene.kit.colors.bad[3] })
  deep_eq(scene.errors, {})
end)

test("the award's lines: the boss when there is one, no decision on a pseudo award, the note last", function()
  local scene = setup()
  local HistoryWindow, History = scene.ns.UI.HistoryWindow, scene.ns.History
  local log = {
    award(1, { item = "Cloak of Fixtures" }),
    award(2, { to = "Disenchant" }),
  }
  log[1].encounter, log[1].note = "Test Lord of Embers", "Promised to the tanks first."
  log[2].pseudo, log[2].decision = "disenchant", nil
  log[2].delivery = { state = "received", at = WED + 2 * DAY, how = "manual" }
  local rows = History.build(log, clock).rows
  local lines, note = HistoryWindow.details(rows[2])
  deep_eq(lines, {
    { "Winner", "Jorren Ashvale" }, { "When", "Wed, Dec 9, 2026, 8:06 PM" }, { "Raid", "Molten Test Core - Wed, Dec 9, 2026, 8:06 PM" },
    { "Boss", "Test Lord of Embers" }, { "Decided by", "Council" }, { "State", "Awarded, not given yet" },
  })
  eq(note, "Promised to the tanks first.")
  lines, note = HistoryWindow.details(rows[1])
  deep_eq(lines, {
    { "Winner", "Disenchant" }, { "When", "Wed, Dec 9, 2026, 8:07 PM" }, { "Raid", "Molten Test Core - Wed, Dec 9, 2026, 8:06 PM" },
    { "State", "Given by hand, Fri, Dec 11, 2026, 8:05 PM" },
  })
  eq(note, nil)
  -- the note goes last, wrapped
  scene.window.open(vm(scene, log))
  scene.game.fire(scene.parts.awardList.lines[2].frame, "OnEnter")
  local last = scene.tips[#scene.tips - 1]
  deep_eq({ last[1], last[2], last[6] }, { "line", "Promised to the tanks first.", true })
  deep_eq(scene.errors, {})
end)

test("ten thousand awards: only twenty lines are made, and the wheel moves through them", function()
  local log = {}
  for n = 1, 10000 do log[n] = award(n, { at = WED + n * 600, to = "Player " .. (n % 40) }) end
  local scene = setup()
  local before = #scene.game.frames
  scene.window.open(vm(scene, log))
  eq(#scene.game.frames, before) -- opening makes no frames
  eq(#scene.parts.awardList.lines, 20)
  eq(text(scene, scene.parts.count), "10,000 awards")
  local first = text(scene, scene.parts.awardList.lines[1].item)
  eq(first, "Test Blade 10000")
  scene.game.fire(scene.parts.awardList.frame, "OnMouseWheel", -1)
  eq(text(scene, scene.parts.awardList.lines[1].item), "Test Blade 9997")
  for _ = 1, 4000 do scene.game.fire(scene.parts.awardList.frame, "OnMouseWheel", -1) end
  eq(text(scene, scene.parts.awardList.lines[20].item), "Test Blade 1")
  scene.game.fire(scene.parts.awardList.frame, "OnMouseWheel", 1)
  eq(text(scene, scene.parts.awardList.lines[20].item), "Test Blade 4")
  -- a new search starts at the top again
  typeSearch(scene, "player 7")
  eq(text(scene, scene.parts.awardList.lines[1].who), "Player 7")
  eq(scene.parts.awardList.offset, 0)
  deep_eq(scene.errors, {})
end)

test("a new award while the window is open: the raid picked, the search and the place in the list stay", function()
  local scene = setup()
  local log = twoRaids()
  scene.window.open(vm(scene, log))
  press(scene, scene.parts.raidList.lines[3].frame) -- Molten Test Core, Dec 9
  log[#log + 1] = award(6, { at = WED + 4 * 60, item = "Late Test Bracers" })
  scene.window.update(vm(scene, log))
  local rows, _, picked = scene.window.shown()
  eq(#rows, 4)
  eq(picked.kind, "night") -- a night of one raid is listed as the night
  eq(picked.raids[1].placeText, "Molten Test Core")
  eq(text(scene, scene.parts.awardList.lines[1].item), "Late Test Bracers")
end)

test("the window holds together: compact and roomy, stock and flat, empty and full, long names", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    for _, chrome in ipairs({ "stock", "flat" }) do
      for _, count in ipairs({ 0, 3, 60 }) do
        local log = {}
        for n = 1, count do
          log[n] = award(n, {
            at = WED + n * 3 * HOUR, place = n % 2 == 0 and "The Temple of a Very Long Test Name Indeed" or "Molten Test Core",
            item = "A Really Rather Long Item Name of the Fixtures", to = "Bartholomew-Longname Testington", removed = n % 5 == 0,
          })
        end
        local scene = setup({ density = density, chrome = chrome })
        scene.window.open(vm(scene, log, { search = count == 60 and "" or nil }))
        local problems = Intact.problems(scene.game, scene.window.window.frame)
        if #problems > 0 then print(density, chrome, count, table.concat(problems, "\n")) end
        deep_eq(problems, {})
        for _, button in ipairs({ scene.parts.raiderButton, scene.parts.datesButton }) do
          scene.game.fire(button, "OnClick", "LeftButton")
          problems = Intact.problems(scene.game, scene.window.window.frame)
          if #problems > 0 then print(density, chrome, count, "a dropdown open", table.concat(problems, "\n")) end
          deep_eq(problems, {})
        end
        if count > 0 then
          scene.game.fire(scene.parts.raidList.lines[2].frame, "OnClick", "LeftButton")
          deep_eq(Intact.problems(scene.game, scene.window.window.frame), {})
        end
        deep_eq(scene.errors, {})
      end
    end
  end
end)

-- Molten Test Core then Onyx Test Lair on Dec 9 (one night, two raids), Hollow Test Keep alone on Dec 16.
local function nightsLog()
  return {
    award(1, { to = "Jorren Ashvale", item = "Cloak of Fixtures", received = true }),
    award(2, { to = "Mirabel Quint", item = "Test Blade of Ages" }),
    award(3, { to = "Jorren Ashvale", item = "Helm of Samples" }),
    award(4, { place = "Onyx Test Lair", at = WED + 2 * HOUR, to = "Bram Tollet", item = "Ring of Stand-ins" }),
    award(5, { place = "Hollow Test Keep", at = WED + 7 * DAY, to = "Mirabel Quint", item = "Mantle of Mock Data" }),
  }
end

local function dec16(scene) return scene.ns.History.dayNumber(2026, 12, 16) end

-- The lines of a dropdown's list on screen: "text count", with " *" for the one picked now.
local function choiceLines(scene, list)
  local lines = {}
  for _, line in ipairs(list.lines) do
    if shown(scene, line.frame) then
      local picked = scene.game.state(line.selected).shown ~= false
      lines[#lines + 1] = text(scene, line.text) .. " " .. text(scene, line.count) .. (picked and " *" or "")
    end
  end
  return lines
end

local function pressChoice(scene, list, words)
  for _, line in ipairs(list.lines) do
    if shown(scene, line.frame) and text(scene, line.text) == words then return press(scene, line.frame) end
  end
  error("no choice " .. words)
end

test("a night of two raids is listed with its raids under it; a night of one raid as that raid", function()
  local scene = setup()
  scene.window.open(vm(scene, nightsLog()))
  deep_eq(raidLines(scene), {
    "All raids / 5 awards / ",
    "Wed, Dec 16, 2026 / Hollow Test Keep, 8:05 PM / 1",
    "Wed, Dec 9, 2026 / 2 raids, 8:06 PM to 10:05 PM / 4",
    "Molten Test Core / 8:06 PM to 8:08 PM / 3",
    "Onyx Test Lair / 10:05 PM / 1",
  })
  local W = scene.ns.UI.HistoryWindow
  eq(W.raidSpan({ time = "8:05 PM", lastTime = "8:05 PM" }), "8:05 PM")
  eq(W.raidSpan({}), "")
  eq(text(scene, scene.parts.raidsHead), "NIGHTS AND RAIDS")
  deep_eq(scene.errors, {})
end)

test("Export: off under All raids, Export night or Export raid once one is picked, and the engine is told which", function()
  local scene = setup()
  scene.window.open(vm(scene, nightsLog()))
  local export = scene.parts.exportButton
  eq(text(scene, export), "Export")
  eq(scene.game.state(export).enabled, false)
  press(scene, export)
  deep_eq(scene.calls, {})
  press(scene, scene.parts.raidList.lines[3].frame) -- the night of Dec 9
  eq(#awardLines(scene), 4)
  eq(text(scene, scene.parts.count), "4 of 5 awards")
  eq(text(scene, export), "Export night")
  eq(scene.game.state(export).enabled, true)
  press(scene, export)
  eq(scene.calls[1].kind, "night")
  eq(scene.calls[1].label, "Wed, Dec 9, 2026: Molten Test Core, Onyx Test Lair")
  local _, _, picked = scene.window.shown()
  eq(scene.calls[1].key, picked.key)
  press(scene, scene.parts.raidList.lines[4].frame) -- Molten Test Core of that night
  eq(#awardLines(scene), 3)
  eq(text(scene, export), "Export raid")
  press(scene, export)
  deep_eq({ scene.calls[2].kind, scene.calls[2].label }, { "raid", "Molten Test Core - Wed, Dec 9, 2026, 8:06 PM" })
  is_true(scene.game.state(scene.parts.raidList.lines[4].selected).shown ~= false)
  eq(scene.game.state(scene.parts.raidList.lines[3].selected).shown, false)
  press(scene, scene.parts.raidList.lines[2].frame) -- a night of one raid: exported as a night
  eq(text(scene, export), "Export night")
  press(scene, scene.parts.raidList.lines[1].frame)
  eq(scene.game.state(export).enabled, false)
  deep_eq(scene.errors, {})
end)

test("the Raider dropdown: every winner with a count, a find box, and the pick narrows both lists", function()
  local scene = setup()
  scene.window.open(vm(scene, nightsLog()))
  eq(text(scene, scene.parts.raiderButton), "Raider: All")
  eq(shown(scene, scene.parts.raiderPopup), false)
  press(scene, scene.parts.raiderButton)
  eq(shown(scene, scene.parts.raiderPopup), true)
  deep_eq(choiceLines(scene, scene.parts.raiderList), { "All raiders 5 *", "Bram Tollet 1", "Jorren Ashvale 2", "Mirabel Quint 2" })
  scene.game.state(scene.parts.raiderFind).text = "mir"
  scene.game.fire(scene.parts.raiderFind, "OnTextChanged", true)
  deep_eq(choiceLines(scene, scene.parts.raiderList), { "All raiders 5 *", "Mirabel Quint 2" })
  scene.game.state(scene.parts.raiderFind).text = "quint mir"
  scene.game.fire(scene.parts.raiderFind, "OnTextChanged", true)
  deep_eq(choiceLines(scene, scene.parts.raiderList), { "All raiders 5 *", "Mirabel Quint 2" })
  pressChoice(scene, scene.parts.raiderList, "Mirabel Quint")
  eq(shown(scene, scene.parts.raiderPopup), false)
  eq(text(scene, scene.parts.raiderButton), "Raider: Mirabel Quint")
  deep_eq(awardLines(scene), {
    "Dec 16, 8:05 PM | Mantle of Mock Data | Mirabel Quint | Hollow Test Keep | Awarded",
    "Dec 9, 8:07 PM | Test Blade of Ages | Mirabel Quint | Molten Test Core | Awarded",
  })
  deep_eq(raidLines(scene), {
    "All raids / 2 awards / ",
    "Wed, Dec 16, 2026 / Hollow Test Keep, 8:05 PM / 1",
    "Wed, Dec 9, 2026 / 2 raids, 8:06 PM to 10:05 PM / 1",
    "Molten Test Core / 8:06 PM to 8:08 PM / 1",
  })
  eq(text(scene, scene.parts.count), "2 of 5 awards")
  -- opened again: the find box is empty and the pick is marked
  press(scene, scene.parts.raiderButton)
  eq(text(scene, scene.parts.raiderFind), "")
  eq(choiceLines(scene, scene.parts.raiderList)[4], "Mirabel Quint 2 *")
  -- its button again closes it, and so does picking a night
  press(scene, scene.parts.raiderButton)
  eq(shown(scene, scene.parts.raiderPopup), false)
  press(scene, scene.parts.raiderButton)
  press(scene, scene.parts.raidList.lines[2].frame)
  eq(shown(scene, scene.parts.raiderPopup), false)
  deep_eq(scene.errors, {})
end)

test("the Dates dropdown: the last days count back from today, a month is that month; one dropdown open at a time", function()
  local scene = setup()
  scene.window.open(vm(scene, nightsLog(), { today = dec16(scene) }))
  press(scene, scene.parts.raiderButton)
  press(scene, scene.parts.datesButton)
  eq(shown(scene, scene.parts.raiderPopup), false)
  eq(shown(scene, scene.parts.datesPopup), true)
  deep_eq(choiceLines(scene, scene.parts.datesList), {
    "Any date  *", "Last 7 days ", "Last 30 days ", "Last 90 days ", "December 2026 ",
  })
  pressChoice(scene, scene.parts.datesList, "Last 7 days")
  eq(text(scene, scene.parts.datesButton), "Dates: Last 7 days")
  deep_eq(awardLines(scene), { "Dec 16, 8:05 PM | Mantle of Mock Data | Mirabel Quint | Hollow Test Keep | Awarded" })
  press(scene, scene.parts.datesButton)
  pressChoice(scene, scene.parts.datesList, "December 2026")
  eq(#awardLines(scene), 5)
  press(scene, scene.parts.datesButton)
  pressChoice(scene, scene.parts.datesList, "Any date")
  eq(text(scene, scene.parts.datesButton), "Dates: Any")
  local _, _, _, _, period = scene.window.shown()
  eq(period, nil)
  deep_eq(scene.errors, {})
end)

both("Clear forgets the words, the raider, the dates and the pick; opening again closes a dropdown", function(options)
  local scene = setup(options)
  scene.window.open(vm(scene, nightsLog(), { today = dec16(scene) }))
  press(scene, scene.parts.raidList.lines[3].frame)
  press(scene, scene.parts.raiderButton)
  pressChoice(scene, scene.parts.raiderList, "Jorren Ashvale")
  press(scene, scene.parts.datesButton)
  pressChoice(scene, scene.parts.datesList, "Last 30 days")
  typeSearch(scene, "helm")
  eq(#awardLines(scene), 1)
  press(scene, scene.parts.raiderButton)
  press(scene, scene.parts.clearButton)
  eq(shown(scene, scene.parts.raiderPopup), false)
  eq(#awardLines(scene), 5)
  eq(text(scene, scene.parts.raiderButton), "Raider: All")
  eq(text(scene, scene.parts.datesButton), "Dates: Any")
  eq(text(scene, scene.parts.searchBox), "")
  local _, _, picked, raider, period = scene.window.shown()
  deep_eq({ picked, raider, period }, { nil, nil, nil })
  press(scene, scene.parts.datesButton)
  scene.window.open(vm(scene, nightsLog()))
  eq(shown(scene, scene.parts.datesPopup), false)
end)

test("picking a night far down the list keeps the list where it was scrolled to", function()
  local log = {}
  for n = 1, 30 do log[n] = award(n, { at = WED + n * DAY }) end
  local scene = setup()
  scene.window.open(vm(scene, log))
  for _ = 1, 3 do scene.game.fire(scene.parts.raidList.frame, "OnMouseWheel", -1) end
  local offset = scene.parts.raidList.offset
  is_true(offset > 0)
  local line = scene.parts.raidList.lines[5]
  local day = text(scene, line.day)
  press(scene, line.frame)
  eq(scene.parts.raidList.offset, offset)
  eq(text(scene, line.day), day)
  is_true(scene.game.state(line.selected).shown ~= false)
  eq(#awardLines(scene), 1)
end)

test("a new award while a night is picked: it stays picked, and a night that grows to two raids lists both", function()
  local scene = setup()
  local log = nightsLog()
  scene.window.open(vm(scene, log))
  press(scene, scene.parts.raidList.lines[2].frame) -- Hollow Test Keep, a night of one raid
  log[#log + 1] = award(6, { place = "Onyx Test Lair", at = WED + 7 * DAY + HOUR, item = "Belt of Invented Names" })
  scene.window.update(vm(scene, log))
  local _, _, picked = scene.window.shown()
  eq(picked.kind, "night")
  eq(#picked.raids, 2)
  eq(#awardLines(scene), 2)
  eq(raidLines(scene)[3], "Hollow Test Keep / 8:05 PM / 1")
end)

test("the tooltip ends with who voted for whom when the session had votes, the most votes first; nothing without votes", function()
  local scene = setup()
  local log = twoRaids()
  log[5].votes = {
    { to = "Jorren Ashvale", by = { "Bram Tollet", "Ness Coyle" } },
    { to = "Mirelle Quint", by = { "Orrin Vale" } },
  }
  scene.window.open(vm(scene, log))
  scene.game.fire(scene.parts.awardList.lines[1].frame, "OnEnter")
  local words = tipWords(scene)
  deep_eq({ words[#words - 3], words[#words - 2], words[#words - 1], words[#words] }, {
    "line Votes", "line Jorren Ashvale (2): Bram Tollet, Ness Coyle", "line Mirelle Quint (1): Orrin Vale", "show",
  })
  scene.tips = {}
  scene.game.fire(scene.parts.awardList.lines[2].frame, "OnEnter")
  eq(findCall(scene, "line", "Votes"), nil)
  deep_eq(scene.ns.UI.HistoryWindow.votesLines({}), {})
  deep_eq(scene.errors, {})
end)

-- An award this client only saw in another loot master's session (core/Seen's shape), on Dec 23 unless told.
local function seenAward(n, options)
  options = options or {}
  local at = options.at or (WED + 14 * DAY + n * 60)
  return {
    id = "seen-" .. at .. "-ab1-" .. n, at = at, date = os.date("!%Y-%m-%d", at), itemId = 910000 + n,
    item = options.item or ("Seen Blade " .. n), to = options.to or "Mirabel Quint", place = options.place or "Molten Test Core",
    seen = true, master = "Bram Tollet", sid = "ab1", n = n, status = options.removed and "removed" or nil,
  }
end

test("a raider's history: the awards they saw, and no Export button", function()
  local scene = setup()
  local W = scene.ns.UI.HistoryWindow
  scene.window.open(vm(scene, {}, { exporter = false }))
  eq(text(scene, scene.parts.emptyLine), W.EMPTY)
  eq(shown(scene, scene.parts.exportButton), false)
  scene.window.update(vm(scene, { seenAward(1), seenAward(2, { removed = true }) }, { exporter = false }))
  local lines = awardLines(scene)
  eq(#lines, 2)
  is_true(string.find(lines[1], "Seen Blade 2 | Mirabel Quint | Molten Test Core | Taken back", 1, true) ~= nil)
  is_true(string.find(lines[2], "Seen Blade 1 | Mirabel Quint | Molten Test Core | Awarded", 1, true) ~= nil)
  -- a night picked: still no Export, and a press on the hidden button (were it ever shown) asks nothing
  press(scene, scene.parts.raidList.lines[2].frame)
  eq(shown(scene, scene.parts.exportButton), false)
  press(scene, scene.parts.exportButton)
  deep_eq(scene.calls, {})
  deep_eq(scene.errors, {})
end)

test("an award only seen: the tooltip names the loot master and says Awarded (whether it was given only the loot master knows)", function()
  local scene = setup()
  scene.window.open(vm(scene, { seenAward(1) }, { exporter = false }))
  scene.game.fire(scene.parts.awardList.lines[1].frame, "OnEnter")
  deep_eq(tipWords(scene), {
    "link item:910001", "line  ",
    "pair Winner: Mirabel Quint",
    "pair When: Wed, Dec 23, 2026, 8:06 PM",
    "pair Raid: Molten Test Core - Wed, Dec 23, 2026, 8:06 PM",
    "pair Loot master: Bram Tollet",
    "pair State: Awarded",
    "show",
  })
  eq(scene.ns.UI.HistoryWindow.stateText({ seen = true, removed = true }), "Taken back")
end)

test("a loot master's history holds their awards and the ones they saw; Export is off for a night they only saw", function()
  local scene = setup()
  local W = scene.ns.UI.HistoryWindow
  local log = twoRaids()
  log[#log + 1] = seenAward(1) -- the night of Dec 23: seen only
  log[#log + 1] = seenAward(9, { at = WED + 7 * DAY + 30 * 60 }) -- seen during the loot master's own night of Dec 16
  scene.window.open(vm(scene, log))
  is_true(shown(scene, scene.parts.exportButton))
  eq(#awardLines(scene), 7)
  local export = scene.parts.exportButton
  press(scene, scene.parts.raidList.lines[2].frame) -- Dec 23, seen only
  eq(text(scene, export), "Export night")
  eq(scene.game.state(export).enabled, false)
  press(scene, scene.parts.raidList.lines[3].frame) -- Dec 16: two of the loot master's own and one seen
  eq(#awardLines(scene), 3)
  eq(scene.game.state(export).enabled, true)
  press(scene, export)
  eq(scene.calls[1].kind, "night")
  local history = scene.ns.History.build(log, clock)
  eq(W.hasOwn(history, history.nights[1]), false) -- Dec 23
  eq(W.hasOwn(history, history.nights[2]), true) -- Dec 16
  deep_eq(scene.errors, {})
end)

-------------------------------------------------------------------------------------------------------------------------------
-- Practice awards and the menu of an award (since 0.0.36)
-------------------------------------------------------------------------------------------------------------------------------

-- A practice of two awards on Dec 30, the second taken back.
local function withPractice()
  local log = twoRaids()
  local at = WED + 21 * DAY
  log[#log + 1] = award(6, { at = at, practice = true, session = "s-tpu000-prac", item = "Practice Sword", to = "Jorren Ashvale" })
  log[#log + 1] = award(7, { at = at + 60, practice = true, session = "s-tpu000-prac", item = "Practice Shield", removed = true })
  return log
end

-- The menu's lines on screen, a heading in brackets and the current choice marked with a star.
local function menuLines(scene)
  local lines = {}
  for _, line in ipairs(scene.parts.menuLines) do
    if shown(scene, line.frame) then
      local words = text(scene, line.text)
      if line.entry.heading then words = "[" .. words .. "]" end
      if scene.game.state(line.selected).shown ~= false then words = words .. " *" end
      lines[#lines + 1] = words
    end
  end
  return lines
end

local function rightClick(scene, index) scene.game.fire(scene.parts.awardList.lines[index].frame, "OnClick", "RightButton") end

test("practice awards: listed with the state Practice in orange, in full in the tooltip, and never a reason to export", function()
  local scene = setup()
  local W = scene.ns.UI.HistoryWindow
  local colors = scene.kit.colors
  scene.window.open(vm(scene, withPractice()))
  local lines = awardLines(scene)
  is_true(string.find(lines[1], "Practice Shield | Jorren Ashvale | Molten Test Core | Taken back", 1, true) ~= nil)
  is_true(string.find(lines[2], "Practice Sword | Jorren Ashvale | Molten Test Core | Practice", 1, true) ~= nil)
  local practice = scene.parts.awardList.lines[2]
  deep_eq({ scene.game.state(practice.state).textColor[1], scene.game.state(practice.state).textColor[2] }, { colors.warn[1], colors.warn[2] })
  eq(W.stateText({ practice = true }), "Practice: Awarded, not given yet")
  eq(W.stateText({ practice = true, received = true, givenHow = "in a trade" }), "Practice: Given in a trade")
  eq(W.stateText({ practice = true, removed = true }), "Taken back")
  -- the practice's night: no Export
  press(scene, scene.parts.raidList.lines[2].frame)
  eq(#awardLines(scene), 2)
  eq(scene.game.state(scene.parts.exportButton).enabled, false)
  local history = scene.ns.History.build(withPractice(), clock)
  eq(W.hasOwn(history, history.nights[1]), false)
  eq(W.hasOwn(history, history.nights[2]), true)
  deep_eq(scene.errors, {})
end)

test("the menu of an award, by kind: logged, practice, practice taken back; none for one taken back, one only seen, or a raider", function()
  local W = setup().ns.UI.HistoryWindow
  local function words(entries)
    if not entries then return nil end
    local list = {}
    for _, entry in ipairs(entries) do
      list[#list + 1] = (entry.heading and "[" or "") .. entry.text .. (entry.heading and "]" or "") .. (entry.checked and " *" or "")
    end
    return list
  end
  deep_eq(words(W.menu({ decision = "council" })), { "Change winner", "[Decided by]", "Council *", "Roll", "Other", "Take back" })
  deep_eq(words(W.menu({ decision = "roll", practice = true }, 3)),
    { "Log this practice", "Change winner", "[Decided by]", "Council", "Roll *", "Other", "Delete", "Delete this practice (3)" })
  deep_eq(words(W.menu({ practice = true }, 1)), { "Log this practice", "Change winner", "[Decided by]", "Council", "Roll", "Other", "Delete" })
  deep_eq(words(W.menu({ practice = true, removed = true }, 2)), { "Delete", "Delete this practice (2)" })
  eq(W.menu({ removed = true }), nil)
  eq(W.menu({ seen = true }), nil)
  local scene = setup()
  scene.window.open(vm(scene, withPractice(), { exporter = false }))
  rightClick(scene, 2)
  eq(shown(scene, scene.parts.menu), false)
end)

test("a right click opens the menu at the award; a choice tells the engine, a click elsewhere closes it", function()
  local scene = setup()
  scene.window.open(vm(scene, withPractice()))
  -- the practice award: the whole practice holds two
  rightClick(scene, 2)
  is_true(shown(scene, scene.parts.menu))
  is_true(shown(scene, scene.parts.catcher))
  deep_eq(menuLines(scene),
    { "Log this practice", "Change winner", "[Decided by]", "Council *", "Roll", "Other", "Delete", "Delete this practice (2)" })
  -- a heading does nothing; Roll tells the engine and closes the menu
  press(scene, scene.parts.menuLines[3].frame)
  is_true(shown(scene, scene.parts.menu))
  press(scene, scene.parts.menuLines[5].frame)
  eq(shown(scene, scene.parts.menu), false)
  eq(shown(scene, scene.parts.catcher), false)
  deep_eq(scene.edits, { { "decision", "s-tpt2u0-q4tz-6", "roll" } })
  rightClick(scene, 2)
  press(scene, scene.parts.menuLines[1].frame)
  press(scene, scene.parts.catcher) -- (closed already: nothing)
  rightClick(scene, 2)
  press(scene, scene.parts.menuLines[8].frame)
  deep_eq(scene.edits[2], { "log", "s-tpt2u0-q4tz-6" })
  deep_eq(scene.edits[3], { "deleteAll", "s-tpt2u0-q4tz-6" })
  -- a logged award; a click elsewhere in the window closes the menu and tells nothing
  rightClick(scene, 3)
  deep_eq(menuLines(scene), { "Change winner", "[Decided by]", "Council *", "Roll", "Other", "Take back" })
  press(scene, scene.parts.catcher)
  eq(shown(scene, scene.parts.menu), false)
  eq(#scene.edits, 3)
  -- a left click on a line closes it too; a right click on a line taken back opens nothing
  rightClick(scene, 3)
  scene.game.fire(scene.parts.awardList.lines[4].frame, "OnClick", "LeftButton")
  eq(shown(scene, scene.parts.menu), false)
  local takenBack
  for index, line in ipairs(scene.parts.awardList.lines) do
    if line.row and line.row.removed and not line.row.practice then takenBack = index end
  end
  rightClick(scene, takenBack)
  eq(shown(scene, scene.parts.menu), false)
  deep_eq(scene.errors, {})
end)

test("Change winner: the names the engine gives with a find box, the winner now marked, and a name typed that is not listed", function()
  local scene = setup()
  scene.window.open(vm(scene, withPractice()))
  rightClick(scene, 3) -- Ring of Stand-ins, Jorren Ashvale
  press(scene, scene.parts.menuLines[1].frame)
  eq(shown(scene, scene.parts.menu), false)
  is_true(shown(scene, scene.parts.picker))
  is_true(shown(scene, scene.parts.catcher))
  local function names()
    local list = {}
    for _, line in ipairs(scene.parts.pickerList.lines) do
      if shown(scene, line.frame) then
        list[#list + 1] = text(scene, line.text) .. (scene.game.state(line.selected).shown ~= false and " *" or "")
      end
    end
    return list
  end
  deep_eq(names(), { "Bram Tollet", "Jorren Ashvale *", "Mirabel Quint", "Disenchant", "Guild bank" })
  scene.game.paste(scene.parts.pickerFind, "mir")
  deep_eq(names(), { "mir", "Mirabel Quint" })
  scene.game.paste(scene.parts.pickerFind, "mirabel quint")
  deep_eq(names(), { "Mirabel Quint" })
  scene.game.paste(scene.parts.pickerFind, "Ness Coyle")
  deep_eq(names(), { "Ness Coyle" })
  press(scene, scene.parts.pickerList.lines[1].frame)
  eq(shown(scene, scene.parts.picker), false)
  eq(shown(scene, scene.parts.catcher), false)
  deep_eq(scene.edits, { { "winner", "s-tpt2u0-q4tz-5", "Ness Coyle" } })
  -- from the list
  rightClick(scene, 3)
  press(scene, scene.parts.menuLines[1].frame)
  press(scene, scene.parts.pickerList.lines[4].frame)
  deep_eq(scene.edits[2], { "winner", "s-tpt2u0-q4tz-5", "Disenchant" })
  deep_eq(scene.errors, {})
end)

-------------------------------------------------------------------------------------------------------------------------------
-- The mark, and the menu of a night or a raid (since 0.0.37)
-------------------------------------------------------------------------------------------------------------------------------

-- The award lines marked on screen, by their item.
local function markedLines(scene)
  local list = {}
  for _, line in ipairs(scene.parts.awardList.lines) do
    if shown(scene, line.frame) and shown(scene, line.marked) then list[#list + 1] = text(scene, line.item) end
  end
  return list
end

test("the award right-clicked is marked until its menu, its name list or the engine's question closes", function()
  local scene = setup()
  scene.window.open(vm(scene, withPractice()))
  deep_eq(markedLines(scene), {})
  rightClick(scene, 3) -- Ring of Stand-ins
  deep_eq(markedLines(scene), { "Ring of Stand-ins" })
  eq(scene.window.marked(), "s-tpt2u0-q4tz-5")
  -- a click elsewhere: the menu and the mark go
  press(scene, scene.parts.catcher)
  deep_eq(markedLines(scene), {})
  -- Decided by: done at once
  rightClick(scene, 3)
  press(scene, scene.parts.menuLines[4].frame)
  deep_eq(markedLines(scene), {})
  -- Change winner: marked while the names are listed, then not
  rightClick(scene, 3)
  press(scene, scene.parts.menuLines[1].frame)
  deep_eq(markedLines(scene), { "Ring of Stand-ins" })
  press(scene, scene.parts.pickerList.lines[1].frame)
  deep_eq(markedLines(scene), {})
  rightClick(scene, 3)
  press(scene, scene.parts.menuLines[1].frame)
  press(scene, scene.parts.catcher)
  deep_eq(markedLines(scene), {})
  -- Take back: the engine asks first, and the mark stays until its question closes
  rightClick(scene, 3)
  press(scene, scene.parts.menuLines[6].frame)
  eq(shown(scene, scene.parts.menu), false)
  deep_eq(scene.edits[#scene.edits], { "takeback", "s-tpt2u0-q4tz-5" })
  deep_eq(markedLines(scene), { "Ring of Stand-ins" })
  scene.window.update(vm(scene, withPractice())) -- (a repaint keeps it)
  deep_eq(markedLines(scene), { "Ring of Stand-ins" })
  scene.done()
  deep_eq(markedLines(scene), {})
  -- another right click moves it; a left click on a line takes it away
  rightClick(scene, 3)
  rightClick(scene, 2) -- (the catcher is over the window: this closes the menu first in the game; here it opens the next)
  deep_eq(markedLines(scene), { "Practice Sword" })
  scene.game.fire(scene.parts.awardList.lines[4].frame, "OnClick", "LeftButton")
  deep_eq(markedLines(scene), {})
  deep_eq(scene.errors, {})
end)

-- Molten Test Core, then Onyx Test Lair on Dec 9 (a night of two raids), and Onyx Test Lair a week later.
local function twoRaidNight()
  local log = twoRaids()
  log[#log + 1] = award(8, { place = "Onyx Test Lair", at = WED + 2 * HOUR, item = "Belt of Invented Names", to = "Bram Tollet" })
  return log
end

-- The lines on the left on screen, "day | place" each, and the one picked starred.
local function leftLines(scene)
  local list = {}
  for _, line in ipairs(scene.parts.raidList.lines) do
    if shown(scene, line.frame) then
      list[#list + 1] = text(scene, line.day) .. (shown(scene, line.selected) and " *" or "")
    end
  end
  return list
end

local function rightClickLeft(scene, index) scene.game.fire(scene.parts.raidList.lines[index].frame, "OnClick", "RightButton") end

test("the menu of a night or a raid: Rename for a raid or a night of one raid, Delete this session for each; none for All raids", function()
  local W = setup().ns.UI.HistoryWindow
  local history = setup().ns.History.build(twoRaidNight(), clock)
  local function words(entries)
    if not entries then return nil end
    local list = {}
    for _, entry in ipairs(entries) do list[#list + 1] = entry.text end
    return list
  end
  deep_eq(words(W.groupMenu({ night = history.nights[1] })), { "Rename", "Delete this session" }) -- (one raid)
  deep_eq(words(W.groupMenu({ night = history.nights[2] })), { "Delete this session" }) -- (two raids)
  deep_eq(words(W.groupMenu({ raid = history.raids[2] })), { "Rename", "Delete this session" })
  eq(W.groupMenu({ all = true }), nil)
  eq(W.renamed({ night = history.nights[1] }), history.nights[1].raids[1])
  eq(W.renamed({ night = history.nights[2] }), nil)
end)

test("a right click on a night or a raid picks it and opens its menu; a choice hands the engine its awards and its name", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaidNight()))
  deep_eq(leftLines(scene), { "All raids *", "Wed, Dec 16, 2026", "Wed, Dec 9, 2026", "Molten Test Core", "Onyx Test Lair" })
  -- the night of two raids: picked, and only Delete this session
  rightClickLeft(scene, 3)
  deep_eq(leftLines(scene), { "All raids", "Wed, Dec 16, 2026", "Wed, Dec 9, 2026 *", "Molten Test Core", "Onyx Test Lair" })
  is_true(shown(scene, scene.parts.menu))
  deep_eq(menuLines(scene), { "Delete this session" })
  eq(#awardLines(scene), 4)
  press(scene, scene.parts.menuLines[1].frame)
  eq(shown(scene, scene.parts.menu), false)
  local action, pick = scene.groups[1][1], scene.groups[1][2]
  eq(action, "deleteGroup")
  deep_eq({ pick.kind, pick.count, #pick.ids, pick.name }, { "night", 4, 4, "Wed, Dec 9, 2026: Molten Test Core, Onyx Test Lair" })
  local ids = {}
  for _, id in ipairs(pick.ids) do ids[id] = true end
  deep_eq(ids, { ["s-tpt2u0-q4tz-1"] = true, ["s-tpt2u0-q4tz-2"] = true, ["s-tpt2u0-q4tz-3"] = true, ["s-tpt2u0-q4tz-8"] = true })
  -- a raid: Rename, with the name it has now; its awards, whatever the filters
  typeSearch(scene, "helm")
  rightClickLeft(scene, 3)
  deep_eq(menuLines(scene), { "Rename", "Delete this session" })
  press(scene, scene.parts.menuLines[1].frame)
  pick = scene.groups[2][2]
  deep_eq({ scene.groups[2][1], pick.kind, pick.name, pick.count }, { "rename", "raid", "Molten Test Core", 3 })
  typeSearch(scene, "")
  -- a night of one raid names that raid
  rightClickLeft(scene, 2)
  press(scene, scene.parts.menuLines[1].frame)
  deep_eq({ scene.groups[3][1], scene.groups[3][2].name, scene.groups[3][2].count }, { "rename", "Onyx Test Lair", 2 })
  -- All raids: picked, no menu; a click elsewhere closes a menu and tells nothing
  rightClickLeft(scene, 1)
  eq(shown(scene, scene.parts.menu), false)
  rightClickLeft(scene, 2)
  press(scene, scene.parts.catcher)
  eq(#scene.groups, 3)
  -- a raider: picked, no menu
  local raider = setup()
  raider.window.open(vm(raider, twoRaidNight(), { exporter = false }))
  rightClickLeft(raider, 2)
  eq(shown(raider, raider.parts.menu), false)
  deep_eq(leftLines(raider)[2], "Wed, Dec 16, 2026 *")
  deep_eq(scene.errors, {})
end)

test("a raid renamed stays picked: the raid that begins with the same award is the one", function()
  local scene = setup()
  local log = twoRaidNight()
  scene.window.open(vm(scene, log))
  press(scene, scene.parts.raidList.lines[4].frame) -- Molten Test Core
  for i = 1, 3 do log[i].label = "MC alt run" end
  scene.window.update(vm(scene, log))
  local _, _, selected = scene.window.shown()
  eq(selected.placeText, "MC alt run")
  deep_eq(leftLines(scene), { "All raids", "Wed, Dec 16, 2026", "Wed, Dec 9, 2026", "MC alt run *", "Onyx Test Lair" })
  eq(#awardLines(scene), 3)
end)

test("review fixes: a menu choice after the history was built again acts on the night it was opened for; each question's close unmarks only its award", function()
  local scene = setup()
  local log = twoRaidNight()
  scene.window.open(vm(scene, log))
  rightClickLeft(scene, 3) -- the night of two raids
  scene.window.update(vm(scene, log)) -- (a new award elsewhere, a repaint: the history is built again)
  press(scene, scene.parts.menuLines[1].frame)
  deep_eq({ scene.groups[1][1], scene.groups[1][2].count }, { "deleteGroup", 4 })
  -- a raid renamed meanwhile is still found, by the award it begins with
  rightClickLeft(scene, 4) -- Molten Test Core
  for i = 1, 3 do log[i].label = "MC alt run" end
  scene.window.update(vm(scene, log))
  press(scene, scene.parts.menuLines[1].frame)
  deep_eq({ scene.groups[2][1], scene.groups[2][2].name, scene.groups[2][2].count }, { "rename", "MC alt run", 3 })
  -- gone meanwhile: nothing is asked
  rightClickLeft(scene, 2)
  scene.window.update(vm(scene, { log[1], log[2], log[3], log[6] }))
  press(scene, scene.parts.menuLines[2].frame)
  eq(#scene.groups, 2)
  -- the first question's close does not take the mark of the award asked about next
  local marks = setup()
  marks.window.open(vm(marks, withPractice()))
  rightClick(marks, 3)
  press(marks, marks.parts.menuLines[6].frame) -- Take back: asked
  local firstDone = marks.done
  rightClick(marks, 4)
  press(marks, marks.parts.menuLines[6].frame)
  local second = text(marks, marks.parts.awardList.lines[4].item)
  deep_eq(markedLines(marks), { second })
  firstDone() -- (the first question closed when the second replaced it)
  deep_eq(markedLines(marks), { second })
  marks.done()
  deep_eq(markedLines(marks), {})
end)

test("review fixes: the menu of a night or a raid opens at the line it is on after the list was painted again", function()
  local scene = setup()
  scene.window.open(vm(scene, twoRaidNight()))
  typeSearch(scene, "ring")
  press(scene, scene.parts.raidList.lines[2].frame) -- Dec 16 picked
  typeSearch(scene, "helm") -- Dec 16 stays listed only because it is picked
  local function lineOf(words)
    for i, line in ipairs(scene.parts.raidList.lines) do
      if shown(scene, line.frame) and text(scene, line.day) == words then return i end
    end
  end
  eq(lineOf("Wed, Dec 16, 2026"), 2)
  eq(lineOf("Wed, Dec 9, 2026"), 3)
  rightClickLeft(scene, 3) -- Dec 9: picking it drops Dec 16, so Dec 9 moves up a line
  eq(lineOf("Wed, Dec 16, 2026"), nil)
  eq(lineOf("Wed, Dec 9, 2026"), 2)
  is_true(shown(scene, scene.parts.menu))
  local point = scene.game.state(scene.parts.menu).points[1]
  is_true(point ~= nil)
  eq(point.relativeTo, scene.parts.raidList.lines[2].frame)
end)

test("the lists sit in frames like the Loot session's, and the ROLL column shows a rolled winner's roll (Decided by Roll)", function()
  local scene = setup()
  local log = twoRaids()
  log[4].decision, log[4].roll = "roll", 87
  scene.window.open(vm(scene, log))
  local parts = scene.parts
  local Layout = dofile("tests/support/layout.lua")
  local layout = Layout.new(scene.game)
  -- the frames: around the list of nights and raids, and around the awards with their heads
  local function inside(inner, outer)
    return inner.left >= outer.left - 0.5 and inner.right <= outer.right + 0.5 and inner.top <= outer.top + 0.5 and inner.bottom >= outer.bottom - 0.5
  end
  is_true(inside(layout.rect(parts.raidList.frame), layout.rect(parts.leftWell.ground)))
  is_true(inside(layout.rect(parts.awardList.frame), layout.rect(parts.rightWell.ground)))
  for _, head in ipairs(parts.heads) do is_true(inside(layout.rect(head), layout.rect(parts.rightWell.ground))) end
  eq(#parts.leftWell.edges, 4)
  eq(text(scene, parts.heads[4]), "ROLL")
  local rolls = {}
  for _, line in ipairs(parts.awardList.lines) do
    if shown(scene, line.frame) then rolls[#rolls + 1] = text(scene, line.who) .. " " .. text(scene, line.roll) end
  end
  deep_eq(rolls, { "Jorren Ashvale ", "Bram Tollet 87", "Mirabel Quint ", "Mirabel Quint ", "Jorren Ashvale " })
  local rows = scene.window.shown()
  local lines = scene.ns.UI.HistoryWindow.details(rows[2])
  local found
  for _, pair in ipairs(lines) do
    if pair[1] == "Roll" then found = pair[2] end
  end
  eq(found, "87")
  deep_eq(scene.errors, {})
end)

-- A receipt: Bram's award his addon passed on (core/Collected's shape, as History.merge marks it).
local function receipt(n, options)
  local made = award(n, options)
  made.id, made.session, made.master, made.collected = "s-tpt9zz-k3p9-" .. n, "s-tpt9zz-k3p9", "Bram Tollet", true
  return made
end

test("an officer's receipts: listed as awards are, their loot master in the tooltip, no menu, and Export holds them", function()
  local scene = setup()
  local W = scene.ns.UI.HistoryWindow
  local log = twoRaids()
  log[#log + 1] = receipt(6, { item = "Ring of Receipts", to = "Tobin Ashvale", received = true })
  log[#log + 1] = receipt(7, { place = "Hollow Test Keep", at = WED + 3 * DAY, item = "Helm of Receipts" })
  scene.window.open(vm(scene, log))
  local lines = awardLines(scene)
  eq(#lines, 7)
  is_true(string.find(lines[4], "Ring of Receipts | Tobin Ashvale | Molten Test Core | Given", 1, true) ~= nil)
  local rows = scene.window.shown()
  local ring
  for _, row in ipairs(rows) do
    if row.item == "Ring of Receipts" then ring = row end
  end
  eq(W.menu(ring), nil)
  local details = W.details(ring)
  local master
  for _, pair in ipairs(details) do
    if pair[1] == "Loot master" then master = pair[2] end
  end
  eq(master, "Bram Tollet")
  -- a night of receipts only: Export is on, and it has no menu (nothing in it is this account's to rename or delete)
  local history = scene.ns.History.build(log, clock)
  local keep
  for _, night in ipairs(history.nights) do
    if night.raids[1].placeText == "Hollow Test Keep" then keep = night end
  end
  is_true(W.hasOwn(history, keep))
  eq(W.groupMenu({ night = keep }, true), nil)
  -- a night with both: Delete this session hands over this account's awards, and says how many receipts stay
  deep_eq(leftLines(scene), { "All raids *", "Wed, Dec 16, 2026", "Sat, Dec 12, 2026", "Wed, Dec 9, 2026" })
  rightClickLeft(scene, 3)
  eq(shown(scene, scene.parts.menu), false)
  rightClickLeft(scene, 4)
  deep_eq(menuLines(scene), { "Rename", "Delete this session" })
  press(scene, scene.parts.menuLines[2].frame)
  local pick = scene.groups[1][2]
  deep_eq({ pick.count, pick.others, #pick.ids }, { 3, 1, 3 })
  for _, id in ipairs(pick.ids) do is_true(id ~= "s-tpt9zz-k3p9-6") end
  deep_eq(scene.errors, {})
end)

-- The sync test's awards (build 0.0.49), as History.tests builds them.
local function testAward(n, options)
  local made = award(n, options)
  made.id, made.session, made.master, made.test, made.label = "t-tpt9zz-iiii-" .. n, "t-tpt9zz-iiii", "Bram Tollet", true, "TEST"
  return made
end

test("test awards show only in their TEST night, after the real ones: never under All raids, in the counts or the dropdowns", function()
  local scene = setup()
  local W, History = scene.ns.UI.HistoryWindow, scene.ns.History
  local tests = {
    testAward(11, { at = WED + 30 * 60, item = "Test Item 25", to = "Bram Tollet" }),
    testAward(12, { at = WED + 30 * 60, item = "Test Item 6948", to = "Bram Tollet" }),
    testAward(13, { at = WED + 30 * 60, item = "Test Item 19019", to = "Bram Tollet" }),
  }
  local model = vm(scene, twoRaids())
  model.history.tests = History.tests(tests, clock)
  scene.window.open(model)
  -- All raids: the real awards only, the real count; the TEST night listed after the real nights, its day in orange
  eq(#awardLines(scene), 5)
  eq(text(scene, scene.parts.count), "5 awards")
  eq(text(scene, scene.parts.status), "5 awards since Wed, Dec 9, 2026.")
  deep_eq(raidLines(scene), { "All raids / 5 awards / ", "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 2",
    "Wed, Dec 9, 2026 / Molten Test Core, 8:06 PM / 3", "Wed, Dec 9, 2026 / TEST, 8:35 PM / 3" })
  local testLine = scene.parts.raidList.lines[4]
  local warn = scene.kit.colors.warn
  deep_eq({ scene.game.state(testLine.day).textColor[1], scene.game.state(testLine.day).textColor[2] }, { warn[1], warn[2] })
  -- picked: its awards, Test in orange, the count says test awards; Export off; no menu on a row or on the night
  press(scene, testLine.frame)
  deep_eq(awardLines(scene), { "Dec 9, 8:35 PM | Test Item 19019 | Bram Tollet | TEST | Test",
    "Dec 9, 8:35 PM | Test Item 6948 | Bram Tollet | TEST | Test", "Dec 9, 8:35 PM | Test Item 25 | Bram Tollet | TEST | Test" })
  eq(text(scene, scene.parts.count), "3 test awards")
  eq(scene.game.state(scene.parts.exportButton).enabled, false)
  local rows = scene.window.shown()
  eq(W.menu(rows[1]), nil)
  deep_eq(W.stateColor(rows[1], scene.kit.colors), scene.kit.colors.warn)
  rightClick(scene, 1)
  eq(shown(scene, scene.parts.menu), false)
  rightClickLeft(scene, 4)
  eq(shown(scene, scene.parts.menu), false)
  eq(#scene.edits + #scene.groups + #scene.calls, 0)
  -- the Raider and Dates dropdowns are the real history's: no test winner counted, and no TEST night while one picks (the one
  -- picked is let go)
  press(scene, scene.parts.raiderButton)
  deep_eq(choiceLines(scene, scene.parts.raiderList), { "All raiders 5 *", "Bram Tollet 1", "Jorren Ashvale 2", "Mirabel Quint 2" })
  pressChoice(scene, scene.parts.raiderList, "Bram Tollet")
  deep_eq(raidLines(scene), { "All raids / 1 award / ", "Wed, Dec 16, 2026 / Onyx Test Lair, 8:05 PM / 1" })
  eq(select(3, scene.window.shown()), nil)
  eq(text(scene, scene.parts.count), "1 of 5 awards")
  press(scene, scene.parts.clearButton)
  -- the search finds them too, in their night
  typeSearch(scene, "19019")
  deep_eq(raidLines(scene), { "All raids / 0 awards / ", "Wed, Dec 9, 2026 / TEST, 8:35 PM / 1" })
  -- a history built again keeps the TEST night picked
  typeSearch(scene, "")
  press(scene, scene.parts.raidList.lines[4].frame)
  scene.window.update(model)
  eq(text(scene, scene.parts.count), "3 test awards")
  deep_eq(scene.errors, {})
end)

test("with only test awards, All raids says there are no awards yet and where the test awards are; the TEST night lists them", function()
  local scene = setup()
  local model = vm(scene, {})
  model.history.tests = scene.ns.History.tests({ testAward(1, { at = WED }) }, clock)
  scene.window.open(model)
  eq(text(scene, scene.parts.emptyLine), "No awards yet. Test awards: pick the TEST night.")
  is_true(scene.parts.emptyLine:GetStringWidth() <= scene.parts.emptyLine:GetWidth()) -- (it fits on its line)
  eq(text(scene, scene.parts.status), "")
  -- a search that finds no test award either: no TEST night listed, so the line says only that there are none
  typeSearch(scene, "nothing like this")
  eq(text(scene, scene.parts.emptyLine), "No awards yet.")
  typeSearch(scene, "")
  press(scene, scene.parts.raidList.lines[2].frame)
  eq(#awardLines(scene), 1)
  eq(text(scene, scene.parts.emptyLine), "")
  deep_eq(scene.errors, {})
end)

-- A test session's awards (build 0.0.57), as History.trials builds them.
local function trialAward(n, options)
  local made = award(n, options)
  made.id, made.session, made.trial = "s-tpt9aa-zzzz-" .. n, "s-tpt9aa-zzzz", true
  return made
end

test("a test session's awards: TEST nights before the sync test's, with a menu, their own Export and Delete; the real history is as before", function()
  local scene = setup()
  local W, History = scene.ns.UI.HistoryWindow, scene.ns.History
  local trials = { trialAward(21, { at = WED + 30 * 60, item = "Trial Sword" }), trialAward(22, { at = WED + 31 * 60, item = "Trial Shield" }),
    seenAward(23, { at = WED + 26 * 3600, item = "Seen Trial" }) }
  trials[3].trial = true
  local log = twoRaids()
  log[#log + 1] = trials[1] -- (one that strays in a real list is left out of it)
  local model = vm(scene, History.merge(log, trials, trials))
  model.history.tests = History.join(History.trials(trials, clock), History.tests({ testAward(1, { at = WED + 30 * 60 }) }, clock))
  scene.window.open(model)
  eq(text(scene, scene.parts.count), "5 awards")
  local left = raidLines(scene)
  eq(#left, 6)
  is_true(string.find(left[4], "TEST - Molten Test Core", 1, true) ~= nil)
  is_true(string.find(left[5], "TEST - Molten Test Core", 1, true) ~= nil)
  is_true(string.find(left[6], "/ TEST, 8:35 PM / 1", 1, true) ~= nil)
  -- the loot master's own: Export on, the menus there, Test in the tooltip
  press(scene, scene.parts.raidList.lines[5].frame)
  eq(text(scene, scene.parts.count), "2 test awards")
  eq(scene.game.state(scene.parts.exportButton).enabled, true)
  press(scene, scene.parts.exportButton)
  local pick = scene.calls[#scene.calls]
  deep_eq({ pick.kind, pick.test }, { "night", true })
  local ids = History.idsOf(model.history.tests, pick.kind, pick.key)
  deep_eq({ ids[trials[1].id], ids[trials[2].id], ids[trials[3].id] }, { true, true, nil })
  local rows = scene.window.shown()
  is_true(string.find(W.stateText(rows[1]), "^Test: ") ~= nil)
  local words = {}
  for _, line in ipairs(W.menu(rows[1], 2)) do words[#words + 1] = line.text end
  deep_eq(words, { "Change winner", "Decided by", "Council", "Roll", "Other", "Take back", "Delete", "Delete this test (2)" })
  rightClickLeft(scene, 5)
  deep_eq(menuLines(scene), { "Delete this session" })
  press(scene, scene.parts.menuLines[1].frame)
  local action, group = scene.groups[1][1], scene.groups[1][2]
  deep_eq({ action, group.count, group.test, group.others }, { "deleteGroup", 2, true, 0 })
  -- one only seen: nothing to export; the sync test's: no menu
  press(scene, scene.parts.raidList.lines[4].frame)
  eq(scene.game.state(scene.parts.exportButton).enabled, false)
  press(scene, scene.parts.raidList.lines[6].frame)
  eq(scene.game.state(scene.parts.exportButton).enabled, false)
  rightClickLeft(scene, 6)
  eq(shown(scene, scene.parts.menu), false)
  deep_eq(scene.errors, {})
end)
