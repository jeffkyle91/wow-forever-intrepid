-- The loot history window, in the states a loot master meets: nothing kept yet, a few weeks of raids, one raid picked, a search, a
-- search that finds nothing, the same window roomy and with the flat frame. The window is the addon's real code (IntrepidManager/ui/);
-- the history is built by the real core/History.lua from an invented awards log. Invented names, items and places only.

local FILES = { "core/History", "ui/Kit", "ui/HistoryWindow" }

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

  local function open(options, log, search)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local kit = ns.UI.Kit.new({ density = options and options.density, chrome = options and options.chrome })
    local names = { "Bram Tollet", "Jorren Ashvale", "Mirabel Quint", "Odile Fenwick", "Tavian Marrow", "Disenchant", "Guild bank" }
    local window = ns.UI.HistoryWindow.new(kit, { names = function() return names end })
    window.open({
      history = ns.History.build(log, clock), year = 2026, limit = 10000, search = search,
      today = ns.History.dayNumber(2027, 1, 2),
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
  story.snap("Right click on a logged award: Change winner, Decided by, Take back")

  game.fire(window.parts.menuLines[1].frame, "OnClick", "LeftButton")
  story.snap("Change winner: the names, with a find box")

  game.state(window.parts.pickerFind).text = "Ness Coyle"
  game.fire(window.parts.pickerFind, "OnTextChanged", true)
  story.snap("Change winner: a name typed that is not listed")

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
