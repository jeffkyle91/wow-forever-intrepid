-- The council session engine (IntrepidManager/core/Council.lua): the loot master's queue and answers, and a raider's offers.
-- Invented names only.

local function load()
  local ns = {}
  load_core(ns, "Names", "Council")
  return ns.Council
end

-- A clock the test moves.
local function clock(start)
  local c = { t = start or 100 }
  c.now = function() return c.t end
  return c
end

local ITEM = "item:12345::::::::70"

test("the answers a raider can give, in the order of their claim, and the words that stand for them", function()
  local Council = load()
  local codes = {}
  for _, response in ipairs(Council.RESPONSES) do codes[#codes + 1] = response.code .. "=" .. response.label end
  deep_eq(codes, { "b=Best in slot", "u=Upgrade", "o=Off-spec", "p=Pass" })
  eq(Council.codeOf("bis"), "b")
  eq(Council.codeOf("BEST"), "b")
  eq(Council.codeOf("up"), "u")
  eq(Council.codeOf("Upgrade"), "u")
  eq(Council.codeOf("os"), "o")
  eq(Council.codeOf("off-spec"), "o")
  eq(Council.codeOf("offspec"), "o")
  eq(Council.codeOf("pass"), "p")
  eq(Council.codeOf("p"), "p")
  eq(Council.codeOf("greed"), nil)
  eq(Council.codeOf(nil), nil)
  eq(Council.label("u"), "Upgrade")
  eq(Council.label("z"), "z")
  eq(Council.DEFAULT_SET.byCode.p.short, "Pass")
end)

test("an item string is item: and digits, colons and minus signs, and nothing else", function()
  local Council = load()
  is_true(Council.isItem("item:12345"))
  is_true(Council.isItem("item:12345::::::::70:::::"))
  is_true(Council.isItem("item:12345:0:0:0:0:0:-5:0:70"))
  eq(Council.isItem("item:"), false)
  eq(Council.isItem("item:abc"), false)
  eq(Council.isItem("12345"), false)
  eq(Council.isItem("item:123|h"), false)
  eq(Council.isItem("item:123 456"), false)
  eq(Council.isItem(nil), false)
  eq(Council.isItem(12), false)
  eq(Council.isItem("item:1" .. string.rep(":1", 80)), false) -- longer than 120 bytes
  eq(Council.itemId("item:12345::::70"), 12345)
  eq(Council.itemId("nonsense"), nil)
end)

test("the queue takes items before the start, numbers them, and renumbers after a removal", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "k3f9" })
  eq(session.state, "building")
  eq(session.add(ITEM), 1)
  eq(session.add("item:777"), 2)
  eq(session.add("item:888"), 3)
  eq(session.count(), 3)
  local n, why = session.add("not an item")
  eq(n, nil)
  eq(why, "That is not an item.")
  deep_eq(session.items(), { { n = 1, item = ITEM }, { n = 2, item = "item:777" }, { n = 3, item = "item:888" } })
  eq(session.remove(2), true)
  deep_eq(session.items(), { { n = 1, item = ITEM }, { n = 2, item = "item:888" } })
  local ok, problem = session.remove(7)
  eq(ok, false)
  eq(problem, "There is no item 7.")
  -- the same item twice is two entries (two copies dropped)
  eq(session.add(ITEM), 3)
end)

test("at most twenty items, and none can be added or removed once the session runs", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "a" })
  for i = 1, 20 do eq(session.add("item:" .. i), i) end
  local n, why = session.add("item:99")
  eq(n, nil)
  eq(why, "At most 20 items in one session.")
  eq(session.start(), true)
  n, why = session.add("item:98")
  eq(n, nil)
  eq(why, "The session has started. Add items before you start it.")
  local ok, problem = session.remove(1)
  eq(ok, false)
  eq(problem, "The session has started.")
end)

test("a session starts with items only, takes its own timer within limits, and counts it down", function()
  local Council = load()
  local c = clock(1000)
  local session = Council.newSession({ now = c.now, id = "a" })
  local ok, why = session.start()
  eq(ok, false)
  eq(why, "Add at least one item first.")
  eq(session.remaining(), nil)
  session.add(ITEM)
  ok, why = session.start(3)
  eq(ok, false)
  eq(why, "The timer is 5 to 600 seconds.")
  ok, why = session.start(601)
  eq(ok, false)
  eq(why, "The timer is 5 to 600 seconds.")
  eq(session.state, "building")
  eq(session.start(90), true)
  eq(session.timer, 90)
  eq(session.state, "running")
  eq(session.startedAt(), 1000)
  eq(session.remaining(), 90)
  c.t = 1030.5
  eq(session.remaining(), 59.5)
  c.t = 1200
  eq(session.remaining(), 0)
  ok, why = session.start()
  eq(ok, false)
  eq(why, "The session has started already.")
  -- the default timer is a minute
  local plain = Council.newSession({ now = c.now, id = "b" })
  plain.add(ITEM)
  plain.start()
  eq(plain.timer, 60)
end)

test("an answer is taken while the session runs, can be changed, and the last one counts", function()
  local Council = load()
  local c = clock(500)
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.add("item:777")
  local ok, why = session.respond(1, "Mirelle Dunmore", "u", "")
  eq(ok, false)
  eq(why, "There is no session taking answers.")
  session.start()
  c.t = 510
  local first, replaced = session.respond(1, "Mirelle Dunmore", "u", "my first one")
  eq(first, true)
  eq(replaced, false)
  c.t = 520
  first, replaced = session.respond(1, "mirelle  DUNMORE", "b", "changed my mind")
  eq(first, true)
  eq(replaced, true) -- the same player, however the name is spelled
  local rows = session.rows(1)
  eq(#rows, 1)
  eq(rows[1].who, "mirelle  DUNMORE")
  eq(rows[1].code, "b")
  eq(rows[1].label, "Best in slot")
  eq(rows[1].note, "changed my mind")
  eq(rows[1].at, 20)
  deep_eq(session.counts(1), { b = 1, u = 0, o = 0, p = 0, total = 1 })
  deep_eq(session.counts(2), { b = 0, u = 0, o = 0, p = 0, total = 0 })
end)

test("answers to bad items, codes and names are refused", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start()
  local function refused(n, who, code)
    local ok, why = session.respond(n, who, code, "")
    eq(ok, false)
    return why
  end
  eq(refused(2, "Mirelle Dunmore", "u"), "There is no item 2.")
  eq(refused(1, "Mirelle Dunmore", "z"), "Unknown answer.")
  eq(refused(1, "", "u"), "No name.")
  eq(refused(1, nil, "u"), "No name.")
  eq(#session.rows(1), 0)
  eq(#session.rows(9), 0)
end)

test("the rows put the best claim first and the earlier answer first within a claim", function()
  local Council = load()
  local c = clock(0)
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start()
  local function answer(at, who, code) c.t = at session.respond(1, who, code, "") end
  answer(1, "Tavian Holt", "p")
  answer(2, "Mirelle Dunmore", "o")
  answer(3, "Jorren Ashvale", "u")
  answer(4, "Selwyn Crake", "b")
  answer(5, "Orla Finch", "u")
  answer(6, "Pell Marrow", "b")
  local order = {}
  for _, row in ipairs(session.rows(1)) do order[#order + 1] = row.who end
  deep_eq(order, { "Selwyn Crake", "Pell Marrow", "Jorren Ashvale", "Orla Finch", "Mirelle Dunmore", "Tavian Holt" })
  deep_eq(session.counts(1), { b = 2, u = 2, o = 1, p = 1, total = 6 })
end)

test("responders counts each raider once across items", function()
  local Council = load()
  local c = clock(0)
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.add("item:777")
  session.start()
  session.respond(1, "Mirelle Dunmore", "u", "")
  session.respond(2, "Mirelle Dunmore", "p", "")
  session.respond(2, "Jorren Ashvale", "b", "")
  eq(session.responders(), 2)
end)

test("answers still arrive during the grace after the timer, not after it, and the session closes then", function()
  local Council = load()
  local c = clock(0)
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start(60)
  c.t = 62.9
  eq(session.expire(), false)
  eq(session.respond(1, "Mirelle Dunmore", "u", ""), true)
  c.t = 63.1
  local ok, why = session.respond(1, "Jorren Ashvale", "u", "")
  eq(ok, false)
  eq(why, "Time is up.")
  eq(session.expire(), true)
  eq(session.state, "closed")
  eq(session.expire(), false)
  eq(session.remaining(), nil)
  local late, reason = session.respond(1, "Orla Finch", "u", "")
  eq(late, false)
  eq(reason, "There is no session taking answers.")
  eq(#session.rows(1), 1) -- the answers stay readable
end)

test("closing ends the session at once, and only once", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start()
  eq(session.close(), true)
  eq(session.close(), false)
  eq(session.respond(1, "Mirelle Dunmore", "u", ""), false)
end)

test("a raider's offers: a new one is kept with its deadline, a repeat changes nothing", function()
  local Council = load()
  local c = clock(1000)
  local offers = Council.newOffers({ now = c.now })
  local offer, isNew = offers.receive("k3f9", "Jorren Ashvale", 1, 2, 60, ITEM)
  eq(isNew, true)
  eq(offer.deadline, 1060)
  eq(offer.state, "open")
  eq(offer.count, 2)
  c.t = 1010
  local again, second = offers.receive("k3f9", "Jorren Ashvale", 1, 2, 60, ITEM)
  eq(second, false)
  eq(again, offer)
  eq(again.deadline, 1060) -- not moved
  offers.receive("k3f9", "Jorren Ashvale", 2, 2, 60, "item:777")
  eq(#offers.list(), 2)
  eq(offers.get("k3f9", 2).item, "item:777")
  eq(offers.get("zzzz", 1), nil)
  eq(offers.remaining(offer), 50)
  c.t = 5000
  eq(offers.remaining(offer), 0)
end)

test("a raider answers an offer, may change the answer, and is refused after the time is up", function()
  local Council = load()
  local c = clock(0)
  local offers = Council.newOffers({ now = c.now })
  offers.receive("k3f9", "Jorren Ashvale", 1, 1, 60, ITEM)
  local offer = offers.answer("k3f9", 1, "u", "my first")
  eq(offer.state, "answered")
  eq(offer.myCode, "u")
  eq(offer.myNote, "my first")
  offer = offers.answer("k3f9", 1, "b", "")
  eq(offer.myCode, "b")
  local none, why = offers.answer("k3f9", 5, "u", "")
  eq(none, nil)
  eq(why, "There is no such item on offer.")
  none, why = offers.answer("k3f9", 1, "zz", "")
  eq(none, nil)
  eq(why, "Unknown answer.")
  c.t = 61
  none, why = offers.answer("k3f9", 1, "p", "")
  eq(none, nil)
  eq(why, "Time is up for that item.")
  eq(offers.get("k3f9", 1).state, "closed")
  eq(offers.get("k3f9", 1).myCode, "b") -- what was sent before stays
end)

test("offers expire by their deadline and end with the session, and open lists those that still take an answer", function()
  local Council = load()
  local c = clock(0)
  local offers = Council.newOffers({ now = c.now })
  offers.receive("one", "Jorren Ashvale", 1, 1, 30, ITEM)
  offers.receive("two", "Jorren Ashvale", 1, 1, 90, "item:777")
  offers.receive("two", "Jorren Ashvale", 2, 2, 90, "item:888")
  eq(#offers.open(), 3)
  c.t = 31
  eq(#offers.open(), 2)
  local closed = offers.expire()
  eq(#closed, 1)
  eq(closed[1].sid, "one")
  eq(#offers.expire(), 0)
  closed = offers.endSession("two")
  eq(#closed, 2)
  eq(#offers.open(), 0)
  eq(#offers.endSession("two"), 0)
  eq(offers.remaining(offers.get("two", 1)), 0)
  eq(#offers.list(), 3)
end)

test("the limits are exact: item string length, timer bounds, the grace, the deadline", function()
  local Council = load()
  local c = clock(0)
  -- an item string of exactly 120 bytes passes, 121 does not
  local exact = "item:12345" .. string.rep(":1", 55)
  eq(#exact, 120)
  is_true(Council.isItem(exact))
  eq(Council.isItem(exact .. "1"), false)
  -- timer bounds: 5 and 600 are fine, a hair outside is not
  local function startWith(seconds)
    local session = Council.newSession({ now = c.now, id = "a" })
    session.add(ITEM)
    return session.start(seconds)
  end
  eq(startWith(5), true)
  eq(startWith(600), true)
  eq(startWith(4.99), false)
  eq(startWith(600.01), false)
  -- the grace: an answer exactly at the deadline plus the grace is taken, a hair later is not
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start(60)
  c.t = 63
  eq(session.respond(1, "Mirelle Dunmore", "u", ""), true)
  c.t = 63.01
  eq(session.respond(1, "Jorren Ashvale", "u", ""), false)
  c.t = 63
  eq(session.expire(), false) -- exactly at the end of the grace the session is still open
  c.t = 63.01
  eq(session.expire(), true)
end)

test("a raider's offer takes an answer up to its deadline, and not after", function()
  local Council = load()
  local c = clock(0)
  local offers = Council.newOffers({ now = c.now })
  offers.receive("a", "Jorren Ashvale", 1, 1, 60, ITEM)
  c.t = 60
  eq(#offers.open(), 1) -- exactly at the deadline it still counts as open
  eq(#offers.expire(), 0)
  eq(offers.answer("a", 1, "u", "").myCode, "u")
  c.t = 60.01
  eq(#offers.open(), 0)
  local none = offers.answer("a", 1, "p", "")
  eq(none, nil)
  eq(#offers.expire(), 0) -- the failed answer already closed it
  offers.receive("b", "Jorren Ashvale", 1, 1, 10, ITEM)
  c.t = 70.01
  eq(#offers.expire(), 1)
end)

test("answers given at the same moment are ordered by name, and the same claim at different moments by time", function()
  local Council = load()
  local c = clock(0)
  local session = Council.newSession({ now = c.now, id = "a" })
  session.add(ITEM)
  session.start()
  c.t = 5
  session.respond(1, "Pell Marrow", "u", "")
  session.respond(1, "Orla Finch", "u", "")
  session.respond(1, "Selwyn Crake", "u", "")
  c.t = 4.5 -- (a clock does not go back, but a claim made earlier sorts first)
  local rows = session.rows(1)
  deep_eq({ rows[1].who, rows[2].who, rows[3].who }, { "Orla Finch", "Pell Marrow", "Selwyn Crake" })
end)

-- A running session of two items, "Crown" and an item 777.
local function awarding()
  local Council = load()
  local clockObject = clock(0)
  local session = Council.newSession({ now = clockObject.now, id = "a" })
  session.add(ITEM, { name = "Crown", quality = 4 })
  session.add("item:777")
  session.start()
  return session, clockObject
end

test("the loot master awards an item to a raider, and can change it or take it back until the item is given", function()
  local session = awarding()
  eq(session.items()[1].winner, nil)
  eq(session.award(1, "Mirelle Dunmore"), true)
  eq(session.items()[1].winner, "Mirelle Dunmore")
  eq(session.items()[1].given, nil)
  eq(session.items()[2].winner, nil)
  eq(session.award(1, "Tavian Holt"), true) -- another winner replaces the first
  eq(session.items()[1].winner, "Tavian Holt")
  eq(session.award(1, nil), true) -- taken back
  eq(session.items()[1].winner, nil)
  eq(session.items()[1].name, "Crown")
  local ok, why = session.award(9, "Jorren Ashvale")
  eq(ok, false)
  eq(why, "There is no item 9.")
  ok, why = session.award(1, "")
  eq(ok, false)
  eq(why, "No name.")
  ok, why = session.award(1, 42)
  eq(ok, false)
  eq(why, "No name.")
end)

test("nothing is awarded before the start, and an item that was given is final", function()
  local Council = load()
  local clockObject = clock(0)
  local session = Council.newSession({ now = clockObject.now, id = "a" })
  session.add(ITEM)
  local ok, why = session.award(1, "Mirelle Dunmore")
  eq(ok, false)
  eq(why, "Start the session first.")
  session.start()
  eq(session.award(1, "Mirelle Dunmore"), true)
  ok, why = session.give(2)
  eq(ok, false)
  eq(why, "There is no item 2.")
  eq(session.give(1), true)
  eq(session.items()[1].given, true)
  ok, why = session.award(1, "Tavian Holt")
  eq(ok, false)
  eq(why, "Item 1 was given already.")
  ok = session.award(1, nil)
  eq(ok, false)
  eq(session.items()[1].winner, "Mirelle Dunmore")
  -- awards can still be made when the session is over
  local other = Council.newSession({ now = clockObject.now, id = "b" })
  other.add(ITEM)
  other.start()
  other.close()
  eq(other.award(1, "Orla Finch"), true)
end)

test("an item that nobody won cannot be given", function()
  local session = awarding()
  local ok, why = session.give(1)
  eq(ok, false)
  eq(why, "Item 1 is not awarded to anybody.")
  eq(session.items()[1].given, nil)
end)

test("what a raider has won and not been given is listed in order, names matching without regard to case, and the open awards are counted", function()
  local Council = load()
  local clockObject = clock(0)
  local session = Council.newSession({ now = clockObject.now, id = "a" })
  for i = 1, 4 do session.add("item:" .. (100 + i), { name = "Thing " .. i, quality = 4 }) end
  session.start()
  eq(session.pending(), 0)
  session.award(1, "Mirelle Dunmore")
  session.award(2, "Tavian Holt")
  session.award(4, "Mirelle Dunmore")
  eq(session.pending(), 3)
  local won = session.wonBy("mirelle  DUNMORE")
  eq(#won, 2)
  deep_eq({ won[1].n, won[1].item, won[1].name, won[1].quality, won[2].n }, { 1, "item:101", "Thing 1", 4, 4 })
  eq(#session.wonBy("Tavian Holt"), 1)
  eq(#session.wonBy("Orla Finch"), 0)
  eq(#session.wonBy(nil), 0)
  session.give(1)
  eq(session.pending(), 2)
  eq(#session.wonBy("Mirelle Dunmore"), 1) -- the given one is not listed again
  eq(session.wonBy("Mirelle Dunmore")[1].n, 4)
  session.award(2, nil)
  eq(session.pending(), 1)
end)

test("an answer that replaces another says what it was, and the answers are counted over every item", function()
  local session = load().newSession({ now = function() return 0 end, id = "k3f9" })
  session.add("item:101")
  session.add("item:102")
  session.start(60)
  local ok, replaced, previous = session.respond(1, "Mirelle Dunmore", "u", "first")
  deep_eq({ ok, replaced, previous }, { true, false, nil })
  ok, replaced, previous = session.respond(1, "Mirelle Dunmore", "u", "second")
  deep_eq({ ok, replaced, previous }, { true, true, { code = "u", note = "first" } })
  session.respond(2, "Mirelle Dunmore", "p")
  session.respond(2, "Tavian Holt", "b")
  eq(session.answers(), 3)
  eq(session.responders(), 2)
end)

test("the saved items of a session come back checked and copied, or not at all", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "k1", timer = 60 })
  session.add(ITEM, { name = "Thing", quality = 4 })
  session.add("item:222")
  session.start()
  session.respond(1, "Mirelle Dunmore", "u", "my first")
  c.t = c.t + 5
  session.respond(1, "Bram Tollet", "b", "")
  session.award(1, "Mirelle Dunmore")
  session.give(1)
  local items = Council.cleanItems(session.store())
  is_true(items ~= session.store())
  eq(#items, 2)
  eq(items[1].winner, "Mirelle Dunmore")
  eq(items[1].given, true)
  deep_eq(items[1].order, { "mirelle dunmore", "bram tollet" })
  eq(items[1].responses["bram tollet"].at, 5)
  -- a session made on them, resumed while it runs: the same rows, the same counts, the time left
  local again = Council.newSession({ now = c.now, id = "k1", timer = 60, items = items, resume = { state = "running", startedAt = 100 } })
  eq(again.state, "running")
  eq(again.remaining(), 55)
  eq(again.counts(1).total, 2)
  eq(again.rows(1)[1].who, "Bram Tollet")
  eq(again.pending(), 0)
  -- the same answer again keeps its place; a changed one moves to the end of its claim
  is_true(again.respond(1, "Mirelle Dunmore", "u", "my first"))
  eq(again.item(1).responses["mirelle dunmore"].at, 0)
  -- anything that does not read gives nothing
  for _, broken in ipairs({
    "x", {}, { { item = "nope" } }, { { item = ITEM, responses = {}, order = {}, quality = 9 } },
    { { item = ITEM, responses = {}, order = {}, given = true } },
    { { item = ITEM, responses = { a = { who = "Ann Vale", code = "u", note = "", at = 1 } }, order = { "a" } } },
    { { item = ITEM, responses = { ["ann vale"] = { who = "Ann Vale", code = "z", note = "", at = 1 } }, order = { "ann vale" } } },
    { { item = ITEM, responses = "broken", order = {} } },
  }) do
    eq(Council.cleanItems(broken), nil)
  end
end)

test("a correction from the loot history changes even a given item: a new winner keeps it given, none takes it back and ungives it", function()
  local session = awarding()
  session.award(1, "Mirelle Dunmore")
  session.give(1)
  eq(select(2, session.award(1, "Tavian Holt")), "Item 1 was given already.") -- (the session's own Award still cannot)
  eq(session.correct(1, "Tavian Holt"), true)
  deep_eq({ session.items()[1].winner, session.items()[1].given }, { "Tavian Holt", true })
  eq(session.correct(1, nil), true)
  deep_eq({ session.items()[1].winner, session.items()[1].given }, { nil, nil })
  eq(session.award(1, "Mirelle Dunmore"), true) -- awarded again as one never given
  eq(select(2, session.correct(9, "Tavian Holt")), "There is no item 9.")
  eq(select(2, session.correct(1, "")), "No name.")
  local Council = load()
  local building = Council.newSession({ now = clock(0).now, id = "b" })
  building.add(ITEM)
  eq(select(2, building.correct(1, "Tavian Holt")), "Start the session first.")
end)

test("a name typed for a session: a typed | back from the edit box's ||, a middle dot made a hyphen, trimmed, cut in characters", function()
  local Council = load()
  eq(Council.cleanLabel("  MC || Ony split  ", 60), "MC | Ony split")
  eq(Council.cleanLabel("Molten Core \194\183 alts", 60), "Molten Core - alts")
  eq(Council.cleanLabel(string.rep("x", 59) .. " yz", 60), string.rep("x", 59))
  eq(Council.cleanLabel(" ", 60), nil)
  eq(Council.cleanLabel(nil, 60), nil)
end)

-- Decided by Roll (the loot owner's decisions of 2026-11-17) -------------------------------------------------------------------

-- random(low, high) giving `picks` in turn, then 1.
local function picker(picks)
  local at = 0
  return function(low, high)
    at = at + 1
    return math.max(low, math.min(high, picks[at] or 1))
  end
end

test("rolls are 1 to 100 and no two alike while there are no more raiders than numbers", function()
  local Council = load()
  eq(Council.MAX_ROLL, 100)
  local keys = {}
  for i = 1, 100 do keys[i] = "raider " .. i end
  local rolls = Council.drawRolls(keys, math.random)
  local seen = {}
  for _, key in ipairs(keys) do
    local roll = rolls[key]
    is_true(roll >= 1 and roll <= 100 and roll % 1 == 0)
    eq(seen[roll], nil)
    seen[roll] = true
  end
  -- the 101st draws from a fresh 1 to 100
  keys[101] = "raider 101"
  rolls = Council.drawRolls(keys, picker({}))
  eq(rolls["raider 101"], 1)
  deep_eq(Council.drawRolls({}, math.random), {})
end)

test("an item is rolled once, after the answers closed, for every answer but Pass; the rows sort best answer, then the highest roll", function()
  local Council = load()
  local c = clock()
  local session = Council.newSession({ now = c.now, id = "k1", timer = 60 })
  session.add(ITEM)
  session.add("item:222")
  session.start()
  session.respond(1, "Mirelle Dunmore", "u", "")
  session.respond(1, "Bram Tollet", "u", "")
  session.respond(1, "Tavian Holt", "b", "")
  session.respond(1, "Ness Coyle", "p", "")
  eq(session.roll(1, picker({ 10, 90, 50 })), nil) -- still open
  eq(session.rolled(1), false)
  session.close()
  deep_eq(session.roll(1, picker({ 10, 90, 50 })), { ["mirelle dunmore"] = 10, ["bram tollet"] = 90, ["tavian holt"] = 50 })
  eq(session.rolled(1), true)
  eq(session.roll(1, picker({ 1, 2, 3 })), nil) -- once
  local order = {}
  for i, row in ipairs(session.rows(1)) do order[i] = row.who .. " " .. tostring(row.roll) end
  deep_eq(order, { "Tavian Holt 50", "Bram Tollet 90", "Mirelle Dunmore 10", "Ness Coyle nil" })
  deep_eq(session.roll(2, math.random), {}) -- nobody asked: rolled, with no rolls
  eq(session.roll(3, math.random), nil)
  -- the rolls are kept with the saved items, and a bad one makes the items unreadable
  local items = Council.cleanItems(session.store())
  eq(items[1].rolled, true)
  eq(items[1].responses["bram tollet"].roll, 90)
  eq(items[1].responses["ness coyle"].roll, nil)
  for _, broken in ipairs({
    { { item = ITEM, responses = {}, order = {}, rolled = "yes" } },
    { { item = ITEM, responses = { ["ann vale"] = { who = "Ann Vale", code = "u", note = "", at = 1, roll = 101 } }, order = { "ann vale" } } },
    { { item = ITEM, responses = { ["ann vale"] = { who = "Ann Vale", code = "u", note = "", at = 1, roll = 2.5 } }, order = { "ann vale" } } },
  }) do
    eq(Council.cleanItems(broken), nil)
  end
end)

---------------------------------------------------------------------------------------------------------------
-- The loot master's own answers (since 0.0.59)
---------------------------------------------------------------------------------------------------------------

local function names(set)
  local list = {}
  for i, choice in ipairs(set) do list[i] = choice.code .. "=" .. choice.label end
  return table.concat(list, ",")
end

test("a set of answers: renamed, moved, added and removed, Pass always there and last, and a set is never changed in place", function()
  local Council = load()
  local set = Council.DEFAULT_SET
  eq(names(set), "b=Best in slot,u=Upgrade,o=Off-spec,p=Pass")
  is_true(Council.isDefaultSet(set))
  local renamed = Council.editSet(set, "rename", "u", "  Minor   upgrade ")
  eq(names(renamed), "b=Best in slot,u=Minor upgrade,o=Off-spec,p=Pass")
  eq(names(set), "b=Best in slot,u=Upgrade,o=Off-spec,p=Pass")
  eq(Council.isDefaultSet(renamed), false)
  local added = Council.editSet(renamed, "add", nil, "Greed")
  eq(names(added), "b=Best in slot,u=Minor upgrade,o=Off-spec,c=Greed,p=Pass") -- (the first free letter)
  local moved = Council.editSet(added, "move", "c", -1)
  eq(names(moved), "b=Best in slot,u=Minor upgrade,c=Greed,o=Off-spec,p=Pass")
  eq(Council.editSet(moved, "move", "b", -1), moved) -- (the first one stays first)
  eq(Council.editSet(moved, "move", "o", 1), moved) -- (Pass stays last)
  eq(names(Council.editSet(moved, "remove", "o")), "b=Best in slot,u=Minor upgrade,c=Greed,p=Pass")
  eq(names(Council.editSet(Council.editSet(set, "remove", "b"), "add", nil, "Need")), "u=Upgrade,o=Off-spec,b=Need,p=Pass")
  -- back and forth as text
  eq(names(Council.unpackSet(Council.packSet(moved))), names(moved))
end)

test("a set refuses what would not work: no name, the same name twice, Pass, too many, none at all", function()
  local Council = load()
  local set = Council.DEFAULT_SET
  local function refused(result, why, expected)
    eq(result, nil)
    eq(why, expected)
  end
  local result, why = Council.editSet(set, "rename", "u", " ~|: ")
  refused(result, why, "An answer needs a name.")
  result, why = Council.editSet(set, "rename", "u", "offspec")
  refused(result, why, "There is an answer Off-spec already.")
  result, why = Council.editSet(set, "add", nil, "pass")
  refused(result, why, "There is an answer pass already.")
  result, why = Council.editSet(set, "remove", "p")
  refused(result, why, "There is no such answer.")
  local one = Council.editSet(Council.editSet(set, "remove", "b"), "remove", "u")
  result, why = Council.editSet(one, "remove", "o")
  refused(result, why, "One answer besides Pass has to stay.")
  local full = set
  for _, name in ipairs({ "Greed", "Minor", "Transmog" }) do full = Council.editSet(full, "add", nil, name) end
  eq(#full, 7)
  result, why = Council.editSet(full, "add", nil, "Alt")
  refused(result, why, "At most 6 answers besides Pass.")
  -- a name is cut to fit, never inside a character, and what the messages use to separate goes
  eq(Council.cleanChoice("A name that is far too long for a button"), "A name that is f")
  eq(Council.cleanChoice("Need=1, or~so|"), "Need 1 or so")
  local accents = Council.cleanChoice(string.rep("\195\169", 16))
  eq(accents, string.rep("\195\169", 14))
  for _, text in ipairs({ "", "b", "b=", "p=Pass", "b=Need,b=Greed", "B=Need", "b=Need ,c=Greed" }) do eq(Council.unpackSet(text), nil) end
  eq(Council.unpackSet(nil), nil)
end)

test("the words to type follow the answers: the usual ones while they keep their names, else the first word, or the whole name", function()
  local Council = load()
  eq(Council.wordsText(Council.DEFAULT_SET), "bis, up, os or pass")
  local set = Council.newSet({ { code = "b", label = "Best in slot" }, { code = "u", label = "Minor upgrade" }, { code = "c", label = "Minor side" },
    { code = "o", label = "Greed" } })
  eq(Council.wordsText(set), "bis, minorupgrade, minorside, greed or pass")
  eq(Council.codeOf("bis", set), "b")
  eq(Council.codeOf("best", set), "b")
  eq(Council.codeOf("MinorUpgrade", set), "u")
  eq(Council.codeOf("minoru", set), "u")
  eq(Council.codeOf("minor", set), nil) -- (two begin with it)
  eq(Council.codeOf("greed", set), "o")
  eq(Council.codeOf("gr", set), "o")
  eq(Council.codeOf("os", set), nil) -- (its answer has another name now)
  eq(Council.codeOf("up", set), nil)
  eq(Council.codeOf("pass", set), "p")
  eq(Council.codeOf("-", set), nil)
  -- an answer called Up beside the usual Upgrade: each keeps a word of its own
  set = Council.editSet(Council.DEFAULT_SET, "add", nil, "Up")
  eq(Council.wordsText(set), "bis, upgrade, os, up or pass")
  eq(Council.codeOf("up", set), "c")
  eq(Council.codeOf("upgrade", set), "u")
end)

test("a session takes its own answers only, ranks and counts them in their order, and an older addon's answer is fitted to them", function()
  local Council = load()
  clock = 0
  local set = Council.newSet({ { code = "c", label = "Need" }, { code = "u", label = "Minor upgrade" }, { code = "d", label = "Greed" } })
  local session = Council.newSession({ now = function() return clock end, id = "k", choices = set })
  session.add(ITEM)
  session.start()
  eq(session.respond(1, "Ann Vale", "o"), false)
  eq(session.respond(1, "Ann Vale", "d"), true)
  eq(session.respond(1, "Bo Reed", "c"), true)
  eq(session.respond(1, "Cy Moor", "p"), true)
  local rows = session.rows(1)
  eq(rows[1].who .. " " .. rows[1].label, "Bo Reed Need")
  eq(rows[2].who .. " " .. rows[2].label, "Ann Vale Greed")
  deep_eq(session.counts(1), { c = 1, u = 0, d = 1, p = 1, total = 3 })
  eq(Council.fit(set, "b"), "c")
  eq(Council.fit(set, "u"), "u")
  eq(Council.fit(set, "o"), "d")
  eq(Council.fit(set, "p"), "p")
  eq(Council.fit(set, "x"), nil)
  eq(Council.fit(Council.newSet({ { code = "c", label = "Want" } }), "u"), "c")
  -- the saved items read back with the same answers, and not with others
  is_true(Council.cleanItems(session.store(), set) ~= nil)
  eq(Council.cleanItems(session.store()), nil)
end)
