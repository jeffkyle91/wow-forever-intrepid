-- Intrepid Manager: the sync of the assignments (core/Assign, ADDON-007 as proposed). Two ways, on one prefix:
--
-- In the raid. The raid leader, an assistant or an officer presses Share: this raid now uses one team's plan for one raid. Everybody's
-- addon opens on it and tells them their jobs, and every change to that plan goes to the group about a second after it is made. The
-- group channel reaches only this raid, so two raids at the same boss never hear each other. An addon that missed something asks the
-- one who shared for it by whisper, and says when it has the plan, so the leader sees who does.
--
-- In the guild. Officers' addons say on the guild channel which state of all the assignments they hold (one checksum). An addon that
-- holds another state asks for the officer's list of books (Assign.bookOf), then for the books that differ, by whisper. Members who
-- were offline catch up at their next login from any officer online. Nobody presses anything.
--
-- Messages (prefix AssignSync.PREFIX, fields joined by "~"; an older build has not registered it and never sees them):
--   A~1~<team>~<raid>~<sheets>~<names>      to the group: "this raid uses that plan", with the checksums of its two books. By whisper to
--                                           one who joined.
--   J~1                                     to the group: "I joined or reloaded: which plan?"
--   S~1~<team>~<raid>~<sheets>~<names>      by whisper to the one who shared: "this is what I hold of it"
--   N~1~<team>~<raid>~<notes>               right before an A or an S, the same way: the checksum of the team's own notes. 0.0.61, which has
--                                           no such notes, does not know it; an A or S without one says nothing of them.
--   D~1~<id>~<at>~<check>~<seq>~<total>~<part>   a document (core/Assign), in parts: to the group when it changed, by whisper when asked
--   W~1~<book>                              by whisper: "send me that book"; E~1~<book> ends the answer
--   H~1~<digest>                            on GUILD: "this is the state I hold" ("0": nothing)
--   Q~1                                     by whisper to an officer: "which books?"; I~1~<seq>~<total>~<book=digest,...> answers
--
-- What is taken, and from whom: from a guildmate of Officer Alt or higher everything; from the raid's leader or an assistant who is a
-- guildmate only the names and the team's own notes of the plan the raid uses. From anybody else nothing. The newest change of a document wins.
--
--   local sync = ns.Net.AssignSync.new({ store = Assign.store(...), saved = IntrepidManagerDB.assign,
--     officer = fn(name), leads = fn(name), guildmate = fn(name), members = function() return { "Jorren Ashvale", ... } end,
--     changed = function() end,          -- the plan of the raid, or who has it, changed: repaint
--     shared = function(active) end,     -- somebody shared a plan with this raid
--   })
--   sync.listen(); sync.share("blue", "barrow"); sync.active(); sync.summary()

local _, ns = ...

local AssignSync = {}
ns.Net = ns.Net or {}
ns.Net.AssignSync = AssignSync

AssignSync.PREFIX = "IMAsn1"
AssignSync.VERSION = "1"
AssignSync.LINE = 250 -- bytes of one message (the game takes 255)
AssignSync.FLUSH = 1 -- seconds after a change before it goes out: several clicks make one message
AssignSync.ANNOUNCE = 2 -- seconds after a change before the one who shared says the plan's checksums again
AssignSync.ASK_DELAY = 2 -- seconds (and up to 3 more) before a member asks for what is missing of a shared plan
AssignSync.OPEN = 10 -- a plan's names, and then its team's notes, go to the group with Share while they are at most this many messages
AssignSync.RATE = 10 -- whispers a second while sending books
AssignSync.MAX_JOBS = 80 -- books waiting to be sent
AssignSync.STALL = 20 -- seconds without an answer before a pull is given up
AssignSync.JOIN_DELAY = 5 -- seconds after joining (or a loading screen): the group settles first
AssignSync.LOGIN_DELAY = { 25, 70 } -- seconds after login before the first hello
AssignSync.HELLO_GAP = 30 -- seconds between two hellos of this client
AssignSync.SETTLE = 10 -- seconds after the last change before the guild hears of it
AssignSync.KEEP = 12 * 3600 -- seconds a shared plan is kept over a /reload
AssignSync.TRUST = 30 -- seconds an officer's rank is kept before the guild roster is read again
AssignSync.DOUBT = 5 -- the same for somebody who is none
AssignSync.LISTED_WAIT, AssignSync.LISTED_TRIES = 5, 3 -- seconds, and how often, an answer waits for the game to list the guild
AssignSync.MAX_PARTS = 60

local THROTTLED, LOCKDOWN = 3, 11 -- Enum.SendAddonMessageResult

local function keyOf(name) return ns.Assign.keyOf(name) end

-- `text` in parts of at most `size` bytes, never cut inside a character.
local function partsOf(text, size)
  local parts, from = {}, 1
  while from <= #text do
    local to = math.min(#text, from + size - 1)
    while to < #text and to > from do
      local byte = string.byte(text, to + 1)
      if byte >= 128 and byte < 192 then to = to - 1 else break end
    end
    parts[#parts + 1] = string.sub(text, from, to)
    from = to + 1
  end
  return parts
end

function AssignSync.new(context)
  local store, saved = context.store, context.saved
  local random = context.random or math.random
  local V = "~" .. AssignSync.VERSION
  local self = {}
  local frame, outbox
  local registered, inGroup = false, false
  local peers = {} -- key -> { team, raid, sheets, names, notes (nil: 0.0.61, which has none) }: what each member said they hold
  local noted = {} -- key -> { team, raid, notes }: the N a member said last
  local trust = {} -- key -> { officer, at }
  local incoming = {} -- sender and document -> { total, parts, got, at }
  local stats = { taken = 0, refused = 0, sent = 0, errors = 0, hellos = 0 }

  local function changed()
    if context.changed then pcall(context.changed) end
  end
  local function after(seconds, fn)
    C_Timer.After(seconds, function()
      if not pcall(fn) then stats.errors = stats.errors + 1 end
    end)
  end
  local function between(range) return range[1] + (range[2] - range[1]) * random() end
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
    for _, member in ipairs(context.members()) do
      if keyOf(member) == keyOf(name) then return true end
    end
    return false
  end
  local function officer(name)
    local key = keyOf(name) or ""
    local known = trust[key]
    if known and GetTime() - known.at < (known.officer and AssignSync.TRUST or AssignSync.DOUBT) then return known.officer end
    local answer = context.officer(name)
    trust[key] = answer ~= nil and { officer = answer == true, at = GetTime() } or nil -- (nil: the game has not told yet)
    return answer == true
  end
  local function leads(name) return context.leads(name) == true and context.guildmate(name) == true end

  -- The plan this raid uses: saved.active = { team, raid, from, at }.
  local function active() return type(saved.active) == "table" and saved.active or nil end
  local function sheetsOf(plan) return store.bookDigest("b." .. plan.raid) end
  local function namesOf(plan) return store.bookDigest("t." .. plan.team .. "." .. plan.raid) end
  local function notesOf(plan) return store.bookDigest("n." .. plan.team .. "." .. plan.raid) end
  local function notedBy(name, team, raid)
    local said = noted[keyOf(name)]
    return said and said.team == team and said.raid == raid and said.notes or nil
  end
  local function mine(plan) return plan ~= nil and isMe(plan.from) end

  -- Whether a document may come from `sender`.
  local function may(sender, id)
    if officer(sender) then return true end
    local kind, team, raid = ns.Assign.parseId(id)
    local plan = active()
    return (kind == "T" or kind == "N") and plan ~= nil and plan.team == team and plan.raid == raid and leads(sender)
  end

  -------------------------------------------------------------------------------------------------------------
  -- Sending
  -------------------------------------------------------------------------------------------------------------

  local function send(text, chat, target)
    if not registered then return false end
    local ok, result = pcall(C_ChatInfo.SendAddonMessage, AssignSync.PREFIX, text, chat, target)
    return ok and (result == nil or result == true or result == 0), result
  end

  -- The group channel: in order, within what the game allows, held during a boss fight (net/Outbox).
  local function box()
    if not outbox then
      outbox = ns.Net.Outbox.new({
        send = function(prefix, text, chat, target) return C_ChatInfo.SendAddonMessage(prefix, text, chat, target) end,
        now = GetTime, after = C_Timer.After, prefix = AssignSync.PREFIX, encounter = IsEncounterInProgress,
      })
    end
    return outbox
  end

  local function documentMessages(id)
    local doc = store.get(id)
    if not doc then return {} end
    local head = "D" .. V .. "~" .. id .. "~" .. string.format("%.0f", doc.at) .. "~" .. doc.sum .. "~"
    local parts = partsOf(doc.text, AssignSync.LINE - #head - 6) -- ("60~60~")
    for i, part in ipairs(parts) do parts[i] = head .. i .. "~" .. #parts .. "~" .. part end
    return parts
  end

  -- Whispers: `queue` holds what goes to each one, { to, texts, next, book }; one message each in turn.
  local queue, pumping = {}, false
  local function pump()
    local job = queue[1]
    if not job then
      pumping = false
      return
    end
    local wait = 1 / AssignSync.RATE
    if IsEncounterInProgress() then
      wait = 3
    else
      local ok, code = send(job.texts[job.next], "WHISPER", job.to)
      if ok then
        stats.sent = stats.sent + 1
        job.next, job.tries = job.next + 1, 0
        table.remove(queue, 1)
        if job.next <= #job.texts then queue[#queue + 1] = job end
      else
        job.tries = (job.tries or 0) + 1
        if code == THROTTLED or code == LOCKDOWN then wait = 1.1 end
        if job.tries > 5 and code ~= LOCKDOWN then table.remove(queue, 1) end -- (offline, or the game will not take it)
      end
    end
    after(wait, pump)
  end
  local function whisper(to, texts, book)
    if #texts == 0 or #queue >= AssignSync.MAX_JOBS then return end
    for _, job in ipairs(queue) do
      if book and job.book == book and keyOf(job.to) == keyOf(to) then return end -- (on its way)
    end
    queue[#queue + 1] = { to = to, texts = texts, next = 1, book = book }
    if not pumping then
      pumping = true
      pump()
    end
  end

  local function planText(kind, plan)
    return kind .. V .. "~" .. plan.team .. "~" .. plan.raid .. "~" .. sheetsOf(plan) .. "~" .. namesOf(plan)
  end
  local function notesText(plan) return "N" .. V .. "~" .. plan.team .. "~" .. plan.raid .. "~" .. notesOf(plan) end
  -- to the group: which plan it uses
  local function tellPlan(plan, chat)
    box().push(function() return notesText(plan) end, chat)
    box().push(function() return planText("A", plan) end, chat)
  end

  local announceToken = 0
  local function announce(delay)
    announceToken = announceToken + 1
    local token = announceToken
    after(delay, function()
      local chat, plan = groupChat(), active()
      if token == announceToken and registered and chat and mine(plan) then tellPlan(plan, chat) end
    end)
  end

  -------------------------------------------------------------------------------------------------------------
  -- Asking for what is missing: one pull at a time, a raid's plan before the guild's books
  -------------------------------------------------------------------------------------------------------------

  local pulls, pulling = {}, nil -- pulls = { { from, books (nil: ask for the index; a function: looked up when its turn comes), done },
  -- ... }; pulling = the one that runs, with { at, last, index }
  local nextPull
  local function watchPull(current)
    after(5, function()
      if pulling ~= current then return end
      if IsEncounterInProgress() then current.last = GetTime() end
      if GetTime() - current.last < AssignSync.STALL then return watchPull(current) end
      pulling = nil
      nextPull()
    end)
  end
  local function askNext()
    local current = pulling
    current.at = current.at + 1
    current.last = GetTime()
    local book = current.books[current.at]
    if book then
      whisper(current.from, { "W" .. V .. "~" .. book })
      return
    end
    pulling = nil
    if current.done then current.done() end
    nextPull()
  end
  function nextPull()
    if pulling or #pulls == 0 then return end
    pulling = table.remove(pulls, 1)
    pulling.last = GetTime()
    watchPull(pulling)
    if type(pulling.books) == "function" then pulling.books = pulling.books() end
    if pulling.books then
      pulling.at = 0
      askNext()
    else
      pulling.index = {}
      whisper(pulling.from, { "Q" .. V })
    end
  end
  local function pull(entry, first)
    for i, other in ipairs(pulls) do
      if keyOf(other.from) == keyOf(entry.from) and (other.books == nil) == (entry.books == nil) then
        pulls[i] = entry -- (waiting for its turn: the newer one takes its place)
        return
      end
    end
    if first then table.insert(pulls, 1, entry) else pulls[#pulls + 1] = entry end
    nextPull()
  end

  -------------------------------------------------------------------------------------------------------------
  -- The guild
  -------------------------------------------------------------------------------------------------------------

  local lastHello, helloToken, answerToken = nil, 0, 0
  local heardDigest = {} -- digest -> true: an officer said it
  local asked = {} -- "<theirs>/<ours>" -> true: asked for already, again would change nothing
  local answered = {} -- "<who>/<theirs>/<ours>" -> true: answered already. Only for officers with plans, who answer back: two copies that
  -- never become the same would go on for ever. Members, and officers with nothing yet, are answered each time they log in.
  local function amOfficer() return officer(myName()) end

  local function hello()
    if not (IsInGuild and IsInGuild()) then return end
    if IsEncounterInProgress() then return after(5, hello) end
    local gap = lastHello and AssignSync.HELLO_GAP - (GetTime() - lastHello) or 0
    if gap > 0 then
      helloToken = helloToken + 1
      local token = helloToken
      after(gap + 0.1, function() if token == helloToken then hello() end end)
      return
    end
    if send("H" .. V .. "~" .. store.digest(), "GUILD") then
      lastHello = GetTime()
      stats.hellos = stats.hellos + 1
      answerToken = answerToken + 1
    end
  end

  -- What this addon holds changed: an officer's tells the guild once it settles, unless an officer said the same meanwhile.
  local settleToken = 0
  local function settle()
    settleToken = settleToken + 1
    local token = settleToken
    after(AssignSync.SETTLE + 5 * random(), function()
      if token == settleToken and amOfficer() and not heardDigest[store.digest()] then hello() end
    end)
  end

  local function onHello(digest, sender)
    local ours, theirs = store.digest(), officer(sender)
    if theirs then heardDigest[digest] = true end
    if digest == ours then
      if theirs then answerToken = answerToken + 1 end -- (they said what a planned answer would say)
      return
    end
    local pair = digest .. "/" .. ours
    if theirs and digest ~= "0" and not asked[pair] then
      after(1 + 9 * random(), function()
        if store.digest() == digest or asked[digest .. "/" .. store.digest()] then return end
        pull({ from = sender, done = function()
          asked[digest .. "/" .. store.digest()] = true
          if store.digest() ~= digest and amOfficer() then hello() end -- (ours has more: they ask for it)
        end })
      end)
    end
    local mark = theirs and digest ~= "0" and keyOf(sender) .. "/" .. pair or nil
    if ours ~= "0" and not (mark and answered[mark]) and amOfficer() then
      answerToken = answerToken + 1
      local token = answerToken
      after(2 + 6 * random(), function()
        if token ~= answerToken then return end
        if mark then answered[mark] = true end
        hello()
      end)
    end
  end

  local function sendIndex(to)
    local books = {}
    for book, digest in pairs(store.index()) do books[#books + 1] = book .. "=" .. digest end
    table.sort(books)
    local parts = partsOf(table.concat(books, ","), 200)
    if #parts == 0 then parts[1] = "" end
    for i, part in ipairs(parts) do parts[i] = "I" .. V .. "~" .. i .. "~" .. #parts .. "~" .. part end
    whisper(to, parts, "index")
  end

  local function onIndex(seq, total, part, sender)
    local current = pulling
    if not current or not current.index or keyOf(current.from) ~= keyOf(sender) or total > 20 then return end
    current.index[seq], current.last = part, GetTime()
    for i = 1, total do
      if not current.index[i] then return end
    end
    current.books, current.at = {}, 0
    for book, digest in string.gmatch(table.concat(current.index), "([a-z0-9%.]+)=(%x+)") do
      if store.bookDigest(book) ~= digest then current.books[#current.books + 1] = book end
    end
    current.index = nil
    askNext()
  end

  -------------------------------------------------------------------------------------------------------------
  -- Receiving
  -------------------------------------------------------------------------------------------------------------

  local function reply(plan, to) whisper(to, { notesText(plan), planText("S", plan) }) end

  -- Answers `sender` only when they are a guildmate. Just after a login the game may not have listed the guild yet: then it asks again
  -- a few times, and somebody it never lists gets no answer.
  local function forGuildmate(sender, answer, tries)
    local known = context.guildmate(sender)
    if known == true then return answer() end
    if known == nil and (tries or 0) < AssignSync.LISTED_TRIES then
      after(AssignSync.LISTED_WAIT, function() forGuildmate(sender, answer, (tries or 0) + 1) end)
    end
  end

  -- The raid uses a plan: keep it, ask for what differs (what the group channel brings meanwhile is not asked for), and say what we hold.
  local wanted -- { sheets, names, notes (nil: not said) }: the checksums said last
  local function onPlan(team, raid, sheets, names, sender)
    if not (officer(sender) or leads(sender)) or not ns.Assign.raid(raid) then
      stats.refused = stats.refused + 1
      return
    end
    local before = active()
    local plan = { team = team, raid = raid, from = sender, at = GetServerTime() }
    saved.active, wanted = plan, { sheets = sheets, names = names, notes = notedBy(sender, team, raid) }
    if not before or before.team ~= team or before.raid ~= raid then peers = {} end
    if context.shared then pcall(context.shared, plan) end
    changed()
    local function books()
      local list = {}
      if active() ~= plan then return list end
      if namesOf(plan) ~= wanted.names then list[#list + 1] = "t." .. team .. "." .. raid end
      if sheetsOf(plan) ~= wanted.sheets and officer(sender) then list[#list + 1] = "b." .. raid end
      if wanted.notes and notesOf(plan) ~= wanted.notes then list[#list + 1] = "n." .. team .. "." .. raid end
      return list
    end
    if #books() == 0 then return reply(plan, sender) end
    after(AssignSync.ASK_DELAY + 3 * random(), function()
      if active() ~= plan then return end -- (said again meanwhile: that one asks)
      pull({ from = sender, books = books, done = function() reply(plan, sender) end }, true)
    end)
  end

  local function onDocument(text, sender)
    local id, at, check, seq, total, part = string.match(text, "^D~%d+~([^~]+)~(%d+)~(%x+)~(%d+)~(%d+)~(.*)$")
    at, seq, total = tonumber(at), tonumber(seq), tonumber(total)
    if not id or not ns.Assign.parseId(id) or total < 1 or total > AssignSync.MAX_PARTS or seq < 1 or seq > total then return end
    if pulling and keyOf(pulling.from) == keyOf(sender) then pulling.last = GetTime() end
    local key = keyOf(sender) .. "~" .. id
    local current = incoming[key]
    if not current or current.check ~= check or current.total ~= total then
      if not may(sender, id) then
        stats.refused = stats.refused + 1
        return
      end
      current = { check = check, total = total, parts = {}, got = 0 }
      incoming[key] = current
    end
    if current.parts[seq] then return end
    current.parts[seq], current.got = part, current.got + 1
    if current.got < total then return end
    incoming[key] = nil
    local whole = table.concat(current.parts)
    if ns.Crc32.hex(whole) ~= check then
      stats.refused = stats.refused + 1
      return
    end
    local taken, why = store.take(id, at, whole)
    if taken then stats.taken = stats.taken + 1 elseif why ~= "older" then stats.refused = stats.refused + 1 end
  end

  function self.onMessage(prefix, text, chat, sender)
    if prefix ~= AssignSync.PREFIX or type(text) ~= "string" or type(sender) ~= "string" or isMe(sender) then return end
    if issecretvalue and issecretvalue(text) then return end
    local kind, version, rest = string.match(text, "^(%u)~(%d+)~?(.*)$")
    if version ~= AssignSync.VERSION then return end
    local fromGroup = chat == "PARTY" or chat == "RAID" or chat == "INSTANCE_CHAT"
    local byWhisper = chat == "WHISPER"
    if kind == "D" then
      onDocument(text, sender)
    elseif kind == "A" and (fromGroup or byWhisper) then
      local team, raid, sheets, names = string.match(rest, "^([a-z0-9]+)~([a-z0-9]+)~(%x+)~(%x+)$")
      if team and groupChat() and (fromGroup or isMember(sender)) then onPlan(team, raid, sheets, names, sender) end
    elseif kind == "S" and byWhisper then
      local team, raid, sheets, names = string.match(rest, "^([a-z0-9]+)~([a-z0-9]+)~(%x+)~(%x+)$")
      if team then
        peers[keyOf(sender)] = { team = team, raid = raid, sheets = sheets, names = names, notes = notedBy(sender, team, raid) }
        changed()
      end
    elseif kind == "N" and (fromGroup or byWhisper) then
      local team, raid, notes = string.match(rest, "^([a-z0-9]+)~([a-z0-9]+)~(%x+)$")
      if team and isMember(sender) then noted[keyOf(sender)] = { team = team, raid = raid, notes = notes } end
    elseif kind == "J" and fromGroup then
      local plan = active()
      if mine(plan) then whisper(sender, { notesText(plan), planText("A", plan) }) end
    elseif kind == "W" and byWhisper then
      forGuildmate(sender, function()
        local texts = {}
        for _, id in ipairs(store.book(rest)) do
          for _, message in ipairs(documentMessages(id)) do texts[#texts + 1] = message end
        end
        texts[#texts + 1] = "E" .. V .. "~" .. rest
        whisper(sender, texts, rest)
      end)
    elseif kind == "E" and byWhisper then
      if pulling and pulling.books and keyOf(pulling.from) == keyOf(sender) and pulling.books[pulling.at] == rest then askNext() end
    elseif kind == "H" and chat == "GUILD" then
      if string.find(rest, "^%x+$") then onHello(rest, sender) end
    elseif kind == "Q" and byWhisper then
      forGuildmate(sender, function() sendIndex(sender) end)
    elseif kind == "I" and byWhisper then
      local seq, total, part = string.match(rest, "^(%d+)~(%d+)~(.*)$")
      if seq then onIndex(tonumber(seq), tonumber(total), part, sender) end
    end
  end

  -------------------------------------------------------------------------------------------------------------
  -- Changes, the group, and what the windows ask
  -------------------------------------------------------------------------------------------------------------

  local dirty, flushToken = {}, 0
  local function flush()
    local chat, plan = groupChat(), active()
    local ids = {}
    for id in pairs(dirty) do ids[#ids + 1] = id end
    table.sort(ids)
    dirty = {}
    if not chat or not plan or not registered then return end -- (not registered: the sample window, which sends nothing)
    for _, id in ipairs(ids) do
      for _, message in ipairs(documentMessages(id)) do box().push(message, chat) end
    end
  end

  -- The store says a document changed: by this player (`own`), or one came in.
  function self.documentChanged(id, own)
    local plan, book = active(), ns.Assign.bookOf(id)
    local inPlan = plan ~= nil and (book == "b." .. plan.raid or book == "t." .. plan.team .. "." .. plan.raid
      or book == "n." .. plan.team .. "." .. plan.raid)
    if own and plan and (inPlan or book == "r" or book == "g") then
      dirty[id] = true
      flushToken = flushToken + 1
      local token = flushToken
      after(AssignSync.FLUSH, function() if token == flushToken then flush() end end)
    end
    if inPlan and mine(plan) then announce(AssignSync.ANNOUNCE) end
    settle()
    changed()
  end

  store.changed = function(id, own) self.documentChanged(id, own) end

  -- Whether this player may share a plan with the raid, and change a team's names and its own notes.
  function self.mayShare()
    local name = myName()
    return groupChat() ~= nil and (amOfficer() or leads(name))
  end
  function self.mayName(team, raid)
    if amOfficer() then return true end
    local plan = active()
    return groupChat() ~= nil and leads(myName()) and (plan == nil or (plan.team == team and plan.raid == raid))
  end
  function self.maySheets() return amOfficer() end

  -- Share: this raid uses `team`'s plan for `raid`. True, or false and why.
  function self.share(team, raid)
    local chat = groupChat()
    if not chat then return false, "Join a group first." end
    if not registered then return false, "The game would not register the addon's messages." end
    if not self.mayShare() then return false, "Only the raid's leader, an assistant or an officer can share it." end
    if IsEncounterInProgress() then return false, "A boss fight is on. Share it when it ends." end
    local plan = { team = team, raid = raid, from = myName(), at = GetServerTime() }
    saved.active, peers, dirty = plan, {}, {}
    tellPlan(plan, chat)
    local room = AssignSync.OPEN -- (what does not go now is asked for by whisper)
    for _, book in ipairs({ "t.", "n." }) do
      local texts = {}
      for _, id in ipairs(store.book(book .. team .. "." .. raid)) do
        for _, message in ipairs(documentMessages(id)) do texts[#texts + 1] = message end
      end
      if #texts <= room then
        for _, message in ipairs(texts) do box().push(message, chat) end
        room = room - #texts
      end
    end
    if context.shared then pcall(context.shared, plan) end
    changed()
    return true
  end

  function self.active()
    local plan = active()
    return plan and { team = plan.team, raid = plan.raid, from = plan.from, mine = mine(plan) } or nil
  end

  -- For the one who shared: who in the group has the plan as it is now: { have = 9, of = 10, missing = { "Bram Tollet" } }; this player
  -- counts. nil for everybody else, and while no plan is shared.
  function self.summary()
    local plan = active()
    if not mine(plan) or not groupChat() then return nil end
    local sheets, names, notes, answer = sheetsOf(plan), namesOf(plan), notesOf(plan), { have = 0, of = 0, missing = {} }
    for _, name in ipairs(context.members()) do
      local theirs = peers[keyOf(name)]
      answer.of = answer.of + 1
      if isMe(name) or (theirs and theirs.team == plan.team and theirs.raid == plan.raid and theirs.names == names
        and (theirs.sheets == sheets or not amOfficer()) and (theirs.notes == nil or theirs.notes == notes)) then
        answer.have = answer.have + 1
      else
        answer.missing[#answer.missing + 1] = name
      end
    end
    return answer
  end

  -- Whether something waits for a boss fight to end.
  function self.held() return IsEncounterInProgress() and (outbox ~= nil and outbox.pending() > 0 or #queue > 0) end

  -- Joining a group (or a loading screen in one) asks which plan it uses; leaving it forgets the plan.
  local function forget()
    if not active() then return end
    saved.active, peers = nil, {}
    changed()
  end
  function self.rosterChanged(entered)
    local now = groupChat() ~= nil
    local plan = active()
    if plan and GetServerTime() - (plan.at or 0) > AssignSync.KEEP then forget() end
    if not now then
      -- (at a loading screen the game may not have told the group yet)
      if entered then after(AssignSync.JOIN_DELAY, function() if not groupChat() then forget() end end) else forget() end
    end
    if now and (entered or not inGroup) then
      after(AssignSync.JOIN_DELAY, function()
        local chat = groupChat()
        if not chat or not registered then return end
        if mine(active()) then announce(0) else box().push("J" .. V, chat) end
      end)
    end
    inGroup = now
    if plan and now then changed() end
  end

  function self.listen()
    if frame then return end
    local ok, code = pcall(C_ChatInfo.RegisterAddonMessagePrefix, AssignSync.PREFIX)
    registered = ok and (code == 0 or code == 1 or code == true or code == nil)
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("GROUP_ROSTER_UPDATE")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:SetScript("OnEvent", function(_, event, ...)
      local good, err
      if event == "CHAT_MSG_ADDON" then
        good, err = pcall(self.onMessage, ...)
      else
        good, err = pcall(self.rosterChanged, event == "PLAYER_ENTERING_WORLD")
      end
      if not good then
        stats.errors = stats.errors + 1
        stats.lastError = tostring(err)
      end
    end)
    after(between(AssignSync.LOGIN_DELAY), hello)
  end

  function self.stats() return stats end
  return self
end
