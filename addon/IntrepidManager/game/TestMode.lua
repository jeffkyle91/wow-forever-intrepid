-- Intrepid Manager: Test mode, the group loot test from buttons (ADDON-005 as proposed; the loot owner asked for it on 2026-12-26). The
-- leader turns it on: the leader's addon then rolls Need on every roll that can be traded afterwards, and a small window opens for everyone else, whose one button
-- makes their own addon pass. The leader turns it off: it stops for everyone, and each addon says so back. It stays in the addon to try
-- new features with (the loot owner, 2026-12-27).
--
-- What must hold:
--   * Nobody's addon passes before that player pressed the button for this test. A message can only ask, and stop.
--   * Only the group's leader can ask, and only one of the guild rank Officer Alt or higher.
--   * Everyone in the group is in this player's guild (since 0.0.60): the leader cannot turn it on, and no player's addon passes, while
--     one member is not. So no addon ever rolls Need on everything, or passes, in a pickup group. Somebody who joins stops it.
--   * When the leader's own Need stops (a loading screen, a new leader, somebody joins), it goes off for everyone:
--     it must not go on with everybody passing and nobody rolling.
--   * A player who hears nothing from the leader for 10 minutes stops by themselves (RollTest's arm, renewed by every hello). The arm's
--     own checks (game/RollTest.lua) hold for everyone.
--   * An item that cannot be traded afterwards (Corruptor's Scourgestone; the loot owner, 2026-12-26) is nobody's to collect: no addon
--     answers its roll, everyone clicks it. Every client knows most of them by itself (it binds and is no weapon or armor); for the rest
--     the game asks the leader's addon, which tells the others, so they pass only DELAY_PASS seconds after a roll starts.
--
-- The messages (prefix IMMode1; fields split by "~"):
--   N~1~<id>                       the leader, to the group: test <id> is on. At the start and every 30 seconds.
--   F~1~<id>                       the leader, to the group (or to one player who still passes): it is off.
--   H~1~<id>~<item id>            the leader, to the group: this item cannot be traded later, or the leader ignores it (0.0.58): leave
--                                  its roll to the player.
--   S~1~<id>~<P or N>~<sent>~<open>~<bad>  a player, whispered to the leader: passing or not, and RollTest's counts. The answer to every N
--                                  and F, and at every change.
--
--   local mode = ns.Game.TestMode.new({ rolls = rollTest, members = fn, officer = fn, amOfficer = fn, guildmate = fn, db = db,
--     out = print })
--   mode.listen(); mode.turnOn(); mode.turnOff(); mode.pass(); mode.stop(); mode.model()
--   mode.onOpen()    a leader turned it on: open the window; mode.onClose(): it is over for this player; mode.onChange(): paint again

local _, ns = ...

local TestMode = {}
ns.Game = ns.Game or {}
ns.Game.TestMode = TestMode

TestMode.PREFIX = "IMMode1"
TestMode.VERSION = "1"
TestMode.EVERY = 30 -- seconds between the leader's hellos
TestMode.DELAY = 0.1 -- seconds after a roll starts until the leader's addon answers it
TestMode.DELAY_PASS = 1.5 -- and until the others' do: the leader's word that an item cannot be traded comes first
TestMode.SETTLE = 3 -- seconds after a loading screen until the group is read
TestMode.OFF_AGAIN = 5 -- seconds between two "it is off" to the same player

local function split(text)
  local fields = {}
  for field in string.gmatch(text .. "~", "([^~]*)~") do fields[#fields + 1] = field end
  return fields
end

local function count(text)
  local value = tonumber(text)
  if not value or value < 0 or value > 9999 then return 0 end
  return math.floor(value)
end

function TestMode.new(context)
  local out = context.out or print
  local db = context.db or {}
  local rolls = context.rolls
  local self = {}

  local frame, outbox
  local lead -- the test this player leads: { id, since }
  local over -- the last one this player led, for the answers that still come: { id }
  local heard -- the test somebody else leads: { id, by, at, since }
  local answers = {} -- of `lead` or `over`: name key -> { pass, sent, open, bad }
  local toldOff = {} -- name key -> when this addon last told them it is off
  local note -- why it is off, or could not start
  local counter = 0

  local function now() return GetTime() end
  local function after(seconds, callback) C_Timer.After(seconds, callback) end
  local function say(text) out("Test mode: " .. text) end

  -- A name without a realm in core/Names' matching rule, as the other messages compare senders.
  local function keyOf(name)
    if type(name) ~= "string" then return nil end
    local key = ns.Names.key(string.match(name, "^([^%-]*)"))
    if key == "" then return nil end
    return key
  end

  local function members()
    local ok, list = pcall(context.members)
    return ok and type(list) == "table" and list or {}
  end

  local function leads(unit)
    local ok, answer = pcall(UnitIsGroupLeader, unit)
    return ok and answer == true
  end

  local function memberOf(name)
    local key = keyOf(name)
    if not key then return nil end
    for _, member in ipairs(members()) do
      if keyOf(member.name) == key then return member end
    end
    return nil
  end

  -- Why this is no group for Test mode, or nil: somebody in it is not in this player's guild, or the game cannot say.
  local function outsider()
    local list = members()
    local unread = #list < GetNumGroupMembers()
    for _, member in ipairs(list) do
      if not member.me then
        local ok, inside = pcall(context.guildmate, member.name)
        if ok and inside == false then return member.name .. " is not in your guild." end
        if not ok or inside ~= true then unread = true end
      end
    end
    return unread and "The game has not listed your guild yet. Try again in a moment." or nil
  end

  local function changed()
    if self.onChange then pcall(self.onChange) end
  end

  local function send(text, target)
    if not outbox then
      outbox = ns.Net.Outbox.new({
        send = function(prefix, words, chat, who) return C_ChatInfo.SendAddonMessage(prefix, words, chat, who) end,
        now = GetTime, after = C_Timer.After, prefix = TestMode.PREFIX, encounter = IsEncounterInProgress,
      })
    end
    if target then return outbox.push(text, "WHISPER", target) end
    if not IsInGroup() then return end
    outbox.push(text, IsInRaid() and "RAID" or "PARTY")
  end

  local function message(kind, ...) return table.concat({ kind, TestMode.VERSION, ... }, "~") end

  ---------------------------------------------------------------------------------------------------------------
  -- The leader
  ---------------------------------------------------------------------------------------------------------------

  -- Why this player cannot turn it on now, or nil.
  local function cannot()
    if not IsInGroup() then return "You are not in a group." end
    if not leads("player") then return "Only the group leader can turn it on." end
    if not context.amOfficer() then return "Only Officer Alt and higher can turn it on." end
    return outsider()
  end

  local function hello(mine)
    if lead ~= mine then return end
    -- (one waiting for the end of a boss fight is enough)
    if not (outbox and outbox.pending() > 0) then send(message("N", mine.id)) end
    rolls.renew()
    after(TestMode.EVERY, function() hello(mine) end)
  end

  function self.turnOn()
    if lead then return end
    note = cannot()
    if not note then
      counter = counter + 1
      local id = string.format("%x", (math.floor(now() * 1000) + math.random(0, 65535)) % 1048576) .. counter
      local mine = { id = id, since = now() }
      lead = mine -- (before the arm: RollTest tells about it)
      local ok, why = rolls.arm("need", TestMode.DELAY, true)
      if not ok then
        lead = nil
        note = why == "you are not inside a dungeon or raid" and "Go into the dungeon first." or "It cannot start: " .. tostring(why) .. "."
      else
        over, answers, toldOff, heard = nil, {}, {}, nil
        db.testMode = { id = id } -- (a /reload forgets the rest: the next load turns it off for everyone)
        say("on. You roll Need on everything that can be traded; the others are asked to pass.")
        hello(mine)
      end
    end
    changed()
  end

  -- why: nil for the button, else what stopped it.
  function self.turnOff(why)
    if not lead then return end
    local id = lead.id
    lead, over = nil, { id = id }
    db.testMode = nil
    note = why and ("It stopped: " .. why .. ".") or nil
    rolls.disarm(why, true)
    send(message("F", id))
    say("off" .. (why and (" (" .. why .. ")") or "") .. ". Roll as usual.")
    changed()
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Everyone else
  ---------------------------------------------------------------------------------------------------------------

  local function report()
    if not heard then return end
    local counts = rolls.counts(heard.since)
    send(message("S", heard.id, heard.passing and "P" or "N", counts.sent, counts.open, counts.bad), heard.by)
  end

  -- The test is over for this player: the arm stops, the leader hears it, the window closes.
  local function finish(why)
    if not heard then return end
    local passing = heard.passing
    heard.passing = false
    if passing then rolls.disarm(why, true) end
    report()
    heard, note = nil, nil
    say("off (" .. why .. "). Roll as usual.")
    if self.onClose then pcall(self.onClose) end
    changed()
  end

  -- The button: this player's addon passes from now on, until the test is off or Stop passing.
  function self.pass()
    if not heard or heard.passing then return end
    if outsider() then return changed() end -- (the window says why)
    local ok, why = rolls.arm("pass", TestMode.DELAY_PASS, true)
    heard.passing = ok == true
    if ok then
      note = nil
      say("your addon passes on every roll. Don't click the roll windows.")
    else
      note = why == "you are not inside a dungeon or raid" and "Go into the dungeon first." or "It cannot start: " .. tostring(why) .. "."
    end
    report()
    changed()
  end

  function self.stop()
    if not heard or not heard.passing then return end
    heard.passing, note = false, nil
    rolls.disarm(nil, true)
    say("you roll as usual.")
    report()
    changed()
  end

  -- Whether the one who leads the test still leads the group (a group the game cannot show now changes nothing; the arm's own
  -- checks stop it then).
  local function checkHeard()
    if not heard then return end
    if not IsInGroup() then return finish("you left the group") end
    local list = members()
    if #list < 2 then return end
    local member = memberOf(heard.by)
    if not member then return finish("the leader left the group") end
    if not leads(member.unit) then return finish("the group leader changed") end
  end

  local function silence(mine)
    after(ns.Game.RollTest.ARM_SECONDS, function()
      if heard ~= mine then return end
      if now() - mine.at >= ns.Game.RollTest.ARM_SECONDS then finish("nothing heard from the leader") else silence(mine) end
    end)
  end

  local function onHello(id, sender)
    local member = memberOf(sender)
    if not member or not leads(member.unit) or context.officer(sender) ~= true then return end
    if heard and heard.id == id then
      heard.at = now()
      if heard.passing then rolls.renew() end
      return report()
    end
    if heard and heard.passing then rolls.disarm("a new test", true) end
    if lead then self.turnOff("the group leader changed") end
    heard, note = { id = id, by = sender, at = now(), since = now(), passing = false }, nil
    silence(heard)
    report()
    say(member.name .. " turned it on.")
    if self.onOpen then pcall(self.onOpen) end
    changed()
  end

  local function onState(fields, sender)
    local member = memberOf(sender)
    if not member then return end
    local id, key = fields[3], keyOf(sender)
    local current = lead or over
    if current and current.id == id then
      answers[key] = { pass = fields[4] == "P", sent = count(fields[5]), open = count(fields[6]), bad = count(fields[7]) }
      changed()
    end
    -- (somebody who missed that it is off: told again)
    if fields[4] == "P" and not (lead and lead.id == id) and not (toldOff[key] and now() - toldOff[key] < TestMode.OFF_AGAIN) then
      toldOff[key] = now()
      send(message("F", id), sender)
    end
  end

  function self.onMessage(prefix, text, chat, sender)
    if prefix ~= TestMode.PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
    if issecretvalue and (issecretvalue(text) or issecretvalue(sender)) then return end
    local me = memberOf(sender)
    if me and me.me then return end
    local fields = split(text)
    local kind, id = fields[1], fields[3]
    if fields[2] ~= TestMode.VERSION or not id or not string.match(id, "^%w+$") or #id > 12 then return end
    local toGroup = chat == "PARTY" or chat == "RAID" or chat == "INSTANCE_CHAT"
    if kind == "N" and toGroup then
      onHello(id, sender)
    elseif kind == "F" and (toGroup or chat == "WHISPER") then
      if heard and heard.id == id and keyOf(heard.by) == keyOf(sender) then finish("the leader turned it off") end
    elseif kind == "H" and toGroup then
      local itemId = tonumber(fields[4])
      if heard and heard.id == id and keyOf(heard.by) == keyOf(sender) and itemId then rolls.hold(itemId) end
    elseif kind == "S" and chat == "WHISPER" then
      onState(fields, sender)
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The game
  ---------------------------------------------------------------------------------------------------------------

  -- What the arm did (RollTest.onChange).
  local function onRolls(what, why)
    if what == "left" and lead and type(why) == "number" then
      send(message("H", lead.id, string.format("%d", why)))
    elseif what == "stopped" and lead then
      return self.turnOff(why or "it was stopped")
    elseif what == "stopped" and heard and heard.passing then
      heard.passing = false
      note = why and ("It stopped: " .. why .. ".") or nil
    end
    report()
    changed()
  end

  local function onEvent(event, ...)
    if event == "CHAT_MSG_ADDON" then
      self.onMessage(...)
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PARTY_LEADER_CHANGED" then
      checkHeard()
      changed()
    elseif event == "GUILD_ROSTER_UPDATE" then
      changed() -- (the game listed the guild: the button may work now)
    elseif event == "PLAYER_ENTERING_WORLD" then
      -- A /reload (or a new login) while this player led a test: the Need stopped with it, so it goes off for everyone.
      after(TestMode.SETTLE, function()
        local kept = db.testMode
        if lead or type(kept) ~= "table" then return end
        db.testMode = nil
        if type(kept.id) ~= "string" then return end
        over = { id = kept.id }
        note = "It stopped: a /reload."
        send(message("F", kept.id))
        say("off (a /reload). Roll as usual, or turn it on again.")
        changed()
      end)
    end
  end

  function self.listen()
    if frame then return end
    pcall(C_ChatInfo.RegisterAddonMessagePrefix, TestMode.PREFIX)
    rolls.onChange = onRolls
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("GROUP_ROSTER_UPDATE")
    frame:RegisterEvent("PARTY_LEADER_CHANGED")
    frame:RegisterEvent("GUILD_ROSTER_UPDATE")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(_, event, ...)
      -- Never let an error here reach the player mid-raid: count it and keep the last text.
      local ok, problem = pcall(onEvent, event, ...)
      if not ok then
        db.testModeErrors = (db.testModeErrors or 0) + 1
        db.testModeError = string.sub(tostring(problem), 1, 120)
      end
    end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What the window shows
  ---------------------------------------------------------------------------------------------------------------

  local function countText(answer)
    local text = answer.sent .. " sent"
    -- (one of the two, so that it fits: what the game blocked is still open too)
    if answer.bad > 0 then return text .. ", " .. answer.bad .. " blocked" end
    if answer.open > 0 then return text .. ", " .. answer.open .. " open" end
    return text
  end

  -- One line of the leader's list: { who, class, text, tone }.
  local function rowOf(member)
    local row = { who = member.name, class = member.class }
    if member.me then
      if lead then
        local counts = rolls.counts(lead.since)
        row.text, row.tone = "Need, " .. countText(counts), counts.bad > 0 and "warn" or "good"
      else
        row.text, row.tone = "rolls as usual", "muted"
      end
      return row
    end
    local answer = answers[keyOf(member.name)]
    if not answer then
      row.text, row.tone = "no answer", lead and "warn" or "muted"
    elseif lead then
      row.text = answer.pass and ("passing, " .. countText(answer)) or "not passing"
      row.tone = (not answer.pass or answer.bad > 0) and "warn" or "good"
    else
      row.text = (answer.pass and "still passing" or "rolls as usual") .. ", " .. countText(answer)
      row.tone = answer.pass and "warn" or "good"
    end
    return row
  end

  -- What this player must click by hand now, or nil.
  local function toClick()
    local names = rolls.toClick()
    return #names > 0 and ("Click yourself: " .. table.concat(names, ", ") .. ".") or nil
  end

  -- { title, tone, note, action = "on", "off", "pass", "stop" or nil, enabled, rows, officer, asked = true (somebody else leads it) }
  function self.model()
    local officer = context.amOfficer() == true
    if heard then
      local counts = rolls.counts(heard.since)
      local problem = counts.bad > 0 and "The game blocked it. Click Pass yourself." or nil
      if heard.passing then
        return { title = "Passing on every roll. Don't click the roll windows.", tone = "good", note = problem or toClick() or note, action = "stop",
          enabled = true, rows = {}, officer = officer, asked = true }
      end
      local member = memberOf(heard.by)
      local why = outsider()
      return { title = (member and member.name or heard.by) .. " turned on test mode.", tone = "text", note = problem or why or note,
        action = "pass", enabled = why == nil, rows = {}, officer = officer, asked = true }
    end
    local rows, waiting = {}, 0
    if lead or over then
      for _, member in ipairs(members()) do
        rows[#rows + 1] = rowOf(member)
        local answer = answers[keyOf(member.name)]
        if over and answer and answer.pass then waiting = waiting + 1 end
      end
    end
    if lead then
      return { title = "Test mode is on.", tone = "good", action = "off", enabled = true, rows = rows, officer = officer,
        note = rolls.rolls() == false and "The loot method is not Group Loot: nobody rolls." or toClick() }
    end
    local title = waiting > 0 and ("Test mode is off. " .. waiting .. " still passing.") or "Test mode is off."
    local why = cannot()
    return { title = title, tone = waiting > 0 and "warn" or "text", action = officer and "on" or nil, enabled = why == nil,
      note = (officer and why) or note, rows = rows, officer = officer }
  end

  self.onEvent = onEvent -- for the tests
  return self
end
