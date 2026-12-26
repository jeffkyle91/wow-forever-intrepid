-- Intrepid Manager: the sync test (build 0.0.49, ADDON-004 as proposed). The loot owner, two or three officers (the guild rank
-- Officer Alt and higher) and one loot master below that rank prove the priority sync and the receipts sync in the game before any
-- real raid data exists: /im sync test makes three test awards, /im sync test prio a test copy of the priorities, and both travel
-- by the real code of the syncs (net/AwardSync, net/PrioSync and core/Collected: a second instance of each, with a test
-- configuration) under the real rules. /im sync test clear takes them back. Typed commands only; nothing shows a button for it.
--
-- Kept apart from everything real:
--   * one saved-variables key, IntrepidManagerDB.synctest (below): never the awards log, the receipts, db.masters, the awards seen,
--     the practice log or the night;
--   * prefixes of its own, SyncTest.AWARDS_PREFIX and SyncTest.PRIO_PREFIX, which no build before 0.0.49 has registered: an older
--     addon never receives any of it;
--   * every test award has test = true (exchange spec section 6.1, draft 10) and is in a TEST session ("t-" ids, label TEST): the
--     real reader and the real store refuse it, no export holds it, and the loot history lists it only in a TEST night of its own;
--   * the test copy is a night string the addon made (its `by` ends in " test", Night.isTest): the import refuses it, it never
--     replaces the night, and a real copy that comes in drops it (this addon's own: cleared, as below);
--   * the real syncs go first: the test ones send nothing while those send or take in (context.yield).
-- Everything test is dropped SyncTest.LIFE (24 hours) after it was made, at login and every SyncTest.TIDY seconds, on every addon
-- that holds it; a test award's tombstone a day later.
--
-- Who keeps what is the real sync's: an addon of Officer Alt or higher keeps everyone's test awards and passes them on; below that
-- rank it sends only its own and keeps nobody's; a name off the guild roster is ignored. The test copy goes where a real copy goes
-- (core/PriorityView.AUDIENCE): only an officer's copy travels.
--
-- Clear: this addon's test awards are taken back (a tombstone each, which goes round as a deletion does), and its own test copy is
-- replaced by a tombstone copy (the same id, a later time, no priorities), which an addon takes only over that copy; whatever else
-- test it holds is dropped, and nothing made before the clear is taken again here.
--
-- db.synctest = { schema = 1,
--   own = { <the test awards made here, oldest first> }, tombs = { [id] = { session, at, gone, master } } (own ones taken back),
--   collected = <a core/Collected store: other addons' test awards (an officer's)>, since = <a clear: none made before is taken>,
--   copy = { id, at, text, from, mine, cleared, night } (the test copy held; `night` as the Priorities tab reads it; `cleared`: the
--     maker's tombstone copy), copySince = <a clear or a real copy: no test copy made before is taken>,
--   refused = { ["<id>@<at>"] = at } (tombstone copies of a copy this addon does not hold), last = <the last test session's time> }
--
--   local test = ns.Net.SyncTest.new({
--     db = IntrepidManagerDB, version = "0.0.49", out = print,
--     officer = function(name) return true, false or nil end, sessionOpen = function() return false end,
--     yield = function() return realAwardSync.active() or realPrioSync.active() end,
--     changed = function() end,                        -- something test changed: the history and the Priorities tab repaint
--   })
--   test.listen()                      -- once, at load
--   test.awards(), test.prio(), test.clear()   -- /im sync test, /im sync test prio, /im sync test clear: the chat lines
--   test.status(nowServer, realHeld)   -- the lines /im sync adds (none when nothing test is held)
--   test.list()                        -- the test awards held, for the loot history
--   test.copy()                        -- the test copy held, { night, at, from, mine }, or nil
--   test.realImported()                -- a real copy came in: the test copy goes (this addon's own: cleared everywhere)

local _, ns = ...

local SyncTest = {}
ns.Net = ns.Net or {}
ns.Net.SyncTest = SyncTest

SyncTest.AWARDS_PREFIX = "IMAwardsT1"
SyncTest.PRIO_PREFIX = "IMPrioT1"
SyncTest.SCHEMA = 1
SyncTest.LIFE = 86400 -- seconds a test award or test copy lives, from when it was made
SyncTest.TOMB_LIFE = 2 * 86400 -- a test award's tombstone: a day longer
SyncTest.PER_RUN = 3 -- test awards one /im sync test makes
SyncTest.MAX = 30 -- test awards held from all senders together, this addon's own among them: the oldest sessions go first
SyncTest.TIDY = 300 -- seconds between two looks at what expired
SyncTest.LABEL = "TEST" -- the label of a test award: the loot history's TEST night
-- The items of the test awards: real ones every client has, so links and tooltips work (the worn sword, the hearthstone and a famous
-- sword: the first, second and last of the ids ui/Facts and ui/IconWindow look at in the game). Their names come from the game.
SyncTest.ITEMS = { 25, 6948, 19019 }

local function cut(text, limit) return ns.Council.cutText(tostring(text or ""), limit) end

-- "23 h", "40 min": what is left of `seconds`.
local function left(seconds)
  if seconds >= 3600 then return string.format("%.0f h", math.ceil(seconds / 3600)) end
  return string.format("%.0f min", math.max(1, math.ceil(seconds / 60)))
end
SyncTest.left = left

-- The Priorities tab's headline over a test copy, as short as the usual one ("Copied 2 hours ago: 87 priorities."): "TEST copy, 23 h
-- left: 14 priorities." (copy: test.copy()'s answer; count: its priorities). /im sync says whose it is.
function SyncTest.headline(copy, now, count)
  return "TEST copy, " .. left(math.max(0, copy.at + SyncTest.LIFE - now)) .. " left: "
    .. string.format("%.0f", count or 0) .. ((count or 0) == 1 and " priority." or " priorities.")
end

function SyncTest.new(context)
  local db = context.db
  local Ids, Night, Collected = ns.Ids, ns.Night, ns.Collected
  local serverTime = context.server or function() return GetServerTime() end
  local function server() return math.floor(serverTime()) end
  local after = context.after or function(seconds, fn) C_Timer.After(seconds, fn) end
  local random = context.random or math.random
  local out = context.out or print
  local dateOf = context.dateOf or function(at) return date("%Y-%m-%d", at) end
  local self = {}
  local awardSync, prioSync, store -- (below)

  local function me()
    if context.me then return context.me() end
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and name or nil
  end

  local function pick(n) return math.floor(random() * n) % n + 1 end

  local function changed()
    if context.changed then pcall(context.changed) end
  end

  -- The name of an item as the game has it, or "Item 6948" (asking also has the game load it, for the next time).
  local function itemName(itemId)
    if context.itemName then return context.itemName(itemId) or ("Item " .. itemId) end
    local holder = C_Item
    local ok, name = pcall(function() return holder.GetItemInfo(itemId) end)
    if ok and type(name) == "string" and name ~= "" then return cut(name, 120) end
    return "Item " .. itemId
  end

  -- db.synctest, made when `make` (an addon that never ran a test keeps none), else a stand-in when it has none.
  local function data(make)
    local kept = db.synctest
    if type(kept) ~= "table" or kept.schema ~= SyncTest.SCHEMA then
      kept = { schema = SyncTest.SCHEMA }
      if make then db.synctest = kept end
    end
    if type(kept.own) ~= "table" then kept.own = {} end
    if type(kept.tombs) ~= "table" then kept.tombs = {} end
    if type(kept.refused) ~= "table" then kept.refused = {} end
    return kept
  end

  local function fresh(at) return type(at) == "number" and at >= server() - SyncTest.LIFE end

  -- The test copy held, while it lives (a tombstone copy too), or nil.
  local function heldCopy()
    local copy = data().copy
    if type(copy) ~= "table" or type(copy.id) ~= "string" or not fresh(copy.at) or type(copy.text) ~= "string" then return nil end
    return copy
  end

  -- The other addons' test awards are a store of core/Collected's kind, in db.synctest.collected (the holder below is db.synctest,
  -- made when the store first writes).
  local holder = setmetatable({}, {
    __index = function(_, key)
      local kept = db.synctest
      if key == "collected" and type(kept) == "table" then return kept.collected end
      return nil
    end,
    __newindex = function(_, key, value)
      if key == "collected" then data(true).collected = value end
    end,
  })
  store = Collected.new(holder, {
    window = SyncTest.LIFE, goneKeep = SyncTest.TOMB_LIFE, max = SyncTest.MAX, test = true,
    floor = function()
      local kept = db.synctest
      return type(kept) == "table" and type(kept.since) == "number" and kept.since or nil
    end,
  })

  -- This addon's own test awards that live, and the tombstones of those taken back.
  local function ownList()
    local list = {}
    for _, award in ipairs(data().own) do
      if type(award) == "table" and fresh(award.at) then list[#list + 1] = award end
    end
    return list
  end
  local function tombList()
    local list, cutoff = {}, server() - SyncTest.TOMB_LIFE
    for id, tomb in pairs(data().tombs) do
      if type(tomb) == "table" and type(tomb.at) == "number" and tomb.at >= cutoff then
        list[#list + 1] = { id = id, session = tomb.session, at = tomb.at, gone = tomb.gone, master = tomb.master }
      end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
  end

  local function yielding() return context.yield ~= nil and context.yield() == true end

  -- At most SyncTest.MAX test awards held, this addon's own and the other addons' together: past it the sessions with the oldest
  -- newest award go first, whosever they are. One of this addon's own is taken back (a tombstone each, so it goes from the officers'
  -- addons too); the other addons' leave the store.
  local function bound(kept, now)
    local sessions, order, total = {}, {}, 0
    local function note(award, own)
      local key = (own and "own:" or "other:") .. tostring(award.session or Collected.NO_SESSION)
      local session = sessions[key]
      if not session then
        session = { key = key, id = award.session, own = own, newest = award.at, n = 0 }
        sessions[key], order[#order + 1] = session, session
      end
      if award.at > session.newest then session.newest = award.at end
      session.n = session.n + 1
      total = total + 1
    end
    for _, award in ipairs(kept.own) do
      if type(award) == "table" and fresh(award.at) then note(award, true) end
    end
    local held = store.list()
    for _, award in ipairs(held) do note(award, false) end
    if total <= SyncTest.MAX then return end
    table.sort(order, function(a, b)
      if a.newest ~= b.newest then return a.newest < b.newest end
      return a.key < b.key
    end)
    local back, others = {}, 0
    for _, session in ipairs(order) do
      if total <= SyncTest.MAX then break end
      if session.own then back[session.id] = true else others = others + session.n end
      total = total - session.n
    end
    if next(back) then
      local keep = {}
      for _, award in ipairs(kept.own) do
        if type(award) == "table" and back[award.session] then
          kept.tombs[award.id] = { session = award.session, at = award.at, gone = math.max(now, award.rev + 1), master = award.master }
        else
          keep[#keep + 1] = award
        end
      end
      kept.own = keep
    end
    if others > 0 then store.prune(now, #held - others) end
  end

  -- Other addons' test awards came in: the bound, then the history and the Priorities tab repaint.
  local function came()
    if type(db.synctest) == "table" then bound(data(), server()) end
    changed()
  end

  -- What expired goes: test awards and the test copy SyncTest.LIFE after they were made, tombstones SyncTest.TOMB_LIFE after.
  local function tidy()
    local kept = db.synctest
    if type(kept) ~= "table" then return end
    kept = data()
    local now, gone = server(), 0
    local own = {}
    for _, award in ipairs(kept.own) do
      if type(award) == "table" and fresh(award.at) then own[#own + 1] = award else gone = gone + 1 end
    end
    kept.own = own
    for id, tomb in pairs(kept.tombs) do
      if type(tomb) ~= "table" or type(tomb.at) ~= "number" or tomb.at < now - SyncTest.TOMB_LIFE then kept.tombs[id] = nil end
    end
    if kept.copy ~= nil and not heldCopy() then
      kept.copy = nil
      gone = gone + 1
    end
    for key, at in pairs(kept.refused) do
      if type(at) ~= "number" or at < now - SyncTest.LIFE then kept.refused[key] = nil end
    end
    gone = gone + store.prune(now)
    if gone > 0 then changed() end
  end
  self.tidy = tidy

  -- "IntrepidManager/0.0.49 test": the `by` of a test copy (Night.isTest).
  local function by() return "IntrepidManager/" .. string.sub(tostring(context.version or "unknown"), 1, 30) .. Night.TEST_BY end

  ---------------------------------------------------------------------------------------------------------------
  -- The syncs: the real code, a test configuration
  ---------------------------------------------------------------------------------------------------------------

  awardSync = ns.Net.AwardSync.new({
    prefix = SyncTest.AWARDS_PREFIX, label = "Test", window = SyncTest.LIFE, test = true,
    store = store, own = ownList, tombs = tombList, yield = yielding,
    officer = context.officer, sessionOpen = context.sessionOpen, version = context.version, out = out, changed = came,
    now = context.now, server = context.server, after = context.after, random = context.random, me = context.me,
    send = context.send, encounter = context.encounter, inGuild = context.inGuild,
  })

  -- A test copy that came in is read as a paste is, and taken only when it is a test copy that lives; a tombstone copy (no
  -- priorities) only over the copy it clears. One refused is not asked for again.
  local function readCopy(text)
    local result = Night.read(text)
    if type(result) ~= "table" or not result.ok then return result end
    local model = result.model
    if not Night.isTest(model) or not fresh(model.at) then return { ok = false, code = "E_TEST" } end
    if type(model.priorities) == "table" and #model.priorities == 0 then
      local held = heldCopy()
      if not (held and held.id == model.id and held.at <= model.at) then
        data(true).refused[model.id .. "@" .. string.format("%.0f", model.at)] = model.at
        return { ok = false, code = "E_TEST" }
      end
    end
    return result
  end

  local function acceptCopy(id, at)
    if type(at) ~= "number" or not fresh(at) then return false end
    local kept = db.synctest
    if type(kept) == "table" then
      if type(kept.copySince) == "number" and at <= kept.copySince then return false end
      if type(kept.refused) == "table" and kept.refused[tostring(id) .. "@" .. string.format("%.0f", at)] then return false end
    end
    return true
  end

  -- While this player's own loot session is open the copy waits, as a real copy's import does (game/Exchange), and the priority
  -- sync tries it again every PrioSync.RETRY seconds.
  local function takeCopy(text, result, from)
    if context.sessionOpen and context.sessionOpen() == true then
      return { ok = false, message = "Finish or cancel the open session first." }
    end
    local model = result.model
    local cleared = #model.priorities == 0
    data(true).copy = {
      id = model.id, at = model.at, text = text, from = from, cleared = cleared or nil,
      night = not cleared and Night.merge(nil, result, server()) or nil,
    }
    changed()
    return { ok = true, cleared = cleared }
  end

  local function copyCame(from, result)
    if result.cleared then
      out("Test: the test copy of the priorities was cleared, from " .. tostring(from) .. "'s addon.")
    else
      out("Test: a test copy of the priorities from " .. tostring(from) .. "'s addon.")
    end
  end

  prioSync = ns.Net.PrioSync.new({
    prefix = SyncTest.PRIO_PREFIX, yield = yielding,
    held = function()
      local copy = heldCopy()
      return copy and { id = copy.id, at = copy.at, text = copy.text } or nil
    end,
    read = readCopy, accept = acceptCopy, import = takeCopy, updated = copyCame,
    officer = context.officer, out = out,
    now = context.now, after = context.after, random = context.random, me = context.me, send = context.send,
    encounter = context.encounter, inGuild = context.inGuild, serverTime = server,
  })

  ---------------------------------------------------------------------------------------------------------------
  -- The commands
  ---------------------------------------------------------------------------------------------------------------

  local function amOfficer()
    if not context.officer then return false end
    local ok, rank = pcall(context.officer, me())
    return ok and rank == true
  end

  -- /im sync test: three test awards to this player, in a new TEST session, which the receipts sync passes on.
  function self.awards()
    local name = me()
    if type(name) ~= "string" or name == "" then return { "Test: the game gave no name for you yet; try again in a moment." } end
    tidy()
    local kept = data(true)
    local at = server()
    if type(kept.last) == "number" and at <= kept.last then at = kept.last + 1 end -- (two runs in one second: two sessions)
    kept.last = at
    local session = "t-" .. Ids.base36(at) .. "-" .. Ids.randomPart(pick)
    for n = 1, SyncTest.PER_RUN do
      local itemId = SyncTest.ITEMS[n]
      kept.own[#kept.own + 1] = {
        id = session .. "-" .. n, rev = at, session = session, at = at, date = dateOf(at), itemId = itemId, item = itemName(itemId),
        to = cut(name, 121), decision = "other", label = SyncTest.LABEL, master = cut(name, 60), delivery = { state = "assigned" },
        test = true, n = n,
      }
    end
    bound(kept, at)
    changed()
    awardSync.changed()
    return { "Test: " .. SyncTest.PER_RUN .. " test awards to you in a TEST session; the officers' addons hear of them in about 20 seconds." }
  end

  -- /im sync test prio: a test copy of the priorities from the sample night (ui/Sample's), which the priority sync passes on.
  function self.prio()
    tidy()
    local kept = data(true)
    local at = server()
    local held = heldCopy()
    if held and at <= held.at then at = held.at + 1 end
    local sample = (context.night or ns.UI.Sample.prioritiesNight)()
    local model = {
      schema = 1, id = "n-" .. Ids.base36(at) .. "-" .. Ids.randomPart(pick), at = at, by = by(), phase = sample.phase or 1,
      roster = sample.roster, bosses = sample.bosses, zones = sample.zones, priorities = sample.priorities,
    }
    local text = Night.encode(model)
    local result = Night.read(text)
    if not result.ok then return { "Test: the test copy does not read (" .. tostring(result.message or result.code) .. ")." } end
    kept.copy = { id = model.id, at = at, text = text, mine = true, night = Night.merge(nil, result, at) }
    changed()
    prioSync.imported()
    local line = "Test: a test copy of the priorities (" .. #result.priorities .. " priorities)"
    if not amOfficer() then return { line .. " stays in your addon: only an officer's copy goes to the guild." } end
    local View = ns.PriorityView
    local everyone = View == nil or View.access(false).see
    return { line .. (everyone and "; the guild's addons" or "; the officers' addons") .. " take it in a few seconds." }
  end

  local function count(n, one, many) return string.format("%.0f", n) .. " " .. (n == 1 and one or many) end

  -- This addon's own test copy, cleared: the tombstone copy (the same id, later, no priorities), which an addon that holds the copy
  -- takes over that copy; the priority sync passes it on.
  local function clearCopy(kept, copy, now)
    local at = math.max(now, copy.at + 1)
    local text = Night.encode({ schema = 1, id = copy.id, at = at, by = by(), phase = 1, roster = {}, priorities = {} })
    kept.copy = { id = copy.id, at = at, text = text, mine = true, cleared = true }
    prioSync.imported()
  end

  local function joined(parts)
    if #parts == 1 then return parts[1] end
    return table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]
  end

  -- /im sync test clear: this addon's test awards taken back and its test copy cleared everywhere; whatever else test it holds
  -- dropped here.
  function self.clear()
    tidy()
    local now = server()
    local own, others, copy = ownList(), store.list(), heldCopy()
    if copy and copy.cleared then copy = nil end -- (a tombstone copy going round is not something to clear)
    if #own == 0 and #others == 0 and not copy then return { "Test: nothing to clear." } end
    local kept = data(true)
    local parts, travels = {}, false
    if #own > 0 then
      for _, award in ipairs(own) do
        kept.tombs[award.id] = { session = award.session, at = award.at, gone = math.max(now, award.rev + 1), master = award.master }
      end
      kept.own = {}
      parts[#parts + 1] = "your " .. count(#own, "test award", "test awards")
      travels = true
    end
    if #others > 0 then parts[#parts + 1] = count(#others, "test award", "test awards") .. " from other addons" end
    store.clear()
    kept.since = now
    if copy and copy.mine then
      clearCopy(kept, copy, now)
      parts[#parts + 1] = "your test copy"
      travels = true
    elseif copy then
      kept.copy = nil
      parts[#parts + 1] = "the test copy from " .. tostring(copy.from)
    end
    kept.copySince = now
    if #own > 0 then awardSync.changed() end
    changed()
    return { "Test: cleared " .. joined(parts) .. (travels and "; the other addons drop yours within a few minutes." or ".") }
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What the rest of the addon reads
  ---------------------------------------------------------------------------------------------------------------

  -- The test awards held (this addon's own, then the other addons'), while they live: the loot history's TEST nights.
  function self.list()
    local list = ownList()
    for _, award in ipairs(store.list()) do
      if fresh(award.at) then list[#list + 1] = award end
    end
    return list
  end

  -- The test copy held (not a tombstone copy), while it lives: { night, at, from, mine }, or nil.
  function self.copy()
    local copy = heldCopy()
    if not copy or copy.cleared or type(copy.night) ~= "table" then return nil end
    return { night = copy.night, at = copy.at, from = copy.from, mine = copy.mine == true }
  end

  -- A real copy came in (an import, or the priority sync): it drops the test copy held, and no test copy made before is taken. This
  -- addon's own test copy is cleared, as /im sync test clear clears it, so it goes from the addons that hold it too (one that held a
  -- real copy already takes no real copy now); its tombstone copy, made or still going round, stays until it expires.
  function self.realImported()
    local kept = db.synctest
    if type(kept) ~= "table" or kept.copy == nil then return end
    local now, copy = server(), heldCopy()
    if copy and copy.mine then
      if not copy.cleared then clearCopy(kept, copy, now) end
    else
      kept.copy = nil
    end
    kept.copySince = now
    changed()
  end

  -- The lines /im sync adds, none when nothing test is held: "Test: 3 test awards from Bram Tollet, a test copy from Ness Coyle
  -- (the first expires in 23 h)." realHeld: a real copy is held (the Priorities tab shows it, not the test copy).
  function self.status(nowServer, realHeld)
    nowServer = nowServer or server()
    local parts, first = {}, nil
    local function soonest(at)
      if type(at) == "number" and (first == nil or at < first) then first = at end
    end
    local own = ownList()
    if #own > 0 then
      parts[#parts + 1] = "your " .. count(#own, "test award", "test awards")
      soonest(own[1].at)
    end
    local byMaster, order = {}, {}
    for _, award in ipairs(store.list()) do
      if fresh(award.at) then
        local key = Collected.nameKey(award.master) or "?"
        if not byMaster[key] then
          byMaster[key] = { name = award.master, n = 0 }
          order[#order + 1] = key
        end
        byMaster[key].n = byMaster[key].n + 1
        soonest(award.at)
      end
    end
    for _, key in ipairs(order) do
      parts[#parts + 1] = count(byMaster[key].n, "test award", "test awards") .. " from " .. tostring(byMaster[key].name)
    end
    local copy = self.copy()
    if copy then
      parts[#parts + 1] = copy.mine and "your test copy" or ("a test copy from " .. tostring(copy.from))
      soonest(copy.at)
    end
    local lines = {}
    if #parts > 0 then
      local when = left(math.max(0, first + SyncTest.LIFE - nowServer))
      local line = "Test: " .. table.concat(parts, ", ") .. " (" .. (#parts == 1 and "expires" or "the first expires") .. " in " .. when .. ")"
      if copy and realHeld then line = line .. "; the Priorities tab shows your real copy" end
      lines[1] = line .. "."
    end
    local refused = awardSync.stats().refused
    if refused > 0 then
      lines[#lines + 1] = "Test: " .. count(refused, "test award", "test awards") .. " refused since login (not that addon's to pass on)."
    end
    return lines
  end

  -- The real syncs' twins, for the tests and /im sync.
  self.awardSync, self.prioSync, self.store = awardSync, prioSync, store

  local listening = false
  function self.listen()
    if listening then return end
    listening = true
    pcall(tidy)
    awardSync.listen()
    prioSync.listen()
    local function again()
      pcall(tidy)
      after(SyncTest.TIDY, again)
    end
    after(SyncTest.TIDY, again)
    for _, itemId in ipairs(SyncTest.ITEMS) do pcall(itemName, itemId) end -- (the game loads them for the first test)
  end

  return self
end
