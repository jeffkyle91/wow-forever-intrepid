-- The council windows of a loot session: the loot master's window and the answer window, in a practice the loot master runs
-- alone and in a group. The windows are the addon's real code (IntrepidManager/ui/); the models are invented. Invented names only.

local FILES = { "core/Names", "core/Council", "ui/Kit", "ui/SessionPanel", "ui/ResponseFrame" }

return function(story)
  story.describe("Council windows",
    "The loot master's window lists every raider asked: their answer, or Waiting while the session runs and No response after it. "
    .. "Hide no response leaves those rows out. The status line counts the responses logged. In the answer window each item has "
    .. "its own note: Add note opens a small box, and the note shows under the buttons.")

  local function item(n, name, quality, change)
    local data = { n = n, item = "item:" .. (900100 + n), name = name, quality = quality, icon = 134400, counts = { b = 0, u = 0, o = 0, p = 0, total = 0 } }
    for key, value in pairs(change or {}) do data[key] = value end
    return data
  end

  local ITEMS = {
    item(1, "Fixture Bracers of Spirit", 2, { counts = { b = 1, u = 0, o = 0, p = 0, total = 1 }, asked = 1 }),
    item(2, "Lesser Test Potion", 1, { asked = 1 }),
    item(3, "Elixir of Minor Lorem", 1, { asked = 1 }),
  }

  local function panel(model, answers, options)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local kit = ns.UI.Kit.new(options or {})
    local window = ns.UI.SessionPanel.new(kit, { model = function() return model end, rows = function(n) return answers[n] or {} end })
    window.update(model)
    window.show()
    return window, game
  end

  panel({ state = "running", timer = 60, remaining = 43, practice = true, answers = 1, expected = 3, responders = 1, group = 0, items = ITEMS,
    filed = nil }, { [1] = { { who = "(you)", display = "Jorren Ashvale (you)", code = "b", label = "Best in slot", note = "lol" } } })
  story.snap("A practice, running: the loot master answered item 1 and the counter says 1/3 responses logged; no filed line")

  local window = panel({ state = "closed", timer = 60, practice = true, answers = 1, expected = 3, responders = 1, group = 0, items = ITEMS,
    filed = nil }, { [2] = { { who = "(you)", display = "Jorren Ashvale (you)", label = "No response", note = "", missing = true } } })
  window.parts.leftRows[2].frame:GetScript("OnClick")(window.parts.leftRows[2].frame)
  story.snap("After the session: an item nobody answered says No response instead of staying blank")

  local raid = {}
  for i, entry in ipairs({ { "Mirelle Dunmore", "b", "Best in slot", "PRIEST", "my last piece" }, { "Tavian Holt", "u", "Upgrade", "WARRIOR", "" },
      { "Orla Fenwick", "p", "Pass", "MAGE", "" } }) do
    raid[i] = { who = entry[1], code = entry[2], label = entry[3], class = entry[4], note = entry[5] }
  end
  for _, who in ipairs({ { "Brannoc Vale", "HUNTER" }, { "Seren Ashby", "DRUID" } }) do
    raid[#raid + 1] = { who = who[1], label = "Waiting", note = "", class = who[2], missing = true }
  end
  local groupItems = {
    item(1, "Fixture Bracers of Spirit", 4, { counts = { b = 1, u = 1, o = 0, p = 1, total = 3 }, asked = 5 }),
    item(2, "Crown of the Lorem Ones", 4, { counts = { b = 0, u = 2, o = 0, p = 0, total = 2 }, asked = 5 }),
  }
  local groupModel = { state = "running", timer = 90, remaining = 61, answers = 5, expected = 10, responders = 3, hellos = 4, group = 5, items = groupItems,
    filed = { before = "Filed under: ", name = "Molten Test Core", after = ", Wed, Dec 9 (night copied 2 hours ago)" } }
  panel(groupModel, { [1] = raid })
  story.snap("In a group: three answers and two raiders still Waiting; 5/10 responses logged, so the loot master can end it early. "
    .. "Under the status, what the awards are filed under")

  groupModel.waiting, groupModel.answers, groupModel.hellos = { "Brannoc Vale", "Seren Ashby" }, 6, 5
  panel(groupModel, { [1] = raid })
  story.snap("The status line names who still has to answer")

  local everyone, full = {}, {}
  for key, value in pairs(groupModel) do full[key] = value end
  for i, row in ipairs(raid) do
    everyone[i] = row.missing and { who = row.who, code = "p", label = "Pass", class = row.class, note = "" } or row
  end
  full.items = {
    item(1, "Fixture Bracers of Spirit", 4, { counts = { b = 1, u = 1, o = 0, p = 3, total = 5 }, asked = 5 }),
    item(2, "Crown of the Lorem Ones", 4, { counts = { b = 0, u = 2, o = 0, p = 3, total = 5 }, asked = 5 }),
  }
  full.waiting, full.allAnswered, full.answers, full.remaining = {}, true, 10, 38
  panel(full, { [1] = everyone })
  story.snap("Everyone answered with time left: green, so End session can be pressed at once")

  -- a test session (the box Test session), ready and then over
  local trial = { state = "building", timer = 60, items = { item(1, "Fixture Bracers of Spirit", 4), item(2, "Crown of the Lorem Ones", 4) },
    group = 5, hellos = 0, filed = groupModel.filed, test = true }
  panel(trial, {})
  story.snap("Test session ticked before Start: its loot is kept apart from the real loot")

  local dateModel = {}
  for key, value in pairs(groupModel) do dateModel[key] = value end
  dateModel.filed = { before = "Filed under: no raid, only the date (chosen at Start)", after = "" }
  panel(dateModel, { [1] = raid })
  story.snap("The loot master chose No raid at Start (a hand-out the day after, with last week's night loaded): the date only")

  window = panel(groupModel, { [1] = raid })
  window.parts.hideMissing:SetChecked(true)
  window.parts.hideMissing:GetScript("OnClick")(window.parts.hideMissing)
  story.snap("Hide no response ticked: only the answers")

  -- Give items: rolled, then on its way
  local rolledItems = {
    item(1, "Fixture Bracers of Spirit", 4, { counts = { b = 2, u = 0, o = 0, p = 3, total = 5 }, asked = 5 }),
    item(2, "Crown of the Lorem Ones", 4, { counts = { b = 0, u = 2, o = 0, p = 3, total = 5 }, asked = 5 }),
  }
  local rolled = {
    { who = "Mirelle Dunmore", code = "b", label = "Best in slot", class = "PRIEST", note = "", roll = 88, topRoll = true },
    { who = "Tavian Holt", code = "b", label = "Best in slot", class = "WARRIOR", note = "", roll = 41 },
    { who = "Orla Fenwick", code = "p", label = "Pass", class = "MAGE", note = "" },
  }
  local over = { state = "closed", timer = 60, answers = 10, expected = 10, responders = 5, hellos = 5, group = 5, items = rolledItems, decision = "roll",
    canGive = true, wonWaiting = 2, filed = groupModel.filed }
  panel(over, { [1] = rolled })
  story.snap("Decided by Roll, over: Give items gives each item to its top roll; two items won meanwhile wait for the next list")
  over.giving, over.pending = "Giving to Mirelle Dunmore. Both of you press Trade.", 2
  rolled[1].winner = true
  panel(over, { [1] = rolled })
  story.snap("Give items on: the status line says who is next")
  over.giving, over.giveByHand, over.addWon = "Press Next trade.", true, false
  panel(over, { [1] = rolled })
  story.snap("A client that wants a press for each trade; Add what I win off")

  -- the answer window
  local function offers(rows, options, own)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local kit = ns.UI.Kit.new(options or {})
    local model = { master = "you", rows = rows, choices = own and ns.Council.unpackSet(own) or nil }
    local frame = ns.UI.ResponseFrame.new(kit, { model = function() return model end })
    frame.update(model)
    frame.show()
    return frame, game
  end
  local function offer(n, name, quality, change)
    local data = { sid = "k3f9", n = n, count = 3, item = "item:" .. (900100 + n), name = name, quality = quality, icon = 134400, remaining = 42, state = "open" }
    for key, value in pairs(change or {}) do data[key] = value end
    return data
  end
  local ROWS = {
    offer(1, "Fixture Bracers of Spirit", 2, { state = "answered", myCode = "b", myLabel = "Best in slot", note = "lol" }),
    offer(2, "Lesser Test Potion", 1, { note = "for my alt" }),
    offer(3, "Elixir of Minor Lorem", 1),
  }
  offers(ROWS)
  story.snap("The answer window: each item has its own note; one sent with its answer, one waiting for the answer")
  offers({ offer(1, "Fixture Bracers of Spirit", 2, { state = "answered", myCode = "u", myLabel = "Minor upgrade" }), offer(2, "Lesser Test Potion", 1) },
    nil, "b=Need,u=Minor upgrade,o=Greed")
  story.snap("The answer window with the loot master's own answers")
  offers({ offer(1, "Fixture Bracers of Spirit", 2), offer(2, "Lesser Test Potion", 1) }, nil,
    "b=Main spec need,u=Minor upgrade,o=Off-spec,c=Greed,d=Transmog or vend,e=For an alt")
  story.snap("Six answers and Pass, as many to a line as fit")

  local frame = offers(ROWS)
  frame.parts.rows[1].noteButton:GetScript("OnClick")(frame.parts.rows[1].noteButton)
  story.snap("Edit note: the box for that item's note; Save sends the answer again with it")

  offers(ROWS, { density = "roomy" })
  story.snap("The answer window roomy")
end
