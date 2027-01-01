-- The loot history window, in the states a loot master meets: nothing kept yet, a few weeks of raids, one raid picked, a search, a
-- search that finds nothing, the same window roomy and with the flat frame. The window is the addon's real code (IntrepidManager/ui/);
-- the history is built by the real core/History.lua from an invented awards log. Invented names, items and places only.

local FILES = { "core/History", "ui/Kit", "ui/HistoryWindow", "ui/Confirm" }

return function(story)
  story.describe("Loot history",
    "Every award made as loot master on this account, across all dates. Left, the nights (an evening of loot, wherever it was) "
    .. "with their raids under them; right, the awards of the night or raid picked. The search takes a player, an item, a dungeon "
    .. "or raid, or a date; the Raider and Dates dropdowns narrow it further; Export copies one night or raid for the Raid Desk.")

  local WED = 1796846700 -- 2026-12-09 20:05 UTC, a Wednesday
  local DAY, HOUR = 86400, 3600
  local PLAYERS = { "Jorren Ashvale", "Mirabel Quint", "Bram Tollet", "Tavian Marrow", "Zo\195\171 \195\134rinwald", "Odile Fenwick" }
  local ITEMS = {
    "Cloak of Fixtures", "Test Blade of Ages", "Helm of Samples", "Ring of Stand-ins", "Gauntlets of the Dry Run", "Mantle of Mock Data",
    "Leggings of the Placeholder", "Belt of Invented Names",
  }

  -- Four weeks of Wednesday raids in Molten Test Core, an Onyx Test Lair run after each, and a dungeon run between.
  local function sampleLog()
    local log, n = {}, 0
    local function add(at, place, options)
      n = n + 1
      options = options or {}
      log[#log + 1] = {
        id = "s-tpt2u0-q4tz-" .. n, rev = 1, at = at, date = os.date("!%Y-%m-%d", at), itemId = 900000 + n,
        item = ITEMS[(n % #ITEMS) + 1], to = options.to or PLAYERS[(n % #PLAYERS) + 1], decision = "council",
        delivery = { state = (n % 4 == 0) and "assigned" or "received" }, place = place,
        status = (n % 11 == 0) and "removed" or nil, pseudo = options.pseudo, encounter = options.encounter,
      }
    end
    for week = 0, 3 do
      local start = WED + week * 7 * DAY
      for k = 0, 7 do add(start + k * 15 * 60, "Molten Test Core", { encounter = "Lord Fixture" }) end
      add(start + 2 * HOUR + 30 * 60, "Molten Test Core", { to = "Disenchant", pseudo = "disenchant" })
      for k = 0, 2 do add(start + 3 * HOUR + k * 10 * 60, "Onyx Test Lair") end
      add(start + 3 * DAY + 2 * HOUR, "Hollow Test Keep")
    end
    return log
  end

  local function clock(at) return os.date("!*t", at) end

  -- The same weeks and, on the Saturday after the last, a practice of three awards (one taken back).
  local function withPractice()
    local log = sampleLog()
    local at = WED + 24 * DAY + 2 * HOUR
    for k, name in ipairs({ "Practice Blade", "Practice Shield", "Practice Ring" }) do
      log[#log + 1] = {
        id = "s-tpu5k0-q4tz-" .. k, rev = 1, at = at + k * 60, date = os.date("!%Y-%m-%d", at), itemId = 920000 + k, item = name,
        to = k == 2 and "Guild bank" or "Jorren Ashvale", pseudo = k == 2 and "guild-bank" or nil, decision = "council",
        delivery = { state = "assigned" }, practice = true, session = "s-tpu5k0-q4tz", status = k == 3 and "removed" or nil,
      }
    end
    return log
  end

  -- The same, and two awards of a session named with Custom later that Saturday, both given.
  local function withNamed()
    local log = withPractice()
    local at = WED + 24 * DAY + 3 * HOUR
    for k, name in ipairs({ "Crown of Samples", "Boots of the Dry Run" }) do
      log[#log + 1] = {
        id = "s-tpu7a0-q4tz-" .. k, rev = 1, at = at + k * 60, date = os.date("!%Y-%m-%d", at), itemId = 930000 + k, item = name,
        to = k == 1 and "Jorren Ashvale" or "Mirabel Quint", decision = "council", label = "Alt run with Bram",
        delivery = { state = "received", at = at + k * 60 + 30, how = "manual" }, session = "s-tpu7a0-q4tz",
      }
    end
    return log
  end

  -- The last week's raids only, and three test awards a loot master made with /im sync test (build 0.0.49) after the
  -- dungeon run that Saturday evening, as an officer's addon holds them.
  local function lastWeek()
    local log = {}
    for _, award in ipairs(sampleLog()) do
      if award.at >= WED + 21 * DAY then log[#log + 1] = award end
    end
    return log
  end
  local function syncTests()
    local at = WED + 24 * DAY + 3 * HOUR + 30 * 60
    local list = {}
    for k, item in ipairs({ "Stand-in Sword", "Stand-in Stone", "Stand-in Blade" }) do
      list[k] = {
        id = "t-tpu8b0-k3p9-" .. k, rev = at, session = "t-tpu8b0-k3p9", at = at, date = os.date("!%Y-%m-%d", at), itemId = 910000 + k,
        item = item, to = "Mirabel Quint", decision = "other", label = "TEST", master = "Mirabel Quint", delivery = { state = "assigned" },
        test = true, n = k,
      }
    end
    return list
  end

  local function open(options, log, search)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local kit = ns.UI.Kit.new({ density = options and options.density, chrome = options and options.chrome })
    local names = { "Bram Tollet", "Jorren Ashvale", "Mirabel Quint", "Odile Fenwick", "Tavian Marrow", "Disenchant", "Guild bank" }
    local window = ns.UI.HistoryWindow.new(kit, { names = function() return names end })
    window.kit, window.ns = kit, ns
    local history = ns.History.build(log, clock)
    if options and options.tests then history.tests = ns.History.tests(options.tests, clock) end
    if options and options.trials then history.tests = ns.History.join(ns.History.trials(options.trials, clock), history.tests) end
    window.open({
      history = history, year = 2026, limit = 10000, search = search, today = ns.History.dayNumber(2027, 1, 2),
    })
    return window, game
  end

  open(nil, {})
  story.snap("Nothing kept yet")

  open(nil, sampleLog())
  story.snap("Four weeks of raids: every award, newest first, and the raids on the left")

  local window, game = open(nil, sampleLog())
  game.fire(window.parts.raidList.lines[3].frame, "OnClick", "LeftButton")
  story.snap("A night of two raids picked: all of its awards, and Export night")

  window, game = open(nil, sampleLog())
  game.fire(window.parts.raidList.lines[5].frame, "OnClick", "LeftButton")
  story.snap("One raid of that night picked: its awards only, and Export raid")

  window, game = open(nil, sampleLog())
  game.fire(window.parts.raiderButton, "OnClick", "LeftButton")
  story.snap("The Raider dropdown: every winner with a count, and a find box")

  game.state(window.parts.raiderFind).text = "jor"
  game.fire(window.parts.raiderFind, "OnTextChanged", true)
  story.snap("The Raider dropdown narrowed by its find box")

  for _, line in ipairs(window.parts.raiderList.lines) do
    if game.state(line.text).text == "Jorren Ashvale" then game.fire(line.frame, "OnClick", "LeftButton") end
  end
  story.snap("One raider picked: their awards, and only the nights they won something in")

  window, game = open(nil, sampleLog())
  game.fire(window.parts.datesButton, "OnClick", "LeftButton")
  story.snap("The Dates dropdown: the last days, or a month")

  window, game = open(nil, withPractice())
  story.snap("A practice: its awards say Practice, in orange, and are never exported")

  game.fire(window.parts.awardList.lines[2].frame, "OnClick", "RightButton")
  story.snap("Right click on a practice award: Log this practice, Change winner, Decided by, Delete")

  window, game = open(nil, withPractice())
  game.fire(window.parts.awardList.lines[5].frame, "OnClick", "RightButton")
  story.snap("Right click on a logged award: the award is marked; Change winner, Decided by, Take back")

  game.fire(window.parts.menuLines[1].frame, "OnClick", "LeftButton")
  story.snap("Change winner: the names, with a find box")

  game.state(window.parts.pickerFind).text = "Ness Coyle"
  game.fire(window.parts.pickerFind, "OnTextChanged", true)
  story.snap("Change winner: a name typed that is not listed")

  -- the question Take back asks: the award stays marked behind it
  window, game = open(nil, withPractice())
  game.fire(window.parts.awardList.lines[5].frame, "OnClick", "RightButton")
  game.fire(window.parts.menuLines[6].frame, "OnClick", "LeftButton")
  local line = window.parts.awardList.lines[5].row
  window.ns.UI.Confirm.newChoice(window.kit).ask({ title = "Take back this award?", lines = { line.item .. " - " .. line.to },
    choices = { { id = "yes", label = "Take back" } } }, function() end)
  story.snap("Take back asks first; the award stays marked until the question closes")

  -- a session named with Custom: its own raid, under its name
  window, game = open(nil, withNamed())
  story.snap("A session named with Custom: a raid of its own, under its name")

  game.fire(window.parts.raidList.lines[5].frame, "OnClick", "RightButton")
  story.snap("Right click on a raid on the left: it is picked; Rename, Delete this session")

  window, game = open(nil, withNamed())
  game.fire(window.parts.raidList.lines[5].frame, "OnClick", "LeftButton")
  window.ns.UI.Confirm.newText(window.kit).ask({ title = "Rename", lines = { "2 awards" }, text = "Alt run with Bram",
    maxLetters = 60, confirm = "Rename" }, function() end)
  story.snap("Rename: the name it has now, selected; it goes on each award, to the Raid Desk too")

  window, game = open(nil, withNamed())
  game.fire(window.parts.raidList.lines[5].frame, "OnClick", "LeftButton")
  local typed = window.ns.UI.Confirm.newText(window.kit)
  typed.ask({ title = "Delete this session?", warnings = { "Alt run with Bram: 2 awards" }, lines = { "Type delete this session" },
    text = "", maxLetters = 40, match = "delete this session", confirm = "Delete" }, function() end)
  story.snap("Delete this session: the button is off until the words are typed")

  typed.parts.box:SetText("delete this session")
  game.fire(typed.parts.box, "OnTextChanged", true)
  story.snap("Delete this session: the words typed, the button on")

  -- the sync test (build 0.0.49)
  window, game = open({ tests = syncTests() }, lastWeek())
  story.snap("Test awards (/im sync test, build 0.0.49) on an officer's addon: a TEST night of their own after the real nights, "
    .. "its day in orange, never mixed into the real night of the same evening; All raids, the count and the line under the "
    .. "lists are the real awards only")

  game.fire(window.parts.raidList.lines[6].frame, "OnClick", "LeftButton")
  story.snap("The TEST night picked: the three test awards, Test in orange, the count says test awards; no menu, and Export is "
    .. "off (no export ever holds a test award)")

  -- a test session (build 0.0.57)
  local trials = {}
  for k, made in ipairs(syncTests()) do
    made.test, made.label, made.trial, made.place, made.decision = nil, nil, true, "Practice Hall", "roll"
    made.id, made.session, made.roll = "s-tpu9b0-k3p9-" .. k, "s-tpu9b0-k3p9", 90 - k * 9
    made.delivery = { state = k == 1 and "received" or "assigned", at = made.at + 60, how = "trade" }
    trials[k] = made
  end
  window, game = open({ trials = trials }, lastWeek())
  game.fire(window.parts.raidList.lines[6].frame, "OnClick", "LeftButton")
  story.snap("A test session's night picked (the box Test session): its awards in orange, and Export night copies them as test loot")

  open({ tests = syncTests() }, {})
  story.snap("Test awards and no real award yet (the live sync test, before any raid): the line on the right says where the "
    .. "test awards are; the count stays at the real awards")

  open(nil, sampleLog(), "cloak")
  story.snap("A search for an item: the raids on the left are those with a match, with how many")

  open(nil, sampleLog(), "dec 16")
  story.snap("A search for a date")

  open(nil, sampleLog(), "nobody by this name")
  story.snap("A search that finds nothing")

  open({ density = "roomy" }, sampleLog())
  story.snap("The same window roomy")

  open({ chrome = "flat" }, sampleLog())
  story.snap("The same window with the flat frame")
end
