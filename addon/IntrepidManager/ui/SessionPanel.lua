-- Intrepid Manager: the loot master's session window. Frames only: it shows the model it is given and calls the callbacks it was
-- given; game/CouncilSession keeps the session.
--
-- On the left the items of the session, one line each (picture, name in the color of its quality, how many answered, and before the
-- start a button to take it out); a click picks the item whose answers the right side shows. Below them the status line, the line
-- that says what the session's awards are filed under (none in a practice), the "Decided by" boxes (Council, Roll or Other: how the
-- awards are recorded as decided, a setting that stays until it is changed), the timer, and the button that starts the session. No line
-- explains a control (the loot owner, 2026-11-16). On the right the answers to the picked item, best claim first, each raider's name in the color of their
-- class (the hello tells it), the answer, and the note. While the session runs the times and answers update every second; when it
-- is over the button starts a new one.
--
-- The model (read only; the session builds it):
--   model = {
--     state = "none" | "building" | "running" | "closed", timer = 60, remaining = 42 (running only), responders = 3,
--     hellos = 5, group = 8, pending = 2 (awarded and not given yet), notice = "a warning for the status line" (or nil),
--     practice = true (a practice session, started outside a group: nothing was sent, and its awards are not logged) or nil,
--     answers = 7, expected = 9 (once started: answers so far, and raiders asked times items),
--     waiting = { "Bram Tollet", "you" }, allAnswered = true (while it runs: who still has answers to give, and nobody has),
--     items = { { n, item, name, quality, icon, counts = { b, u, o, p, total }, asked = 3 (once started), winner = "who it was
--                 awarded to", given = true, source = "where it drops: Boss, Dungeon" (or nil), voted = 1 (council members in the
--                 group who voted on it, once started), votingOpen = true (votes are still taken) }, ... },
--     councilSize = 2 (the council members in the group, once started: the loot master always votes),
--     filed = { before, name, after } (what the awards are filed under, game/Exchange's filedParts: "Filed under: " "Molten Core"
--             ", Wed, Dec 9 (night copied 2 hours ago)"; name, the raid's, is cut first when the line is too long) or nil (no line),
--     filedWarn = true (before the start: no night or an old one, so Start asks first; the line is in the warning color),
--     test = true (before the start: "Test session" is ticked; after it: the session is a test),
--     addWon = true ("Add what I win" is ticked), wonWaiting = 2 (won meanwhile: they go on the next list), canGive = true (Give items
--             shows), giving = "what Give items does now" (or nil: off), giveByHand = true (each trade wants a press),
--     decision = "council" | "roll" | "other" (the "Decided by" setting: how every award from now on is recorded as decided),
--   }
--
-- The callbacks (each in pcall):
--   model()               the model as it is now (called every second while the window is shown)
--   rows(n)               the answers to item n: { { who, code, label, note, class, winner, given, votes, voters, mine, leader,
--                         canVote }, ... } (votes: how many; voters: who, shown when the count is hovered; mine: the loot master's
--                         vote; leader: the most votes, the row is tinted gold; canVote: the Vote button shows)
--   vote(n, who)          the Vote button of an answer: the loot master's vote on item n goes to this raider (pressed again, it is
--                         taken back)
--   bags()                the button "Add from bags" was pressed
--   remove(n)             take item n out of the queue
--   ignore(n)             the Ignore button of item n, before the start: off the list, and never on it by itself again
--   start(seconds)        Start was pressed with this timer (the session may ask first what its awards are filed under)
--   finish()              End was pressed
--   reset()               New session was pressed (after the end)
--   award(n, who)         the Award button of an answer: item n goes to this raider (nothing is traded yet)
--   unaward(n)            the x next to the winner: take the award of item n back
--   trade(who)            the Trade button of the winner: trade this raider everything that is awarded to them
--   give()                the Give items button (Stop giving, or Next trade, while it is on)
--   addWon(on)            the "Add what I win" box was clicked
--   test(on)              the "Test session" box was clicked (it can be until the session starts)
--   versions()            the Versions button: ask the group which version of the addon each has, and show the answers
--   importNight()         the Import night button: open the window that takes the night string of the Raid Desk
--   exportAwards()        the Export awards button: open the window with the awards string for the Raid Desk
--   history()             the History button: open the loot history
--   decide(value)         a "Decided by" box was ticked: "council", "roll" or "other" (it stays until it is changed)
--
-- options.dock (optional): build it in a page of the main window instead of a window of its own (kit.window's dock).
--
-- Above the answers, one line says how the picked item was answered once the session runs, how many of the council voted on it, and
-- where it drops when that is known. The answers have a VOTES column: the count (hover for who voted) and the loot master's Vote
-- button while votes are taken; the row with the most votes is tinted gold (on a tie, each of them). The votes are advice: the loot
-- master still presses Award.
--
-- SessionPanel.statusText(model), SessionPanel.countsText(counts), SessionPanel.detailText(counts, source) and
-- SessionPanel.filedText(filed) are the sentences, for the tests.

local _, ns = ...

local SessionPanel = {}
ns.UI = ns.UI or {}
ns.UI.SessionPanel = SessionPanel

local NAME = "IntrepidManagerLootSession"
local VISIBLE = 12
local CLAIM_SHADES = { b = "gold", u = "good", o = "warn", p = "muted" }
-- A raider's name for a cell `width` wide: the player's own ("Jorren Ashvale (you)") is cut in the name, never in "(you)".
local YOU = " (you)"
local function fitName(kit, shown, width)
  shown = tostring(shown or "")
  if #shown > #YOU and string.sub(shown, -#YOU) == YOU then
    return kit.fitAround("", string.sub(shown, 1, -#YOU - 1), YOU, width)
  end
  return kit.fit(shown, width)
end

-- The "Decided by" boxes: the value, the words, and the width of the words.
SessionPanel.DECISIONS = { { "council", "Council", 50 }, { "roll", "Roll", 30 }, { "other", "Other", 38 } }

-- "7/9 responses logged": every raider's answer to every item counts one; a model without the count says how many answered.
function SessionPanel.loggedText(model)
  if type(model.expected) == "number" and model.expected > 0 then
    return (model.answers or 0) .. "/" .. model.expected .. " responses logged"
  end
  return (model.responders or 0) .. " answered"
end

-- " 1 won item is not on the list yet.": before the start; "" without any.
function SessionPanel.lateText(model)
  local late = model.wonWaiting or 0
  if late == 0 then return "" end
  return " " .. late .. (late == 1 and " won item is" or " won items are") .. " not on the list yet."
end

-- " - 2 for the next list": won while this session was on; "" without any.
function SessionPanel.waitingText(model)
  if (model.wonWaiting or 0) == 0 then return "" end
  return " - " .. model.wonWaiting .. " for the next list"
end

-- " - waiting for Bram Tollet, Ness Coyle +2": who still has answers to give, three names at most.
function SessionPanel.stillText(model)
  local names = model.waiting or {}
  if #names == 0 then return "" end
  local text = " - waiting for " .. table.concat(names, ", ", 1, math.min(#names, 3))
  if #names > 3 then text = text .. " +" .. (#names - 3) end
  return text
end

-- "Running - 42 s left - 7/24 responses logged - waiting for Bram Tollet - 5 of 8 have the addon" (the last part unless all have it),
-- then "Everyone answered - 21 s left"; a practice session (started outside a group) begins with "Practice - ", a test with "Test - ".
function SessionPanel.statusText(model)
  local items = #(model.items or {})
  local practice = model.practice and "Practice - " or model.test and "Test - " or ""
  if model.state == "running" then
    local left = string.format("%.0f", model.remaining or 0) .. " s left"
    local text = practice .. (model.allAnswered and ("Everyone answered - " .. left)
      or ("Running - " .. left .. " - " .. SessionPanel.loggedText(model) .. SessionPanel.stillText(model)))
    if not model.practice and (model.hellos or 0) < (model.group or 0) then
      text = text .. " - " .. (model.hellos or 0) .. " of " .. model.group .. " have the addon"
    end
    if (model.pending or 0) > 0 then text = text .. " - " .. model.pending .. " awarded" end
    return text .. SessionPanel.waitingText(model)
  end
  if model.state == "closed" then
    local text = practice .. "Over - " .. SessionPanel.loggedText(model)
    if (model.pending or 0) > 0 then text = text .. " - " .. model.pending .. " to trade" end
    return text .. SessionPanel.waitingText(model)
  end
  if items == 0 then return "Nothing queued yet." .. SessionPanel.lateText(model) end
  return practice .. items .. (items == 1 and " item" or " items") .. " queued. The timer is " .. (model.timer or 60) .. " seconds." .. SessionPanel.lateText(model)
end

-- The pill left of the status line: "progress" while the session runs (orange), "answered" when everybody has answered before the time
-- is up (green), "complete" once it is over (green), "ready" when
-- items are queued and it has not started (gray), nothing with an empty queue.
function SessionPanel.pillState(model)
  if model.state == "running" then return model.allAnswered and "answered" or "progress" end
  if model.state == "closed" then return "complete" end
  if #(model.items or {}) > 0 then return "ready" end
  return nil
end

-- The line that says what the session's awards are filed under, whole: "Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours
-- ago)" (the window cuts the raid's name first when it is too long). "" without one.
function SessionPanel.filedText(filed)
  if type(filed) ~= "table" then return "" end
  return (filed.before or "") .. (filed.name or "") .. (filed.after or "")
end

-- The count at the right of an item in the list: its answers out of the raiders asked ("2/5"), "won" or "given".
function SessionPanel.itemCount(data)
  if data.given then return "given" end
  if data.winner then return "won" end
  local total = (data.counts and data.counts.total) or 0
  if type(data.asked) == "number" and data.asked > 0 then return total .. "/" .. data.asked end
  return tostring(total)
end

-- "BiS 1   Upgrade 2   Off-spec 0   Pass 1", in the words of the session's answers (`choices`, the usual four when nil).
function SessionPanel.countsText(counts, choices)
  counts = counts or {}
  local parts = {}
  for i, choice in ipairs(choices or ns.Council.RESPONSES) do parts[i] = choice.short .. " " .. (counts[choice.code] or 0) end
  return table.concat(parts, "   ")
end

-- "Votes 1 of 2": how many of the council in the group voted on an item; nil without a council.
function SessionPanel.votesText(voted, size)
  if type(size) ~= "number" or size <= 0 then return nil end
  return "Votes " .. (voted or 0) .. " of " .. size
end

-- The line above the answers: the counts (or nothing before the start), how many of the council voted, then where the item drops.
function SessionPanel.detailText(counts, source, voted, size, choices)
  local text = counts and SessionPanel.countsText(counts, choices) or ""
  local votes = counts and SessionPanel.votesText(voted, size)
  if votes then text = text .. "   " .. votes end
  if type(source) == "string" and source ~= "" then
    text = (text ~= "" and (text .. "   ") or "") .. "From " .. source
  end
  return text
end

-- The tooltip of a vote count: who voted for this raider, or that nobody did.
function SessionPanel.showVoters(tip, owner, answer, colors)
  if not answer or answer.missing then return end
  tip:SetOwner(owner, "ANCHOR_RIGHT")
  local voters = answer.voters or {}
  local gold, text = colors.gold, colors.text
  tip:SetText(#voters == 0 and "No votes yet" or ("Votes for " .. tostring(answer.display or answer.who) .. ": " .. #voters), gold[1], gold[2], gold[3])
  for _, voter in ipairs(voters) do tip:AddLine(voter, text[1], text[2], text[3]) end
  tip:Show()
end

function SessionPanel.new(kit, callbacks, options)
  callbacks, options = callbacks or {}, options or {}
  local m, colors = kit.m, kit.colors
  local self = {}

  local function call(name, ...)
    local callback = callbacks[name]
    if callback then return callback(...) end
  end

  -- the numbers everything else is placed by
  local pad, gap, header = m.pad, m.gap, m.header
  local width = 870
  local inner = width - 10 - pad * 2
  local leftWidth = 250
  local rightX = pad + leftWidth + gap * 2
  local rightWidth = inner - leftWidth - gap * 2
  local topRow = m.button
  local listTop = pad + topRow + gap
  local itemRow = m.itemRow
  local listHeight = itemRow * VISIBLE
  local leftRowWidth = leftWidth - m.bar - 2
  local iconSize = itemRow - 4
  local removeSize = itemRow - 4
  local countWidth = 50 -- (the Ignore button too)
  local nameWidth = leftRowWidth - iconSize - removeSize - countWidth - gap * 4
  local countsTop = listTop
  local headsTop = countsTop + header + gap
  local tableTop = headsTop + header
  local tableHeight = listHeight - (tableTop - listTop)
  local rowHeight = m.row
  local statusTop = listTop + listHeight + gap * 2
  local filedTop = statusTop + header + 6 -- (clear of the pill, which is a little taller than the line)
  local decidedTop = filedTop + header + gap
  local barTop = decidedTop + m.check + gap * 2
  local height = barTop + m.button + pad + 28
  local rightRowWidth = rightWidth - m.bar - 2
  local classSize = m.icon
  local whoWidth, claimWidth = 170, 104
  local actionWidth, undoWidth = 52, 18
  local votesWidth, voteWidth = 28, 44
  local rollWidth = 34
  local noteWidth = rightRowWidth - whoWidth - claimWidth - rollWidth - votesWidth - voteWidth - actionWidth - undoWidth - gap * 8
  local votesX = gap + whoWidth + gap + claimWidth + gap + rollWidth + gap + noteWidth + gap

  local window = kit.window({
    name = NAME, title = "Loot session", width = width, height = height, chrome = "clear", anchor = { point = "TOPLEFT", x = 40, y = -90 },
    dock = options.dock,
  })
  local body = window.body

  -- left: the items
  local itemsHead = kit.label(body, "ITEMS", { font = "gold", width = 90 })
  itemsHead:SetPoint("TOPLEFT", pad, -pad - 2)
  local addButton = kit.button(body, "Add from bags", { width = 110 })
  addButton:SetPoint("TOPLEFT", pad + leftWidth - 110, -pad)
  -- the items and the answers each in a framed box (the loot owner, 2026-11-16: never one black area)
  local leftWell = kit.well(body, pad, listTop, leftWidth, listHeight)
  local rightWell = kit.well(body, rightX, headsTop - 4, rightWidth, listTop + listHeight - headsTop + 4)
  local leftList = kit.scrollList(body, leftWidth, listHeight)
  leftList.frame:SetPoint("TOPLEFT", pad, -listTop)

  -- right: the answers
  local versionsWidth = 76
  local answersHeadWidth = rightWidth - versionsWidth - gap
  local answersHead = kit.label(body, "ANSWERS", { font = "gold", width = answersHeadWidth })
  answersHead:SetPoint("TOPLEFT", rightX, -pad - 2)
  local versionsButton = kit.button(body, "Versions", { width = versionsWidth })
  versionsButton:SetPoint("TOPRIGHT", -pad, -pad)
  -- the state of the session: a pill (orange while it runs, green once it is over, gray when queued and not started), then the line
  local pill = kit.pill(body)
  pill.frame:SetPoint("LEFT", body, "TOPLEFT", pad, -(statusTop + math.floor(header / 2)))
  local status = kit.label(body, "", { width = inner })
  status:SetPoint("TOPLEFT", pad, -statusTop)
  local filedLine = kit.label(body, "", { width = inner, color = colors.muted })
  filedLine:SetPoint("TOPLEFT", pad, -filedTop)
  -- "Decided by": three boxes, one ticked (a click on the ticked one keeps it ticked)
  local decidedWidth = 70
  local decidedLabel = kit.label(body, "Decided by", { width = decidedWidth })
  decidedLabel:SetPoint("TOPLEFT", pad, -decidedTop - 2)
  local decisionBoxes, decisionX = {}, pad + decidedWidth + gap
  for _, choice in ipairs(SessionPanel.DECISIONS) do
    local box = kit.check(body, choice[2])
    box.value = choice[1]
    box:SetPoint("TOPLEFT", decisionX, -decidedTop)
    box.label:SetWidth(choice[3])
    decisionX = decisionX + m.check + 2 + choice[3] + gap * 2
    decisionBoxes[#decisionBoxes + 1] = box
  end
  local addWonBox = kit.check(body, "Add what I win")
  addWonBox:SetPoint("TOPLEFT", rightX + rightWidth - 122, -decidedTop) -- (apart from the "Decided by" boxes, under Hide no response)
  local testBox = kit.check(body, "Test session")
  testBox:SetPoint("TOPRIGHT", addWonBox, "TOPLEFT", -104, 0)
  local countsLine = kit.label(body, "", { width = rightWidth })
  countsLine:SetPoint("TOPLEFT", rightX, -countsTop)
  local headWho = kit.label(body, "RAIDER", { color = colors.muted, width = whoWidth })
  headWho:SetPoint("TOPLEFT", rightX + gap, -headsTop)
  local headClaim = kit.label(body, "ANSWER", { color = colors.muted, width = claimWidth })
  headClaim:SetPoint("TOPLEFT", rightX + gap + whoWidth + gap, -headsTop)
  -- (ROLL shows while the item picked has rolls: Decided by Roll)
  local headRoll = kit.label(body, "ROLL", { color = colors.muted, width = rollWidth })
  headRoll:SetPoint("TOPLEFT", rightX + gap + whoWidth + gap + claimWidth + gap, -headsTop)
  headRoll:Hide()
  local headNote = kit.label(body, "NOTE", { color = colors.muted, width = noteWidth })
  headNote:SetPoint("TOPLEFT", rightX + gap + whoWidth + gap + claimWidth + gap + rollWidth + gap, -headsTop)
  local headVotes = kit.label(body, "VOTES", { color = colors.muted, width = votesWidth + gap * 2 })
  headVotes:SetPoint("TOPLEFT", rightX + votesX, -headsTop)
  -- "Hide no response", at the right of the column heads: the raiders who have not answered the item are listed unless it is ticked
  -- (it stays as it is for the login)
  local hideWidth = 122
  local hideMissing = kit.check(body, "Hide no response")
  hideMissing:SetPoint("TOPLEFT", rightX + rightWidth - hideWidth, -headsTop + 1)
  local rightList = kit.scrollList(body, rightWidth, tableHeight)
  rightList.frame:SetPoint("TOPLEFT", rightX, -tableTop)

  -- bottom: the timer and the buttons
  local timerLabel = kit.label(body, "Timer", { width = 40 })
  timerLabel:SetPoint("TOPLEFT", pad, -barTop - 2)
  local timerBox = kit.input(body, { width = 44, maxLetters = 3 })
  timerBox:SetPoint("TOPLEFT", pad + 46, -barTop)
  timerBox:SetText("60")
  local secondsLabel = kit.label(body, "seconds", { width = 60, color = colors.muted })
  secondsLabel:SetPoint("TOPLEFT", pad + 46 + 44 + gap, -barTop - 2)
  local importButton = kit.button(body, "Import night", { width = 92 })
  importButton:SetPoint("TOPLEFT", pad + 46 + 44 + gap + 60 + gap * 3, -barTop)
  local exportButton = kit.button(body, "Export awards", { width = 100 })
  exportButton:SetPoint("TOPLEFT", importButton, "TOPRIGHT", gap, 0)
  local historyButton = kit.button(body, "History", { width = 64 })
  historyButton:SetPoint("TOPLEFT", exportButton, "TOPRIGHT", gap, 0)
  local startButton = kit.button(body, "Start session", { primary = true, width = 110 })
  startButton:SetPoint("TOPRIGHT", -pad, -barTop)
  local endButton = kit.button(body, "End session", { width = 110 })
  endButton:SetPoint("TOPRIGHT", -pad, -barTop)
  local newButton = kit.button(body, "New session", { primary = true, width = 110 })
  newButton:SetPoint("TOPRIGHT", -pad, -barTop)

  local giveButton = kit.button(body, "Give items", { primary = true, width = 100 })
  giveButton:SetPoint("TOPRIGHT", -(pad + 110 + gap), -barTop)

  local leftRows, rightRows = {}, {}
  local current = { state = "none", items = {} }
  local selected

  local function makeLeftRow(index)
    local row = {}
    local frame = CreateFrame("Button", nil, leftList.content)
    frame:SetSize(leftRowWidth, itemRow)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * itemRow)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    row.selected = frame:CreateTexture(nil, "ARTWORK")
    row.selected:SetAllPoints()
    row.selected:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
    row.selected:Hide()
    row.icon = kit.icon(frame, iconSize, 1, nil)
    row.icon:SetPoint("LEFT", gap, 0)
    row.name = kit.label(frame, "", { width = nameWidth })
    row.name:SetPoint("LEFT", row.icon, "RIGHT", gap, 0)
    row.count = kit.label(frame, "", { width = countWidth, justify = "RIGHT", color = colors.muted })
    row.count:SetPoint("LEFT", row.name, "RIGHT", gap, 0)
    row.remove = kit.button(frame, "x", { width = removeSize })
    row.remove:SetHeight(removeSize)
    row.remove:SetPoint("RIGHT", -gap, 0)
    row.ignore = kit.button(frame, "Ignore", { width = countWidth }) -- (where the count shows once it started)
    row.ignore:SetHeight(removeSize)
    row.ignore:SetPoint("LEFT", row.name, "RIGHT", gap, 0)
    frame:SetScript("OnClick", kit.safe(function()
      local data = row.data
      if not data then return end
      selected = data.n
      self.paintRight()
      self.paintLeft()
    end))
    frame:SetScript("OnEnter", kit.safe(function(self_)
      if not row.data then return end
      GameTooltip:SetOwner(self_, "ANCHOR_RIGHT")
      GameTooltip:SetHyperlink(row.data.item)
      GameTooltip:Show()
    end))
    frame:SetScript("OnLeave", kit.safe(function() GameTooltip:Hide() end))
    row.remove:SetScript("OnClick", kit.safe(function()
      if row.data then call("remove", row.data.n) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.ignore:SetScript("OnClick", kit.safe(function()
      if row.data then call("ignore", row.data.n) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.frame = frame
    leftRows[index] = row
    return row
  end

  local function makeRightRow(index)
    local row = {}
    local frame = CreateFrame("Frame", nil, rightList.content)
    frame:SetSize(rightRowWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    -- the most votes: a gold tint (under the winner's mark, which takes its place once the item is awarded)
    row.leaderBg = frame:CreateTexture(nil, "ARTWORK")
    row.leaderBg:SetAllPoints()
    row.leaderBg:SetColorTexture(colors.gold[1], colors.gold[2], colors.gold[3], 0.14)
    row.leaderBg:Hide()
    row.winnerBg = frame:CreateTexture(nil, "ARTWORK")
    row.winnerBg:SetAllPoints()
    row.winnerBg:SetColorTexture(colors.selected[1], colors.selected[2], colors.selected[3], 1)
    row.winnerBg:Hide()
    row.classIcon = frame:CreateTexture(nil, "ARTWORK")
    row.classIcon:SetSize(classSize, classSize)
    row.classIcon:SetPoint("LEFT", gap, 0)
    row.who = kit.label(frame, "", { width = whoWidth - classSize - gap })
    row.who:SetPoint("LEFT", row.classIcon, "RIGHT", gap, 0)
    row.claim = kit.label(frame, "", { width = claimWidth })
    row.claim:SetPoint("LEFT", frame, "LEFT", gap + whoWidth + gap, 0)
    row.roll = kit.label(frame, "", { width = rollWidth })
    row.roll:SetPoint("LEFT", row.claim, "RIGHT", gap, 0)
    row.note = kit.label(frame, "", { width = noteWidth, color = colors.muted })
    row.note:SetPoint("LEFT", row.roll, "RIGHT", gap, 0)
    -- the vote count, with who voted on hover, and the loot master's Vote button
    row.votesHit = CreateFrame("Frame", nil, frame)
    row.votesHit:SetSize(votesWidth, rowHeight)
    row.votesHit:SetPoint("LEFT", frame, "LEFT", votesX, 0)
    row.votesHit:EnableMouse(true)
    row.votes = kit.label(row.votesHit, "", { width = votesWidth })
    row.votes:SetPoint("LEFT", 0, 0)
    row.vote = kit.button(frame, "Vote", { width = voteWidth })
    row.vote:SetHeight(rowHeight - 2)
    row.vote:SetPoint("LEFT", row.votesHit, "RIGHT", gap, 0)
    row.undo = kit.button(frame, "x", { width = undoWidth })
    row.undo:SetHeight(rowHeight - 2)
    row.undo:SetPoint("RIGHT", -gap, 0)
    row.award = kit.button(frame, "Award", { width = actionWidth })
    row.award:SetHeight(rowHeight - 2)
    row.award:SetPoint("RIGHT", row.undo, "LEFT", -gap, 0)
    row.trade = kit.button(frame, "Trade", { width = actionWidth, primary = true })
    row.trade:SetHeight(rowHeight - 2)
    row.trade:SetPoint("RIGHT", row.undo, "LEFT", -gap, 0)
    row.given = kit.label(frame, "given", { width = actionWidth + undoWidth + gap, justify = "RIGHT", color = colors.good })
    row.given:SetPoint("RIGHT", -gap, 0)
    row.award:SetScript("OnClick", kit.safe(function()
      if row.answer and selected then call("award", selected, row.answer.who) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.trade:SetScript("OnClick", kit.safe(function()
      if row.answer then call("trade", row.answer.who) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.undo:SetScript("OnClick", kit.safe(function()
      if row.answer and selected then call("unaward", selected) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.vote:SetScript("OnClick", kit.safe(function()
      if row.answer and selected then call("vote", selected, row.answer.who) end
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
    row.votesHit:SetScript("OnEnter", kit.safe(function(hit) SessionPanel.showVoters(GameTooltip, hit, row.answer, colors) end))
    row.votesHit:SetScript("OnLeave", kit.safe(function() GameTooltip:Hide() end))
    row.frame = frame
    rightRows[index] = row
    return row
  end

  function self.paintLeft()
    local building = current.state == "none" or current.state == "building"
    for i, data in ipairs(current.items) do
      local row = leftRows[i] or makeLeftRow(i)
      row.data = data
      row.frame:Show()
      kit.setIcon(row.icon, data.quality or 1, data.icon)
      local color = ns.UI.Kit.qualityColor(data.quality or 1)
      row.name:SetText(kit.fit(data.n .. ". " .. (data.name or "?"), nameWidth))
      row.name:SetTextColor(color[1], color[2], color[3])
      row.count:SetText(building and "" or SessionPanel.itemCount(data))
      local full = current.state == "running" and not data.winner and (data.asked or 0) > 0 and ((data.counts and data.counts.total) or 0) >= data.asked
      local shade = (data.given or full) and colors.good or (data.winner and colors.gold or colors.muted)
      row.count:SetTextColor(shade[1], shade[2], shade[3])
      row.remove:SetShown(building)
      row.ignore:SetShown(building)
      row.selected:SetShown(selected == data.n)
    end
    for i = #current.items + 1, #leftRows do
      leftRows[i].data = nil
      leftRows[i].frame:Hide()
    end
    leftList.setContentHeight(#current.items * itemRow)
  end

  -- The order of the answers last painted (the selected item's), kept while the pointer is over the list.
  local heldOrder, heldFor
  local function rowKey(answer) return string.lower(tostring(answer.who)) end

  function self.paintRight()
    local data
    for _, item in ipairs(current.items) do
      if item.n == selected then data = item end
    end
    local rows = data and call("rows", data.n) or {}
    answersHead:SetText(data and ("ANSWERS - " .. kit.fit(data.name or "?", answersHeadWidth - 70)) or "ANSWERS")
    local started = current.state ~= "none" and current.state ~= "building"
    countsLine:SetText(data and kit.fit(SessionPanel.detailText(started and (data.counts or {}) or nil, data.source, data.voted,
      current.councilSize, current.choices), rightWidth) or "")
    hideMissing:SetShown(started)
    hideMissing.label:SetShown(started)
    -- with the box ticked, the rows of raiders who have not answered are left out (never the winner's)
    if hideMissing:GetChecked() == true then
      local shown = {}
      for _, answer in ipairs(rows) do
        if not answer.missing or answer.winner then shown[#shown + 1] = answer end
      end
      rows = shown
    end
    -- While the pointer is over the answers every raider keeps their row and a new answer joins at the bottom, so a click on Award
    -- never lands on someone who moved up under it (answers sort best claim first, and arrive at any moment). The order catches up
    -- when the pointer leaves.
    if heldOrder and heldFor == selected and rightList.frame:IsMouseOver() then
      local place, kept, added = {}, {}, {}
      for i, key in ipairs(heldOrder) do place[key] = i end
      for _, answer in ipairs(rows) do
        if place[rowKey(answer)] then kept[#kept + 1] = answer else added[#added + 1] = answer end
      end
      table.sort(kept, function(a, b) return place[rowKey(a)] < place[rowKey(b)] end)
      for _, answer in ipairs(added) do kept[#kept + 1] = answer end
      rows = kept
    end
    heldFor, heldOrder = selected, {}
    for i, answer in ipairs(rows) do heldOrder[i] = rowKey(answer) end
    local tradable = current.state == "running" or current.state == "closed"
    local itemGiven = data ~= nil and data.given
    for i, answer in ipairs(rows) do
      local row = rightRows[i] or makeRightRow(i)
      row.answer = answer
      row.frame:Show()
      -- anyone can be awarded the item until it is given; the winner has Trade and a way to take the award back, then "given"
      row.award:SetShown(tradable and not answer.winner and not itemGiven)
      row.trade:SetShown(tradable and answer.winner and not answer.given or false)
      row.undo:SetShown(tradable and answer.winner and not answer.given or false)
      row.given:SetShown(answer.winner and answer.given or false)
      row.winnerBg:SetShown(answer.winner or false)
      row.leaderBg:SetShown((answer.leader and not answer.winner) or false)
      local votes = answer.votes or 0
      row.votes:SetText(answer.missing and "" or tostring(votes))
      local voteShade = votes > 0 and colors.gold or colors.muted
      row.votes:SetTextColor(voteShade[1], voteShade[2], voteShade[3])
      row.vote:SetShown(answer.canVote or false)
      row.vote:SetText(answer.mine and "Voted" or "Vote")
      local color = ns.UI.Kit.classColor(answer.class)
      row.who:SetText(fitName(kit, answer.display or answer.who, whoWidth - classSize - gap))
      local file = ns.UI.Kit.classIconFile(answer.class)
      if file then row.classIcon:SetTexture(file) end
      row.classIcon:SetShown(file ~= nil)
      row.who:SetTextColor(color[1], color[2], color[3])
      row.claim:SetText(kit.fit(answer.label, claimWidth))
      local shade = colors[answer.missing and "muted" or (CLAIM_SHADES[answer.code] or "text")]
      row.claim:SetTextColor(shade[1], shade[2], shade[3])
      row.roll:SetText(answer.roll and string.format("%.0f", answer.roll) or "")
      local rollShade = answer.topRoll and colors.good or colors.text
      row.roll:SetTextColor(rollShade[1], rollShade[2], rollShade[3])
      row.note:SetText(kit.fit(answer.note or "", noteWidth))
    end
    for i = #rows + 1, #rightRows do
      rightRows[i].answer = nil
      rightRows[i].frame:Hide()
    end
    local rolled = false
    for _, answer in ipairs(rows) do rolled = rolled or answer.roll ~= nil end
    headRoll:SetShown(rolled)
    rightList.setContentHeight(#rows * rowHeight)
  end

  function self.update(model)
    current = model or { state = "none", items = {} }
    current.items = current.items or {}
    if selected == nil or not current.items[selected] then selected = current.items[1] and current.items[1].n or nil end
    local state = current.state
    local building = state == "none" or state == "building"
    local words = SessionPanel.statusText(current)
    if current.giving then words = current.giving end
    if current.notice then words = current.notice end
    pill.set(SessionPanel.pillState(current))
    local statusX = pill.state and (pad + pill.width + gap * 2) or pad
    status:ClearAllPoints()
    status:SetPoint("TOPLEFT", statusX, -statusTop)
    status:SetWidth(inner - (statusX - pad))
    status:SetText(kit.fit(words, inner - (statusX - pad)))
    local shade = current.notice and colors.bad or ((state == "running" or state == "closed") and colors.text or colors.muted)
    status:SetTextColor(shade[1], shade[2], shade[3])
    -- what the awards are filed under: whole, the raid's name cut first when it is too long
    local filed = current.filed
    filedLine:SetText(type(filed) == "table" and kit.fitAround(filed.before, filed.name, filed.after, inner) or "")
    local filedShade = current.filedWarn and colors.warn or colors.muted
    filedLine:SetTextColor(filedShade[1], filedShade[2], filedShade[3])
    for _, box in ipairs(decisionBoxes) do box:SetChecked(box.value == (current.decision or "council")) end
    addWonBox:SetChecked(current.addWon ~= false)
    testBox:SetChecked(current.test == true)
    testBox:SetEnabled(building)
    local testShade = current.test and colors.warn or building and colors.text or colors.muted
    testBox.label:SetTextColor(testShade[1], testShade[2], testShade[3])
    giveButton:SetShown(current.canGive == true)
    giveButton:SetText(current.giving and (current.giveByHand and "Next trade" or "Stop giving") or "Give items")
    startButton:SetShown(building)
    startButton:SetEnabled(#current.items > 0)
    endButton:SetShown(state == "running")
    newButton:SetShown(state == "closed")
    timerBox:SetEnabled(building)
    if building and not timerBox:HasFocus() then timerBox:SetText(tostring(current.timer or 60)) end
    addButton:SetEnabled(building)
    self.paintLeft()
    self.paintRight()
  end

  addButton:SetScript("OnClick", kit.safe(function() call("bags") end))
  addWonBox:SetScript("OnClick", kit.safe(function() call("addWon", addWonBox:GetChecked() == true) end))
  testBox:SetScript("OnClick", kit.safe(function()
    call("test", testBox:GetChecked() == true)
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))
  giveButton:SetScript("OnClick", kit.safe(function()
    call("give")
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))
  versionsButton:SetScript("OnClick", kit.safe(function() call("versions") end))
  hideMissing:SetScript("OnClick", kit.safe(function() self.paintRight() end))
  importButton:SetScript("OnClick", kit.safe(function() call("importNight") end))
  exportButton:SetScript("OnClick", kit.safe(function() call("exportAwards") end))
  historyButton:SetScript("OnClick", kit.safe(function() call("history") end))
  for _, box in ipairs(decisionBoxes) do
    box:SetScript("OnClick", kit.safe(function()
      call("decide", box.value)
      local fresh = call("model")
      if fresh then self.update(fresh) end
    end))
  end
  startButton:SetScript("OnClick", kit.safe(function()
    local seconds = tonumber(timerBox:GetText())
    if not seconds or seconds < ns.Council.MIN_TIMER or seconds > ns.Council.MAX_TIMER then
      status:SetText("The timer is " .. ns.Council.MIN_TIMER .. " to " .. ns.Council.MAX_TIMER .. " seconds.")
      status:SetTextColor(colors.bad[1], colors.bad[2], colors.bad[3])
      return
    end
    call("start", seconds)
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))
  endButton:SetScript("OnClick", kit.safe(function()
    call("finish")
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))
  newButton:SetScript("OnClick", kit.safe(function()
    call("reset")
    selected = nil
    local fresh = call("model")
    if fresh then self.update(fresh) end
  end))

  -- A second at a time while the window is shown, the time and the answers are read again.
  local ticking = 0
  local function tick(token)
    if token ~= ticking or not window.isShown() then return end
    local fresh = call("model")
    if fresh then self.update(fresh) end
    C_Timer.After(1, function() tick(token) end)
  end
  window.frame:SetScript("OnShow", kit.safe(function()
    ticking = ticking + 1
    tick(ticking)
  end))
  window.frame:SetScript("OnHide", function() ticking = ticking + 1 end)

  window.hide()

  function self.show() window.show() end
  function self.hide() window.hide() end
  function self.isShown() return window.isShown() end
  function self.selected() return selected end
  self.frame = window.frame
  self.parts = {
    headRoll = headRoll, window = window, itemsHead = itemsHead, answersHead = answersHead, headVotes = headVotes, status = status, filed = filedLine, decided = decidedLabel, decisions = decisionBoxes, countsLine = countsLine, hideMissing = hideMissing, pill = pill, leftWell = leftWell, rightWell = rightWell,
    add = addButton, addWon = addWonBox, test = testBox, give = giveButton, versions = versionsButton, importNight = importButton, exportAwards = exportButton, history = historyButton, start = startButton, finish = endButton, new = newButton, timer = timerBox, leftList = leftList,
    rightList = rightList, leftRows = leftRows, rightRows = rightRows,
  }
  self.metrics = { width = width, height = height, itemRow = itemRow, rowHeight = rowHeight, visible = VISIBLE }
  return self
end
