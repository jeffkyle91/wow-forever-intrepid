-- Intrepid Manager: the awards this client saw (the loot owner's decision of 2026-11-16: every raider has a loot history of what they
-- witnessed). Pure Lua 5.1 with no client calls. game/CouncilSession tells it each award a loot master announced in a session this
-- client was offered items in (an award message from that session's loot master, never one of this client's own sessions, whose
-- awards are in game/Exchange's awards log); the loot history (core/History) shows both logs.
--
-- What is kept is what the client heard: the item as its offer named it, the winner, when it heard it, and where it was (the dungeon or
-- raid this client stood in). An award heard again (a whisper to a raider who came back, the offers sent again after the loot master's
-- /reload) changes nothing; the same item awarded to someone else takes the first award back and keeps a new one, as the awards log
-- does; an award taken back is marked so. Nothing of it is exported: the Raid Desk gets the loot master's awards log, never these.
--
--   local seen = ns.Seen.new(db, { now = GetServerTime, dateOf = function(at) return date("%Y-%m-%d", at) end, place = fn })
--   seen.heard(sid, n, winner, { item, name, master, roll, trial })  -- winner "" or nil: the award was taken back. True when the log
--                                                              changed. roll: the winner's roll (Decided by Roll), or nil
--   seen.log()                                          -- oldest first, in the shape core/History reads (with seen = true)
--   seen.delete(ids), seen.rename(ids, label)            -- the loot master's Delete this session and Rename (a loot master's own
--                                                           history holds what they saw in other sessions too)
--
-- The log is db.seen = { schema = 1, log = { ... } }, at most Seen.MAX_LOG awards (the oldest drop off). An award:
--   { id = "seen-1796867000-ab121-2", at, date, item, itemId, to, pseudo ("disenchant" or "guild-bank"), place, status ("removed"
--     when taken back), seen = true, master (the loot master who announced it), sid, n (its session and item number, to know a
--     repeat), roll (the winner's roll, since 0.0.38), trial = true (a test session's, since 0.0.57: a TEST night's) }
-- The names of players are in it, like the awards log: the saved file is not for sharing.

local _, ns = ...

local Seen = {}
ns.Seen = Seen

Seen.MAX_LOG = 10000 -- as many as the awards log keeps
Seen.SAME_SESSION = 12 * 3600 -- an award of the same session id and item further apart than this is another session's
Seen.PSEUDO_LABEL = { disenchant = "Disenchant", ["guild-bank"] = "Guild bank" }

-- "disenchant" or "guild-bank" for the labels of the pseudo recipients (any case, "guild bank" or "guild-bank"), else nil.
function Seen.pseudoOf(name)
  local key = ns.Names.key(name)
  if key == "disenchant" then return "disenchant" end
  if key == "guild bank" or key == "guild-bank" then return "guild-bank" end
  return nil
end

local function key(name)
  if type(name) ~= "string" then return nil end
  return ns.Names.key(string.match(name, "^([^%-]*)"))
end

-- options: now() (server time), dateOf(at) (the local date as YYYY-MM-DD), place() (the dungeon or raid the player is in, or nil).
function Seen.new(db, options)
  options = options or {}
  local Council = ns.Council
  local now = options.now or function() return 0 end
  local dateOf = options.dateOf or function() return nil end
  local place = options.place or function() return nil end
  local self = {}

  local function log()
    if type(db.seen) ~= "table" or type(db.seen.log) ~= "table" then db.seen = { schema = 1, log = {} } end
    return db.seen.log
  end

  -- The latest award kept for item n of session sid from this loot master, recent enough to be the same session; nil when there is
  -- none. (Session ids are short and may come again another night: the time tells them apart.)
  local function latest(sid, n, masterKey, at)
    local entries = log()
    for i = #entries, 1, -1 do
      local record = entries[i]
      if type(record) == "table" and record.sid == sid and record.n == n and key(record.master) == masterKey then
        if type(record.at) == "number" and at - record.at <= Seen.SAME_SESSION then return record end
        return nil
      end
    end
    return nil
  end

  -- An award the loot master `info.master` announced for item n of session sid: `winner` (a full name, or "Disenchant" or "Guild
  -- bank"), or "" or nil when it was taken back. info: { item (the offer's item string), name (its name), master }. Returns true when
  -- the log changed.
  function self.heard(sid, n, winner, info)
    info = info or {}
    if type(sid) ~= "string" or sid == "" or type(n) ~= "number" or type(info.master) ~= "string" then return false end
    local at = now()
    local masterKey = key(info.master)
    if not masterKey or masterKey == "" then return false end
    local previous = latest(sid, n, masterKey, at)
    local open = previous and previous.status ~= "removed" and previous or nil
    local taken = type(winner) ~= "string" or not string.match(winner, "[^ ]")
    if taken then
      if not open then return false end
      open.status = "removed"
      return true
    end
    if open and key(open.to) == key(winner) then return false end
    if type(info.item) ~= "string" then return false end -- an item this client was never offered: nothing to show
    if open then open.status = "removed" end
    local itemId = Council.itemId(info.item) or tonumber(string.match(info.item, "item:(%d+)"))
    local record = {
      id = "seen-" .. string.format("%.0f", at) .. "-" .. Council.cutText(sid, 16) .. "-" .. string.format("%.0f", n),
      at = at, date = dateOf(at), itemId = itemId, seen = true, sid = Council.cutText(sid, 16), n = n,
      item = Council.cutText(info.name or ("Item " .. tostring(itemId)), 120), master = Council.cutText(info.master, 121),
    }
    local pseudo = Seen.pseudoOf(winner)
    if pseudo then
      record.pseudo, record.to = pseudo, Seen.PSEUDO_LABEL[pseudo]
    else
      record.to = Council.cutText(winner, 121)
    end
    local ok, where = pcall(place)
    if ok and type(where) == "string" and where ~= "" then record.place = Council.cutText(where, 120) end
    local roll = info.roll
    if type(roll) == "number" and roll >= 1 and roll <= Council.MAX_ROLL and roll % 1 == 0 then record.roll = roll end
    if info.trial == true then record.trial = true end
    local entries = log()
    entries[#entries + 1] = record
    while #entries > Seen.MAX_LOG do table.remove(entries, 1) end
    return true
  end

  function self.log() return log() end

  local function wantedOf(ids)
    local wanted = {}
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      if type(id) == "string" then wanted[id] = true end
    end
    return wanted
  end

  -- The awards `ids` (a list) deleted (the loot master's Delete this session in the loot history). Returns how many.
  function self.delete(ids)
    local wanted, kept, gone = wantedOf(ids), {}, 0
    for _, record in ipairs(log()) do
      if wanted[record.id] then gone = gone + 1 else kept[#kept + 1] = record end
    end
    db.seen.log = kept
    return gone
  end

  -- The awards `ids` (a list) named `label`, cleaned as game/Exchange cleans it (core/Council's cleanLabel, 60 characters; nil or
  -- blank: no name). Returns how many changed.
  function self.rename(ids, label)
    label = Council.cleanLabel(label, 60)
    local wanted, changed = wantedOf(ids), 0
    for _, record in ipairs(log()) do
      if wanted[record.id] and record.label ~= label then
        record.label = label
        changed = changed + 1
      end
    end
    return changed
  end

  return self
end
