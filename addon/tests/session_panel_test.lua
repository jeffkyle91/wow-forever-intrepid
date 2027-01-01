-- The loot master's session window (IntrepidManager/ui/SessionPanel.lua) on the strict stand-in widgets. Invented names and items only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Intact = dofile("tests/support/intact.lua")

local FILES = { "ui/Kit", "ui/SessionPanel" }

local function item(n, change)
  local data = {
    n = n, item = "item:" .. (3000 + n), name = "Thing " .. n, quality = 4, icon = 133000 + n,
    counts = { b = 0, u = 0, o = 0, p = 0, total = 0 },
  }
  for key, value in pairs(change or {}) do data[key] = value end
  return data
end

local function model(state, count, change)
  local items = {}
  for i = 1, count do items[i] = item(i) end
  local data = { state = state, timer = 60, items = items, hellos = 0, group = 2 }
  if state == "running" then data.remaining = 42 data.responders = 0 end
  for key, value in pairs(change or {}) do data[key] = value end
  return data
end

local function answer(who, code, label, note, class)
  return { who = who, code = code, label = label, note = note or "", class = class }
end

-- A window in a fresh game. scene.model and scene.answers (by item number) are what the callbacks give; scene.calls records the rest.
local function setup(options)
  options = options or {}
  local game = StockTemplates.install(UI.new())
  local scene = { game = game, calls = {}, errors = {}, tips = {}, model = options.model or model("none", 0), answers = options.answers or {} }
  game.env.GameTooltip = {
    SetOwner = function(_, owner, anchor) scene.tips[#scene.tips + 1] = { "owner", owner, anchor } end,
    SetHyperlink = function(_, link) scene.tips[#scene.tips + 1] = { "link", link } end,
    SetText = function(_, words) scene.tips[#scene.tips + 1] = { "text", words } end,
    AddLine = function(_, words) scene.tips[#scene.tips + 1] = { "line", words } end,
    Show = function() scene.tips[#scene.tips + 1] = { "show" } end,
    Hide = function() scene.tips[#scene.tips + 1] = { "hide" } end,
  }
  local ns = {}
  load_core(ns, "Names", "Council")
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  scene.ns = ns
  scene.kit = ns.UI.Kit.new({ density = options.density, onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end })
  local function record(name) return function(...) scene.calls[#scene.calls + 1] = { name, ... } end end
  scene.panel = ns.UI.SessionPanel.new(scene.kit, {
    model = function()
      if type(scene.model) == "function" then return scene.model() end
      return scene.model
    end,
    rows = function(n) return scene.answers[n] or {} end,
    bags = record("bags"), remove = record("remove"), ignore = record("ignore"), start = record("start"), finish = record("finish"), reset = record("reset"),
    award = record("award"), unaward = record("unaward"), trade = record("trade"), versions = record("versions"),
    importNight = record("importNight"), exportAwards = record("exportAwards"), history = record("history"), vote = record("vote"),
    decide = record("decide"),
  })
  scene.parts = scene.panel.parts
  return scene
end

local function state(scene, widget) return scene.game.state(widget) end
local function text(scene, widget) return state(scene, widget).text end
local function enabled(scene, widget) return state(scene, widget).enabled ~= false end
local function shown(scene, widget) return scene.game.visible(widget) end
local function press(scene, widget) scene.game.fire(widget, "OnClick", "LeftButton") end

test("the sentences: before the start, running, over; and the counts", function()
  local SessionPanel = setup().ns.UI.SessionPanel
  eq(SessionPanel.statusText(model("none", 0)), "Nothing queued yet.")
  eq(SessionPanel.statusText(model("building", 1)), "1 item queued. The timer is 60 seconds.")
  eq(SessionPanel.statusText(model("building", 3, { timer = 90 })), "3 items queued. The timer is 90 seconds.")
  eq(SessionPanel.statusText(model("running", 3, { responders = 2, hellos = 5, group = 8 })), "Running - 42 s left - 2 answered - 5 of 8 have the addon")
  eq(SessionPanel.statusText(model("running", 3, { group = 0 })), "Running - 42 s left - 0 answered")
  eq(SessionPanel.statusText(model("running", 3, { practice = true, responders = 1, group = 0 })), "Practice - Running - 42 s left - 1 answered")
  eq(SessionPanel.statusText(model("running", 3, { practice = true, hellos = 0, group = 8 })), "Practice - Running - 42 s left - 0 answered")
  eq(SessionPanel.statusText(model("closed", 3, { responders = 4 })), "Over - 4 answered")
  eq(SessionPanel.statusText(model("closed", 3, { practice = true, responders = 1 })), "Practice - Over - 1 answered")
  eq(SessionPanel.countsText({ b = 1, u = 2, o = 0, p = 3, total = 6 }), "BiS 1   Upgrade 2   Off-spec 0   Pass 3")
  eq(SessionPanel.countsText(nil), "BiS 0   Upgrade 0   Off-spec 0   Pass 0")
end)

test("with nothing queued it says so, and Start waits", function()
  local scene = setup()
  scene.panel.show()
  eq(text(scene, scene.parts.status), "Nothing queued yet.")
  eq(shown(scene, scene.parts.start), true)
  eq(enabled(scene, scene.parts.start), false)
  eq(shown(scene, scene.parts.finish), false)
  eq(shown(scene, scene.parts.new), false)
  eq(enabled(scene, scene.parts.add), true)
  eq(text(scene, scene.parts.timer), "60")
end)

test("the queue is a row for each item with its picture, its name in the color of its quality and a button to take it out", function()
  local scene = setup({ model = model("building", 3, { timer = 90 }) })
  scene.panel.show()
  local rows = scene.parts.leftRows
  eq(#rows, 3)
  eq(text(scene, rows[1].name), "1. Thing 1")
  local c = scene.ns.UI.Kit.QUALITY_COLORS[4]
  deep_eq(state(scene, rows[1].name).textColor, { c[1], c[2], c[3] })
  eq(state(scene, rows[2].icon.art).texture, 133002)
  eq(shown(scene, rows[1].remove), true)
  eq(text(scene, rows[1].count), "")
  eq(enabled(scene, scene.parts.start), true)
  eq(text(scene, scene.parts.timer), "90")
  eq(text(scene, scene.parts.status), "3 items queued. The timer is 90 seconds.")
  -- the first item is the one whose answers show
  eq(scene.panel.selected(), 1)
  eq(text(scene, scene.parts.answersHead), "ANSWERS - Thing 1")
  eq(shown(scene, rows[1].selected), true)
  eq(shown(scene, rows[2].selected), false)
end)

test("the buttons call what they should: Add from bags, take out, Start with the timer, End, New session", function()
  local scene = setup({ model = model("building", 2) })
  scene.panel.show()
  press(scene, scene.parts.add)
  press(scene, scene.parts.leftRows[2].remove)
  scene.parts.timer:SetText("90")
  press(scene, scene.parts.start)
  deep_eq(scene.calls, { { "bags" }, { "remove", 2 }, { "start", 90 } })
  scene.model = model("running", 2)
  scene.panel.update(scene.model)
  press(scene, scene.parts.finish)
  scene.model = model("closed", 2, { responders = 1 })
  scene.panel.update(scene.model)
  press(scene, scene.parts.new)
  deep_eq({ scene.calls[4], scene.calls[5] }, { { "finish" }, { "reset" } })
end)

test("the Decided by boxes tick the setting (Council when the model has none), and a click on one calls decide", function()
  local scene = setup({ model = model("building", 1, { decision = "roll" }) })
  scene.panel.show()
  local boxes = scene.parts.decisions
  eq(#boxes, 3)
  eq(text(scene, scene.parts.decided), "Decided by")
  deep_eq({ text(scene, boxes[1].label), text(scene, boxes[2].label), text(scene, boxes[3].label) }, { "Council", "Roll", "Other" })
  deep_eq({ boxes[1]:GetChecked(), boxes[2]:GetChecked(), boxes[3]:GetChecked() }, { false, true, false })
  scene.model = model("running", 1, { decision = "council" })
  press(scene, boxes[1])
  deep_eq(scene.calls[#scene.calls], { "decide", "council" })
  deep_eq({ boxes[1]:GetChecked(), boxes[2]:GetChecked(), boxes[3]:GetChecked() }, { true, false, false })
  -- a click on the ticked box keeps it ticked
  press(scene, boxes[1])
  is_true(boxes[1]:GetChecked())
  scene.panel.update(model("closed", 1))
  deep_eq({ boxes[1]:GetChecked(), boxes[2]:GetChecked(), boxes[3]:GetChecked() }, { true, false, false })
  eq(#scene.errors, 0)
end)

test("a timer that is not a number from 5 to 600 is refused in the window and nothing is started", function()
  local scene = setup({ model = model("building", 1) })
  scene.panel.show()
  for _, bad in ipairs({ "4", "601", "abc", "" }) do
    scene.parts.timer:SetText(bad)
    press(scene, scene.parts.start)
    eq(text(scene, scene.parts.status), "The timer is 5 to 600 seconds.")
  end
  eq(#scene.calls, 0)
  scene.parts.timer:SetText("5")
  press(scene, scene.parts.start)
  scene.parts.timer:SetText("600")
  press(scene, scene.parts.start)
  deep_eq(scene.calls, { { "start", 5 }, { "start", 600 } })
end)

test("a click on an item picks it and the answers to it show, in the colors of the raiders' classes and of their claims", function()
  local scene = setup({
    model = model("running", 2, { responders = 3, hellos = 3, group = 3 }),
    answers = {
      [1] = { answer("Selwyn Crake", "b", "Best in slot", "", "WARRIOR"), answer("Mirelle Dunmore", "u", "Upgrade", "my first one", "MAGE") },
      [2] = { answer("Tavian Holt", "p", "Pass") },
    },
  })
  scene.model.items[1].counts = { b = 1, u = 1, o = 0, p = 0, total = 2 }
  scene.panel.show()
  eq(text(scene, scene.parts.answersHead), "ANSWERS - Thing 1")
  eq(text(scene, scene.parts.countsLine), "BiS 1   Upgrade 1   Off-spec 0   Pass 0")
  local rows = scene.parts.rightRows
  eq(#rows, 2)
  eq(text(scene, rows[1].who), "Selwyn Crake")
  deep_eq(state(scene, rows[1].who).textColor, { 0.78, 0.61, 0.43 }) -- a warrior
  deep_eq(state(scene, rows[2].who).textColor, { 0.41, 0.8, 0.94 }) -- a mage
  eq(text(scene, rows[1].claim), "Best in slot")
  local gold = scene.kit.colors.gold
  deep_eq(state(scene, rows[1].claim).textColor, { gold[1], gold[2], gold[3] })
  local good = scene.kit.colors.good
  deep_eq(state(scene, rows[2].claim).textColor, { good[1], good[2], good[3] })
  eq(text(scene, rows[2].note), "my first one")
  eq(text(scene, scene.parts.leftRows[1].count), "2")
  -- the second item
  press(scene, scene.parts.leftRows[2].frame)
  eq(scene.panel.selected(), 2)
  eq(text(scene, scene.parts.answersHead), "ANSWERS - Thing 2")
  eq(#rows, 2)
  eq(shown(scene, rows[1].frame), true)
  eq(shown(scene, rows[2].frame), false)
  eq(text(scene, rows[1].who), "Tavian Holt")
  local plain = scene.kit.colors.text
  deep_eq(state(scene, rows[1].who).textColor, { plain[1], plain[2], plain[3] }) -- a class the hello did not tell: the plain color
end)

test("while it runs the remove buttons go, End shows, the timer box is locked; when it is over New session shows", function()
  local scene = setup({ model = model("running", 2) })
  scene.panel.show()
  eq(shown(scene, scene.parts.leftRows[1].remove), false)
  eq(shown(scene, scene.parts.start), false)
  eq(shown(scene, scene.parts.finish), true)
  eq(shown(scene, scene.parts.new), false)
  eq(enabled(scene, scene.parts.timer), false)
  eq(enabled(scene, scene.parts.add), false)
  eq(text(scene, scene.parts.status), "Running - 42 s left - 0 answered - 0 of 2 have the addon")
  scene.model = model("closed", 2, { responders = 1 })
  scene.panel.update(scene.model)
  eq(shown(scene, scene.parts.finish), false)
  eq(shown(scene, scene.parts.new), true)
  eq(text(scene, scene.parts.status), "Over - 1 answered")
  scene.model = model("none", 0)
  scene.panel.update(scene.model)
  eq(shown(scene, scene.parts.new), false)
  eq(shown(scene, scene.parts.start), true)
  eq(scene.panel.selected(), nil)
  eq(text(scene, scene.parts.answersHead), "ANSWERS")
end)

test("while the window is shown the time and the answers are read again every second, and nothing runs once it is hidden", function()
  local scene = setup()
  local start = scene.game.clock
  local calls = 0
  scene.model = function()
    calls = calls + 1
    local left = math.max(0, 42 - (scene.game.clock - start))
    return model("running", 1, { remaining = left })
  end
  scene.panel.show()
  eq(text(scene, scene.parts.status), "Running - 42 s left - 0 answered - 0 of 2 have the addon")
  scene.game.advance(1)
  eq(text(scene, scene.parts.status), "Running - 41 s left - 0 answered - 0 of 2 have the addon")
  scene.game.advance(10)
  eq(text(scene, scene.parts.status), "Running - 31 s left - 0 answered - 0 of 2 have the addon")
  scene.panel.hide()
  local before = calls
  scene.game.advance(10)
  eq(calls, before)
end)

test("hovering an item shows its tooltip", function()
  local scene = setup({ model = model("building", 2) })
  scene.panel.show()
  local row = scene.parts.leftRows[2]
  scene.game.fire(row.frame, "OnEnter")
  deep_eq(scene.tips, { { "owner", row.frame, "ANCHOR_RIGHT" }, { "link", "item:3002" }, { "show" } })
  scene.game.fire(row.frame, "OnLeave")
  eq(scene.tips[#scene.tips][1], "hide")
  eq(#scene.errors, 0)
end)

test("the window holds together in every state: inside, no text too wide, no controls overlapping (compact and roomy)", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    for _, state_ in ipairs({ "none", "building", "running", "closed" }) do
      for _, count in ipairs({ 0, 3, 14 }) do
        local answers = {}
        if count > 0 then
          answers[1] = {}
          for i = 1, 20 do answers[1][i] = answer("Raider Number " .. i, "u", "Best in slot", "a fairly long note about the item", "PRIEST") end
          answers[1][2].winner = true
          answers[1][3].winner, answers[1][3].given = true, true
          answers[1][4] = { who = "A Winner Without An Answer", label = "No answer", note = "", winner = true }
        end
        local data = model(state_, count, { responders = 20, hellos = 20, group = 25 })
        for _, entry in ipairs(data.items) do entry.name = "A Rather Long Item Name Indeed" end
        if data.items[1] then data.items[1].winner = "Raider Number 2" end
        if data.items[2] then data.items[2].winner, data.items[2].given = "Raider Number 3", true end
        data.notice = (count == 3 and state_ == "closed") and "2 awarded items are not given yet. Press New session again to drop them." or nil
        local scene = setup({ density = density, model = data, answers = answers })
        scene.panel.show()
        local problems = Intact.problems(scene.game, scene.panel.frame)
        if #problems > 0 then print(density, state_, count, table.concat(problems, "\n")) end
        deep_eq(problems, {})
      end
    end
  end
end)

test("each answer has the picture of the raider's class beside the name, none for a class without one, and the window opens at the top left", function()
  local scene = setup({
    model = model("running", 1, { responders = 3 }),
    answers = { [1] = {
      answer("Selwyn Crake", "b", "Best in slot", "", "WARRIOR"), answer("Orla Finch", "u", "Upgrade", "", "DEATHKNIGHT"), answer("Tavian Holt", "p", "Pass"),
    } },
  })
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(state(scene, rows[1].classIcon).texture, "Interface\\Icons\\ClassIcon_Warrior")
  eq(shown(scene, rows[1].classIcon), true)
  eq(shown(scene, rows[2].classIcon), false) -- a class whose picture was not seen to draw
  eq(shown(scene, rows[3].classIcon), false) -- the hello did not tell the class
  local point = state(scene, scene.panel.frame).points[1]
  eq(point.point, "TOPLEFT")
  eq(point.x, 40)
  eq(point.y, -90)
end)

test("each answer has an Award button while the session runs or is over, and it awards the picked item to that raider", function()
  local answers = { [2] = { answer("Selwyn Crake", "b", "Best in slot", "", "WARRIOR"), answer("Orla Finch", "u", "Upgrade") } }
  local scene = setup({ model = model("running", 3, { responders = 2 }), answers = answers })
  scene.panel.show()
  press(scene, scene.parts.leftRows[2].frame) -- the second item
  local rows = scene.parts.rightRows
  eq(shown(scene, rows[1].award), true)
  eq(text(scene, rows[1].award), "Award")
  eq(shown(scene, rows[1].trade), false) -- nothing is traded before an award
  eq(shown(scene, rows[1].undo), false)
  eq(shown(scene, rows[1].given), false)
  eq(shown(scene, rows[1].winnerBg), false)
  press(scene, rows[2].award)
  press(scene, rows[1].award)
  deep_eq(scene.calls, { { "award", 2, "Orla Finch" }, { "award", 2, "Selwyn Crake" } })
  scene.model = model("closed", 3, { responders = 2 })
  scene.panel.update(scene.model)
  eq(shown(scene, rows[1].award), true) -- still, when the session is over
  scene.model = model("building", 3)
  scene.panel.update(scene.model)
  scene.answers[2] = { answer("Selwyn Crake", "b", "Best in slot") }
  scene.panel.update(scene.model)
  eq(shown(scene, rows[1].award), false) -- nothing to award before the session starts
end)

test("the winner's row is marked and has Trade and an x that takes the award back; the others can still be awarded the item", function()
  local winner = answer("Orla Finch", "u", "Upgrade")
  winner.winner = true
  local answers = { [1] = { answer("Selwyn Crake", "b", "Best in slot", "", "WARRIOR"), winner } }
  local data = model("running", 2, { responders = 2, pending = 1 })
  data.items[1].winner = "Orla Finch"
  local scene = setup({ model = data, answers = answers })
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(shown(scene, rows[1].award), true)
  eq(shown(scene, rows[1].winnerBg), false)
  eq(shown(scene, rows[2].award), false)
  eq(shown(scene, rows[2].trade), true)
  eq(text(scene, rows[2].trade), "Trade")
  eq(shown(scene, rows[2].undo), true)
  eq(text(scene, rows[2].undo), "x")
  eq(shown(scene, rows[2].winnerBg), true)
  eq(shown(scene, rows[2].given), false)
  press(scene, rows[2].trade)
  press(scene, rows[2].undo)
  deep_eq(scene.calls, { { "trade", "Orla Finch" }, { "unaward", 1 } })
  eq(text(scene, scene.parts.leftRows[1].count), "won")
  local gold = scene.kit.colors.gold
  deep_eq(state(scene, scene.parts.leftRows[1].count).textColor, { gold[1], gold[2], gold[3] })
  eq(text(scene, scene.parts.leftRows[2].count), "0")
  eq(text(scene, scene.parts.status), "Running - 42 s left - 2 answered - 0 of 2 have the addon - 1 awarded")
end)

test("once the trade went through the winner's row says given, nobody else can be awarded that item, and the list says given", function()
  local winner = answer("Orla Finch", "u", "Upgrade")
  winner.winner, winner.given = true, true
  local answers = { [1] = { answer("Selwyn Crake", "b", "Best in slot"), winner } }
  local data = model("closed", 2, { responders = 2, pending = 0 })
  data.items[1].winner, data.items[1].given = "Orla Finch", true
  local scene = setup({ model = data, answers = answers })
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(shown(scene, rows[1].award), false)
  eq(shown(scene, rows[2].award), false)
  eq(shown(scene, rows[2].trade), false)
  eq(shown(scene, rows[2].undo), false)
  eq(shown(scene, rows[2].given), true)
  eq(text(scene, rows[2].given), "given")
  eq(shown(scene, rows[2].winnerBg), true)
  eq(text(scene, scene.parts.leftRows[1].count), "given")
  local good = scene.kit.colors.good
  deep_eq(state(scene, scene.parts.leftRows[1].count).textColor, { good[1], good[2], good[3] })
  eq(text(scene, scene.parts.status), "Over - 2 answered")
end)

test("a winner who did not answer shows as a row of their own, and the status counts what still has to be traded", function()
  local winner = { who = "Tavian Holt", label = "No answer", note = "", winner = true }
  local data = model("closed", 2, { responders = 1, pending = 2 })
  data.items[2].winner = "Tavian Holt"
  local scene = setup({ model = data, answers = { [2] = { winner } } })
  scene.panel.show()
  press(scene, scene.parts.leftRows[2].frame)
  local rows = scene.parts.rightRows
  eq(text(scene, rows[1].who), "Tavian Holt")
  eq(text(scene, rows[1].claim), "No answer")
  eq(shown(scene, rows[1].trade), true)
  eq(text(scene, scene.parts.status), "Over - 1 answered - 2 to trade")
end)

test("the warning about awards that are not given yet takes the place of the status line, in red", function()
  local data = model("closed", 2, { responders = 1, pending = 2, notice = "2 awarded items are not given yet. Press New session again to drop them." })
  local scene = setup({ model = data })
  scene.panel.show()
  eq(text(scene, scene.parts.status), "2 awarded items are not given yet. Press New session again to drop them.")
  local bad = scene.kit.colors.bad
  deep_eq(state(scene, scene.parts.status).textColor, { bad[1], bad[2], bad[3] })
  scene.model = model("closed", 2, { responders = 1, pending = 2 })
  scene.panel.update(scene.model)
  eq(text(scene, scene.parts.status), "Over - 1 answered - 2 to trade")
end)

test("the Versions button asks for the version window in every state of the session", function()
  for _, state_ in ipairs({ "none", "building", "running", "closed" }) do
    local scene = setup({ model = model(state_, 1) })
    scene.panel.show()
    eq(text(scene, scene.parts.versions), "Versions")
    eq(shown(scene, scene.parts.versions), true)
    eq(state(scene, scene.parts.versions).enabled ~= false, true)
    press(scene, scene.parts.versions)
    deep_eq(scene.calls, { { "versions" } })
  end
end)

test("the Import night and Export awards buttons ask for their windows in every state of the session", function()
  for _, state_ in ipairs({ "none", "building", "running", "closed" }) do
    local scene = setup({ model = model(state_, 1) })
    scene.panel.show()
    eq(text(scene, scene.parts.importNight), "Import night")
    eq(text(scene, scene.parts.exportAwards), "Export awards")
    eq(shown(scene, scene.parts.importNight), true)
    eq(shown(scene, scene.parts.exportAwards), true)
    press(scene, scene.parts.importNight)
    press(scene, scene.parts.exportAwards)
    deep_eq(scene.calls, { { "importNight" }, { "exportAwards" } })
  end
end)

test("the line above the answers says where the picked item drops, before the start and next to the counts after it", function()
  local SessionPanel
  local scene = setup({ model = model("building", 2) })
  SessionPanel = scene.ns.UI.SessionPanel
  scene.model.items[1].source = "Warden, Test Keep"
  scene.panel.show()
  eq(text(scene, scene.parts.countsLine), "From Warden, Test Keep")
  local running = model("running", 2, { responders = 1, hellos = 1, group = 2 })
  running.items[1].source = "Warden, Test Keep"
  running.items[1].counts = { b = 1, u = 0, o = 0, p = 0, total = 1 }
  scene.model = running
  scene.panel.update(running)
  eq(text(scene, scene.parts.countsLine), "BiS 1   Upgrade 0   Off-spec 0   Pass 0   From Warden, Test Keep")
  press(scene, scene.parts.leftRows[2].frame)
  eq(text(scene, scene.parts.countsLine), "BiS 0   Upgrade 0   Off-spec 0   Pass 0")
  eq(SessionPanel.detailText(nil, nil), "")
  eq(SessionPanel.detailText(nil, ""), "")
  eq(SessionPanel.detailText({ b = 2 }, nil), "BiS 2   Upgrade 0   Off-spec 0   Pass 0")
  eq(#scene.errors, 0)
end)

test("the counter: responses logged out of raiders asked times items, and each item's answers out of the raiders asked", function()
  local SessionPanel = setup().ns.UI.SessionPanel
  eq(SessionPanel.statusText(model("running", 3, { answers = 7, expected = 24, hellos = 5, group = 8 })), "Running - 42 s left - 7/24 responses logged - 5 of 8 have the addon")
  eq(SessionPanel.statusText(model("running", 3, { practice = true, answers = 1, expected = 3, group = 0 })), "Practice - Running - 42 s left - 1/3 responses logged")
  eq(SessionPanel.statusText(model("closed", 3, { answers = 24, expected = 24 })), "Over - 24/24 responses logged")
  eq(SessionPanel.statusText(model("closed", 3, { responders = 2, expected = 0 })), "Over - 2 answered") -- no count: the old words
  eq(SessionPanel.itemCount(item(1, { counts = { total = 2 }, asked = 5 })), "2/5")
  eq(SessionPanel.itemCount(item(1, { counts = { total = 2 } })), "2")
  eq(SessionPanel.itemCount(item(1, { asked = 5, winner = "Mirelle Dunmore" })), "won")
  eq(SessionPanel.itemCount(item(1, { asked = 5, winner = "Mirelle Dunmore", given = true })), "given")
end)

test("raiders who did not answer are listed (Waiting, then No response) unless Hide no response is ticked; a winner always shows", function()
  local answers = { [1] = {
    answer("Mirelle Dunmore", "b", "Best in slot", "lol"),
    { who = "Tavian Holt", label = "No response", note = "", missing = true },
    { who = "(you)", label = "No response", note = "", missing = true, winner = true },
  } }
  local data = model("closed", 1, { answers = 1, expected = 3 })
  data.items[1].asked, data.items[1].counts = 3, { b = 1, u = 0, o = 0, p = 0, total = 1 }
  local scene = setup({ model = data, answers = answers })
  scene.panel.update(data)
  scene.panel.show()
  local rows, parts = scene.parts.rightRows, scene.parts
  eq(text(scene, parts.status), "Over - 1/3 responses logged")
  eq(text(scene, scene.parts.leftRows[1].count), "1/3")
  eq(shown(scene, parts.hideMissing), true)
  eq(shown(scene, rows[2].frame), true)
  eq(text(scene, rows[2].claim), "No response")
  eq(enabled(scene, rows[2].award), true)
  eq(shown(scene, rows[2].award), true) -- a raider who did not answer can still be awarded the item
  -- ticked: the row of the raider who did not answer goes, the winner's stays
  parts.hideMissing:SetChecked(true)
  press(scene, parts.hideMissing)
  eq(shown(scene, rows[1].frame), true)
  eq(text(scene, rows[1].who), "Mirelle Dunmore")
  eq(text(scene, rows[2].who), "(you)")
  eq(shown(scene, rows[3].frame), false)
  -- the next repaint keeps it hidden; unticked, it comes back
  scene.panel.update(data)
  eq(shown(scene, rows[3].frame), false)
  parts.hideMissing:SetChecked(false)
  press(scene, parts.hideMissing)
  eq(shown(scene, rows[3].frame), true)
  eq(#scene.errors, 0)
end)

test("Hide no response is not shown before the start, and a full window of waiting raiders holds together (compact and roomy)", function()
  local scene = setup({ model = model("building", 2) })
  scene.panel.update(scene.model)
  scene.panel.show()
  eq(shown(scene, scene.parts.hideMissing), false)
  for _, density in ipairs({ "compact", "roomy" }) do
    local answers = { [1] = {} }
    for i = 1, 25 do answers[1][i] = { who = "Raider Number " .. i, label = "Waiting", note = "", missing = true } end
    local data = model("running", 14, { practice = true, answers = 312, expected = 350, hellos = 24, group = 25, pending = 3 })
    for _, entry in ipairs(data.items) do entry.asked, entry.name = 25, "A Rather Long Item Name Indeed" end
    local big = setup({ density = density, model = data, answers = answers })
    big.panel.update(data)
    big.panel.show()
    deep_eq(Intact.problems(big.game, big.panel.frame), {})
  end
end)

test("History opens the loot history, beside Export awards", function()
  local scene = setup()
  scene.panel.show()
  eq(scene.game.state(scene.parts.history).text, "History")
  scene.game.fire(scene.parts.history, "OnClick", "LeftButton")
  deep_eq(scene.calls[#scene.calls], { "history" })
end)

test("the votes: the line above the answers says how many of the council voted, and the sentence is left out without a council", function()
  local SessionPanel = setup().ns.UI.SessionPanel
  eq(SessionPanel.votesText(1, 3), "Votes 1 of 3")
  eq(SessionPanel.votesText(nil, 2), "Votes 0 of 2")
  eq(SessionPanel.votesText(1, nil), nil)
  eq(SessionPanel.votesText(0, 0), nil)
  eq(SessionPanel.detailText({ b = 1, u = 0, o = 0, p = 0 }, "Lord Fixture, Test Keep", 1, 2),
    "BiS 1   Upgrade 0   Off-spec 0   Pass 0   Votes 1 of 2   From Lord Fixture, Test Keep")
  eq(SessionPanel.detailText(nil, nil, 1, 2), "") -- before the start, nothing
  local data = model("running", 2, { councilSize = 2 })
  data.items[1].voted = 1
  local scene = setup({ model = data, answers = { [1] = { answer("Orla Finch", "u", "Upgrade") } } })
  scene.panel.update(data)
  scene.panel.show()
  eq(text(scene, scene.parts.countsLine), "BiS 0   Upgrade 0   Off-spec 0   Pass 0   Votes 1 of 2")
  eq(text(scene, scene.parts.headVotes), "VOTES")
end)

test("each answer shows its votes and the Vote button while votes are taken; the most voted is tinted, and the button votes", function()
  local leader = answer("Orla Finch", "u", "Upgrade")
  leader.votes, leader.voters, leader.leader, leader.canVote, leader.mine = 2, { "Bram Tollet", "Jorren Ashvale" }, true, true, true
  local other = answer("Selwyn Crake", "b", "Best in slot")
  other.votes, other.voters, other.canVote = 0, {}, true
  local passed = answer("Tamsin Rook", "p", "Pass")
  passed.votes, passed.voters = 0, {}
  local waiting = { who = "Dell Harrow", label = "Waiting", note = "", missing = true, votes = 0, voters = {} }
  local scene = setup({ model = model("running", 1, { councilSize = 2 }), answers = { [1] = { leader, other, passed, waiting } } })
  scene.panel.update(scene.model)
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(text(scene, rows[1].votes), "2")
  eq(text(scene, rows[1].vote), "Voted")
  eq(shown(scene, rows[1].leaderBg), true)
  eq(text(scene, rows[2].votes), "0")
  eq(text(scene, rows[2].vote), "Vote")
  eq(shown(scene, rows[2].leaderBg), false)
  eq(shown(scene, rows[3].vote), false) -- a Pass is no candidate
  eq(text(scene, rows[4].votes), "") -- nor a raider who has not answered
  eq(shown(scene, rows[4].vote), false)
  press(scene, rows[2].vote)
  press(scene, rows[1].vote)
  deep_eq(scene.calls, { { "vote", 1, "Selwyn Crake" }, { "vote", 1, "Orla Finch" } })
  -- hovering the count tells who voted
  scene.game.fire(rows[1].votesHit, "OnEnter")
  deep_eq({ scene.tips[2], scene.tips[3], scene.tips[4] }, { { "text", "Votes for Orla Finch: 2" }, { "line", "Bram Tollet" }, { "line", "Jorren Ashvale" } })
  scene.tips = {}
  scene.game.fire(rows[2].votesHit, "OnEnter")
  deep_eq(scene.tips[2], { "text", "No votes yet" })
  -- once awarded, the winner's mark takes the place of the tint
  leader.winner = true
  scene.panel.update(scene.model)
  eq(shown(scene, rows[1].leaderBg), false)
  eq(shown(scene, rows[1].winnerBg), true)
  deep_eq(scene.errors, {})
end)

test("a full window of answers with votes and Vote buttons holds together (compact and roomy)", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    local answers = { [1] = {} }
    for i = 1, 20 do
      local row = answer("Raider Number " .. i, "u", "Best in slot", "a fairly long note about the item", "PRIEST")
      row.votes, row.voters, row.canVote, row.leader, row.mine = 12, {}, true, i == 1, i == 2
      answers[1][i] = row
    end
    answers[1][3].winner = true
    local scene = setup({ density = density, model = model("running", 3, { councilSize = 12 }), answers = answers })
    scene.model.items[1].voted = 12
    scene.panel.update(scene.model)
    scene.panel.show()
    local problems = Intact.problems(scene.game, scene.panel.frame)
    if #problems > 0 then print(density, table.concat(problems, "\n")) end
    deep_eq(problems, {})
  end
end)

test("while the pointer is over the answers each raider keeps their row: a new answer joins at the bottom, and Award hits who was there", function()
  local scene = setup({ model = model("running", 1), answers = { [1] = {
    answer("Selwyn Crake", "b", "Best in slot"), answer("Orla Finch", "u", "Upgrade"),
  } } })
  scene.panel.update(scene.model)
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(text(scene, rows[2].who), "Orla Finch")
  scene.game.state(scene.parts.rightList.frame).mouseOver = true -- the loot master moves to Orla's Award button
  table.insert(scene.answers[1], 2, answer("Bryce Tallow", "b", "Best in slot")) -- a better answer sorts above Orla
  scene.panel.update(scene.model)
  eq(text(scene, rows[2].who), "Orla Finch")
  eq(text(scene, rows[3].who), "Bryce Tallow")
  scene.game.fire(rows[2].award, "OnClick", "LeftButton")
  deep_eq(scene.calls[#scene.calls], { "award", 1, "Orla Finch" })
  -- the pointer leaves: the best claim first again
  scene.game.state(scene.parts.rightList.frame).mouseOver = false
  scene.panel.update(scene.model)
  eq(text(scene, rows[2].who), "Bryce Tallow")
  eq(text(scene, rows[3].who), "Orla Finch")
end)

-- The line that says what the session's awards are filed under (the loot owner's decision 1a of 2026-11-15)

local LONG_RAID = "The Exceedingly Long Named Raid of the Fixture Kingdom Under the Mountain of Many Many Samples and Stand-ins Again"

test("the filed line sits under the status line: what the awards are filed under, before the start in the warning color when Start will ask", function()
  local filed = { before = "Filed under: ", name = "Molten Core", after = ", Wed, Dec 9 (night copied 3 days ago)" }
  local scene = setup({ model = model("building", 2, { filed = filed, filedWarn = true }) })
  scene.panel.update(scene.model)
  scene.panel.show()
  local SessionPanel = scene.ns.UI.SessionPanel
  eq(SessionPanel.filedText(filed), "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)")
  eq(SessionPanel.filedText(nil), "")
  eq(text(scene, scene.parts.filed), "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)")
  is_true(shown(scene, scene.parts.filed))
  local warn, muted = scene.kit.colors.warn, scene.kit.colors.muted
  deep_eq(state(scene, scene.parts.filed).textColor, { warn[1], warn[2], warn[3] })
  local below = state(scene, scene.parts.filed).points[1].y
  is_true(below < state(scene, scene.parts.status).points[1].y) -- under the status line
  -- running: the session's choice, in the muted color
  scene.model = model("running", 2, { filed = { before = "Filed under: no raid, only the date (chosen at Start)", after = "" } })
  scene.panel.update(scene.model)
  eq(text(scene, scene.parts.filed), "Filed under: no raid, only the date (chosen at Start)")
  deep_eq(state(scene, scene.parts.filed).textColor, { muted[1], muted[2], muted[3] })
  scene.model = model("running", 2, { practice = true, filed = { before = "Practice: nothing is filed", after = "" } })
  scene.panel.update(scene.model)
  eq(text(scene, scene.parts.filed), "Practice: nothing is filed")
  -- no line (no exchange to ask)
  scene.panel.update(model("running", 2))
  eq(text(scene, scene.parts.filed), "")
end)

test("a raid's name too long for the line is cut, never the day or the age; a pipe in it is shown as it is", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    local filed = { before = "Filed under: ", name = LONG_RAID .. LONG_RAID, after = ", Wed, Dec 9 (night copied 23 hours ago)" }
    local scene = setup({ density = density, model = model("closed", 3, { filed = filed, filedWarn = false }) })
    scene.panel.update(scene.model)
    scene.panel.show()
    local shownText = text(scene, scene.parts.filed)
    is_true(string.find(shownText, "^Filed under: The Exceedingly Long") ~= nil)
    is_true(string.find(shownText, "..., Wed, Dec 9 (night copied 23 hours ago)", 1, true) ~= nil)
    is_true(#shownText < #scene.ns.UI.SessionPanel.filedText(filed))
    deep_eq(Intact.problems(scene.game, scene.panel.frame), {})
  end
  local scene = setup({ model = model("building", 1, { filed = { before = "Filed under: ", name = "Core|Two", after = ", Wed, Dec 9" } }) })
  scene.panel.update(scene.model)
  eq(text(scene, scene.parts.filed), "Filed under: Core||Two, Wed, Dec 9")
end)

test("the window with the longest filed lines still holds together, in every state (compact and roomy)", function()
  local lines = {
    { before = "Filed under: no raid, only the date (no night is loaded)", after = "" },
    { before = "Filed under: the raid of Wed, Dec 30 (night copied 23 hours ago)", after = "" },
    { before = "Filed under: no raid, phase 12 (night copied 59 minutes ago)", after = "" },
    { before = "Filed under: ", name = string.sub(LONG_RAID, 1, 120), after = ", Wed, Dec 30 (night copied 59 minutes ago)" },
  }
  for _, density in ipairs({ "compact", "roomy" }) do
    for _, state_ in ipairs({ "none", "building", "running", "closed" }) do
      for _, filed in ipairs(lines) do
        local scene = setup({ density = density, model = model(state_, 3, { filed = filed, filedWarn = state_ == "building", responders = 20, hellos = 20, group = 25 }) })
        scene.panel.update(scene.model)
        scene.panel.show()
        local problems = Intact.problems(scene.game, scene.panel.frame)
        if #problems > 0 then print(density, state_, table.concat(problems, "\n")) end
        deep_eq(problems, {})
        local shownText = text(scene, scene.parts.filed)
        eq(string.sub(shownText, -1), ")") -- the end of the line (the age, or why there is no raid) always shows
      end
    end
  end
end)

-- The pill's words and its color name.
local function pillShows(scene)
  local pill = scene.parts.pill
  if not shown(scene, pill.frame) then return nil end
  return text(scene, pill.label), state(scene, pill.label).textColor
end

local function color(scene, name)
  local c = scene.kit.colors[name]
  return { c[1], c[2], c[3] }
end

test("the state of the session in a pill left of the status line: gray before the start, orange while it runs, green once it is over", function()
  local scene = setup()
  scene.panel.show()
  eq(pillShows(scene), nil) -- nothing queued: no pill, the line starts at the left
  eq(state(scene, scene.parts.status).points[1].x, scene.kit.m.pad)
  local steps = {
    { model("building", 2), "NOT STARTED", "muted" },
    { model("running", 2), "IN PROGRESS", "warn" },
    { model("closed", 2), "COMPLETE", "good" },
  }
  for _, step in ipairs(steps) do
    scene.model = step[1]
    scene.panel.update(scene.model)
    local words, shade = pillShows(scene)
    eq(words, step[2])
    deep_eq(shade, color(scene, step[3]))
    -- the status line moves right of the pill, in the plain text color once the session has started
    eq(state(scene, scene.parts.status).points[1].x, scene.kit.m.pad + scene.parts.pill.width + scene.kit.m.gap * 2)
  end
  deep_eq(state(scene, scene.parts.status).textColor, color(scene, "text"))
  local SessionPanel = scene.ns.UI.SessionPanel
  deep_eq({ SessionPanel.pillState(model("none", 0)), SessionPanel.pillState(model("building", 1)),
    SessionPanel.pillState(model("running", 1)), SessionPanel.pillState(model("closed", 1)) }, { nil, "ready", "progress", "complete" })
  -- everybody answered while time is left: green, before the end
  scene.model = model("running", 2, { allAnswered = true, waiting = {}, answers = 4, expected = 4, hellos = 2, group = 2 })
  for _, data in ipairs(scene.model.items) do data.asked, data.counts = 2, { b = 1, u = 0, o = 0, p = 1, total = 2 } end
  scene.panel.update(scene.model)
  local words, shade = pillShows(scene)
  eq(words, "ALL ANSWERED")
  deep_eq(shade, color(scene, "good"))
  eq(text(scene, scene.parts.status), "Everyone answered - 42 s left")
  deep_eq(state(scene, scene.parts.leftRows[1].count).textColor, color(scene, "good"))
  eq(SessionPanel.statusText(model("running", 2, { waiting = { "Bram Tollet", "you" }, answers = 2, expected = 4, hellos = 2, group = 2 })),
    "Running - 42 s left - 2/4 responses logged - waiting for Bram Tollet, you")
  eq(SessionPanel.stillText({ waiting = { "A", "B", "C", "D", "E" } }), " - waiting for A, B, C +2")
  -- a warning still takes the line, in red, beside the pill
  scene.model = model("closed", 2, { notice = "2 awarded items are not given yet." })
  scene.panel.update(scene.model)
  eq(text(scene, scene.parts.status), "2 awarded items are not given yet.")
  deep_eq(state(scene, scene.parts.status).textColor, color(scene, "bad"))
  deep_eq(scene.errors, {})
end)

test("the items and the answers each sit in a framed box, so an empty list is never one black area", function()
  local scene = setup()
  scene.panel.show()
  for _, well in ipairs({ scene.parts.leftWell, scene.parts.rightWell }) do
    eq(#well.edges, 4)
    is_true(shown(scene, well.ground))
    deep_eq(state(scene, well.ground).color, scene.kit.colors.side)
  end
  -- the left box holds the item list; the right one the column heads and the answers
  local left = state(scene, scene.parts.leftWell.ground)
  eq(left.width, state(scene, scene.parts.leftList.frame).width)
  is_true(state(scene, scene.parts.rightWell.ground).points[1].x > left.points[1].x + left.width)
  deep_eq(scene.errors, {})
end)

test("the loot master's own row shows the name and (you); Award still names the row the session knows", function()
  local own = answer("(you)", "b", "Best in slot")
  own.display = "Jorren Ashvale (you)"
  local other = answer("Mirelle Dunmore", "u", "Upgrade")
  other.display = "Mirelle Dunmore"
  local scene = setup({ model = model("running", 1), answers = { [1] = { own, other } } })
  scene.panel.show()
  local rows = scene.parts.rightRows
  eq(text(scene, rows[1].who), "Jorren Ashvale (you)")
  eq(text(scene, rows[2].who), "Mirelle Dunmore")
  press(scene, rows[1].award)
  deep_eq(scene.calls[#scene.calls], { "award", 1, "(you)" })
  -- a row without the shown name (an older model) shows who it is
  local plain = setup({ model = model("running", 1), answers = { [1] = { answer("Bram Tollet", "o", "Off-spec") } } })
  plain.panel.show()
  eq(text(plain, plain.parts.rightRows[1].who), "Bram Tollet")
end)

test("a long name keeps (you) whole: the name is cut, never the mark", function()
  local own = answer("(you)", "b", "Best in slot")
  own.display = "Ysoldenraine Thistlewhisper-Longrealmname (you)"
  local scene = setup({ model = model("running", 1), answers = { [1] = { own } } })
  scene.panel.show()
  local words = text(scene, scene.parts.rightRows[1].who)
  eq(string.sub(words, -6), " (you)")
  is_true(string.find(words, "...", 1, true) ~= nil)
  deep_eq(Intact.problems(scene.game, scene.panel.frame), {})
end)

test("Decided by Roll: the ROLL column shows each raider's roll, the top one in green; it stays hidden while the item has none", function()
  local scene = setup({ model = model("closed", 1, { responders = 3 }), answers = {
    [1] = {
      { who = "Bram Tollet", code = "b", label = "Best in slot", note = "", roll = 87, topRoll = true },
      { who = "Mirelle Dunmore", code = "u", label = "Upgrade", note = "", roll = 54 },
      { who = "Ness Coyle", code = "p", label = "Pass", note = "" },
    },
  } })
  scene.panel.show()
  local rows = scene.parts.rightRows
  is_true(shown(scene, scene.parts.headRoll))
  eq(text(scene, scene.parts.headRoll), "ROLL")
  deep_eq({ text(scene, rows[1].roll), text(scene, rows[2].roll), text(scene, rows[3].roll) }, { "87", "54", "" })
  deep_eq(state(scene, rows[1].roll).textColor, { 0.27, 1, 0.4 })
  local plain = scene.kit.colors.text
  deep_eq(state(scene, rows[2].roll).textColor, { plain[1], plain[2], plain[3] })
  scene.answers[1] = { { who = "Bram Tollet", code = "b", label = "Best in slot", note = "" } }
  scene.panel.update(scene.model)
  eq(shown(scene, scene.parts.headRoll), false)
  deep_eq(scene.errors, {})
end)

test("Ignore is on every item before the start, where the count shows after it; a press names the item", function()
  local scene = setup({ model = model("building", 2) })
  scene.panel.show()
  local row = scene.parts.leftRows[2]
  eq(shown(scene, row.ignore), true)
  eq(text(scene, row.ignore), "Ignore")
  press(scene, row.ignore)
  deep_eq(scene.calls, { { "ignore", 2 } })
  scene.model = model("running", 2)
  scene.panel.update(scene.model)
  eq(shown(scene, row.ignore), false)
end)
