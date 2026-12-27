-- Intrepid Manager: the group sync (the loot owner, 2026-12-27). A loot master sends the settings a group shares to the addons in the
-- group with one button (Group tab, Sync group), and every addon says which settings and which copy of the priorities it holds, so the
-- Group tab shows who is in sync. The priorities themselves travel by net/PrioSync; this file only compares them.
--
-- The settings shared: the answers of a session (Settings, ANSWERS), Decided by, and the ignored items. The rest is each player's own.
--
-- Messages (prefix SettingsSync.PREFIX, fields joined by "~"; builds before 0.0.59 have not registered it and never see them):
--   S~1~<why>~<settings>~<copy>~<at>    "I hold settings <settings> (SettingsSync.id) and the copy <copy> of the priorities, made at <at>"
--                                       (both empty without one). why: j joined the group or reloaded, c something changed, both to
--                                       the group; a an answer to Q, by whisper.
--   Q~1                                 to the group: "what do you hold?" (goes with the version check).
--   P~1~<check>~<seq>~<total>~<part>    part <seq> of <total> of a loot master's settings as text, check its checksum: to the group (Sync
--                                       group), or by whisper to one who joined or reloaded later (once, while the loot master still
--                                       has the settings they sent).
-- Settings are taken only from a sender the game says is of Officer Alt or higher, as the priorities are, and by whisper only from a
-- member of the group. They replace this addon's and stay; the ones before are kept for /im sync undo. While a loot session of this
-- player's own is open they wait for its end.
--
--   local sync = ns.Net.SettingsSync.new({
--     shared = function() return { choices, decision, ignored } end,   -- the settings now (game/CouncilSession, shared)
--     take = function(shared, from) end,                               -- replace them
--     busy = function() return true or false end,                      -- a loot session of our own is open
--     priorities = function() return { id, at } or nil end,            -- the copy of the priorities held
--     officer = function(name) return true, false or nil end, members = function() return { "Jorren Ashvale", ... } end,
--     changed = function() end,                                        -- what a member holds changed: repaint
--     out = print,
--   })
--   sync.listen(); sync.push(); sync.ask(); sync.tell()  -- (tell: ours changed)
--   sync.state("Mirelle Dunmore")  --> { settings = "same" or "other", priorities = "same", "older", "newer" or "none" }, or nil

local _, ns = ...

local SettingsSync = {}
ns.Net = ns.Net or {}
ns.Net.SettingsSync = SettingsSync

SettingsSync.PREFIX = "IMSet1"
SettingsSync.VERSION = "1"
SettingsSync.PART = 200 -- bytes of the settings in one message
SettingsSync.MAX_PARTS = 80
SettingsSync.MAX_IGNORED = 200
SettingsSync.JOIN_DELAY = 5 -- seconds after joining (or a loading screen) before this addon says what it holds: the group settles first
SettingsSync.TELL_DELAY = 2 -- seconds after a change: several changes make one message
SettingsSync.RETRY = 10 -- seconds between looks at whether our own loot session is over
local DECISIONS = { council = true, roll = true, other = true }

local function keyOf(name) return type(name) == "string" and ns.Names.key(string.match(name, "^([^%-]*)") or name) or nil end

-- An ignored item's name made fit for the text.
local function cleanName(name)
  if type(name) ~= "string" then return "" end
  name = string.gsub(name, "[%c|~:;]", " ")
  return ns.Council.cutText(name, 40)
end

-- The settings as text: "b=Need,u=Greed~roll~12811:1:Some Item;20520:2:Another".
function SettingsSync.write(shared)
  local items = {}
  for i, entry in ipairs(shared.ignored or {}) do
    if i > SettingsSync.MAX_IGNORED then break end
    items[i] = string.format("%.0f", entry.id) .. ":" .. string.format("%.0f", entry.quality or 1) .. ":" .. cleanName(entry.name)
  end
  return shared.choices .. "~" .. shared.decision .. "~" .. table.concat(items, ";")
end

-- The settings of a text, or nil when it does not read. Everything is checked: it came from another computer.
function SettingsSync.read(text)
  local choices, decision, list = string.match(text or "", "^([^~]*)~(%l+)~([^~]*)$")
  if not choices or not DECISIONS[decision] or not ns.Council.unpackSet(choices) then return nil end
  local ignored, seen = {}, {}
  for part in string.gmatch(list, "[^;]+") do
    local id, quality, name = string.match(part, "^(%d+):(%d):([^:|%c]*)$")
    id, quality = tonumber(id), tonumber(quality)
    if not id or id < 1 or id > 2147483647 or quality > 5 or seen[id] or #ignored >= SettingsSync.MAX_IGNORED then return nil end
    seen[id] = true
    ignored[#ignored + 1] = { id = id, quality = quality, name = name ~= "" and name or nil }
  end
  return { choices = choices, decision = decision, ignored = ignored }
end

-- What tells two settings apart: the answers, Decided by and which items are ignored (not the order or the language of their names).
function SettingsSync.id(shared)
  local ids = {}
  for _, entry in ipairs(shared.ignored or {}) do ids[#ids + 1] = entry.id end
  table.sort(ids)
  for i, id in ipairs(ids) do ids[i] = string.format("%.0f", id) end
  return ns.Crc32.hex(shared.choices .. "~" .. shared.decision .. "~" .. table.concat(ids, ","))
end

-- `text` in parts of at most SettingsSync.PART bytes, never cut inside a character.
local function partsOf(text)
  local parts, from = {}, 1
  while from <= #text do
    local to = math.min(#text, from + SettingsSync.PART - 1)
    while to < #text and to > from do
      local byte = string.byte(text, to + 1)
      if byte >= 128 and byte < 192 then to = to - 1 else break end
    end
    parts[#parts + 1] = string.sub(text, from, to)
    from = to + 1
  end
  return parts
end

function SettingsSync.new(context)
  local out = context.out or print
  local self = {}
  local frame, outbox
  local registered, inGroup = false, false
  local states = {} -- key -> { settings, copy, at }: what each member said they hold
  local pushed -- { id, text }: the settings this player sent to the group they are in
  local given = {} -- key -> id: who has the settings pushed already (they said so, or were sent them)
  local incoming = {} -- key -> { check, total, parts, got }: a loot master's settings coming in
  local waiting -- { shared, from }: settings that wait for our own loot session to end
  local tellToken, retrying = 0, false
  local stats = { taken = 0, refused = 0, dropped = 0, errors = 0 }

  local function changed()
    if context.changed then pcall(context.changed) end
  end
  local function myName()
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and name or nil
  end
  local function isMe(name) return keyOf(name) ~= nil and keyOf(name) == keyOf(myName()) end
  local function groupChat()
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
  end
  local function isMember(name)
    for _, member in ipairs(context.members and context.members() or {}) do
      if keyOf(member) == keyOf(name) then return true end
    end
    return false
  end
  local function officer(name) return context.officer ~= nil and context.officer(name) == true end

  local function box()
    if not outbox then
      outbox = ns.Net.Outbox.new({
        send = function(prefix, text, chat, target) return C_ChatInfo.SendAddonMessage(prefix, text, chat, target) end,
        now = GetTime, after = C_Timer.After, prefix = SettingsSync.PREFIX, encounter = IsEncounterInProgress,
        onDrop = function() stats.dropped = stats.dropped + 1 end,
      })
    end
    return outbox
  end

  function self.myId() return SettingsSync.id(context.shared()) end

  local function holding(why)
    local copy = context.priorities and context.priorities() or nil
    local at = copy and type(copy.at) == "number" and copy.at or nil
    return "S~" .. SettingsSync.VERSION .. "~" .. why .. "~" .. self.myId() .. "~" .. (at and tostring(copy.id) or "") .. "~"
      .. (at and string.format("%.0f", at) or "")
  end

  -- Say to the group what this addon holds, `delay` seconds from now; a later call replaces an earlier one that has not gone out.
  local function plan(why, delay)
    tellToken = tellToken + 1
    local token = tellToken
    C_Timer.After(delay, function()
      local chat = groupChat()
      if token == tellToken and chat and registered then box().push(holding(why), chat) end
    end)
  end

  -- Ours changed (a setting, or the priorities came in).
  function self.tell()
    changed()
    if groupChat() then plan("c", SettingsSync.TELL_DELAY) end
  end

  -- Ask the group what they hold; what was heard before is forgotten.
  function self.ask()
    local chat = groupChat()
    if not chat or not registered then return false end
    states = {}
    box().push("Q~" .. SettingsSync.VERSION, chat)
    return true
  end

  local function sendSettings(text, chat, target)
    local parts = partsOf(text)
    local check = ns.Crc32.hex(text)
    for seq, part in ipairs(parts) do
      box().push("P~" .. SettingsSync.VERSION .. "~" .. check .. "~" .. seq .. "~" .. #parts .. "~" .. part, chat, target)
    end
  end

  -- Whether this player may send their settings: Officer Alt or higher, or nobody would take them.
  function self.mayPush() return officer(myName()) end

  -- Sync group: our settings to everyone in the group. Returns true, or false and why.
  function self.push()
    local chat = groupChat()
    if not chat then return false, "join a group first: the settings go to the addons in your group." end
    if IsEncounterInProgress() then return false, "a boss fight is on: the game blocks addon messages until it ends." end
    if not registered then return false, "the game would not register the message prefix, so nothing can be sent." end
    if not self.mayPush() then return false, "only the guild rank Officer Alt and higher can sync their settings to the group." end
    pushed, given, waiting = { id = self.myId(), text = SettingsSync.write(context.shared()) }, {}, nil
    sendSettings(pushed.text, chat)
    return true
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Receiving
  ---------------------------------------------------------------------------------------------------------------

  local function take()
    if not waiting then return end
    if context.busy and context.busy() then
      if not retrying then
        retrying = true
        C_Timer.After(SettingsSync.RETRY, function()
          retrying = false
          take()
        end)
      end
      return
    end
    local shared, from = waiting.shared, waiting.from
    waiting = nil
    if SettingsSync.id(shared) ~= self.myId() then
      pushed = nil
      context.take(shared, from)
      stats.taken = stats.taken + 1
      out("settings updated from " .. from .. "'s addon. /im sync undo brings yours back.")
    end
    self.tell()
  end

  local function onPart(text, sender)
    local check, seq, total, part = string.match(text, "^P~%d+~(%x+)~(%d+)~(%d+)~(.*)$")
    seq, total = tonumber(seq), tonumber(total)
    if not check or total < 1 or total > SettingsSync.MAX_PARTS or seq < 1 or seq > total then return end
    local key = keyOf(sender)
    local current = incoming[key]
    if not current or current.check ~= check or current.total ~= total then
      -- (the rank is looked up once for each time they send: it reads the guild roster)
      current = { check = check, total = total, parts = {}, got = 0, trusted = officer(sender) }
      incoming[key] = current
      if not current.trusted then stats.refused = stats.refused + 1 end
    elseif seq == 1 and not current.trusted then
      current.trusted = officer(sender) -- (the guild roster may have come in meanwhile)
    end
    if not current.trusted or current.parts[seq] then return end
    current.parts[seq] = part
    current.got = current.got + 1
    if current.got < total then return end
    incoming[key] = nil
    local whole = table.concat(current.parts)
    local shared = ns.Crc32.hex(whole) == check and SettingsSync.read(whole) or nil
    if not shared then
      stats.refused = stats.refused + 1
      return
    end
    waiting = { shared = shared, from = sender }
    take()
  end

  local function onState(text, sender)
    local why, settings, copy, at = string.match(text, "^S~%d+~(%l)~(%x+)~([^~]*)~(%d*)$")
    if not why then return end
    local key = keyOf(sender)
    states[key] = { settings = settings, copy = copy ~= "" and copy or nil, at = tonumber(at) }
    changed()
    if not pushed or pushed.id ~= self.myId() then return end
    if settings == pushed.id then
      given[key] = pushed.id
    elseif why == "j" and given[key] ~= pushed.id and isMember(sender) then
      given[key] = pushed.id
      sendSettings(pushed.text, "WHISPER", sender) -- (they came after Sync group)
    end
  end

  function self.onMessage(prefix, text, chat, sender)
    if prefix ~= SettingsSync.PREFIX or type(text) ~= "string" or type(sender) ~= "string" or isMe(sender) then return end
    if issecretvalue and issecretvalue(text) then return end
    local kind, version = string.match(text, "^(%u)~(%d+)")
    if version ~= SettingsSync.VERSION then return end
    local fromGroup = chat == "PARTY" or chat == "RAID" or chat == "INSTANCE_CHAT"
    if not fromGroup and not (chat == "WHISPER" and isMember(sender)) then return end
    if kind == "S" then
      onState(text, sender)
    elseif kind == "P" then
      onPart(text, sender)
    elseif kind == "Q" and fromGroup then
      box().push(holding("a"), "WHISPER", sender)
    end
  end

  -- Joining a group (or a loading screen in one) says what this addon holds; leaving it forgets the others.
  function self.rosterChanged(entered)
    local now = groupChat() ~= nil
    if now and (entered or not inGroup) then plan("j", SettingsSync.JOIN_DELAY) end
    if inGroup and not now then states, pushed, given, incoming = {}, nil, {}, {} end
    inGroup = now
  end

  function self.listen()
    if frame then return end
    local ok, code = pcall(C_ChatInfo.RegisterAddonMessagePrefix, SettingsSync.PREFIX)
    registered = ok and (code == 0 or code == 1 or code == true or code == nil)
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("GROUP_ROSTER_UPDATE")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(_, event, ...)
      local good
      if event == "CHAT_MSG_ADDON" then
        good = pcall(self.onMessage, ...)
      else
        good = pcall(self.rosterChanged, event == "PLAYER_ENTERING_WORLD")
      end
      if not good then stats.errors = stats.errors + 1 end
    end)
  end

  -- How what `name` holds stands to ours (see the top of the file), or nil when they have not said.
  function self.state(name)
    local theirs = states[keyOf(name) or ""]
    if not theirs then return nil end
    local mine = context.priorities and context.priorities() or nil
    local priorities
    if not theirs.at then
      priorities = "none"
    elseif not mine or theirs.at > mine.at then
      priorities = "newer"
    elseif theirs.at < mine.at then
      priorities = "older"
    else
      priorities = "same"
    end
    return { settings = theirs.settings == self.myId() and "same" or "other", priorities = priorities }
  end

  function self.waiting() return waiting ~= nil end
  function self.stats() return stats end
  return self
end
