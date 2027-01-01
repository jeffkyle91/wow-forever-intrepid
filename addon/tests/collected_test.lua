-- The receipts an officer's addon keeps (IntrepidManager/core/Collected.lua; ADDON-004 as proposed, the loot owner's decisions 1a to
-- 3a of 2026-12-01): the holdings and their inventory, the strings, who may pass on what, the 30 days and the limit. Invented names
-- only. See AGENTS.md.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Names", "Ids", "Check", "Awards", "Collected")
local Collected, Envelope, Awards = ns.Collected, ns.Envelope, ns.Awards

local NOW = 1796866200 -- 2026-12-09
local DAY = 86400

-- Award n of session `session` (made at `at`), with its loot master.
local function award(session, n, at, master, fields)
  local made = {
    id = session .. "-" .. n, rev = at, session = session, at = at, date = "2026-12-09", itemId = 900000 + n, item = "Item " .. n,
    to = "Tobin Ashvale", decision = "council", master = master, delivery = { state = "assigned" },
  }
  for key, value in pairs(fields or {}) do made[key] = value end
  return made
end

local function header(master) return { id = "a-tpt9k0-8vbn", at = NOW, by = "IntrepidManager/0.0.48", master = master } end

local function never() return false end

test("the holdings are by loot session: each with its count, newest change and digest, and an inventory that reads back", function()
  local awards = {
    award("s-tpt2u0-q4tz", 1, NOW - 60, "Mirelle Dunmore"), award("s-tpt2u0-q4tz", 2, NOW - 30, "Mirelle Dunmore"),
    award("s-tpt55c-j7wd", 1, NOW - 10, "Bram Tollet"),
  }
  local tombs = { { id = "s-tpt55c-j7wd-2", session = "s-tpt55c-j7wd", at = NOW - 20, gone = NOW, master = "Bram Tollet" } }
  local held = Collected.holdings(awards, tombs, NOW, "Mirelle Dunmore")
  deep_eq(held.keys, { "s-tpt2u0-q4tz", "s-tpt55c-j7wd" })
  eq(held.count, 4)
  eq(held.awards, 3)
  eq(held.sessions["s-tpt55c-j7wd"].max, NOW)
  eq(held.sessions["s-tpt2u0-q4tz"].max, NOW - 30)
  is_true(string.find(held.digest, "^%x%x%x%x%x%x%x%x$") ~= nil)
  local theirs, digest = Collected.readInventory(Collected.inventory(held))
  eq(digest, held.digest)
  deep_eq(theirs["s-tpt2u0-q4tz"], { count = 2, max = NOW - 30, digest = held.sessions["s-tpt2u0-q4tz"].digest })
  -- the order of the lists does not change the digest; a new revision does
  local again = Collected.holdings({ awards[3], awards[2], awards[1] }, tombs, NOW)
  eq(again.digest, held.digest)
  awards[1].rev = NOW + 5
  eq(Collected.holdings(awards, tombs, NOW).sessions["s-tpt2u0-q4tz"].max, NOW + 5)
  is_true(Collected.holdings(awards, tombs, NOW).digest ~= held.digest)
  -- nothing held: no digest
  eq(Collected.holdings({}, {}, NOW).digest, "")
  -- a changed part, or a broken entry, does not read
  eq(Collected.readInventory(string.gsub(Collected.inventory(held), "s%-tpt2u0", "s-tpt2u1")), nil)
  eq(Collected.readInventory("00000000;nonsense"), nil)
  deep_eq(Collected.readInventory(Collected.inventory(Collected.holdings({}, {}, NOW))), {})
end)

test("a session goes whole out of the holdings when its newest award is older than 30 days", function()
  local awards = {
    award("s-old", 1, NOW - 31 * DAY, "Mirelle Dunmore"),
    award("s-edge", 1, NOW - 30 * DAY - 3600, "Mirelle Dunmore"), award("s-edge", 2, NOW - 30 * DAY + 60, "Mirelle Dunmore"),
  }
  local held = Collected.holdings(awards, {}, NOW)
  deep_eq(held.keys, { "s-edge" })
  eq(held.sessions["s-edge"].count, 2)
end)

test("what to ask for: sessions lacked, held older, or the same age with other contents; never one held newer", function()
  local mine = Collected.holdings({
    award("s-a", 1, NOW - 100, "M"), award("s-b", 1, NOW - 100, "M"), award("s-c", 1, NOW - 50, "M"), award("s-d", 1, NOW - 100, "M"),
  }, {}, NOW)
  local theirs = Collected.readInventory(Collected.inventory(Collected.holdings({
    award("s-a", 1, NOW - 100, "M"), -- the same
    award("s-b", 1, NOW - 100, "M", { rev = NOW - 10 }), -- newer there
    award("s-c", 1, NOW - 50, "M", { rev = NOW - 90 }), -- older there
    award("s-d", 1, NOW - 100, "M"), award("s-d", 2, NOW - 100, "M"), -- the same age, more in it
    award("s-e", 1, NOW - 20, "M"), -- not held here
  }, {}, NOW)))
  deep_eq(Collected.wanted(mine, theirs), { "s-b", "s-e", "s-d" }) -- (the newest first)
end)

test("a session's string reads back whole, with master and the addon's own fields; a broken one is refused whole", function()
  local held = Collected.holdings({
    award("s-tpt2u0-q4tz", 1, NOW - 60, nil, { place = "Molten Test Core", roll = 88, sid = "ab121", n = 1, votes = { { to = "X" } } }),
    award("s-tpt2u0-q4tz", 2, NOW - 30, "Mirelle Dunmore", { note = "A | pipe and \"quotes\"", label = "Alt run" }),
  }, { { id = "s-tpt2u0-q4tz-3", session = "s-tpt2u0-q4tz", at = NOW - 20, gone = NOW, master = "Mirelle Dunmore" } }, NOW)
  local text = Collected.write(held.sessions["s-tpt2u0-q4tz"], header("Mirelle Dunmore"))
  -- an awards string any reader reads
  local plain = Envelope.read(text, "awards")
  is_true(plain.ok)
  eq(#Awards.check(plain.model).rowErrors, 0)
  local read = Collected.read(text)
  eq(read.ok, true)
  eq(#read.awards, 2)
  deep_eq({ read.awards[1].master, read.awards[1].place, read.awards[1].roll, read.awards[1].sid, read.awards[1].n, read.awards[1].votes },
    { "Mirelle Dunmore", "Molten Test Core", 88, "ab121", 1, nil })
  eq(read.awards[2].note, "A | pipe and \"quotes\"")
  deep_eq(read.gone, { { id = "s-tpt2u0-q4tz-3", session = "s-tpt2u0-q4tz", at = NOW - 20, gone = NOW, master = "Mirelle Dunmore" } })
  -- a session no longer held: a string with nothing in it
  local empty = Collected.read(Collected.write(nil, header("Mirelle Dunmore")))
  deep_eq({ empty.ok, #empty.awards, #empty.gone }, { true, 0, 0 })
  -- refused whole: a changed character, a row error, an award with no loot master, a broken tombstone
  eq(Collected.read(string.gsub(text, "Item 1", "Item 7")).ok, false)
  local function made(change)
    local model = Envelope.read(text, "awards").model
    change(model)
    return Collected.read(Envelope.write("awards", ns.Json.encode(model, Collected.SHAPE)))
  end
  eq(made(function(m) m.awards[2].rev = 0 end).ok, false)
  eq(made(function(m) m.awards[2].master = nil end).ok, false)
  eq(made(function(m) m.gone[1].master = nil end).ok, false)
  eq(made(function(m) m.gone[1].gone = nil end).ok, false)
  -- the addon's own fields that are not what the addon writes are left off; the award is kept
  local odd = made(function(m) m.awards[1].roll, m.awards[1].sid, m.awards[1].place = 101, "far too long a session id", "" end)
  deep_eq({ odd.ok, odd.awards[1].roll, odd.awards[1].sid, odd.awards[1].place }, { true, nil, nil, nil })
end)

test("who may pass on what: an officer any loot master's awards, a lower rank only its own; an id of the awards log never", function()
  local db = {}
  local store = Collected.new(db)
  local read = { awards = {
    award("s-a", 1, NOW - 60, "Mirelle Dunmore"), award("s-a", 2, NOW - 60, "Bram Tollet"), award("s-a", 3, NOW - 60, "Ness Coyle"),
  }, gone = {} }
  -- from Mirelle's addon (below Officer Alt): hers only
  local result = store.take(read, "Mirelle Dunmore-Some Realm", false, never, NOW)
  deep_eq({ result.taken, result.refused }, { 1, 2 })
  eq(db.collected.awards["s-a-1"].master, "Mirelle Dunmore")
  eq(db.collected.last.from, "Mirelle Dunmore-Some Realm")
  -- from an officer's addon: any, but not one of this addon's own awards log
  result = store.take(read, "Bram Tollet", true, function(id) return id == "s-a-3" end, NOW)
  deep_eq({ result.taken, result.same, result.own, result.refused }, { 1, 1, 1, 0 })
  eq(#store.list(), 2)
  -- the higher rev wins; an older copy changes nothing; no copy, newer or older, changes whose award it is (a conflict)
  local newer = award("s-a", 1, NOW - 60, "Mirelle Dunmore", { rev = NOW, status = "removed" })
  local older = award("s-a", 2, NOW - 60, "Bram Tollet", { rev = NOW - 100 })
  local stolen = award("s-a", 2, NOW - 60, "Ness Coyle", { rev = NOW + 9 })
  local stolenOlder = award("s-a", 2, NOW - 60, "Ness Coyle", { rev = NOW - 200 })
  result = store.take({ awards = { newer, older }, gone = {} }, "Jorren Ashvale", true, never, NOW)
  deep_eq({ result.newer, result.same }, { 1, 1 })
  eq(db.collected.awards["s-a-1"].status, "removed")
  result = store.take({ awards = { stolen, stolenOlder }, gone = {} }, "Jorren Ashvale", true, never, NOW)
  deep_eq({ result.conflict, result.same, result.refused }, { 2, 0, 0 })
  eq(db.collected.awards["s-a-2"].master, "Bram Tollet")
  deep_eq(store.stats(), { awards = 2, masters = 2, last = db.collected.last })
end)

test("a tombstone takes the copy away and keeps every later copy out; only the loot master's own or an officer's is taken", function()
  local db = {}
  local store = Collected.new(db)
  local one, two = award("s-a", 1, NOW - 60, "Mirelle Dunmore"), award("s-a", 2, NOW - 60, "Mirelle Dunmore")
  store.take({ awards = { one, two }, gone = {} }, "Mirelle Dunmore", false, never, NOW)
  local tomb = { id = one.id, session = "s-a", at = one.at, gone = NOW + 1, master = "Mirelle Dunmore" }
  -- someone else's addon below Officer Alt cannot delete her award
  eq(store.take({ awards = {}, gone = { tomb } }, "Tobin Ashvale", false, never, NOW).refused, 1)
  eq(#store.list(), 2)
  -- a tombstone that names another loot master than the award's is refused, even from an officer
  local wrong = { id = two.id, session = "s-a", at = two.at, gone = NOW + 1, master = "Bram Tollet" }
  eq(store.take({ awards = {}, gone = { wrong } }, "Bram Tollet", true, never, NOW).conflict, 1)
  local result = store.take({ awards = {}, gone = { tomb } }, "Mirelle Dunmore", false, never, NOW)
  eq(result.deleted, 1)
  eq(#store.list(), 1)
  eq(store.take({ awards = { one }, gone = {} }, "Bram Tollet", true, never, NOW).gone, 1)
  eq(#store.list(), 1)
  -- a tombstone of an award never held is kept all the same, and keeps the award out
  local later = award("s-b", 1, NOW - 30, "Bram Tollet")
  store.take({ awards = {}, gone = { { id = later.id, session = "s-b", at = later.at, gone = NOW, master = "Bram Tollet" } } },
    "Bram Tollet", true, never, NOW)
  eq(store.take({ awards = { later }, gone = {} }, "Bram Tollet", true, never, NOW).gone, 1)
  eq(#store.tombs(), 2)
  -- tombstones go a day after their awards leave the window
  store.prune(NOW + 31 * DAY)
  eq(#store.tombs(), 0)
end)

test("an award id stays with its loot master: another's tombstone of that id deletes nothing, and another's copy is a conflict", function()
  local db = {}
  local store = Collected.new(db)
  local real = award("s-tpt000-abcd", 1, NOW - 100, "Bram Tollet")
  -- Mirelle's addon (below Officer Alt) sends a tombstone, under her own name, of Bram's award id before the award came
  local squat = { id = real.id, session = real.session, at = real.at, gone = NOW + 1000000, master = "Mirelle Dunmore" }
  local result = store.take({ awards = {}, gone = { squat } }, "Mirelle Dunmore", false, never, NOW)
  eq(result.refused, 0)
  -- Bram's award then comes from an officer's addon: taken, and passed on
  result = store.take({ awards = { real }, gone = {} }, "Jorren Ashvale", true, never, NOW)
  deep_eq({ result.taken, result.gone }, { 1, 0 })
  local held = Collected.holdings(store.list(), store.tombs(), NOW)
  deep_eq({ held.awards, #held.sessions[real.session].awards }, { 1, 1 })
  -- Bram's own delete takes it away, and stays over hers whatever time hers says
  local tomb = { id = real.id, session = real.session, at = real.at, gone = NOW, master = "Bram Tollet" }
  result = store.take({ awards = {}, gone = { tomb } }, "Bram Tollet", true, never, NOW)
  eq(result.deleted, 1)
  eq(store.tombs()[1].master, "Bram Tollet")
  eq(store.take({ awards = { real }, gone = {} }, "Ness Coyle", true, never, NOW).gone, 1)
  eq(#store.list(), 0)
  -- an award under her own name with his id came first: his own is refused and counted, never taken as the same one
  local other = Collected.new({})
  local forged = award("s-tpt000-abcd", 1, NOW - 100, "Mirelle Dunmore", { rev = NOW + 10, to = "Mirelle Dunmore" })
  eq(other.take({ awards = { forged }, gone = {} }, "Mirelle Dunmore", false, never, NOW).taken, 1)
  result = other.take({ awards = { real }, gone = {} }, "Jorren Ashvale", true, never, NOW)
  deep_eq({ result.taken, result.same, result.conflict }, { 0, 0, 1 })
end)

test("the 30 days and the limit: old sessions are not taken, and past the limit the oldest sessions go whole", function()
  local db = {}
  local store = Collected.new(db)
  local result = store.take({ awards = { award("s-old", 1, NOW - 31 * DAY, "M") }, gone = {} }, "Bram Tollet", true, never, NOW)
  eq(result.old, 1)
  eq(#store.list(), 0)
  local saved = Collected.MAX
  Collected.MAX = 5
  local function session(name, at, n)
    local list = {}
    for i = 1, n do list[i] = award(name, i, at, "M") end
    return list
  end
  store.take({ awards = session("s-1", NOW - 300, 2), gone = {} }, "Bram Tollet", true, never, NOW)
  store.take({ awards = session("s-2", NOW - 200, 2), gone = {} }, "Bram Tollet", true, never, NOW)
  store.take({ awards = session("s-3", NOW - 100, 3), gone = {} }, "Bram Tollet", true, never, NOW)
  Collected.MAX = saved
  local left = {}
  for _, kept in ipairs(store.list()) do left[#left + 1] = kept.id end
  deep_eq(left, { "s-2-1", "s-2-2", "s-3-1", "s-3-2", "s-3-3" })
  -- a month later every one of them has gone
  eq(store.prune(NOW + 31 * DAY), 5)
  eq(#store.list(), 0)
end)

test("sized for four raid teams, two nights a week, 40 awards a night: the inventory of 30 days and what a whole catch-up takes", function()
  local awards, sessions = {}, 0
  for night = 1, 34 do -- (4 teams x 2 nights x about 4.3 weeks: a night every 21 hours)
    local start = NOW - night * 21 * 3600
    for boss = 1, 10 do
      sessions = sessions + 1
      local name = "s-" .. ns.Ids.base36(start + boss * 600) .. "-q4tz"
      for n = 1, 4 do
        awards[#awards + 1] = award(name, n, start + boss * 600, "Mirelle Dunmore",
          { place = "Molten Test Core", sid = "ab12" .. boss, n = n, toId = "AbCdEfGhIjKlMnOpQr0" .. (n % 10), priority = "pr-blade-of-x",
            encounter = "Grimtooth the Test Boss", npcId = 990001, zoneId = 991, phase = 1, raid = "raid-1209" })
      end
    end
  end
  local held = Collected.holdings(awards, {}, NOW)
  eq(held.count, 1360)
  eq(#held.keys, sessions)
  local inventory = #Collected.inventory(held)
  is_true(inventory < 12000) -- (about 11,000 characters: 55 parts of 200, 11 s at 5 a second)
  local total = 0
  for _, key in ipairs(held.keys) do total = total + #Collected.write(held.sessions[key], header("Mirelle Dunmore")) end
  is_true(total < 700000) -- (about 640,000 characters: some 3,200 parts, 11 minutes at 5 a second, once)
  is_true(total > 400000)
end)

-------------------------------------------------------------------------------------------------------------
-- The sync test (build 0.0.49): a second store with its own key, 24 hours, 30 awards, and test = true on every award
-------------------------------------------------------------------------------------------------------------

local TEST = { window = DAY, goneKeep = 2 * DAY, max = 30, test = true }

local function testAward(session, n, at, master) return award(session, n, at, master, { test = true, label = "TEST" }) end

test("a test award never reads on the real path: a string with one is refused whole, and the real store refuses it", function()
  local held = Collected.holdings({ testAward("t-tpt2u0-q4tz", 1, NOW - 60, "Bram Tollet") }, {}, NOW)
  local text = Collected.write(held.sessions["t-tpt2u0-q4tz"], { id = "a-tpt9k0-8vbn", at = NOW, by = "x", master = "Bram Tollet",
    test = true })
  -- the test path reads it, test = true kept
  local read = Collected.read(text, true)
  eq(read.ok, true)
  eq(read.awards[1].test, true)
  eq(read.awards[1].label, "TEST")
  -- the real path refuses the whole string
  local real = Collected.read(text)
  deep_eq({ real.ok, real.why }, { false, "a test award" })
  -- and a real store refuses a test award handed to it all the same, counted
  local db = {}
  local store = Collected.new(db)
  local result = store.take({ awards = { testAward("t-a", 1, NOW - 60, "Bram Tollet") }, gone = {} }, "Bram Tollet", true, never, NOW)
  deep_eq({ result.taken, result.refused }, { 0, 1 })
  eq(db.collected and next(db.collected.awards), nil)
  -- the test path refuses a real award: a test string holds test awards only
  local realHeld = Collected.holdings({ award("s-tpt2u0-q4tz", 1, NOW - 60, "Bram Tollet") }, {}, NOW)
  local realText = Collected.write(realHeld.sessions["s-tpt2u0-q4tz"], header("Bram Tollet"))
  deep_eq({ Collected.read(realText, true).ok, Collected.read(realText, true).why }, { false, "an award is not a test award" })
  local testStore = Collected.new({}, TEST)
  result = testStore.take({ awards = { award("s-a", 1, NOW - 60, "Bram Tollet") }, gone = {} }, "Bram Tollet", true, never, NOW)
  deep_eq({ result.taken, result.refused }, { 0, 1 })
end)

test("a test string writes test = true on every award, whatever the award had", function()
  local held = Collected.holdings({ award("t-tpt2u0-q4tz", 1, NOW - 60, "Bram Tollet") }, {}, NOW)
  local text = Collected.write(held.sessions["t-tpt2u0-q4tz"], { id = "a-tpt9k0-8vbn", at = NOW, by = "x", master = "Bram Tollet",
    test = true })
  eq(Envelope.read(text, "awards").model.awards[1].test, true)
  -- the real writer has no such field: a real string never carries it
  local plain = Collected.write(held.sessions["t-tpt2u0-q4tz"], header("Bram Tollet"))
  eq(Envelope.read(plain, "awards").model.awards[1].test, nil)
end)

test("the test store keeps its own key, 24 hours of awards, tombstones a day longer, and 30 awards, the oldest sessions first", function()
  local db = {}
  local store = Collected.new(db, TEST)
  local function session(name, at, n)
    local list = {}
    for i = 1, n do list[i] = testAward(name, i, at, "Bram Tollet") end
    return list
  end
  -- (a session of yesterday is too old to take)
  eq(store.take({ awards = session("t-old", NOW - DAY - 60, 3), gone = {} }, "Bram Tollet", true, never, NOW).old, 3)
  for k = 1, 11 do store.take({ awards = session("t-" .. k, NOW - 3600 + k, 3), gone = {} }, "Bram Tollet", true, never, NOW) end
  eq(#store.list(), 30)
  eq(db.collected.awards["t-1-1"], nil) -- (the oldest session went whole)
  is_true(db.collected.awards["t-11-3"] ~= nil)
  -- the holdings of the test sync count the last 24 hours only
  local held = Collected.holdings(store.list(), store.tombs(), NOW + DAY - 4000, "Bram Tollet", DAY)
  eq(held.awards, 30)
  eq(Collected.holdings(store.list(), store.tombs(), NOW + DAY, "Bram Tollet", DAY).awards, 0)
  -- a tombstone stays until a day after its award expired
  store.take({ awards = {}, gone = { { id = "t-11-1", session = "t-11", at = NOW - 3600 + 11, gone = NOW, master = "Bram Tollet" } } },
    "Bram Tollet", true, never, NOW)
  eq(#store.list(), 29)
  store.prune(NOW + DAY)
  eq(#store.list(), 0)
  eq(#store.tombs(), 1)
  store.prune(NOW + 2 * DAY - 3600)
  eq(#store.tombs(), 1)
  store.prune(NOW + 2 * DAY)
  eq(#store.tombs(), 0)
  -- a real store beside it never saw any of it
  eq(db.awards, nil)
  local real = Collected.new(db)
  eq(#real.list(), 0)
end)

test("the test store takes nothing made before its floor (a clear), and clear() drops all it holds", function()
  local db, floor = {}, nil
  local store = Collected.new(db, { window = DAY, goneKeep = 2 * DAY, max = 30, test = true, floor = function() return floor end })
  store.take({ awards = { testAward("t-a", 1, NOW - 60, "Bram Tollet") }, gone = {} }, "Bram Tollet", true, never, NOW)
  eq(#store.list(), 1)
  local version = store.version()
  store.clear()
  eq(#store.list(), 0)
  is_true(store.version() > version)
  floor = NOW
  local result = store.take({ awards = { testAward("t-a", 1, NOW - 60, "Bram Tollet") }, gone = {} }, "Bram Tollet", true, never, NOW)
  deep_eq({ result.taken, result.old }, { 0, 1 })
  result = store.take({ awards = { testAward("t-b", 1, NOW + 5, "Bram Tollet") }, gone = {} }, "Bram Tollet", true, never, NOW + 10)
  eq(result.taken, 1)
end)
