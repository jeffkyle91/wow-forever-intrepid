-- Intrepid Manager: the council session, pure logic (no client calls). The loot master queues items and starts a session; every raider
-- answers each item (Best in slot, Upgrade, Off-spec or Pass, with a note) before a timer runs out; the loot master sees the answers.
-- The other side of the same exchange is what a raider has been offered. Time comes in as a function (GetTime in the game), so the
-- tests can move it. The wire format is net/CouncilWire.lua; the client side is game/CouncilSession.lua.
--
--   local session = ns.Council.newSession({ now = GetTime, id = "k3f9" })
--   session.add("item:12345")                              --> 1
--   session.start()                                        --> true
--   session.respond(1, "Mirelle Dunmore", "u", "my first") --> true
--   session.rows(1)                                        --> { { who = "Mirelle Dunmore", code = "u", label = "Upgrade", note = ... } }
--
--   local offers = ns.Council.newOffers({ now = GetTime })
--   offers.receive("k3f9", "Jorren Ashvale", 1, 3, 60, "item:12345")
--   offers.answer("k3f9", 1, "u", "my first")

local _, ns = ...

local Council = {}
ns.Council = Council

Council.DEFAULT_TIMER = 60
Council.MIN_TIMER = 5
Council.MAX_TIMER = 600
Council.MAX_ITEMS = 20
Council.GRACE = 3 -- seconds the loot master still takes an answer after the timer: it takes time to arrive
Council.MAX_ROLL = 100 -- a roll is 1 to this (Decided by Roll)

-- The usual answers, best claim first. The code is what travels.
Council.RESPONSES = {
  { code = "b", label = "Best in slot", short = "BiS" },
  { code = "u", label = "Upgrade", short = "Upgrade" },
  { code = "o", label = "Off-spec", short = "Off-spec" },
  { code = "p", label = "Pass", short = "Pass" },
}
local BY_CODE = {}
for rank, response in ipairs(Council.RESPONSES) do
  response.rank = rank
  BY_CODE[response.code] = response
end

local WORDS = {
  b = "b", bis = "b", best = "b",
  u = "u", up = "u", upgrade = "u",
  o = "o", os = "o", off = "o", offspec = "o", ["off-spec"] = "o",
  p = "p", pass = "p",
}

-- An item string as the game's links carry it: "item:12345" or "item:12345::::::::70:::::".
function Council.isItem(text)
  return type(text) == "string" and #text <= 120 and string.match(text, "^item:%d+[%d:%-]*$") ~= nil
end

-- The id inside an item string.
function Council.itemId(item)
  return tonumber(string.match(item or "", "^item:(%d+)"))
end

-- Texts kept in the saved variables are counted in characters (Unicode code points), never in bytes: the rule of the night reader
-- (core/Check.isText), so a name or a note the addon took can never be too long for its own file. (Here again because this file runs
-- without core/Check in its tests.)
local function characters(text)
  local count = 0
  for i = 1, #text do
    local b = string.byte(text, i)
    if b < 128 or b >= 192 then count = count + 1 end
  end
  return count
end

-- Text of at most `limit` characters with no NUL.
function Council.isText(value, limit)
  if type(value) ~= "string" or string.find(value, "\0", 1, true) then return false end
  return #value <= limit or characters(value) <= limit -- (bytes never count fewer than characters)
end

-- A name the loot master typed for a session or a raid (Custom, Rename), made fit to keep: a typed "|" back from the "||" the game's
-- edit boxes give (spec section 10), a middle dot (U+00B7, the mark between the dungeon and the boss in the Raid Desk's text) made a
-- hyphen, the spaces at its ends trimmed, cut to `limit` characters. Nil when nothing is left. game/Exchange and core/Seen share it,
-- so a raid renamed keeps one name for every award in it.
function Council.cleanLabel(text, limit)
  if type(text) ~= "string" then return nil end
  text = string.gsub(text, "||", "|")
  text = string.gsub(text, "\194\183", "-")
  text = string.match(text, "^%s*(.-)%s*$")
  if text == "" then return nil end
  return (string.match(Council.cutText(text, limit), "^(.-)%s*$"))
end

-- `text` cut to at most `limit` characters, never inside one.
function Council.cutText(text, limit)
  if #text <= limit then return text end
  local count = 0
  for i = 1, #text do
    local b = string.byte(text, i)
    if b < 128 or b >= 192 then
      count = count + 1
      if count > limit then return string.sub(text, 1, i - 1) end
    end
  end
  return text
end

---------------------------------------------------------------------------------------------------------------
-- The answers of a session: the four above, or the loot master's own (Settings, ANSWERS; since 0.0.59)
---------------------------------------------------------------------------------------------------------------

-- A set of answers is a list like Council.RESPONSES with byCode: 1 to Council.MAX_CHOICES answers, best claim first, then Pass, which
-- is always there and always last. An answer renamed or moved keeps its code; a new one takes the first free letter. A set is made
-- once and never changed: an edit makes a new one, so a session keeps the answers it started with.
Council.MAX_CHOICES = 6 -- besides Pass
Council.MAX_CHOICE = 16 -- characters of an answer's name
Council.MAX_CHOICE_BYTES = 28 -- so that a full set fits in one message (net/CouncilWire, L)
local NEW_CODES = "buocdefghijklmnqrstvwxyz"

-- Whether `code` can be an answer's code (one small letter): which ones a session takes is the session's own business.
function Council.isCode(code) return type(code) == "string" and string.find(code, "^%l$") ~= nil end

-- "Minor upgrade" as it is compared: small letters, no spaces or hyphens.
local function squeeze(text) return (string.gsub(string.lower(text), "[%s%-]", "")) end

-- An answer's name made fit for the button, the messages and the saved variables, or nil when nothing is left.
function Council.cleanChoice(text)
  if type(text) ~= "string" then return nil end
  text = string.gsub(text, "[%c|~:;,=]", " ")
  text = string.gsub(text, "%s+", " ")
  text = Council.cutText(string.match(text, "^ *(.-) *$"), Council.MAX_CHOICE)
  while #text > Council.MAX_CHOICE_BYTES do text = string.gsub(text, "[^\128-\191][\128-\191]*$", "") end
  text = string.match(text, "^(.-) *$")
  if text == "" then return nil end
  return text
end

-- The set of `list` ({ { code, label }, ... } without Pass), or nil and why.
function Council.newSet(list)
  if type(list) ~= "table" or #list < 1 then return nil, "One answer besides Pass has to stay." end
  if #list > Council.MAX_CHOICES then return nil, "At most " .. Council.MAX_CHOICES .. " answers besides Pass." end
  local set, words = { byCode = {} }, { pass = true }
  for i, entry in ipairs(list) do
    local label = Council.cleanChoice(entry.label)
    if not label then return nil, "An answer needs a name." end
    if not Council.isCode(entry.code) or entry.code == "p" or set.byCode[entry.code] then return nil, "Unknown answer." end
    if words[squeeze(label)] then return nil, "There is an answer " .. label .. " already." end
    words[squeeze(label)] = true
    local usual = BY_CODE[entry.code]
    set[i] = { code = entry.code, label = label, short = usual and usual.label == label and usual.short or label, rank = i }
    set.byCode[entry.code] = set[i]
  end
  local pass = { code = "p", label = "Pass", short = "Pass", rank = #set + 1 }
  set[#set + 1], set.byCode.p = pass, pass
  return set
end

-- A set as text: "b=Best in slot,u=Upgrade,o=Off-spec" (Pass goes without saying); and back, or nil when it does not read.
function Council.packSet(set)
  local parts = {}
  for _, choice in ipairs(set) do
    if choice.code ~= "p" then parts[#parts + 1] = choice.code .. "=" .. choice.label end
  end
  return table.concat(parts, ",")
end
function Council.unpackSet(text)
  if type(text) ~= "string" or #text > Council.MAX_CHOICES * (Council.MAX_CHOICE_BYTES + 3) then return nil end
  local list = {}
  for part in string.gmatch(text, "[^,]+") do
    local code, label = string.match(part, "^(%l)=(.+)$")
    if not code or Council.cleanChoice(label) ~= label then return nil end
    list[#list + 1] = { code = code, label = label }
  end
  return (Council.newSet(list))
end

Council.DEFAULT_SET = Council.newSet({ BY_CODE.b, BY_CODE.u, BY_CODE.o })
local DEFAULT_TEXT = Council.packSet(Council.DEFAULT_SET)
function Council.isDefaultSet(set) return Council.packSet(set) == DEFAULT_TEXT end

-- An edit of a set, as a new set, or nil and why: "rename" (code, name), "move" (code, -1 up or 1 down), "remove" (code), "add" (nil,
-- name). Pass takes no edit.
function Council.editSet(set, action, code, value)
  local list, at = {}, nil
  for _, choice in ipairs(set) do
    if choice.code ~= "p" then list[#list + 1] = { code = choice.code, label = choice.label } end
    if choice.code ~= "p" and choice.code == code then at = #list end
  end
  if action == "add" then
    if #list >= Council.MAX_CHOICES then return nil, "At most " .. Council.MAX_CHOICES .. " answers besides Pass." end
    for letter in string.gmatch(NEW_CODES, "%l") do
      if not set.byCode[letter] then
        code = letter
        break
      end
    end
    list[#list + 1] = { code = code, label = value }
  elseif not at then
    return nil, "There is no such answer."
  elseif action == "rename" then
    list[at].label = value
  elseif action == "remove" then
    table.remove(list, at)
  elseif action == "move" then
    local to = at + (value == -1 and -1 or 1)
    if to < 1 or to > #list then return set end
    list[at], list[to] = list[to], list[at]
  else
    return nil, "Unknown edit."
  end
  return Council.newSet(list)
end

-- The code of `set` an answer counts as. An addon before 0.0.59 knows the usual four only: its Best in slot is the best answer of
-- the set, its Upgrade the second, its Off-spec the last, unless the set has the code. Nil when the set has nothing for it.
function Council.fit(set, code)
  if set.byCode[code] then return code end
  local last = #set - 1 -- (the last one before Pass)
  if code == "b" then return set[1].code end
  if code == "u" then return set[math.min(2, last)].code end
  if code == "o" then return set[last].code end
  return nil
end

-- The word to type for each answer of a set, in order: the usual ones ("bis", "up", "os", "pass"), else the first word of its name
-- when no other name begins with it, else the whole name without spaces.
local TYPED = { b = "bis", u = "up", o = "os", p = "pass" }
local function wordsOf(set)
  local words, count = {}, {}
  for _, choice in ipairs(set) do
    local first = string.match(string.lower(choice.label), "^%S+")
    count[first] = (count[first] or 0) + 1
  end
  for i, choice in ipairs(set) do
    local usual = BY_CODE[choice.code]
    local first = string.match(string.lower(choice.label), "^%S+")
    local typed = usual and usual.label == choice.label and TYPED[choice.code]
    words[i] = typed and (typed == first or not count[typed]) and typed or (count[first] == 1 and first) or squeeze(choice.label)
  end
  return words
end
-- "bis, up, os or pass".
function Council.wordsText(set)
  local words = wordsOf(set)
  return table.concat(words, ", ", 1, #words - 1) .. " or " .. words[#words]
end

-- The code of `set` (the usual one when nil) a typed word stands for: a word of wordsOf, the name, the beginning of one name only,
-- or a usual word ("bis", "up", "os", "pass" and a few more) while its answer has its usual name. Nil for anything else.
function Council.codeOf(word, set)
  if type(word) ~= "string" or word == "" then return nil end
  set = set or Council.DEFAULT_SET
  local words, asked = wordsOf(set), squeeze(word)
  for i, choice in ipairs(set) do
    if words[i] == string.lower(word) or squeeze(choice.label) == asked then return choice.code end
  end
  local usual = WORDS[string.lower(word)]
  if usual and set.byCode[usual] and set.byCode[usual].label == BY_CODE[usual].label then return usual end
  if asked == "" then return nil end
  local found
  for _, choice in ipairs(set) do
    if string.sub(squeeze(choice.label), 1, #asked) == asked then
      if found then return nil end
      found = choice.code
    end
  end
  return found
end

function Council.label(code, set)
  local choice = (set or Council.DEFAULT_SET).byCode[code]
  return choice and choice.label or tostring(code)
end

Council.MAX_ITEM_NAME = 255 -- characters of an item's name the loot master's session keeps (a game's names are far shorter)

---------------------------------------------------------------------------------------------------------------
-- The loot master's session
---------------------------------------------------------------------------------------------------------------

-- options: now (function), id (short text that tells sessions apart), timer (seconds, default 60); and for a session that comes back
-- after a /reload: items (a list that Council.cleanItems made of the saved one) and resume = { state ("running" or "closed"),
-- startedAt (on the clock of `now`) }.
-- options.choices is the set of answers (default Council.DEFAULT_SET); session.choices can be set until the start.
-- session.filed is what the session's awards are filed under: set by game/CouncilSession when the session starts, from
-- game/Exchange's fileUnder (the night loaded, or the date only), and handed back with every award. It is a plain table of strings
-- and numbers, and nil before the start, in a practice and without an exchange.
-- The items are plain data (strings, numbers, booleans and tables of them, no functions and no table twice), so session.store(), the
-- table they are kept in, can sit in the saved variables as it is: game/CouncilSession keeps it there from the start, and every
-- answer, award and delivery is in the file as soon as the game writes it.
-- Rolls of 1 to Council.MAX_ROLL for `keys` (a list), no two alike while there are no more keys than numbers: { key = roll }.
-- random(low, high) is math.random's.
function Council.drawRolls(keys, random)
  random = random or math.random
  local pool, rolls = {}, {}
  for _, key in ipairs(keys or {}) do
    if #pool == 0 then
      for i = 1, Council.MAX_ROLL do pool[i] = i end
    end
    local at = random(1, #pool)
    rolls[key] = pool[at]
    pool[at] = pool[#pool]
    pool[#pool] = nil
  end
  return rolls
end

function Council.newSession(options)
  local now = options.now
  local self = { id = options.id, timer = options.timer or Council.DEFAULT_TIMER, state = "building", filed = nil,
    choices = options.choices or Council.DEFAULT_SET }
  local items = options.items or {}
  local startedAt, deadline
  if options.resume then
    self.state = options.resume.state
    startedAt = options.resume.startedAt
    deadline = startedAt + self.timer
  end

  -- The table the items are kept in (see above).
  function self.store() return items end

  -- Queue an item (before the start); meta is { name, quality } for the windows (the name as the link shows it, the quality 0 to 5).
  -- Returns its number, or nil and why.
  function self.add(item, meta)
    if self.state ~= "building" then return nil, "The session has started. Add items before you start it." end
    if not Council.isItem(item) then return nil, "That is not an item." end
    if #items >= Council.MAX_ITEMS then return nil, "At most " .. Council.MAX_ITEMS .. " items in one session." end
    meta = meta or {}
    local name = type(meta.name) == "string" and Council.cutText((string.gsub(meta.name, "%z", "")), Council.MAX_ITEM_NAME) or nil
    items[#items + 1] = { n = #items + 1, item = item, name = name, quality = meta.quality, responses = {}, order = {} }
    return #items
  end

  -- Take an item out of the queue (before the start); the items after it move up one number.
  function self.remove(n)
    if self.state ~= "building" then return false, "The session has started." end
    if not items[n] then return false, "There is no item " .. tostring(n) .. "." end
    table.remove(items, n)
    for i, entry in ipairs(items) do entry.n = i end
    return true
  end

  function self.count() return #items end
  function self.item(n) return items[n] end

  -- The items in order: { { n, item, name, quality, winner, given }, ... } (the answers are read with rows and counts). winner is
  -- the name the loot master awarded the item to; given is true once the trade went through.
  function self.items()
    local list = {}
    for i, entry in ipairs(items) do
      list[i] = { n = entry.n, item = entry.item, name = entry.name, quality = entry.quality, winner = entry.winner, given = entry.given }
    end
    return list
  end

  -- The loot master decides who gets item n: `who` is the winner's full name, or nil to take the award back. Nothing is awarded before
  -- the start, and an item that was given cannot be awarded again. Returns true, or false and why.
  function self.award(n, who)
    local entry = items[n]
    if not entry then return false, "There is no item " .. tostring(n) .. "." end
    if self.state == "building" then return false, "Start the session first." end
    if entry.given then return false, "Item " .. n .. " was given already." end
    if who ~= nil and (type(who) ~= "string" or ns.Names.key(who) == "") then return false, "No name." end
    entry.winner = who
    return true
  end

  -- A correction from the loot history (the loot owner's decision of 2026-11-17): item n's award is now `who` (a full name), or nil
  -- for none, even when the item was given. Taking it back leaves the item not given; a new winner keeps what it was. Returns true,
  -- or false and why.
  function self.correct(n, who)
    local entry = items[n]
    if not entry then return false, "There is no item " .. tostring(n) .. "." end
    if self.state == "building" then return false, "Start the session first." end
    if who ~= nil and (type(who) ~= "string" or ns.Names.key(who) == "") then return false, "No name." end
    entry.winner = who
    if who == nil then entry.given = nil end
    return true
  end

  -- The trade went through: item n is with its winner. Returns true, or false and why.
  function self.give(n)
    local entry = items[n]
    if not entry then return false, "There is no item " .. tostring(n) .. "." end
    if not entry.winner then return false, "Item " .. n .. " is not awarded to anybody." end
    entry.given = true
    return true
  end

  -- What `who` has won and not been given yet, in order: { { n, item, name, quality }, ... }. Names match without regard to case.
  function self.wonBy(who)
    local key = ns.Names.key(who)
    local list = {}
    for _, entry in ipairs(items) do
      if entry.winner and not entry.given and ns.Names.key(entry.winner) == key then
        list[#list + 1] = { n = entry.n, item = entry.item, name = entry.name, quality = entry.quality }
      end
    end
    return list
  end

  -- How many awarded items are not given yet.
  function self.pending()
    local total = 0
    for _, entry in ipairs(items) do
      if entry.winner and not entry.given then total = total + 1 end
    end
    return total
  end

  -- Start the session: from now on answers are taken until the timer (plus a short grace) runs out.
  function self.start(seconds)
    if self.state ~= "building" then return false, "The session has started already." end
    if #items == 0 then return false, "Add at least one item first." end
    if seconds ~= nil then
      if type(seconds) ~= "number" or seconds < Council.MIN_TIMER or seconds > Council.MAX_TIMER then
        return false, "The timer is " .. Council.MIN_TIMER .. " to " .. Council.MAX_TIMER .. " seconds."
      end
      self.timer = seconds
    end
    self.state = "running"
    startedAt = now()
    deadline = startedAt + self.timer
    return true
  end

  function self.startedAt() return startedAt end

  -- Seconds left on the timer (never below 0), or nil when the session is not running.
  function self.remaining()
    if self.state ~= "running" then return nil end
    return math.max(0, deadline - now())
  end

  -- Take one raider's answer: item number, the name the game gave, a code of the session's answers, a note. A raider may change the
  -- answer (or only its note) until the time is up; the last one counts. Returns true, whether it replaced an earlier answer and
  -- that earlier answer ({ code, note }), or false and why.
  function self.respond(n, who, code, note)
    if self.state ~= "running" then return false, "There is no session taking answers." end
    if now() > deadline + Council.GRACE then return false, "Time is up." end
    local entry = items[n]
    if not entry then return false, "There is no item " .. tostring(n) .. "." end
    local choice = self.choices.byCode[code]
    if not choice then return false, "Unknown answer." end
    if type(who) ~= "string" or who == "" then return false, "No name." end
    local key = ns.Names.key(who)
    local previous = entry.responses[key]
    if previous and previous.code == code and previous.note == (note or "") then
      -- the same answer again (a raider's client sends it again when the loot master asks again after a /reload): it keeps its place
      return true, true, { code = previous.code, note = previous.note }
    end
    entry.responses[key] = { who = who, key = key, code = code, label = choice.label, note = note or "", at = now() - startedAt }
    if not previous then entry.order[#entry.order + 1] = key end
    return true, previous ~= nil, previous and { code = previous.code, note = previous.note } or nil
  end

  -- The answers for an item, best claim first, then the highest roll (once the item is rolled), then earlier first.
  function self.rows(n)
    local entry = items[n]
    if not entry then return {} end
    local rows = {}
    for _, key in ipairs(entry.order) do rows[#rows + 1] = entry.responses[key] end
    table.sort(rows, function(a, b)
      local ra, rb = self.choices.byCode[a.code].rank, self.choices.byCode[b.code].rank
      if ra ~= rb then return ra < rb end
      if (a.roll or 0) ~= (b.roll or 0) then return (a.roll or 0) > (b.roll or 0) end
      if a.at ~= b.at then return a.at < b.at end
      return a.key < b.key
    end)
    return rows
  end

  -- Decided by Roll (the loot owner's decision of 2026-11-17): every raider who answered item n with anything but Pass gets a roll
  -- (Council.drawRolls), made once, after the answers closed. Returns the rolls made now ({ key = roll }), or nil when the item is
  -- rolled already, the answers are still open, or there is no item n.
  function self.roll(n, random)
    local entry = items[n]
    if not entry or entry.rolled or self.state ~= "closed" then return nil end
    local keys = {}
    for _, key in ipairs(entry.order) do
      if entry.responses[key].code ~= "p" then keys[#keys + 1] = key end
    end
    local rolls = Council.drawRolls(keys, random)
    for _, key in ipairs(keys) do entry.responses[key].roll = rolls[key] end
    entry.rolled = true
    return rolls
  end
  function self.rolled(n) return items[n] ~= nil and items[n].rolled == true end

  -- How many answered each way for an item: { b = 1, u = 2, o = 0, p = 3, total = 6 }.
  function self.counts(n)
    local counts = { total = 0 }
    for _, choice in ipairs(self.choices) do counts[choice.code] = 0 end
    local entry = items[n]
    if not entry then return counts end
    for _, key in ipairs(entry.order) do
      local response = entry.responses[key]
      counts[response.code] = counts[response.code] + 1
      counts.total = counts.total + 1
    end
    return counts
  end

  -- How many answers there are, every item together (one raider's answer to one item is one).
  function self.answers()
    local total = 0
    for _, entry in ipairs(items) do total = total + #entry.order end
    return total
  end

  -- The distinct raiders who answered anything.
  function self.responders()
    local seen, total = {}, 0
    for _, entry in ipairs(items) do
      for key in pairs(entry.responses) do
        if not seen[key] then
          seen[key] = true
          total = total + 1
        end
      end
    end
    return total
  end

  -- Close the session once the timer and the grace are over. Returns true when it closed now.
  function self.expire()
    if self.state == "running" and now() > deadline + Council.GRACE then
      self.state = "closed"
      return true
    end
    return false
  end

  -- End it now.
  function self.close()
    if self.state == "closed" then return false end
    self.state = "closed"
    return true
  end

  return self
end

local isText = Council.isText

local function isNumber(value)
  return type(value) == "number" and value == value and value > -math.huge and value < math.huge
end

-- The saved items of a session (session.store() as the game wrote it) checked and copied into a fresh list fit for newSession's
-- `items`, or nil and why. Everything is checked, so a broken file never reaches a session: a bad item or a bad answer makes the
-- whole list nil (the session is dropped), never an error later in a raid. `set` is the session's answers.
function Council.cleanItems(saved, set)
  set = set or Council.DEFAULT_SET
  if type(saved) ~= "table" then return nil, "no items" end
  local count = #saved
  if count < 1 or count > Council.MAX_ITEMS then return nil, "the number of items" end
  local items = {}
  for i = 1, count do
    local entry = saved[i]
    if type(entry) ~= "table" or not Council.isItem(entry.item) then return nil, "item " .. i end
    if entry.name ~= nil and not isText(entry.name, Council.MAX_ITEM_NAME) then return nil, "the name of item " .. i end
    local quality = entry.quality
    if quality ~= nil and not (isNumber(quality) and quality >= 0 and quality <= 5 and quality % 1 == 0) then
      return nil, "the quality of item " .. i
    end
    local winner = entry.winner
    if winner ~= nil and not (isText(winner, 121) and ns.Names.key(winner) ~= "") then return nil, "the winner of item " .. i end
    if entry.given ~= nil and not (entry.given == true and winner) then return nil, "the delivery of item " .. i end
    if entry.rolled ~= nil and entry.rolled ~= true then return nil, "the rolls of item " .. i end
    local clean = { n = i, item = entry.item, name = entry.name, quality = quality, responses = {}, order = {}, winner = winner,
      given = entry.given, rolled = entry.rolled }
    if type(entry.responses) ~= "table" or type(entry.order) ~= "table" then return nil, "the answers to item " .. i end
    for _, key in ipairs(entry.order) do
      local row = entry.responses[key]
      if type(row) ~= "table" or not isText(row.who, 121) or ns.Names.key(row.who) ~= key or key == "" or not set.byCode[row.code]
        or not isText(row.note, 255) or not isNumber(row.at) or clean.responses[key]
        or (row.roll ~= nil and not (isNumber(row.roll) and row.roll >= 1 and row.roll <= Council.MAX_ROLL and row.roll % 1 == 0)) then
        return nil, "an answer to item " .. i
      end
      clean.responses[key] = { who = row.who, key = key, code = row.code, label = set.byCode[row.code].label, note = row.note, at = row.at,
        roll = row.roll }
      clean.order[#clean.order + 1] = key
    end
    items[i] = clean
  end
  return items
end

---------------------------------------------------------------------------------------------------------------
-- What a raider has been offered
---------------------------------------------------------------------------------------------------------------

-- options: now (function), choicesOf (optional: the set of answers of the session `sid`).
function Council.newOffers(options)
  local now = options.now
  local function choicesOf(sid) return options.choicesOf and options.choicesOf(sid) or Council.DEFAULT_SET end
  local self = {}
  local list = {}
  local byKey = {}

  local function key(sid, n) return sid .. "/" .. n end

  -- An item offered by the loot master `master`; meta is { name, quality } as the offer told them. Returns the offer and whether it
  -- is new (a repeat changes nothing).
  function self.receive(sid, master, n, count, timer, item, meta)
    local k = key(sid, n)
    if byKey[k] then return byKey[k], false end
    meta = meta or {}
    local offer = {
      sid = sid, n = n, count = count, master = master, item = item, name = meta.name, quality = meta.quality, timer = timer,
      deadline = now() + timer, state = "open",
    }
    byKey[k] = offer
    list[#list + 1] = offer
    return offer, true
  end

  function self.get(sid, n) return byKey[key(sid, n)] end

  -- Seconds left for an offer, never below 0.
  function self.remaining(offer)
    if offer.state == "closed" then return 0 end
    return math.max(0, offer.deadline - now())
  end

  -- The raider's answer to an offer; it can be changed until the time is up. Returns the offer, or nil and why.
  function self.answer(sid, n, code, note)
    local offer = byKey[key(sid, n)]
    if not offer then return nil, "There is no such item on offer." end
    if not choicesOf(sid).byCode[code] then return nil, "Unknown answer." end
    if offer.state == "closed" or now() > offer.deadline then
      offer.state = "closed"
      return nil, "Time is up for that item."
    end
    offer.myCode, offer.myNote, offer.state = code, note or "", "answered"
    return offer
  end

  -- Close every offer whose time is up. Returns the ones closed now.
  function self.expire()
    local closed = {}
    for _, offer in ipairs(list) do
      if offer.state ~= "closed" and now() > offer.deadline then
        offer.state = "closed"
        closed[#closed + 1] = offer
      end
    end
    return closed
  end

  -- The loot master ended the session: close its offers. Returns the ones closed now.
  function self.endSession(sid)
    local closed = {}
    for _, offer in ipairs(list) do
      if offer.sid == sid and offer.state ~= "closed" then
        offer.state = "closed"
        closed[#closed + 1] = offer
      end
    end
    return closed
  end

  -- Every offer, in the order received.
  function self.list()
    local copy = {}
    for i, offer in ipairs(list) do copy[i] = offer end
    return copy
  end

  -- The offers that still take an answer, in order.
  function self.open()
    local open = {}
    for _, offer in ipairs(list) do
      if offer.state ~= "closed" and now() <= offer.deadline then open[#open + 1] = offer end
    end
    return open
  end

  return self
end
