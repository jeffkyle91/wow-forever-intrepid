-- Intrepid Manager: the receipts sync (ADDON-004 as proposed; the loot owner's decisions 1a to 3a of 2026-12-01). Every award a loot
-- master makes reaches the addons of the guild rank Officer Alt and higher, which keep every loot master's awards (core/Collected)
-- and pass them on to each other, so the loot owner gets them all even when he never plays at the same time as the loot master. A
-- loot master below Officer Alt keeps nobody's: their addon offers its own awards to the officers' and nothing else. Patterned on the
-- priority sync (net/PrioSync.lua), with a prefix of its own.
--
-- Messages (prefix AwardSync.PREFIX, fields joined by "~"; a build before 0.0.48 has not registered the prefix and never sees them):
--   H~1~<digest>~<count>~<kind>      on GUILD: "I hold <count> awards and deletions of the last 30 days, digest <digest>" (Collected.
--                                    holdings; "" and 0 when none). kind "j": said 30 to 90 s after login and by /im sync send, and
--                                    every addon with awards to offer answers an officer's; "n": its awards changed (AwardSync.
--                                    CHANGE_DELAY after the last change), and an officer whose holdings differ answers; "a": an answer
--                                    (2 to 8 s later, unless an officer said the same digest meanwhile), which nobody answers. At most
--                                    one every AwardSync.HELLO_GAP seconds; one due inside the gap is said at its end.
--   I~1~<digest>                     by whisper, from an officer who has not reconciled that digest with the sender: "send me your
--                                    inventory" (one entry per loot session: its count, newest change and digest).
--   W~1~<session>,<session>,...      by whisper, from an officer: "send me these sessions", as many as fit in one message; the next
--                                    ones when they have come.
--   P~1~<stream>~<seq>~<total>~<part>  by whisper: part <seq> of <total> of an inventory (stream "v...") or of one session's awards
--                                    string (stream "b...", Collected.write: one for each session asked for, empty for one no longer
--                                    held), AwardSync.PART characters each, AwardSync.RATE a second, one guildmate after the other.
-- What it costs (tests/collected_test.lua measures it): four raid teams, two nights a week, about 40 awards a night make about 1,400
-- awards in some 340 loot sessions over 30 days. An officer's inventory is then about 11,000 characters (55 parts, 11 s); an officer
-- who holds none of it takes in about 640,000 characters (some 3,200 parts, 11 minutes at 5 a second), once; after that only the
-- sessions that changed travel, and a hello whose digest an officer reconciled already (kept in the saved variables) costs nothing.
--
-- Who keeps what: an addon of Officer Alt or higher (the guild roster; the same check as the priority sync) keeps the receipts and
-- asks for what it lacks or holds older, one guildmate at a time; its own awards stay in its awards log. Below that rank the addon
-- never asks and keeps nothing, and offers only its own awards: those whose loot master is the character logged in (an award made
-- before 0.0.48 is given the name logged in the first time it goes out, and keeps it: game/Exchange). Trust: a string is read whole
-- (Collected.read) before anything in it is taken; an award is taken from an Officer Alt or higher (a relay, any loot master's) or
-- from a lower rank only when its `master` is that sender (the sender's name comes from the game server); everything else is refused
-- and counted. An award id stays with the loot master it first came with (core/Collected): a copy or a deletion of it under another
-- is refused and counted apart. Nothing is taken from, or sent to, a name off the guild roster, and only officers are answered.
-- When: a boss fight pauses everything this client sends, and so does its own loot session while it runs (a session's messages go
-- first; it all goes on when the session ends). A guildmate who goes quiet is given up after AwardSync.STALL seconds and asked again
-- later, the wait doubling from AwardSync.ASK_AGAIN up to AwardSync.MAX_WAIT.
--
--   local sync = ns.Net.AwardSync.new({
--     store = ns.Collected.new(db),                  -- the receipts
--     own = function() return exchange.log() end,    -- the awards log
--     tombs = function() return exchange.tombstones() end,
--     masterOf = function(record) return exchange.masterOf(record) end, -- the loot master of an award of the log
--     officer = function(name) return true, false or nil end, -- Officer Alt or higher (nil: not on the guild roster)
--     sessionOpen = function() return false end,     -- this client's own loot session runs
--     changed = function() end,                      -- the receipts changed (the history repaints)
--     out = print,                                   -- one line in the chat when receipts came in
--   })
--   sync.listen()                -- once, at load
--   sync.changed()               -- the awards log changed: tell the guild a moment later
--   sync.hello("j")              -- /im sync send
--   sync.status(nowServer)       -- lines for /im sync
--   sync.active()                -- something is being sent, or taken in, now
--
-- The sync test (build 0.0.49, net/SyncTest) makes a second one of these with a test configuration, so the test runs this code:
-- context.prefix (its own prefix, which no older build has registered), label (the chat line's first word, "Test"), window (the
-- seconds an award is passed on, instead of the 30 days), test = true (test strings: Collected.write and Collected.read with every
-- award test = true), store, own and tombs (its own store and lists), and yield(): true while the real syncs send or take in, so
-- the test one sends nothing (no hello, no ask, no part) until they are done. The real one has none of these.

local _, ns = ...

local AwardSync = {}
ns.Net = ns.Net or {}
ns.Net.AwardSync = AwardSync

AwardSync.PREFIX = "IMAwards1"
AwardSync.VERSION = "1"
AwardSync.PART = 200 -- characters of a string in one message (the header takes up to about 30 of the 255)
AwardSync.RATE = 5 -- messages a second while sending
AwardSync.HELLO_GAP = 60 -- seconds between two hellos of this client
AwardSync.LOGIN_DELAY = { 30, 90 } -- seconds after login before the first hello
AwardSync.CHANGE_DELAY = 20 -- seconds after the last change to the awards before the hello that says so
AwardSync.ANSWER_DELAY = { 2, 8 } -- seconds before an answer
AwardSync.STALL = 30 -- seconds without a part before a guildmate is given up
AwardSync.ASK_AGAIN = 120 -- seconds before a guildmate given up is asked again (doubling)
AwardSync.MAX_WAIT = 960 -- the longest wait before asking again
AwardSync.MAX_SENDS = 20 -- officers queued to be sent something at one time
AwardSync.MAX_SESSIONS = 64 -- sessions queued for one officer
AwardSync.MAX_TEXT = 100000 -- the longest string taken in (one session's awards, or an inventory)
AwardSync.RANK_CACHE = 30 -- seconds this client's own guild rank is kept before the roster is read again
AwardSync.REFRESH = 300 -- seconds the holdings are kept before they are worked out again (the 30 days move on)
AwardSync.WATCH = 5 -- seconds between two looks at what is coming in and who to ask next

local SUCCESS = 0
local STRONGER = { j = 3, n = 2, a = 1 }

local function split(text)
  local fields = {}
  for field in string.gmatch(text .. "~", "([^~]*)~") do fields[#fields + 1] = field end
  return fields
end

local function backoff(n) return math.min(AwardSync.ASK_AGAIN * 2 ^ (n - 1), AwardSync.MAX_WAIT) end

function AwardSync.new(context)
  local Collected = ns.Collected
  local keyOf = Collected.nameKey
  local now = context.now or GetTime
  local serverTime = context.server or function() return GetServerTime() end
  local function server() return math.floor(serverTime()) end -- (whole seconds, as the spec has them)
  local after = context.after or function(seconds, fn) C_Timer.After(seconds, fn) end
  local random = context.random or math.random
  local out = context.out or print
  local store = context.store
  local PREFIX = context.prefix or AwardSync.PREFIX
  local LABEL = context.label or "Receipts"
  local test = context.test == true
  local self = {}

  local frame
  local registered = false
  local lastHello -- when this client last said hello
  local pending, pendingTimer = nil, false -- the strongest hello waiting for the gap, a boss fight or the loot session
  local answerGeneration = 0 -- raised when a planned answer is no longer needed
  local changeGeneration = 0 -- raised by every change: the hello says the last one
  local outgoing = {} -- { { to, key, kind = "v" or "b", sessions, text, stream, size, total, seq, last, tries } }: the first one now
  local sending = false
  local streams = 0 -- this client's stream counter
  local lastServed -- { name, at }: the last officer sent anything
  local pull -- { name, key, digest, stage = "inventory" or "sessions", wanted, next, round, incoming, last, result }: the guildmate asked
  local asked = {} -- key -> { next, misses }: a guildmate given up, and when it may be asked again
  local heard = {} -- key -> { name, digest, count, kind, t, officer }: what each guildmate said last
  local stats = {
    hellos = 0, inventories = 0, asks = 0, served = 0, strings = 0, refused = 0, conflicts = 0, badStrings = 0, sendErrors = 0,
  }
  local held, heldAt, heldVersion, heldRank -- the holdings, kept AwardSync.REFRESH seconds
  local version = 0 -- raised when the awards log changed

  local function me()
    if context.me then return context.me() end
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and name or nil
  end

  local function isMe(name) return keyOf(name) ~= nil and keyOf(name) == keyOf(me()) end

  -- The loot master of an award of the awards log (kept beside it, game/Exchange), or nil.
  local function masterOf(record)
    if context.masterOf then return context.masterOf(record) end
    return record.master
  end

  local function send(text, chat, target)
    if not registered then return false end
    local sender = context.send or function(...) return C_ChatInfo.SendAddonMessage(...) end
    local ok, result = pcall(sender, PREFIX, text, chat, target)
    if ok and (result == nil or result == true or result == SUCCESS) then return true end
    stats.sendErrors = stats.sendErrors + 1
    return false
  end

  local function encounter()
    if context.encounter then return context.encounter() end
    return IsEncounterInProgress ~= nil and IsEncounterInProgress() == true
  end

  local function sessionOpen() return context.sessionOpen ~= nil and context.sessionOpen() == true end

  -- The sync test's: the real syncs send or take in now, and go first.
  local function yielding() return context.yield ~= nil and context.yield() == true end

  -- Whether this client sends nothing now: a boss fight (the game refuses it), its own loot session (whose messages go first), or
  -- (the sync test's) the real syncs at work.
  local function busy() return encounter() or sessionOpen() or yielding() end

  local function inGuild()
    if context.inGuild then return context.inGuild() end
    return IsInGuild ~= nil and IsInGuild() == true
  end

  local function officer(name)
    if context.officer then return context.officer(name) end
    return nil
  end

  -- Whether this player is of Officer Alt or higher (keeps the receipts), kept AwardSync.RANK_CACHE seconds.
  local myRank, myRankAt
  local function collecting()
    if myRankAt == nil or now() - myRankAt >= AwardSync.RANK_CACHE then
      myRank, myRankAt = officer(me()) == true, now()
    end
    return myRank
  end

  local function between(range) return range[1] + (range[2] - range[1]) * random() end

  ---------------------------------------------------------------------------------------------------------------
  -- What this addon holds
  ---------------------------------------------------------------------------------------------------------------

  -- The holdings (Collected.holdings) and the ids of the awards log, worked out again when the awards or the receipts changed, the
  -- rank changed, or AwardSync.REFRESH went by.
  local ownIds = {}
  local function holdings()
    local rank = collecting()
    local storeVersion = store and store.version() or 0
    local stamp = version .. "/" .. storeVersion
    if held and heldVersion == stamp and heldRank == rank and now() - heldAt < AwardSync.REFRESH then return held end
    local name = me()
    local mine = keyOf(name)
    local awards, tombs, ids = {}, {}, {}
    local log = context.own and context.own() or {}
    for _, record in ipairs(log) do
      if type(record) == "table" and type(record.id) == "string" then
        ids[record.id] = true
        -- (an officer passes on everything in its log; a lower rank only what it made as the character logged in)
        if not record.practice then
          local master = not rank and masterOf(record) or nil
          if rank or master == nil or keyOf(master) == mine then awards[#awards + 1] = record end
        end
      end
    end
    for _, tomb in ipairs(context.tombs and context.tombs() or {}) do
      if rank or tomb.master == nil or keyOf(tomb.master) == mine then tombs[#tombs + 1] = tomb end
    end
    if rank and store then
      for _, award in ipairs(store.list()) do
        if not ids[award.id] then awards[#awards + 1] = award end
      end
      for _, tomb in ipairs(store.tombs()) do
        if not ids[tomb.id] then tombs[#tombs + 1] = tomb end
      end
    end
    ownIds = ids
    held = Collected.holdings(awards, tombs, server(), name, context.window)
    heldAt, heldVersion, heldRank = now(), stamp, rank
    return held
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Hello
  ---------------------------------------------------------------------------------------------------------------

  -- Say `kind` later: at the gap's end, after the boss fight or after the loot session; a stronger kind waiting wins.
  local function later(kind, seconds)
    if not pending or STRONGER[kind] > STRONGER[pending] then pending = kind end
    if pendingTimer then return end
    pendingTimer = true
    after(seconds, function()
      pendingTimer = false
      local waiting = pending
      pending = nil
      if waiting then self.hello(waiting) end
    end)
  end

  function self.hello(kind)
    kind = STRONGER[kind] and kind or "n"
    if not inGuild() then return false end
    if lastHello and now() - lastHello < AwardSync.HELLO_GAP then
      later(kind, AwardSync.HELLO_GAP - (now() - lastHello) + 0.1)
      return false
    end
    if busy() then
      later(kind, encounter() and 5 or 15)
      return false
    end
    local mine = holdings()
    -- (nothing to offer, and below Officer Alt nothing to ask for: nothing to say)
    if mine.count == 0 and not collecting() then return false end
    local text = "H~" .. AwardSync.VERSION .. "~" .. mine.digest .. "~" .. string.format("%.0f", mine.count) .. "~" .. kind
    if send(text, "GUILD") then
      lastHello = now()
      stats.hellos = stats.hellos + 1
      answerGeneration = answerGeneration + 1 -- (said it: a planned answer is not needed)
      return true
    end
    return false
  end

  -- The awards log changed (an award, a delivery, a take-back, a delete): tell the guild AwardSync.CHANGE_DELAY after the last change.
  function self.changed()
    version = version + 1
    changeGeneration = changeGeneration + 1
    local planned = changeGeneration
    after(AwardSync.CHANGE_DELAY, function()
      if planned == changeGeneration then self.hello("n") end
    end)
  end

  local function answer(planned)
    if answerGeneration ~= planned then return end
    self.hello("a")
  end

  local function planAnswer()
    local planned = answerGeneration + 1
    answerGeneration = planned
    after(between(AwardSync.ANSWER_DELAY), function() answer(planned) end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Asking (Officer Alt and higher)
  ---------------------------------------------------------------------------------------------------------------

  -- A guildmate who went quiet (or could not be asked) is asked again later, the wait doubling; a hello of theirs with other
  -- holdings ends the wait.
  local function wait(key, digest)
    local before = asked[key]
    local misses = (before and before.misses or 0) + 1
    asked[key] = { misses = misses, next = now() + backoff(misses), digest = digest }
  end

  local function giveUp()
    local current = pull
    pull = nil
    if current then wait(current.key, current.digest) end
  end

  -- What came in from `name`, in one line: "Receipts: 12 awards from Bram Tollet's addon."
  local function report(current)
    local result = current.result
    local awards, deleted = result.taken + result.newer, result.deleted
    if awards + deleted == 0 then return end
    local parts = {}
    if awards > 0 then parts[#parts + 1] = (awards == 1 and "1 award" or (string.format("%.0f", awards) .. " awards")) end
    if deleted > 0 then parts[#parts + 1] = (deleted == 1 and "1 deletion" or (string.format("%.0f", deleted) .. " deletions")) end
    out(LABEL .. ": " .. table.concat(parts, " and ") .. " from " .. tostring(current.name) .. "'s addon.")
  end

  local function finish(digest)
    local current = pull
    pull = nil
    if not current then return end
    asked[current.key] = nil
    digest = digest or current.digest
    if store then store.setPeer(current.key, digest, server()) end
    -- (what they hold now, which is newer than what their hello said)
    if heard[current.key] then heard[current.key].digest = digest end
    report(current)
  end

  local startNext -- (below)

  -- The next sessions asked for: as many of the wanted ones as fit in one message.
  local function askRound()
    local current = pull
    if encounter() or yielding() then
      -- (the game sends nothing during a boss fight: ask when it is over; the sync test's waits for the real syncs)
      after(3, function()
        if pull == current then askRound() end
      end)
      return
    end
    local keys, size = {}, 4
    while current.next <= #current.wanted do
      local key = current.wanted[current.next]
      if size + #key + 1 > 255 then break end
      keys[#keys + 1] = key
      size = size + #key + 1
      current.next = current.next + 1
    end
    if #keys == 0 then
      finish(current.inventory)
      if startNext then startNext() end
      return
    end
    if send("W~" .. AwardSync.VERSION .. "~" .. table.concat(keys, ","), "WHISPER", current.name) then
      stats.asks = stats.asks + 1
      current.round = #keys
      current.last = now()
    else
      giveUp()
    end
  end

  -- Ask `entry` (what a guildmate said) for its inventory.
  local function start(entry)
    if send("I~" .. AwardSync.VERSION .. "~" .. entry.digest, "WHISPER", entry.name) then
      stats.inventories = stats.inventories + 1
      pull = {
        name = entry.name, key = keyOf(entry.name), digest = entry.digest, stage = "inventory", last = now(),
        result = { taken = 0, newer = 0, deleted = 0, refused = 0 }, got = 0,
      }
    else
      wait(keyOf(entry.name), entry.digest)
    end
  end

  -- Whether what `entry` said is worth asking for now.
  local function worth(entry, mine)
    if not entry or entry.digest == nil or entry.digest == "" or entry.digest == mine.digest then return false end
    if store and store.peer(keyOf(entry.name)) == entry.digest then return false end
    local waiting = asked[keyOf(entry.name)]
    if waiting and now() < waiting.next then return false end
    return true
  end

  startNext = function()
    if pull or encounter() or yielding() or not collecting() or not inGuild() then return end
    local mine = holdings()
    local pick
    for _, entry in pairs(heard) do
      if worth(entry, mine) and (not pick or entry.t < pick.t) then pick = entry end
    end
    if pick then start(pick) end
  end

  local function inventoryCame(text)
    local current = pull
    local theirs, digest = Collected.readInventory(text)
    if not theirs then
      stats.badStrings = stats.badStrings + 1
      giveUp()
      return
    end
    current.inventory = digest
    current.wanted = Collected.wanted(holdings(), theirs)
    current.total = #current.wanted
    current.next = 1
    current.stage = "sessions"
    askRound()
  end

  local function sessionCame(text)
    local current = pull
    current.got = current.got + 1
    local read = Collected.read(text, test)
    if not read.ok then
      stats.badStrings = stats.badStrings + 1
    else
      stats.strings = stats.strings + 1
      local rank = officer(current.name)
      local result
      if rank == nil then
        result = { taken = 0, newer = 0, deleted = 0, refused = #read.awards + #read.gone } -- (no longer on the guild roster)
      else
        result = store.take(read, current.name, rank == true, function(id) return ownIds[id] == true end, server())
      end
      for _, name in ipairs({ "taken", "newer", "deleted", "refused" }) do current.result[name] = current.result[name] + result[name] end
      stats.refused = stats.refused + result.refused
      stats.conflicts = stats.conflicts + (result.conflict or 0)
      if result.taken + result.newer + result.deleted > 0 then
        held = nil -- (worked out again)
        if context.changed then pcall(context.changed) end
        self.changed()
      end
    end
    current.round = current.round - 1
    if current.round <= 0 then askRound() end
  end

  local function onPart(fields, text, sender)
    local current = pull
    if not (current and keyOf(sender) == current.key) then return end -- (only from the guildmate asked)
    local stream, seq, total = fields[3], tonumber(fields[4]), tonumber(fields[5])
    local kind = string.sub(stream or "", 1, 1)
    if not ((kind == "v" and current.stage == "inventory") or (kind == "b" and current.stage == "sessions")) then return end
    if not (seq and total) or total < 1 or seq < 1 or seq > total or total * AwardSync.PART > AwardSync.MAX_TEXT then return end
    local part = string.match(text, "^P~[^~]*~[^~]*~[^~]*~[^~]*~(.*)$")
    if not part then return end
    local incoming = current.incoming
    if not incoming or incoming.stream ~= stream then
      incoming = { stream = stream, total = total, parts = {}, got = 0 }
      current.incoming = incoming
    end
    if total ~= incoming.total then return end
    current.last = now()
    if incoming.parts[seq] == nil then
      incoming.parts[seq] = part
      incoming.got = incoming.got + 1
    end
    if incoming.got < incoming.total then return end
    current.incoming = nil
    local whole = table.concat(incoming.parts)
    if kind == "v" then inventoryCame(whole) else sessionCame(whole) end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Sending (to officers only)
  ---------------------------------------------------------------------------------------------------------------

  local function nextStream(kind)
    streams = streams + 1
    return kind .. ns.Ids.base36(streams)
  end

  -- The text of the next stream of `current`: its inventory, or the next session's awards string. False when it has nothing left.
  local function prepare(current)
    local mine = holdings()
    if current.kind == "v" then
      if current.done then return false end
      current.done = true
      current.text = Collected.inventory(mine)
    else
      local key = table.remove(current.sessions, 1)
      if not key then return false end
      local at = server()
      current.text = Collected.write(mine.sessions[key], {
        id = ns.Ids.exportId(at, function(n) return math.floor(random() * n) % n + 1 end), at = at,
        by = "IntrepidManager/" .. string.sub(tostring(context.version or "unknown"), 1, 40), master = me(),
        masterOf = context.masterOf, test = test,
      })
    end
    current.stream = nextStream(current.kind)
    current.size = math.min(AwardSync.PART, 255 - 20 - #current.stream)
    current.total = math.max(1, math.ceil(#current.text / current.size))
    current.seq = 1
    return true
  end

  local pump
  pump = function()
    local current = outgoing[1]
    if not current then
      sending = false
      return
    end
    if busy() then
      after(3, pump)
      return
    end
    if not current.text and not prepare(current) then
      table.remove(outgoing, 1)
      after(0, pump)
      return
    end
    local first = (current.seq - 1) * current.size + 1
    local part = string.sub(current.text, first, first + current.size - 1)
    local text = "P~" .. AwardSync.VERSION .. "~" .. current.stream .. "~" .. current.seq .. "~" .. current.total .. "~" .. part
    if send(text, "WHISPER", current.to) then
      current.seq = current.seq + 1
      current.tries = 0
      current.last = now()
      if current.seq > current.total then
        current.text = nil
        stats.served = stats.served + 1
        lastServed = { name = current.to, at = server() }
      end
    else
      current.tries = (current.tries or 0) + 1
      if current.tries > 20 then table.remove(outgoing, 1) end -- (offline, or the game will not take it)
    end
    after(1 / AwardSync.RATE, pump)
  end

  local function queue(entry)
    outgoing[#outgoing + 1] = entry
    if not sending then
      sending = true
      pump()
    end
  end

  -- An officer asked for the inventory (only an officer collects; nobody off the guild roster is answered). One already queued for
  -- them is enough; one sent before is sent again, as they ask again only after giving the last one up.
  local function serveInventory(name)
    local key = keyOf(name)
    if not key then return end
    for _, entry in ipairs(outgoing) do
      if entry.key == key and entry.kind == "v" then return end
    end
    if #outgoing >= AwardSync.MAX_SENDS then return end
    if officer(name) ~= true then return end
    queue({ to = name, key = key, kind = "v" })
  end

  -- An officer asked for sessions: each is sent, one after the other, after what is queued for them already.
  local function serveSessions(name, list)
    local key = keyOf(name)
    if not key or type(list) ~= "string" or list == "" then return end
    local entry
    for _, each in ipairs(outgoing) do
      if each.key == key and each.kind == "b" then entry = each end
    end
    if not entry then
      if #outgoing >= AwardSync.MAX_SENDS then return end
      if officer(name) ~= true then return end
      entry = { to = name, key = key, kind = "b", sessions = {} }
    end
    for session in string.gmatch(list .. ",", "([^,]*),") do
      if #entry.sessions >= AwardSync.MAX_SESSIONS then break end
      if (ns.Ids.isId(session) or session == Collected.NO_SESSION) then entry.sessions[#entry.sessions + 1] = session end
    end
    if #entry.sessions == 0 then return end
    local queued = false
    for _, each in ipairs(outgoing) do queued = queued or each == entry end
    if not queued then queue(entry) end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Messages
  ---------------------------------------------------------------------------------------------------------------

  local function onHello(fields, sender)
    local digest, count, kind = fields[3], tonumber(fields[4]) or 0, fields[5]
    if not STRONGER[kind] or not string.match(digest or "", "^%x*$") then return end
    local key = keyOf(sender)
    if not key then return end
    local rank = officer(sender)
    if rank == nil then return end -- (not on the guild roster)
    heard[key] = { name = sender, digest = digest, count = count, kind = kind, t = now(), officer = rank == true }
    if asked[key] and asked[key].digest ~= digest then asked[key].next = now() end -- (they speak, with news: no need to wait)
    local mine = holdings()
    if rank == true and digest ~= "" and digest == mine.digest then
      answerGeneration = answerGeneration + 1 -- (an officer said what this addon holds: whoever asked hears it there)
    elseif rank == true and mine.count > 0 and digest ~= mine.digest then
      -- an officer logged in: every addon with awards to offer says what it holds; an officer's news: another officer whose
      -- holdings differ says so, so that the two take what each lacks
      if kind == "j" or (kind == "n" and collecting()) then planAnswer() end
    end
    if collecting() and not pull and not encounter() and not yielding() and worth(heard[key], mine) then start(heard[key]) end
  end

  function self.onMessage(prefix, text, chat, sender)
    if prefix ~= PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
    if issecretvalue and issecretvalue(text) then return end
    if isMe(sender) then return end
    local fields = split(text)
    if fields[2] ~= AwardSync.VERSION then return end
    local kind = fields[1]
    if kind == "H" and chat == "GUILD" then
      onHello(fields, sender)
    elseif kind == "I" and chat == "WHISPER" then
      serveInventory(sender)
    elseif kind == "W" and chat == "WHISPER" then
      serveSessions(sender, fields[3])
    elseif kind == "P" and chat == "WHISPER" then
      onPart(fields, text, sender)
    end
  end

  -- What is coming in that went quiet is given up (a boss fight here holds the sender's parts too, and the sync test's own asks wait
  -- for the real syncs); then the next guildmate to ask.
  local function watch()
    if pull and (encounter() or yielding()) then pull.last = now() end
    if pull and now() - pull.last >= AwardSync.STALL then
      local current = pull
      giveUp()
      report(current)
    end
    startNext()
    after(AwardSync.WATCH, watch)
  end

  function self.listen()
    if frame then return end
    local ok, code = pcall(C_ChatInfo.RegisterAddonMessagePrefix, PREFIX)
    registered = ok and (code == 0 or code == 1 or code == true or code == nil)
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end -- (the ranks, to know the officers)
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnEvent", function(_, event, ...)
      if event ~= "CHAT_MSG_ADDON" then return end
      local good = pcall(self.onMessage, ...)
      if not good then stats.errors = (stats.errors or 0) + 1 end
    end)
    if store then pcall(store.prune, server()) end
    after(between(AwardSync.LOGIN_DELAY), function() self.hello("j") end)
    after(AwardSync.WATCH, watch)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- /im sync
  ---------------------------------------------------------------------------------------------------------------

  local function awardsText(n) return n == 1 and "1 award" or (string.format("%.0f", n) .. " awards") end

  local function ago(nowServer, at)
    if not (nowServer and at and ns.Night and ns.Night.ago) then return nil end
    return ns.Night.ago(math.max(0, nowServer - at))
  end

  -- /im sync: what this addon holds and passes on, what came in last, and what goes out.
  function self.status(nowServer)
    local lines = {}
    if collecting() and store then
      local kept = store.stats()
      if kept.awards == 0 then
        lines[#lines + 1] = "Receipts: none collected yet."
      else
        local line = "Receipts: " .. awardsText(kept.awards) .. " from " .. kept.masters .. (kept.masters == 1 and " loot master" or " loot masters")
        local last = kept.last
        if type(last) == "table" and last.from then
          local when = ago(nowServer, last.at)
          line = line .. ", the last from " .. tostring(last.from) .. "'s addon" .. (when and (" " .. when) or "")
        end
        lines[#lines + 1] = line .. "."
      end
      local mine, inStep, total = holdings(), 0, 0
      for key, entry in pairs(heard) do
        if entry.digest ~= "" then
          total = total + 1
          if entry.digest == mine.digest or (store.peer(key) == entry.digest) then inStep = inStep + 1 end
        end
      end
      lines[#lines + 1] = "Receipts: heard from " .. total .. (total == 1 and " addon" or " addons") .. " with awards since login, "
        .. inStep .. " taken in."
      if pull then
        if pull.stage == "inventory" then
          lines[#lines + 1] = "Receipts: asking " .. tostring(pull.name) .. "'s addon what it holds."
        else
          lines[#lines + 1] = "Receipts: taking in from " .. tostring(pull.name) .. "'s addon: " .. pull.got .. " of "
            .. pull.total .. (pull.total == 1 and " session." or " sessions.")
        end
      end
      if stats.refused > 0 then
        lines[#lines + 1] = "Receipts: " .. awardsText(stats.refused) .. " refused since login (not that addon's to pass on)."
      end
      if stats.conflicts > 0 then
        lines[#lines + 1] = "Receipts: " .. awardsText(stats.conflicts)
          .. " refused since login (another loot master's award has the same id)."
      end
    else
      local mine = holdings()
      if mine.awards == 0 then
        lines[#lines + 1] = "Receipts: you have no awards of the last 30 days to pass on."
      else
        lines[#lines + 1] = "Receipts: your " .. awardsText(mine.awards) .. " of the last 30 days go to the officers' addons."
      end
    end
    if lastServed then
      local when = ago(nowServer, lastServed.at)
      lines[#lines + 1] = "Receipts: last sent to " .. tostring(lastServed.name) .. (when and (" " .. when) or "") .. "."
    end
    if #outgoing > 0 then
      lines[#lines + 1] = "Receipts: sending to " .. #outgoing .. (#outgoing == 1 and " officer" or " officers")
        .. (busy() and " (waiting for the boss fight or your loot session to end)." or ".")
    end
    return lines
  end

  function self.stats() return stats end
  function self.isRegistered() return registered end
  function self.collecting() return collecting() end
  -- Whether something is being sent, or taken in, now (the sync test's waits while the real one is).
  function self.active() return #outgoing > 0 or pull ~= nil end
  return self
end
