-- Intrepid Manager: the receipts (ADDON-004 as proposed; the loot owner's decisions 1a to 3a of 2026-12-01). Every addon of the guild
-- rank Officer Alt or higher keeps every loot master's awards that reach it, and passes them on, so the awards reach the loot owner
-- even when he never plays at the same time as the loot master; he exports them all from his addon (game/Exchange holds them in the
-- export) and uploads them with the Raid Desk's award import, which skips what it has by award id. A loot master below Officer Alt
-- keeps nobody's: their addon offers its own awards to the officers' (net/AwardSync). Pure Lua 5.1 with no client calls.
--
-- What is kept: db.collected = { schema = 1, awards = { [id] = award }, gone = { [id] = tombstone }, last = { at, from, count },
-- peers = { [name key] = { digest, at } } }. An award is in the shape of the spec (docs/spec/exchange-v0.md, section 6.1) with
-- `master`, and the addon's own `place`, `roll`, `sid` and `n` (section 6.4); a tombstone is { session, at, gone, master }: an award
-- its loot master deleted (Delete this session). For each award id the higher `rev` wins, and a tombstone wins over every copy of its
-- loot master's award (never over another loot master's). An award id belongs to the loot master it first came with: a copy or a
-- tombstone of that id under another loot master is refused and counted (a conflict: an id is never two loot masters'). Only
-- the awards of the last Collected.WINDOW are kept and passed on, by the newest `at` of their loot session (a session is kept or let
-- go whole), and at most Collected.MAX: past that the oldest sessions go first. The names of players are in it, like the awards log:
-- the saved file is not for sharing.
--
-- What travels (net/AwardSync): an addon's holdings, by loot session. An inventory lists each session once, "<session>.<count>.
-- <newest change>.<digest>", and its whole digest is what a hello says; an officer asks only for the sessions it lacks or holds older,
-- and each comes as one awards string (Collected.write; read back whole by Collected.read).
--
--   local store = ns.Collected.new(IntrepidManagerDB)
--   store.list()                               -- the receipts, oldest first (the history and the export read them)
--   store.tombs()                              -- the tombstones, as { id, session, at, gone, master }
--   store.take(read, from, rank, own, now)     -- a string Collected.read accepted, from `from` (a name; rank: true for Officer Alt
--                                                 or higher, a relay; false: only that loot master's own); own(id): the id is in
--                                                 this addon's awards log. Returns what came of it (below)
--   store.prune(now, most)                     -- the window and the limit (most: a lower limit for this once, the sync test's)
--   store.stats()                              -- { awards, masters, last }
--   store.peer(key), store.setPeer(key, digest, now)  -- the digest last reconciled with each addon
--   Collected.holdings(awards, tombs, now, master)    -- what an addon offers, by session, with its inventory and digest
--   Collected.readInventory(text), Collected.wanted(mine, theirs), Collected.write(session, header), Collected.read(text)
--
-- The sync test (build 0.0.49, net/SyncTest) keeps a second store of the same kind, for test awards only: Collected.new(holder,
-- options) with options = { window (seconds an award is kept and passed on, default Collected.WINDOW), goneKeep (tombstones, default
-- Collected.GONE_KEEP), max (default Collected.MAX), test = true, floor() (nil, or a time: nothing made before it is taken) }.
-- Every award of a test store and of a test string has test = true, and only those: Collected.read(text) refuses a string with a
-- test award whole, Collected.read(text, true) one with an award that is not, and each store refuses (and counts) an award of the
-- other kind. Collected.write(session, { test = true, ... }) writes a test string. A test award never reaches db.collected.

local _, ns = ...

local Collected = {}
ns.Collected = Collected

local Json, Envelope, Awards, Ids, Check, Crc32 = ns.Json, ns.Envelope, ns.Awards, ns.Ids, ns.Check, ns.Crc32

Collected.SCHEMA = 1
Collected.WINDOW = 30 * 86400 -- awards kept and passed on: the loot sessions whose newest award is of the last 30 days
Collected.GONE_KEEP = 31 * 86400 -- tombstones are kept a day longer, so no copy of the award comes back meanwhile
-- Awards an officer's addon keeps. Four raid teams, two nights a week, about 40 awards a night make about 1,400 in 30 days.
Collected.MAX = 4000
Collected.PLACE_MAX = 120
Collected.SID_MAX = 16
Collected.MASTER_MAX = 60
Collected.NO_SESSION = "*" -- the key of the awards that have no session (none an addon makes)
Collected.TEST = "test" -- the field that marks a test award (spec section 6.1, draft 10): true, and only on the sync test's awards

-- The shape of a receipts string: the awards string's (section 6.1) with the addon's own fields on each award, and the tombstones.
local fields = {}
for index, name in ipairs(Awards.AWARD.fields) do fields[index] = name end
for _, name in ipairs({ "place", "roll", "sid", "n" }) do fields[#fields + 1] = name end
Collected.AWARD = Json.object(fields, Awards.AWARD.children)
Collected.TOMB = Json.object({ "id", "session", "at", "gone", "master" })
Collected.SHAPE = Json.object({ "schema", "id", "at", "by", "awards", "gone" }, {
  awards = Json.listOf(Collected.AWARD), gone = Json.listOf(Collected.TOMB),
})
-- The shape of a test string (the sync test): the same, with `test` last on each award.
local testFields = {}
for index, name in ipairs(fields) do testFields[index] = name end
testFields[#testFields + 1] = Collected.TEST
Collected.TEST_AWARD = Json.object(testFields, Awards.AWARD.children)
Collected.TEST_SHAPE = Json.object({ "schema", "id", "at", "by", "awards", "gone" }, {
  awards = Json.listOf(Collected.TEST_AWARD), gone = Json.listOf(Collected.TOMB),
})

-- The key of a name as the game gives a sender, without a realm after "-": "Bram Tollet-Some Realm" -> "bram tollet".
function Collected.nameKey(name)
  if type(name) ~= "string" then return nil end
  local key = ns.Names.key(string.match(name, "^([^%-]*)") or name)
  if key == "" then return nil end
  return key
end

local function isWhole(value) return Json.isInteger(value) end

local function sessionOf(record)
  return Ids.isId(record.session) and record.session or Collected.NO_SESSION
end

-- Whether `tomb` deletes `award` (of the same id): only an award of its loot master. An award of the awards log keeps its loot master
-- beside it (game/Exchange), so any of this addon's tombstones deletes it.
local function deletes(tomb, award)
  if award.master == nil or tomb.master == nil then return true end
  return Collected.nameKey(tomb.master) == Collected.nameKey(award.master)
end

---------------------------------------------------------------------------------------------------------------
-- What an addon offers, and its inventory
---------------------------------------------------------------------------------------------------------------

-- The holdings of `awards` and `tombs` (lists; an award's `master` may be missing: `master` stands in for it when one is written),
-- by loot session: the sessions whose newest award or tombstone is of the last `window` seconds (default Collected.WINDOW) at server
-- time `now`.
--   { sessions = { [key] = { key, awards, tombs, count, max (the newest rev or delete), newest (the newest at), digest } },
--     keys = { sorted }, text = the inventory's entries, digest = its digest ("" when nothing is held), count (awards and
--     tombstones), awards (the awards alone), master }
function Collected.holdings(awards, tombs, now, master, window)
  local sessions = {}
  local function sessionFor(record)
    local key = sessionOf(record)
    local session = sessions[key]
    if not session then
      session = { key = key, awards = {}, tombs = {}, max = 0, newest = 0 }
      sessions[key] = session
    end
    if isWhole(record.at) and record.at > session.newest then session.newest = record.at end
    return session
  end
  for _, award in ipairs(awards or {}) do
    if type(award) == "table" and Ids.isId(award.id) and isWhole(award.rev) then
      local session = sessionFor(award)
      session.awards[#session.awards + 1] = award
      if award.rev > session.max then session.max = award.rev end
    end
  end
  for _, tomb in ipairs(tombs or {}) do
    if type(tomb) == "table" and Ids.isId(tomb.id) and isWhole(tomb.gone) then
      local session = sessionFor(tomb)
      session.tombs[#session.tombs + 1] = tomb
      if tomb.gone > session.max then session.max = tomb.gone end
    end
  end
  local cutoff = now - (window or Collected.WINDOW)
  local keys, count, alive = {}, 0, 0
  for key, session in pairs(sessions) do
    if session.newest < cutoff then
      sessions[key] = nil
    else
      keys[#keys + 1] = key
      -- (a tombstone wins over its loot master's award: an award of the log is never deleted and kept at once, but a copy may be)
      local dead, parts = {}, {}
      for _, tomb in ipairs(session.tombs) do dead[tomb.id] = tomb end
      local live = {}
      for _, award in ipairs(session.awards) do
        if not (dead[award.id] and deletes(dead[award.id], award)) then live[#live + 1] = award end
      end
      session.awards = live
      for _, award in ipairs(live) do parts[#parts + 1] = award.id .. ":" .. string.format("%.0f", award.rev) end
      for _, tomb in ipairs(session.tombs) do parts[#parts + 1] = tomb.id .. ":x" end
      table.sort(parts)
      session.count = #parts
      session.digest = Crc32.hex(table.concat(parts, ","))
      count = count + session.count
      alive = alive + #session.awards
    end
  end
  table.sort(keys)
  local entries = {}
  for index, key in ipairs(keys) do
    local session = sessions[key]
    entries[index] = key .. "." .. Ids.base36(session.count) .. "." .. Ids.base36(session.max) .. "." .. session.digest
  end
  local text = table.concat(entries, ",")
  return {
    sessions = sessions, keys = keys, text = text, digest = count > 0 and Crc32.hex(text) or "", count = count, awards = alive,
    master = master,
  }
end

-- The inventory an addon sends: its digest, ";", its entries.
function Collected.inventory(held) return Crc32.hex(held.text) .. ";" .. held.text end

-- The entries of an inventory as { [key] = { count, max, digest } }, and its digest; nil when it does not read or its digest does
-- not fit its entries (a part changed on the way).
function Collected.readInventory(text)
  if type(text) ~= "string" then return nil end
  local digest, body = string.match(text, "^(%x%x%x%x%x%x%x%x);(.*)$")
  if not digest or Crc32.hex(body) ~= digest then return nil end
  local sessions = {}
  if body == "" then return sessions, digest end
  for entry in string.gmatch(body .. ",", "([^,]*),") do
    local key, count, max, sum = string.match(entry, "^([A-Za-z0-9_%-%*]+)%.([0-9a-z]+)%.([0-9a-z]+)%.(%x%x%x%x%x%x%x%x)$")
    if not key or #key > 64 then return nil end
    sessions[key] = { count = tonumber(count, 36), max = tonumber(max, 36), digest = sum }
  end
  return sessions, digest
end

-- The sessions to ask for: those of `theirs` (Collected.readInventory) that `mine` (Collected.holdings) lacks, or holds with an
-- older newest change, or with the same newest change and other contents; the newest first. A session `mine` holds newer is not
-- asked for (the other addon asks for ours).
function Collected.wanted(mine, theirs)
  local list = {}
  for key, entry in pairs(theirs or {}) do
    local held = mine.sessions[key]
    if not held or entry.max > held.max or (entry.max == held.max and entry.digest ~= held.digest) then
      list[#list + 1] = { key = key, max = entry.max }
    end
  end
  table.sort(list, function(a, b)
    if a.max ~= b.max then return a.max > b.max end
    return a.key < b.key
  end)
  local keys = {}
  for index, entry in ipairs(list) do keys[index] = entry.key end
  return keys
end

---------------------------------------------------------------------------------------------------------------
-- The strings
---------------------------------------------------------------------------------------------------------------

-- An award as it travels: the fields of the receipts shape only (an award of the log keeps others, such as votes), with `master`
-- given when it has none. `test`: a test award (the sync test), test = true.
local function onWire(award, master, test)
  local copy = {}
  for _, name in ipairs(fields) do copy[name] = award[name] end
  local delivery = award.delivery
  if type(delivery) == "table" then copy.delivery = { state = delivery.state, at = delivery.at, how = delivery.how } end
  if copy.master == nil then copy.master = master end
  if test then copy.test = true end
  return copy
end

-- The receipts string of `session` (one of Collected.holdings' sessions, or nil for one no longer held: its string holds nothing).
-- header = { id, at, by, master, masterOf }: the string's id and time, the producer, and the name an award without `master` goes
-- under: masterOf(award) (the awards log keeps its names beside the awards, game/Exchange), else `master`. header.test: a test
-- string (the sync test), every award with test = true.
function Collected.write(session, header)
  local awards, gone = {}, {}
  local test = header.test == true
  for index, award in ipairs(session and session.awards or {}) do
    local master = award.master == nil and header.masterOf and header.masterOf(award) or nil
    awards[index] = onWire(award, master or header.master, test)
  end
  for index, tomb in ipairs(session and session.tombs or {}) do
    gone[index] = { id = tomb.id, session = tomb.session, at = tomb.at, gone = tomb.gone, master = tomb.master or header.master }
  end
  local model = { schema = 1, id = header.id, at = header.at, by = header.by, awards = awards, gone = gone }
  return Envelope.write("awards", Json.encode(model, test and Collected.TEST_SHAPE or Collected.SHAPE))
end

-- The addon's own fields of an award that came in, kept only when they are what the addon writes.
local function ownFields(award)
  if not Check.isText(award.place, Collected.PLACE_MAX, true) then award.place = nil end
  if not (isWhole(award.roll) and award.roll >= 1 and award.roll <= 100) then award.roll = nil end
  if not (Ids.isId(award.sid) and #award.sid <= Collected.SID_MAX) then award.sid = nil end
  if not (isWhole(award.n) and award.n >= 1) then award.n = nil end
end

local function tombProblem(tomb)
  if type(tomb) ~= "table" or not Ids.isId(tomb.id) then return "a deleted award has no id" end
  if tomb.session ~= nil and not Ids.isId(tomb.session) then return "a deleted award's session is not an id" end
  if not (isWhole(tomb.at) and isWhole(tomb.gone)) then return "a deleted award has no times" end
  if not Check.isText(tomb.master, Collected.MASTER_MAX, true) then return "a deleted award has no loot master" end
  return nil
end

-- A receipts string read back whole: the envelope and its checksum, the content checks of the awards string (a row error refuses
-- it all), `master` on every award, and the tombstones. { ok = true, awards = { ... }, gone = { ... } }, or { ok = false, why }.
-- What is taken is a copy in the receipts shape (the fields the shape does not have are left out). An award with `test` refuses
-- the whole string; with `test` true (the sync test), every award must have test = true, and keeps it.
function Collected.read(text, test)
  if type(text) ~= "string" then return { ok = false, why = "nothing" } end
  local read = Envelope.read(text, "awards")
  if not read.ok then return { ok = false, why = read.code or "envelope" } end
  local checked = Awards.check(read.model)
  if not checked.ok then return { ok = false, why = checked.message or "payload" } end
  if #checked.rowErrors > 0 then return { ok = false, why = "row error " .. tostring(checked.rowErrors[1]) } end
  local awards = {}
  for index, award in ipairs(checked.awards) do
    if award.master == nil then return { ok = false, why = "an award has no loot master" } end
    if test and award.test ~= true then return { ok = false, why = "an award is not a test award" } end
    if not test and award.test ~= nil then return { ok = false, why = "a test award" } end
    local copy = onWire(award, nil, test)
    ownFields(copy)
    awards[index] = copy
  end
  local gone = {}
  local list = read.model.gone
  if list ~= nil then
    if not Json.isList(list) then return { ok = false, why = "gone is not a list" } end
    for index, tomb in ipairs(list) do
      local why = tombProblem(tomb)
      if why then return { ok = false, why = why } end
      gone[index] = { id = tomb.id, session = tomb.session, at = tomb.at, gone = tomb.gone, master = tomb.master }
    end
  end
  return { ok = true, awards = awards, gone = gone }
end

---------------------------------------------------------------------------------------------------------------
-- The store
---------------------------------------------------------------------------------------------------------------

-- db: the table that holds `collected` (the saved variables; the sync test's own table for a test store). options: see the top.
function Collected.new(db, options)
  options = options or {}
  local self = {}
  local version = 0
  local sorted, sortedVersion
  local test = options.test == true
  local function window() return options.window or Collected.WINDOW end
  local function goneKeep() return options.goneKeep or Collected.GONE_KEEP end
  local function limit() return options.max or Collected.MAX end
  -- What is older than this is neither kept nor taken: the window, and the floor of a test store.
  local function cutoffAt(now)
    local cutoff = now - window()
    local floor = options.floor and options.floor() or nil
    if type(floor) == "number" and floor > cutoff then cutoff = floor end
    return cutoff
  end

  -- The saved receipts; made only when something is written (`make`), so an addon below Officer Alt never has them.
  local function store(make)
    local kept = db.collected
    if type(kept) ~= "table" or kept.schema ~= Collected.SCHEMA then
      kept = { schema = Collected.SCHEMA, awards = {}, gone = {}, peers = {} }
      if not make then return kept end
      db.collected = kept
    end
    if type(kept.awards) ~= "table" then kept.awards = {} end
    if type(kept.gone) ~= "table" then kept.gone = {} end
    if type(kept.peers) ~= "table" then kept.peers = {} end
    return kept
  end

  -- How many times the receipts changed (the sync works out its holdings again when this moves).
  function self.version() return version end

  -- The receipts, oldest first.
  function self.list()
    if sorted and sortedVersion == version then return sorted end
    local list = {}
    for _, award in pairs(store().awards) do list[#list + 1] = award end
    table.sort(list, function(a, b)
      if a.at ~= b.at then return a.at < b.at end
      return a.id < b.id
    end)
    sorted, sortedVersion = list, version
    return list
  end

  function self.tombs()
    local list = {}
    for id, tomb in pairs(store().gone) do
      list[#list + 1] = { id = id, session = tomb.session, at = tomb.at, gone = tomb.gone, master = tomb.master }
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
  end

  -- The window and the limit: a session whose newest award is older than the window (Collected.WINDOW) goes whole, a tombstone
  -- after Collected.GONE_KEEP; past Collected.MAX awards the sessions with the oldest newest award go first (a test store: its own
  -- numbers, and its floor; `most`, when given: that many awards at most, this once). Returns how many awards and tombstones went.
  function self.prune(now, most)
    local kept = store()
    local newest, members = {}, {}
    local total = 0
    for id, award in pairs(kept.awards) do
      local key = sessionOf(award)
      if not newest[key] or award.at > newest[key] then newest[key] = award.at end
      members[key] = members[key] or {}
      table.insert(members[key], id)
      total = total + 1
    end
    local dropped = 0
    local function drop(key)
      for _, id in ipairs(members[key]) do
        kept.awards[id] = nil
        dropped = dropped + 1
      end
      total = total - #members[key]
    end
    local order = {}
    local cutoff = cutoffAt(now)
    most = most or limit()
    for key, at in pairs(newest) do
      if at < cutoff then drop(key) else order[#order + 1] = key end
    end
    if total > most then
      table.sort(order, function(a, b)
        if newest[a] ~= newest[b] then return newest[a] < newest[b] end
        return a < b
      end)
      for _, key in ipairs(order) do
        if total <= most then break end
        drop(key)
      end
    end
    for id, tomb in pairs(kept.gone) do
      if type(tomb) ~= "table" or not isWhole(tomb.at) or tomb.at < now - goneKeep() then
        kept.gone[id] = nil
        dropped = dropped + 1
      end
    end
    for key, peer in pairs(kept.peers) do
      if type(peer) ~= "table" or not isWhole(peer.at) or peer.at < now - window() then kept.peers[key] = nil end
    end
    if dropped > 0 then version = version + 1 end
    return dropped
  end

  -- A string Collected.read accepted, from the addon of `from`. `rank` true: an addon of Officer Alt or higher, which passes on any
  -- loot master's awards; false: only awards whose `master` is `from`. own(id): the award is in this addon's awards log (never taken
  -- from another addon). Returns { taken (new), newer, deleted (receipts a tombstone took away), refused (not theirs to pass on),
  -- conflict (an id held under another loot master: the first is kept), same (held already, or older), own, old (outside the window),
  -- gone (deleted before) }. A tombstone of an award not held is kept all the same, so its loot master's award is never taken later.
  -- An award of the other kind (a test award in a real store, a real one in a test store) is refused.
  function self.take(read, from, rank, own, now)
    local kept = store(true)
    local result = { taken = 0, newer = 0, deleted = 0, refused = 0, conflict = 0, same = 0, own = 0, old = 0, gone = 0 }
    local fromKey = Collected.nameKey(from)
    local function theirs(master)
      if rank == true then return Collected.nameKey(master) ~= nil end
      return fromKey ~= nil and Collected.nameKey(master) == fromKey
    end
    own = own or function() return false end
    -- (a session is in the window by its newest award, here or already kept)
    local newest = {}
    local function note(record)
      local key = sessionOf(record)
      if isWhole(record.at) and (not newest[key] or record.at > newest[key]) then newest[key] = record.at end
    end
    for _, award in ipairs(read.awards or {}) do note(award) end
    for _, tomb in ipairs(read.gone or {}) do note(tomb) end
    for _, award in pairs(kept.awards) do
      local key = sessionOf(award)
      if newest[key] and award.at > newest[key] then newest[key] = award.at end
    end
    local cutoff = cutoffAt(now)
    local changed = false
    for _, tomb in ipairs(read.gone or {}) do
      local held = kept.awards[tomb.id]
      if not theirs(tomb.master) then
        result.refused = result.refused + 1
      elseif own(tomb.id) then
        result.own = result.own + 1
      elseif held and not deletes(tomb, held) then
        result.conflict = result.conflict + 1
      elseif (newest[sessionOf(tomb)] or tomb.at) < cutoff then
        result.old = result.old + 1
      else
        local before = kept.gone[tomb.id]
        -- (the newer delete; or the delete of the award held, over another loot master's tombstone of its id)
        if not before or (isWhole(before.gone) and tomb.gone > before.gone) or (held and not deletes(before, held)) then
          kept.gone[tomb.id] = { session = tomb.session, at = tomb.at, gone = tomb.gone, master = tomb.master }
          changed = true
        end
        if held then
          kept.awards[tomb.id] = nil
          result.deleted = result.deleted + 1
          changed = true
        end
      end
    end
    for _, award in ipairs(read.awards or {}) do
      local held, tomb = kept.awards[award.id], kept.gone[award.id]
      if (award.test == true) ~= test or not theirs(award.master) then
        result.refused = result.refused + 1
      elseif own(award.id) then
        result.own = result.own + 1
      elseif held and Collected.nameKey(held.master) ~= Collected.nameKey(award.master) then
        result.conflict = result.conflict + 1 -- (no copy, older or newer, changes whose award it is)
      elseif tomb and deletes(tomb, award) then
        result.gone = result.gone + 1
      elseif (newest[sessionOf(award)] or award.at) < cutoff then
        result.old = result.old + 1
      elseif held and held.rev >= award.rev then
        result.same = result.same + 1
      else
        kept.awards[award.id] = award
        if held then result.newer = result.newer + 1 else result.taken = result.taken + 1 end
        changed = true
      end
    end
    if changed then version = version + 1 end
    if self.prune(now) > 0 then changed = true end
    if changed and result.taken + result.newer + result.deleted > 0 then
      kept.last = { at = now, from = from, count = result.taken + result.newer + result.deleted }
    end
    return result
  end

  -- Everything held goes (the sync test's clear): the awards, the tombstones and the digests reconciled.
  function self.clear()
    db.collected = nil
    version = version + 1
  end

  -- What /im sync says of the receipts: how many, from how many loot masters, and the last that came in ({ at, from, count } or nil).
  function self.stats()
    local masters, count = {}, 0
    for _, award in pairs(store().awards) do
      count = count + 1
      local key = Collected.nameKey(award.master)
      if key then masters[key] = true end
    end
    local distinct = 0
    for _ in pairs(masters) do distinct = distinct + 1 end
    return { awards = count, masters = distinct, last = store().last }
  end

  -- The digest last reconciled with the addon of the name key `key`, or nil; kept until Collected.WINDOW after it.
  function self.peer(key)
    local peer = store().peers[key]
    return type(peer) == "table" and peer.digest or nil
  end
  function self.setPeer(key, digest, now)
    store(true).peers[key] = { digest = digest, at = now }
  end

  return self
end
