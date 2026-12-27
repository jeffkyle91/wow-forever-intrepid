-- Intrepid Manager: the roll part of Test mode (game/TestMode.lua; ADDON-005 as proposed). It answers the game's Group Loot rolls while
-- the player has Test mode's button on, and keeps a record of the game's rolls. Nothing here acts by itself, and there is no typed
-- command for any of it (the loot owner's decision of 2026-12-27, since 0.0.60; before, /im rolltest): a roll is answered only after
-- test.arm, which only Test mode's two buttons call. It never presses OK on the game's question about a bind-on-pickup item, never
-- touches the game's own Pass on Loot setting, and never changes the loot method.
--
-- An arm never reaches loot outside the run it was made for. It is taken only in a group, inside a dungeon or raid, and it keeps
-- the group's leader and members (by GUID, in memory only; never saved). It stops, and the answers it scheduled are not sent, at:
--   test.disarm; the end of its 10 minutes; a loading screen; leaving the group; leaving the dungeon or raid without a loading
--   screen (ZONE_CHANGED_NEW_AREA); a new group leader; anyone joining who was not in the group at the arm; a group that can no
--   longer be read. Members leaving do not stop it. The same checks run again right before every answer.
--
-- Every client with the build records what the game does with each roll, from the moment the addon loads: item ids, roll ids, roll
-- types, the flags the game gives a roll, times, event names and the game's error texts. Never a player name. It reaches the disk at
-- the next /reload (IntrepidManagerDB.rolltest).
--
--   local test = ns.Game.RollTest.new({ out = print, db = IntrepidManagerDB })
--   test.listen()                         -- once, at load
--   test.arm("pass", 1.5, true)           -- answer each roll that starts in the next 10 minutes, 1.5 s after it starts (0: at once), with
--                                            need (else transmog, else greed), pass, greed or transmog; refused solo and outside a dungeon
--                                            or raid. true, or false and why. The last one: say nothing in the chat
--   test.renew()                          -- the arm's 10 minutes start again
--   test.disarm(why, quiet)               -- answers the arm had scheduled are not sent either
--   test.report()                         -- what was recorded, in the chat (Test mode's "My roll results")
--   test.onChange(what, why)              -- hears "armed", "stopped" (why: nil for a plain disarm), "sent", "blocked", "left" (why: the
--                                            item id) and "clicked"
--   test.counts(since)                    -- counts what an arm sent
--   test.onWin(itemId, name)              -- hears every roll this player wins
--
-- An item that cannot be traded afterwards is never answered by an arm (0.0.54): one that binds and is no weapon or armor, one the
-- game asks "Looting it will bind it to you" about, and one test.hold(itemId) was told of. Nor is an item the player ignores (0.0.58):
-- test.ignores(itemId), set by the main file, says so. test.toClick() names the open ones.

local _, ns = ...

local RollTest = {}
ns.Game = ns.Game or {}
ns.Game.RollTest = RollTest

RollTest.MAX_ROWS = 300 -- per list in the saved record
RollTest.ARM_SECONDS = 600
RollTest.WATCH = 3 -- seconds after an answer in which the game's error texts are kept with it
RollTest.LOOK_AGAIN = 1 -- seconds after an answer until the roll and the stock roll frame are looked at again
RollTest.LOOK_LATE = 6 -- and once more: after a Need, the stock frame plays a 5-second roll animation before it closes
RollTest.QUESTION_WINDOW = 1 -- seconds after this test's roll in which the game's bind-on-pickup question counts as answering it
RollTest.BAG_WAIT = 2 -- seconds after a win until the bags are read
RollTest.CORPSE_WINDOW = 900 -- seconds after a roll ended in which its item seen in a loot window is noted
RollTest.REPORT_ROLLS = 6
RollTest.HOLD = 15 -- seconds in which a roll on an item another client leaves to every player is left to this one

-- The game's roll types (RollOnLoot, LOOT_ITEM_ROLL_WON, CONFIRM_LOOT_ROLL). Disenchant is never sent by this test.
RollTest.TYPES = { pass = 0, need = 1, greed = 2, transmog = 4 }
local TYPE_NAMES = { [0] = "pass", [1] = "need", [2] = "greed", [3] = "disenchant", [4] = "transmog" }
RollTest.TYPE_NAMES = TYPE_NAMES

-- What the arm's checks say, by what they found: in the chat and in the record (never a name or a GUID).
local REFUSED = { -- an arm not taken
  solo = "you are not in a group",
  outside = "you are not inside a dungeon or raid",
  unreadable = "the group could not be read",
}
local STOPPED = { -- an arm stopped
  solo = "you left the group",
  outside = "you are not inside a dungeon or raid",
  unreadable = "the group could not be read",
  leader = "the group leader changed",
  joined = "someone joined the group",
}
RollTest.REFUSED, RollTest.STOPPED = REFUSED, STOPPED

-- The loot history's roll states (C_LootHistory, EncounterLootDropRollState in the Forever client's own documentation).
local STATE_NAMES = { [0] = "needMain", [1] = "needOff", [2] = "transmog", [3] = "greed", [4] = "noRoll", [5] = "pass" }

-- The game's lines about rolls in the loot chat, by the name of their global format string. Only which line it was and the item are
-- kept, never who. A name the client lacks is skipped.
RollTest.CHAT_KEYS = {
  "LOOT_ROLL_ALL_PASSED", "LOOT_ROLL_GREED", "LOOT_ROLL_GREED_SELF", "LOOT_ROLL_NEED", "LOOT_ROLL_NEED_SELF", "LOOT_ROLL_PASSED",
  "LOOT_ROLL_PASSED_AUTO", "LOOT_ROLL_PASSED_AUTO_FEMALE", "LOOT_ROLL_PASSED_SELF", "LOOT_ROLL_PASSED_SELF_AUTO",
  "LOOT_ROLL_ROLLED_GREED", "LOOT_ROLL_ROLLED_NEED", "LOOT_ROLL_ROLLED_NEED_ROLE_BONUS", "LOOT_ROLL_ROLLED_TRANSMOG",
  "LOOT_ROLL_TRANSMOG", "LOOT_ROLL_TRANSMOG_SELF", "LOOT_ROLL_WON", "LOOT_ROLL_YOU_WON", "LOOT_ROLL_LOST_ROLL",
  "LOOT_ROLL_WON_NO_SPAM_GREED", "LOOT_ROLL_WON_NO_SPAM_NEED", "LOOT_ROLL_WON_NO_SPAM_TRANSMOG", "LOOT_ROLL_STARTED",
}

local function round(value) return math.floor(value * 100 + 0.5) / 100 end

-- A Lua pattern for a game format string ("%s passed on: %s", "%1$s ... %2$s", "%d", "%%" for a percent sign), anchored at both ends.
function RollTest.patternOf(format)
  local pattern = string.gsub(format, "%%%%", "\1") -- a literal percent sign, kept aside
  pattern = string.gsub(pattern, "([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")
  pattern = string.gsub(pattern, "%%%%%d%%%$s", "(.-)")
  pattern = string.gsub(pattern, "%%%%%d%%%$d", "(%%d+)")
  pattern = string.gsub(pattern, "%%%%s", "(.-)")
  pattern = string.gsub(pattern, "%%%%d", "(%%d+)")
  pattern = string.gsub(pattern, "\1", "%%%%")
  return "^" .. pattern .. "$"
end

-- The roll type to send for `kind` ("pass", "need", "greed" or "transmog") on a roll the game offers as `roll` (canNeed, canGreed,
-- canTransmog), or nil when the game does not offer it. Need falls back to transmog, then greed, as RCLootCouncil's does.
function RollTest.choose(kind, roll)
  roll = roll or {}
  if kind == "pass" then return 0 end
  if kind == "need" then
    if roll.canNeed == true then return 1 end
    if roll.canTransmog == true then return 4 end
    if roll.canGreed == true then return 2 end
    return nil
  end
  if kind == "greed" then return roll.canGreed == true and 2 or nil end
  if kind == "transmog" then return roll.canTransmog == true and 4 or nil end
  return nil
end

local function itemIdOf(link)
  if type(link) ~= "string" then return nil end
  return tonumber(string.match(link, "item:(%d+)"))
end

local function secret(value)
  if issecretvalue == nil then return false end
  local ok, answer = pcall(issecretvalue, value)
  return ok and answer == true
end

-- A value the game gave, fit for the record: numbers and true/false as they are, a short text cut, anything secret or odd as nil.
local function plain(value)
  if secret(value) then return nil end
  local kind = type(value)
  if kind == "number" or kind == "boolean" then return value end
  if kind == "string" then return string.sub(value, 1, 60) end
  return nil
end

-- What the bags said about a won item (a row of the record's `won`): "not found in the bags", "not bound", "bound, no trade line",
-- "a trade line with no time" or "239 min left to trade".
function RollTest.tradeText(row)
  if row.bags == "error" then return "the bags could not be read" end
  if not row.inBags or row.inBags == 0 then return "not found in the bags" end
  if row.minutes then return row.minutes .. " min left to trade" end
  if row.tradeLine then return "a trade line with no time" end
  if row.bound then return "bound, no trade line" end
  return "not bound"
end

function RollTest.new(context)
  local out = context.out or print
  local db = context.db or {}
  local self = {}

  local frame
  local armed -- { kind, delay, untilAt, generation, leader, members }: leader and members are GUIDs, kept in memory only
  local generation = 0 -- raised by every arm and disarm: an answer an older arm scheduled is not sent
  local inCall -- the roll id while this test's RollOnLoot runs: a question the game asks inside the call is this test's
  local actions = {} -- rollId -> the record of this test's last answer to it, for the game's need roll that follows
  local open = {} -- rollId -> the roll's record, while the game shows the roll
  local links = {} -- rollId -> the item link, for the chat only (the record keeps the item id)
  local acted = {} -- rollId -> { type, t }: the roll type this test sent, and when
  local ended = {} -- { itemId, at }: rolls that ended, for the loot windows that follow
  local lastAction -- the record of the last thing this test did, for the error texts that follow it
  local combatEnded, lastOpened
  local matchers -- the chat line patterns, made when first needed

  local function now() return GetTime() end
  local function after(seconds, callback) C_Timer.After(seconds, callback) end
  -- (in pcall: whoever listens must not break an answer to a roll)
  local function changed(what, why)
    if self.onChange then pcall(self.onChange, what, why) end
  end
  local function say(text) out("Roll test: " .. text) end

  local function store()
    if not db.rolltest then
      db.rolltest = {
        schema = 1, rolls = {}, actions = {}, confirms = {}, chat = {}, drops = {}, blocked = {}, uiErrors = {}, won = {}, corpse = {}, needRolls = {}, completes = {}, logins = {},
      }
    end
    return db.rolltest
  end

  local function add(name, row)
    local saved = store()
    saved[name] = saved[name] or {}
    -- (full: the oldest goes. Until 0.0.53 the newest was not kept, and the loot owner's file had stopped taking rolls weeks before)
    while #saved[name] >= RollTest.MAX_ROWS do
      table.remove(saved[name], 1)
      saved.dropped = (saved.dropped or 0) + 1
    end
    saved[name][#saved[name] + 1] = row
    return row
  end

  local function call(fn, ...)
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
  end

  local function lootMethod()
    local ok, method = call(C_PartyInfo and C_PartyInfo.GetLootMethod)
    if ok then return plain(method) end
  end

  local function optout()
    local ok, value = call(GetOptOutOfLoot)
    if ok then return plain(value) end
    return "missing"
  end

  local function instanceKind()
    local ok, inside, kind = call(IsInInstance)
    if ok and inside then return plain(kind) or "yes" end
    return nil
  end

  -- Inside a dungeon or raid: the only places an arm is taken and kept. Anything unclear counts as outside.
  local function insideRun()
    local ok, inside, kind = call(IsInInstance)
    if not ok or secret(inside) or secret(kind) or not inside then return false end
    return kind == "party" or kind == "raid"
  end

  -- The group as this client sees it now: { leader = GUID, members = { [GUID] = true }, count }, or nil and "solo" or "unreadable".
  -- The GUIDs stay in memory: they are never saved, said or recorded. Anything unclear counts as unreadable, which stops an arm.
  local function readGroup()
    local okGroup, inGroup = call(IsInGroup)
    if not okGroup or secret(inGroup) then return nil, "unreadable" end
    if not inGroup then return nil, "solo" end
    local okRaid, inRaid = call(IsInRaid)
    if not okRaid or secret(inRaid) then return nil, "unreadable" end
    local units = { "player", "party1", "party2", "party3", "party4" }
    if inRaid then
      local okCount, size = call(GetNumGroupMembers)
      if not okCount or type(size) ~= "number" or secret(size) then return nil, "unreadable" end
      units = {}
      for index = 1, math.min(size, 40) do units[#units + 1] = "raid" .. index end
    end
    local group = { members = {}, count = 0 }
    for _, unit in ipairs(units) do
      local okGuid, guid = call(UnitGUID, unit)
      if not okGuid then return nil, "unreadable" end
      if guid ~= nil then
        if secret(guid) or type(guid) ~= "string" or guid == "" then return nil, "unreadable" end
        if not group.members[guid] then
          group.members[guid] = true
          group.count = group.count + 1
        end
        local okLeader, leads = call(UnitIsGroupLeader, unit)
        if okLeader and not secret(leads) and leads then group.leader = guid end
      end
    end
    if group.leader == nil then return nil, "unreadable" end
    return group
  end

  -- Is one of the game's own roll frames showing this roll?
  local function stockFrameShown(rollId)
    for index = 1, 4 do
      local shown = _G["GroupLootFrame" .. index]
      if type(shown) == "table" and shown.rollID == rollId and shown.IsShown and shown:IsShown() then return true end
    end
    return false
  end

  -- An item that binds to whoever wins it and is neither a weapon nor armor (Corruptor's Scourgestone, a quest item, a key): it can
  -- never be handed on, so no arm answers it and everyone clicks for themselves. Every client goes by the same rule, so nobody's
  -- addon passes on what nobody's addon needs. An item the game does not know counts as gear (the game's question still catches it).
  local function boundForGood(roll)
    if roll.bop ~= true or not roll.itemId then return false end
    local ok, known, _, _, _, _, class = call(C_Item and C_Item.GetItemInfoInstant, roll.itemId)
    if not ok or known == nil or type(class) ~= "number" then return false end
    return class ~= 2 and class ~= 4
  end

  local function linkText(rollId, record)
    return links[rollId] or ("item " .. tostring(record and record.itemId))
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Answering a roll
  ---------------------------------------------------------------------------------------------------------------

  local function armActive() return armed ~= nil and now() <= armed.untilAt end

  -- Why the arm must stop now (a key of STOPPED), or nil while it may go on: still in a group, inside a dungeon or raid, with the
  -- leader of the arm's time and nobody who was not there at the arm. Members who left do not count.
  local function guardProblem()
    if not armed then return nil end
    local group, why = readGroup()
    if not group then return why end
    if not insideRun() then return "outside" end
    if group.leader ~= armed.leader then return "leader" end
    for guid in pairs(group.members) do
      if not armed.members[guid] then return "joined" end
    end
    return nil
  end

  local function lookAgain(row, rollId, field)
    row[field .. "Open"] = open[rollId] ~= nil
    row[field .. "Frame"] = stockFrameShown(rollId)
  end

  -- Answers one open roll with `kind`, for the arm: from a timer or the event, no key press.
  local function act(rollId, kind, delay)
    local roll = open[rollId]
    if not roll then
      add("actions", { t = round(now()), rollId = rollId, kind = kind, how = "armed", result = "not open" })
      return
    end
    local rollType = RollTest.choose(kind, roll)
    local row = { t = round(now()), rollId = rollId, itemId = roll.itemId, kind = kind, how = "armed", delay = delay, sinceStart = round(now() - roll.t) }
    if rollType == nil then
      row.result = "not offered"
      add("actions", row)
      say(linkText(rollId, roll) .. ": the game does not offer " .. kind .. " on it, so nothing was sent.")
      return
    end
    row.type = rollType
    acted[rollId] = { type = rollType, t = now() } -- before the call: the game may ask its bind-on-pickup question while the call runs
    actions[rollId] = row
    inCall = rollId
    local ok, problem = call(RollOnLoot, rollId, rollType)
    inCall = nil
    row.ok = ok
    if not ok then row.error = string.sub(tostring(problem), 1, 120) end
    roll.answered = TYPE_NAMES[rollType]
    lastAction = add("actions", row)
    say(linkText(rollId, roll) .. ": sent " .. TYPE_NAMES[rollType] .. (ok and "" or (": the game raised an error: " .. row.error)))
    -- stillOpen and frameShown: a second later; lateOpen and lateFrame: after the stock frame's need animation would be over.
    after(RollTest.LOOK_AGAIN, function()
      row.stillOpen = open[rollId] ~= nil
      row.frameShown = stockFrameShown(rollId)
    end)
    after(RollTest.LOOK_LATE, function()
      lookAgain(row, rollId, "late")
      changed("sent")
    end)
    changed("sent")
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What the game does (every client, from load)
  ---------------------------------------------------------------------------------------------------------------

  -- A roll's record: what the game says about it now.
  local function describe(rollId, rollTime, handle)
    local t = now()
    local roll = { t = round(t), at = GetServerTime and GetServerTime() or nil, rollId = rollId, rollTime = plain(rollTime), handle = plain(handle) }
    local okLink, link = call(GetLootRollItemLink, rollId)
    if okLink and type(link) == "string" and not secret(link) then
      links[rollId] = link
      roll.itemId = itemIdOf(link)
    end
    local okInfo, _, name, count, quality, bop, canNeed, canGreed, canDE, reasonNeed, reasonGreed, reasonDE, deSkill, canTransmog =
      call(GetLootRollItemInfo, rollId)
    if okInfo then
      roll.name, roll.count, roll.quality, roll.bop = plain(name), plain(count), plain(quality), plain(bop)
      roll.canNeed, roll.canGreed, roll.canDE, roll.canTransmog = plain(canNeed), plain(canGreed), plain(canDE), plain(canTransmog)
      roll.reasonNeed, roll.reasonGreed, roll.reasonDE, roll.deSkill = plain(reasonNeed), plain(reasonGreed), plain(reasonDE), plain(deSkill)
    else
      roll.infoError = true
    end
    local okDuration, duration = call(C_Loot and C_Loot.GetLootRollDuration, rollId)
    if okDuration then roll.duration = plain(duration) end
    roll.optout = optout()
    roll.method = lootMethod()
    local okThreshold, threshold = call(GetLootThreshold)
    if okThreshold then roll.threshold = plain(threshold) end
    roll.members = GetNumGroupMembers and GetNumGroupMembers() or nil
    roll.instance = instanceKind()
    local okLeader, leader = call(UnitIsGroupLeader, "player")
    if okLeader then roll.leader = plain(leader) end
    roll.sinceCombat = combatEnded and round(t - combatEnded) or nil
    roll.sinceOpened = lastOpened and round(t - lastOpened) or nil
    return roll
  end

  local function expire()
    armed = nil
    generation = generation + 1
    add("actions", { t = round(now()), kind = "expired" })
    say("the arm ran out after " .. math.floor(RollTest.ARM_SECONDS / 60) .. " minutes. Nothing more is answered by itself.")
    changed("stopped", "it ran out")
  end

  -- One look at the end of the arm's time, and another when it was renewed meanwhile.
  local function expireLater(mine, seconds)
    after(seconds, function()
      if not (armed and armed.generation == mine) then return end
      local left = armed.untilAt - now()
      if left > 0 then expireLater(mine, left) else expire() end
    end)
  end

  -- A roll no arm answers: the player clicks it. Said once, and kept in the record.
  local LEFT = { ignored = " is on your ignored items.", held = " is left to every player." }
  local function leave(rollId, roll, why)
    if roll.left then return end
    roll.left = why
    say(linkText(rollId, roll) .. (LEFT[why] or " cannot be traded later.") .. " Click its roll yourself.")
    changed("left", roll.itemId)
  end

  local function ignored(roll)
    if not self.ignores or not roll.itemId then return false end
    local ok, answer = pcall(self.ignores, roll.itemId)
    return ok and answer == true
  end

  -- Another client leaves this item's roll to every player (it cannot be traded later, or the leader ignores it): this client's arm
  -- leaves its open rolls to the player, and the ones that start in the next seconds.
  local held = {} -- itemId -> when
  function self.hold(itemId)
    held[itemId] = now()
    for rollId, roll in pairs(open) do
      if roll.itemId == itemId and roll.armed and acted[rollId] == nil then leave(rollId, roll, "held") end
    end
  end

  -- The open rolls that wait for the player's own click, by name: { "Corruptor's Scourgestone", ... }.
  function self.toClick()
    local names, seen = {}, {}
    for _, roll in pairs(open) do
      local name = roll.name or ("item " .. tostring(roll.itemId))
      if roll.left and not seen[name] then
        seen[name] = true
        names[#names + 1] = name
      end
    end
    table.sort(names)
    return names
  end

  local function onStart(rollId, rollTime, handle)
    if type(rollId) ~= "number" then return end
    local roll = describe(rollId, rollTime, handle)
    open[rollId] = roll
    add("rolls", roll)
    if armed and not armActive() then expire() end
    if not armed then return end
    local kind, delay, mine = armed.kind, armed.delay, armed.generation
    -- The arm's checks, before anything is sent or scheduled: a roll of another group or outside the run stops the arm instead.
    local problem = guardProblem()
    if problem then
      add("actions", { t = round(now()), rollId = rollId, kind = kind, how = "armed", delay = delay, result = "not sent: " .. STOPPED[problem] })
      self.disarm(STOPPED[problem])
      return
    end
    roll.armed = kind
    if boundForGood(roll) then return leave(rollId, roll, "bound") end
    if ignored(roll) then return leave(rollId, roll, "ignored") end
    if held[roll.itemId or 0] and now() - held[roll.itemId] <= RollTest.HOLD then return leave(rollId, roll, "held") end
    if delay <= 0 then
      act(rollId, kind, 0)
      return
    end
    after(delay, function()
      -- Only for the arm that scheduled it, while it lasts, and while the arm's checks still hold right now (a change the game sent
      -- no event for stops the arm here).
      local why, stop
      if not (armed and armed.generation == mine) then
        why = armed and "armed again" or "disarmed"
      elseif not armActive() then
        why = "ran out"
      elseif acted[rollId] ~= nil then
        why = "answered" -- (the game announced the roll twice)
      elseif roll.left then
        why = "left to the player"
      else
        stop = guardProblem()
        if stop then why = STOPPED[stop] end
      end
      if why then
        add("actions", { t = round(now()), rollId = rollId, kind = kind, how = "armed", delay = delay, result = "not sent: " .. why })
        if stop then self.disarm(STOPPED[stop]) end
        return
      end
      act(rollId, kind, delay)
    end)
  end

  local function onCancel(rollId)
    local roll = open[rollId]
    if not roll then return end
    open[rollId] = nil
    roll.ended = round(now() - roll.t)
    if roll.left then changed("clicked") end
    if roll.itemId then
      ended[#ended + 1] = { itemId = roll.itemId, at = now() }
      while #ended > 50 do table.remove(ended, 1) end
    end
  end

  local function onQuestion(rollId, rollType, reason)
    local row = { t = round(now()), rollId = rollId, type = plain(rollType), reason = plain(reason) }
    local roll = open[rollId]
    if roll then
      row.sinceStart = round(now() - roll.t)
      row.itemId = roll.itemId
      roll.asked = true
    end
    -- This test's when it came inside this test's RollOnLoot (sync), or within a second of it for the same roll type. A question
    -- that follows the player's own click (after this test's call did nothing) is not, and is never answered by the arm.
    local mine = acted[rollId]
    row.sync = inCall == rollId
    row.ours = row.sync or (mine ~= nil and mine.type == rollType and now() - mine.t <= RollTest.QUESTION_WINDOW)
    add("confirms", row)
    if armActive() and row.ours and roll then
      -- The game asks "Looting it will bind it to you" only about items that cannot be traded afterwards (the loot owner's records of
      -- 2026-12-26: none of the 23 items it asked about had a trade time once won, and none of the 63 with one was asked about). So
      -- the arm presses no OK, and the roll and the game's question are the player's.
      if actions[rollId] then actions[rollId].left = true end
      leave(rollId, roll, "asked")
    end
  end

  local function onWon(link, quantity, rollType, roll, upgraded)
    local row = add("won", {
      t = round(now()), itemId = itemIdOf(not secret(link) and link or nil), quantity = plain(quantity), type = plain(rollType), roll = plain(roll),
      upgraded = plain(upgraded),
    })
    if not row.itemId then return end
    if self.onWin then pcall(self.onWin, row.itemId, string.match(link, "|h%[(.-)%]|h")) end
    -- Every slot that holds the item (Bags.find: no quality filter, no row limit); the first is one with a trade line, when any.
    after(RollTest.BAG_WAIT, function()
      local Bags = context.bags or (ns.Game and ns.Game.Bags)
      if not (Bags and Bags.find) then return end
      local ok, found = pcall(Bags.find, row.itemId)
      if not ok or type(found) ~= "table" then
        row.bags = "error"
        return
      end
      row.inBags = #found
      local first = found[1]
      if first then row.minutes, row.tradeLine, row.bound = first.minutes, first.tradeLine, first.bound end
    end)
  end

  local function onDrop(encounterId, key)
    if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, encounterId, key)
    if not ok or type(info) ~= "table" then return end
    local saved = store()
    local id = tostring(plain(encounterId)) .. ":" .. tostring(plain(key))
    local row = saved.drops[id]
    if not row then
      if #saved.drops >= RollTest.MAX_ROWS then return end
      row = { encounterId = plain(encounterId), key = plain(key), firstAt = round(now()), updates = 0 }
      saved.drops[id] = row
      saved.drops[#saved.drops + 1] = id -- the order they came in
    end
    row.updates = row.updates + 1
    row.lastAt = round(now())
    row.itemId = itemIdOf(not secret(info.itemHyperlink) and info.itemHyperlink or nil)
    row.allPassed, row.isTied = plain(info.allPassed), plain(info.isTied)
    row.hasWinner = info.winner ~= nil
    row.winnerSelf = nil
    if type(info.winner) == "table" then row.winnerSelf = plain(info.winner.isSelf) end
    row.selfState = STATE_NAMES[plain(info.playerRollState)] or plain(info.playerRollState)
    row.duration = plain(info.duration)
    local states = {}
    local players = 0
    for _, entry in ipairs(type(info.rollInfos) == "table" and info.rollInfos or {}) do
      if type(entry) == "table" then
        players = players + 1
        local name = STATE_NAMES[plain(entry.state)] or tostring(plain(entry.state))
        states[name] = (states[name] or 0) + 1
      end
    end
    row.players, row.states = players, states
  end

  local function chatMatchers()
    if matchers then return matchers end
    matchers = {}
    for _, key in ipairs(RollTest.CHAT_KEYS) do
      local format = _G[key]
      if type(format) == "string" and format ~= "" then matchers[#matchers + 1] = { key = key, pattern = RollTest.patternOf(format), length = #format } end
    end
    -- The longest first: "%s passed on: %s" also fits the line of an automatic pass.
    table.sort(matchers, function(a, b)
      if a.length ~= b.length then return a.length > b.length end
      return a.key < b.key
    end)
    return matchers
  end

  -- Which roll line of the game this is, or nil.
  function self.chatKey(text)
    if type(text) ~= "string" or secret(text) then return nil end
    for _, matcher in ipairs(chatMatchers()) do
      if string.find(text, matcher.pattern) then return matcher.key end
    end
    return nil
  end

  local function onChat(text)
    local key = self.chatKey(text)
    if key then add("chat", { t = round(now()), key = key, itemId = itemIdOf(text) }) end
  end

  local function onOpened()
    lastOpened = now()
    local okCount, count = call(GetNumLootItems)
    if not okCount or type(count) ~= "number" then return end
    for slot = 1, count do
      local okLink, link = call(GetLootSlotLink, slot)
      local itemId = okLink and itemIdOf(link) or nil
      if itemId then
        for rollId, roll in pairs(open) do
          if roll.itemId == itemId then add("corpse", { t = round(now()), itemId = itemId, rollOpen = true, rollId = rollId }) end
        end
        for _, done in ipairs(ended) do
          if done.itemId == itemId and now() - done.at <= RollTest.CORPSE_WINDOW then
            add("corpse", { t = round(now()), itemId = itemId, afterEnd = round(now() - done.at) })
          end
        end
      end
    end
  end

  local function onEvent(event, ...)
    if event == "START_LOOT_ROLL" then
      onStart(...)
    elseif event == "CANCEL_LOOT_ROLL" then
      onCancel(...)
    elseif event == "CANCEL_ALL_LOOT_ROLLS" then
      local ids = {}
      for rollId in pairs(open) do ids[#ids + 1] = rollId end
      for _, rollId in ipairs(ids) do onCancel(rollId) end
      add("completes", { t = round(now()), all = true })
    elseif event == "CONFIRM_LOOT_ROLL" then
      onQuestion(...)
    elseif event == "LOOT_ROLLS_COMPLETE" then
      local handle = plain((...))
      add("completes", { t = round(now()), handle = handle })
      for _, roll in ipairs(store().rolls) do
        if handle ~= nil and roll.handle == handle and roll.complete == nil then roll.complete = round(now() - roll.t) end
      end
    elseif event == "LOOT_ITEM_ROLL_WON" then
      onWon(...)
    elseif event == "MAIN_SPEC_NEED_ROLL" then
      local rollId, roll, winning = ...
      add("needRolls", { t = round(now()), rollId = plain(rollId), roll = plain(roll), winning = plain(winning) })
      local row = actions[rollId]
      if row then row.needRoll, row.needWinning, row.needAfter = plain(roll), plain(winning), round(now() - row.t) end
    elseif event == "LOOT_HISTORY_UPDATE_DROP" then
      onDrop(...)
    elseif event == "CHAT_MSG_LOOT" then
      onChat(...)
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
      local addon, fn = ...
      if addon == "IntrepidManager" then
        add("blocked", { t = round(now()), e = event, ours = true, fn = plain(fn) })
        changed("blocked")
      else -- (other addons' are only counted: they had filled the list)
        local saved = store()
        saved.blockedOthers = (saved.blockedOthers or 0) + 1
      end
    elseif event == "UI_ERROR_MESSAGE" then
      if lastAction and now() - lastAction.t <= RollTest.WATCH then
        -- The error's type only: its text could name a player.
        local kind = ...
        add("uiErrors", { t = round(now()), type = plain(kind), after = round(now() - lastAction.t) })
      end
    elseif event == "PLAYER_REGEN_ENABLED" then
      combatEnded = now()
    elseif event == "LOOT_OPENED" then
      onOpened()
    elseif event == "PLAYER_ENTERING_WORLD" then
      local login, reload = ...
      add("logins", { t = round(now()), login = plain(login), reload = plain(reload), optout = optout() })
      if armed then self.disarm("a loading screen") end
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PARTY_LEADER_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
      -- The arm's checks: leaving the group, a new leader, someone new, or a zone outside a dungeon or raid stops it.
      local problem = guardProblem()
      if problem then self.disarm(STOPPED[problem]) end
    end
  end

  function self.listen()
    if frame then return end
    frame = CreateFrame("Frame")
    -- One at a time, so an event this client lacks stops only itself (written out, so tools/api_lint.py checks each name).
    local function try(register)
      if not pcall(register) then
        local saved = store()
        saved.eventsRefused = (saved.eventsRefused or 0) + 1
      end
    end
    try(function() frame:RegisterEvent("START_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("CANCEL_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("CANCEL_ALL_LOOT_ROLLS") end)
    try(function() frame:RegisterEvent("CONFIRM_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("LOOT_ROLLS_COMPLETE") end)
    try(function() frame:RegisterEvent("LOOT_ITEM_ROLL_WON") end)
    try(function() frame:RegisterEvent("MAIN_SPEC_NEED_ROLL") end)
    try(function() frame:RegisterEvent("LOOT_HISTORY_UPDATE_DROP") end)
    try(function() frame:RegisterEvent("CHAT_MSG_LOOT") end)
    try(function() frame:RegisterEvent("ADDON_ACTION_BLOCKED") end)
    try(function() frame:RegisterEvent("ADDON_ACTION_FORBIDDEN") end)
    try(function() frame:RegisterEvent("UI_ERROR_MESSAGE") end)
    try(function() frame:RegisterEvent("PLAYER_REGEN_ENABLED") end)
    try(function() frame:RegisterEvent("LOOT_OPENED") end)
    try(function() frame:RegisterEvent("PLAYER_ENTERING_WORLD") end)
    try(function() frame:RegisterEvent("GROUP_ROSTER_UPDATE") end)
    try(function() frame:RegisterEvent("PARTY_LEADER_CHANGED") end)
    try(function() frame:RegisterEvent("ZONE_CHANGED_NEW_AREA") end)
    frame:SetScript("OnEvent", function(_, event, ...)
      -- Never let an error here reach the player mid-raid: keep it in the record.
      local ok, problem = pcall(onEvent, event, ...)
      if not ok then
        local saved = store()
        saved.errorCount = (saved.errorCount or 0) + 1
        saved.lastError = string.sub(tostring(problem), 1, 120)
      end
    end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The arm, for Test mode's buttons
  ---------------------------------------------------------------------------------------------------------------

  -- quiet: the caller says what happened itself. Returns true, or false and why (words of REFUSED).
  function self.arm(kind, delay, quiet)
    -- Taken only in a group, inside a dungeon or raid, so that it never answers the rolls of a group joined later or elsewhere.
    local group, problem = readGroup()
    if group and not insideRun() then group, problem = nil, "outside" end
    if not group then
      if armed then self.disarm(STOPPED[problem]) end -- an older arm whose checks no longer hold either
      add("actions", { t = round(now()), kind = "refused", arm = kind, why = REFUSED[problem], instance = instanceKind() })
      if not quiet then say("not armed: " .. REFUSED[problem] .. ". Arm inside the dungeon or raid, in its group.") end
      return false, REFUSED[problem]
    end
    generation = generation + 1
    local mine = generation
    armed = {
      kind = kind, delay = delay, untilAt = now() + RollTest.ARM_SECONDS, generation = mine,
      leader = group.leader, members = group.members,
    }
    expireLater(mine, RollTest.ARM_SECONDS)
    add("actions", { t = round(now()), kind = "arm", arm = kind, delay = delay, members = group.count, instance = instanceKind() })
    changed("armed")
    if quiet then return true end
    say("armed: every roll that starts in the next " .. math.floor(RollTest.ARM_SECONDS / 60) .. " minutes gets " .. kind
      .. (delay > 0 and (" " .. delay .. " s after it starts") or " the moment it starts")
      .. ". Don't click the roll window. It stops if you leave the group or the instance, the leader changes or someone joins.")
    return true
  end

  -- The arm's 10 minutes start again (Test mode, while the leader's addon says it is still on).
  function self.renew()
    if armActive() then armed.untilAt = now() + RollTest.ARM_SECONDS end
  end

  -- What this client's arms did since `since` (GetTime): { sent, open, bad }. open: answers after which the roll was still open 6
  -- seconds later; bad: calls that raised an error, and calls the game blocked.
  function self.counts(since)
    local counts = { sent = 0, open = 0, bad = 0 }
    local saved = store()
    for _, row in ipairs(saved.actions) do
      if row.t >= since and row.how == "armed" and row.type ~= nil and row.result == nil then
        if not row.left then
          counts.sent = counts.sent + 1
          if row.lateOpen then counts.open = counts.open + 1 end
        end
        if row.ok == false then counts.bad = counts.bad + 1 end
      end
    end
    for _, row in ipairs(saved.blocked) do
      if row.t >= since and row.ours then counts.bad = counts.bad + 1 end
    end
    return counts
  end

  -- The loot method is one whose drops the group rolls on (Group Loot, Need Before Greed); nil when the game does not say.
  function self.rolls()
    local method = lootMethod()
    if type(method) ~= "number" then return nil end
    local methods = Enum and Enum.LootMethod or {}
    return method == (methods.Group or 3) or method == (methods.Needbeforegreed or 4)
  end

  -- why: nil for a plain stop, else what disarmed it ("a loading screen", "you left the group"). quiet: the caller says it.
  function self.disarm(why, quiet)
    if not armed then
      if not why and not quiet then say("nothing is armed.") end
      return
    end
    armed = nil
    generation = generation + 1
    add("actions", { t = round(now()), kind = "off", why = why })
    if not quiet then say("disarmed" .. (why and (": " .. why) or "") .. ". Rolls are yours to click again.") end
    changed("stopped", why)
  end

  local function rollLine(roll)
    local parts = { linkText(roll.rollId, roll) }
    if roll.bop then parts[#parts + 1] = "bind on pickup" end
    if roll.answered then parts[#parts + 1] = roll.answered end
    if roll.asked then parts[#parts + 1] = "the game asked" end
    if roll.ended then parts[#parts + 1] = "ended after " .. roll.ended .. " s" elseif open[roll.rollId] then parts[#parts + 1] = "open" end
    return table.concat(parts, ", ")
  end

  function self.report()
    local saved = store()
    local sent, failed = 0, 0
    for _, row in ipairs(saved.actions) do
      -- Only answers that were sent: a row with a roll type and no result (not offered, not open, not sent).
      if row.type ~= nil and row.result == nil and row.how == "armed" and row.kind ~= "confirm" then sent = sent + 1 end
      if row.ok == false then failed = failed + 1 end
    end
    say(#saved.rolls .. " rolls seen; Test mode answered " .. sent .. "; " .. failed .. " calls raised an error; "
      .. #saved.blocked .. " blocked by the game; " .. #saved.confirms .. " bind-on-pickup questions; " .. #saved.won .. " won.")
    local first = math.max(1, #saved.rolls - RollTest.REPORT_ROLLS + 1)
    for index = first, #saved.rolls do say(rollLine(saved.rolls[index])) end
    for _, row in ipairs(saved.won) do
      if row.inBags ~= nil then say("won item " .. tostring(row.itemId) .. ": " .. RollTest.tradeText(row) .. ".") end
    end
    local seen = 0
    for _, row in ipairs(saved.corpse) do
      if row.afterEnd then seen = seen + 1 end
    end
    if seen > 0 then say(seen .. " items of ended rolls were seen again in a loot window.") end
    say("Pass on Loot is " .. tostring(optout()) .. (armActive() and ("; armed: " .. armed.kind) or "") .. ". Type /reload to save the record to a file.")
  end

  self.onEvent = onEvent -- for the tests
  self.isArmed = armActive
  return self
end
