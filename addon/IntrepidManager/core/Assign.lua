-- Intrepid Manager: the assignments (ADDON-007 as proposed): who does what on each boss, for each raid team. Pure Lua, no client calls.
--
-- Everything is kept as small documents, each with the time of its last change; the newest one of an id wins, so two teams, two bosses
-- or two players never overwrite each other (net/AssignSync carries them). The ids:
--   B:<raid>:<boss>          the boss sheet: its name, its place in the raid, its jobs and its notes. The same for every team.
--   T:<team>:<raid>:<boss>   one team's names for the jobs of one boss
--   N:<team>:<raid>:<boss>   one team's own notes on one boss, beside the sheet's, which are every team's (0.0.62)
--   P:<name key>             one player: name, class, main spec, off spec and the teams they are on (the Roster)
--   G:<team>                 a team that was renamed, colored, added or removed
-- A document is kept as text: "<who changed it>^<record>^<record>", the fields of a record joined by ";" and every character with a
-- meaning written as %XX (Assign.escape). A document that does not read is as good as none.
--
-- The bosses, teams and the first two boss sheets that come with the addon (Assign.RAIDS, TEAMS, SHEETS) are not documents: they show
-- until somebody changes them, and are never sent. The sheets are written in our own words from public guides; the officers change them.
--
--   local store = Assign.store(IntrepidManagerDB, { now = GetServerTime, me = function() return "Jorren Ashvale" end })
--   store.bosses("barrow")                         --> { { id, raid, name, order, jobs = { { id, label, who }, ... }, notes }, ... }
--   store.names("blue", "barrow", "sonya")         --> { t1 = "Mirelle Dunmore", ... }
--   store.setName("blue", "barrow", "sonya", "t1", "Mirelle Dunmore")
--   store.teamNotes("blue", "barrow", "sonya"), store.setTeamNotes("blue", "barrow", "sonya", "Ness heals from the left wall.")
--   store.take(id, at, text)                       --> true when it is newer than ours and reads
--   store.index(), store.digest(), store.book(id)  -- what net/AssignSync compares: a book is the part of the ids that travels together

local _, ns = ...

local Assign = {}
ns.Assign = Assign

Assign.MAX_JOBS, Assign.MAX_NOTES, Assign.MAX_LABEL, Assign.MAX_NAME = 40, 1500, 60, 48
Assign.MAX_TEXT = 8000 -- the longest document taken in
Assign.AHEAD = 300 -- seconds a document's time may be ahead of the server's
Assign.CHAT = 240 -- bytes of one line of raid chat (the game takes 255)

---------------------------------------------------------------------------------------------------------------
-- What comes with the addon
---------------------------------------------------------------------------------------------------------------

Assign.RAIDS = {
  { id = "barrow", name = "Barrow Deeps", size = 10, bosses = { { "chillhowl", "Chillhowl" }, { "tangleclaw", "Elder Tangleclaw" },
    { "amethrax", "Amethrax" }, { "sorrow", "Well of Sorrow" }, { "khalith", "Khalith the Dreadspinner" },
    { "ravus", "Ravus and Darlissa" }, { "dellynar", "Del'lynar Songwood" }, { "sonya", "Sonya Darkhallow" }, { "umbrinoth", "Umbrinoth" } } },
  { id = "hyjal", name = "Hyjal Summit", size = 20, bosses = { { "bandalar", "Bandalar" }, { "decay", "Ancient of Decay" },
    { "battalion", "Time-Lost Battalion" }, { "sylvestris", "Sylvestris Dusksong" }, { "gloomlurker", "Old Gloomlurker" },
    { "gharalis", "Gharalis the Abyssal" }, { "kathris", "Kathris the Haunted" }, { "anara", "Anara Chillwind" },
    { "minderel", "Elder Minderel" }, { "stillwind", "Tracker Stillwind" }, { "council", "Council of Thorns" },
    { "nythus", "Nythus the Dreambound" }, { "wildking", "The Wild King" } } },
  { id = "onyxia", name = "Onyxia's Lair", size = 40, bosses = { { "onyxia", "Onyxia" } } },
}

Assign.TEAMS = {
  { id = "blue", name = "Blue", size = 10 }, { id = "yellow", name = "Yellow", size = 10 }, { id = "red", name = "Red", size = 10 },
  { id = "white", name = "White", size = 10 }, { id = "green", name = "Green", size = 20 }, { id = "pink", name = "Pink", size = 20 },
  { id = "brown", name = "Brown", size = 40 },
}

-- The colors a team's plan can have (ui/AssignWindow.SHADES says how each looks), in the order of the list.
Assign.COLORS = { { "blue", "Blue" }, { "teal", "Teal" }, { "green", "Green" }, { "yellow", "Yellow" }, { "orange", "Orange" }, { "red", "Red" },
  { "pink", "Pink" }, { "purple", "Purple" }, { "brown", "Brown" }, { "white", "White" } }
local COLOR_NAME = {}
for _, entry in ipairs(Assign.COLORS) do COLOR_NAME[entry[1]] = entry[2] end

-- The color of a team: the one picked for it, else the one in its name ("Red Team"), else the one it came with, else green.
function Assign.colorOf(team)
  if not team then return "green" end
  if team.color then return team.color end
  for word in string.gmatch(string.lower(team.name or ""), "%a+") do
    if COLOR_NAME[word] then return word end
  end
  return COLOR_NAME[team.id] and team.id or "green"
end

-- A boss without a sheet starts with two jobs.
local USUAL = { { "mt", "Main tank", "tank" }, { "ot", "Off tank", "tank" } }

Assign.SHEETS = {
  sonya = {
    jobs = { { "t1", "Tank 1, starts on Sonya", "tank" }, { "t2", "Tank 2, takes the Avatar", "tank" }, { "h1", "Heals the tanks", "healer" },
      { "h2", "Heals the raid", "healer" }, { "call", "Calls the dark phase moves", "any" },
      { "rez", "Resurrects Sonya after the kill", "PRIEST,PALADIN,SHAMAN,DRUID" } },
    notes = "Tank her close to a wall, she kicks. Swap tanks after every Shadow Strike.\n"
      .. "Ranged and healers spread out. She blinks to someone away from melee.\n"
      .. "Dark phase at 75, 50 and 25 percent: stack at the outer edge, step out after each of the 3 hits.\n"
      .. "The pools stay all fight. Glowing traps root you.\n"
      .. "From 75 percent: walk the raven beam away from everybody.\n"
      .. "Save cooldowns for the Avatar after the third dark phase, and kill it first.\n"
      .. "Resurrecting Sonya opens the way to Umbrinoth.",
  },
  council = {
    jobs = { { "t1", "Tank: Mave Whisperwind", "tank" }, { "t2", "Tank: Baelin Ashleaf", "tank" }, { "t3", "Tank: Lady Starsong", "tank" },
      { "t4", "Tank: Elder Sendariel, Treants", "tank" }, { "h1", "Heals Baelin's tank", "healer" }, { "h2", "Heals Starsong's tank", "healer" },
      { "h3", "Heals the raid", "healer" }, { "h4", "Heals the raid", "healer" }, { "h5", "Heals the raid", "healer" },
      { "k1", "Interrupts Tranquility 1st", "ROGUE,WARRIOR,SHAMAN" }, { "k2", "Interrupts Tranquility 2nd", "ROGUE,WARRIOR,SHAMAN" },
      { "k3", "Interrupts Tranquility 3rd", "ROGUE,WARRIOR,SHAMAN" }, { "d1", "Dispels Moonfire", "PRIEST,PALADIN" },
      { "d2", "Dispels Moonfire", "PRIEST,PALADIN" }, { "p1", "Cleanses Insect Swarm", "DRUID,PALADIN,SHAMAN" },
      { "p2", "Cleanses Insect Swarm", "DRUID,PALADIN,SHAMAN" }, { "s1", "Tranquilizing Shot 1st", "HUNTER" },
      { "s2", "Tranquilizing Shot 2nd", "HUNTER" }, { "n1", "Frost Nova on the Treants", "MAGE" } },
    notes = "One shared health bar. Keep the four more than 20 yards apart, each on their own tank.\n"
      .. "Mave: interrupt every Tranquility, about every 20 seconds.\n"
      .. "Starsong: dispel Moonfire from her tank at once, then the tank steps out of the pool.\n"
      .. "Sendariel: her tank picks up the Treants. Get out of Hurricane. Stop hitting whoever has Barkskin.\n"
      .. "Baelin: tank him behind a pillar. Hit him hard in the 10 seconds after Bear form.",
  },
}

Assign.CLASS_ORDER = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
-- The specs as the Raid Desk has them (functions/characterClasses.json), each with its role.
Assign.CLASSES = {
  WARRIOR = { name = "Warrior", specs = { { "Arms", "melee" }, { "Fury", "melee" }, { "Protection", "tank" } } },
  PALADIN = { name = "Paladin", specs = { { "Holy", "healer" }, { "Protection", "tank" }, { "Retribution", "melee" } } },
  HUNTER = { name = "Hunter", specs = { { "Beast Mastery", "ranged" }, { "Marksmanship", "ranged" }, { "Survival", "ranged" } } },
  ROGUE = { name = "Rogue", specs = { { "Assassination", "melee" }, { "Combat", "melee" }, { "Subtlety", "melee" } } },
  PRIEST = { name = "Priest", specs = { { "Discipline", "healer" }, { "Holy", "healer" }, { "Shadow", "ranged" } } },
  SHAMAN = { name = "Shaman", specs = { { "Elemental", "ranged" }, { "Enhancement", "melee" }, { "Restoration", "healer" } } },
  MAGE = { name = "Mage", specs = { { "Arcane", "ranged" }, { "Fire", "ranged" }, { "Frost", "ranged" } } },
  WARLOCK = { name = "Warlock", specs = { { "Affliction", "ranged" }, { "Demonology", "ranged" }, { "Destruction", "ranged" } } },
  DRUID = { name = "Druid", specs = { { "Balance", "ranged" }, { "Feral", "melee" }, { "Guardian", "tank" }, { "Restoration", "healer" } } },
}

-- Who a job is for: one of these, or class tokens joined by commas.
Assign.WHO = { { "any", "Anyone" }, { "tank", "Tank" }, { "healer", "Healer" }, { "dps", "DPS" }, { "melee", "Melee" }, { "ranged", "Ranged" } }
local WHO_NAME = {}
for _, entry in ipairs(Assign.WHO) do WHO_NAME[entry[1]] = entry[2] end
local ROLE_RANK = { tank = 1, healer = 2, melee = 3, ranged = 4 }

---------------------------------------------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------------------------------------------

local function keyOf(name) return type(name) == "string" and ns.Names.key(string.match(name, "^([^%-]*)") or name) or nil end
Assign.keyOf = keyOf

-- One line of text a person typed: control characters out, spaces at the ends out, at most `limit` bytes, never cut inside a character.
local function clean(text, limit)
  text = string.gsub(tostring(text or ""), "%c", " ")
  text = string.match(text, "^%s*(.-)%s*$")
  if #text > limit then
    local cut = limit
    while cut > 0 do
      local byte = string.byte(text, cut + 1)
      if byte >= 128 and byte < 192 then cut = cut - 1 else break end
    end
    text = string.match(string.sub(text, 1, cut), "^(.-)%s*$")
  end
  return text
end
Assign.clean = clean

-- The notes: lines, at most Assign.MAX_NOTES bytes, no empty lines at the ends.
function Assign.cleanNotes(text)
  local lines, size = {}, 0
  for line in string.gmatch(string.gsub(tostring(text or ""), "\r", "") .. "\n", "([^\n]*)\n") do
    local room = Assign.MAX_NOTES - size
    if room <= 0 then break end
    line = clean(line, room)
    if line ~= "" or #lines > 0 then
      lines[#lines + 1] = line
      size = size + #line + 1
    end
  end
  while lines[#lines] == "" do lines[#lines] = nil end
  return table.concat(lines, "\n")
end

local function escape(text)
  return (string.gsub(text, "[%%~;%^|%c]", function(c) return string.format("%%%02X", string.byte(c)) end))
end
local function unescape(text)
  return (string.gsub(text, "%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end
Assign.escape, Assign.unescape = escape, unescape

local function split(text, separator)
  local parts = {}
  for part in string.gmatch(text .. separator, "([^" .. separator .. "]*)" .. separator) do parts[#parts + 1] = part end
  return parts
end

local function record(...)
  local fields = { ... }
  for i, field in ipairs(fields) do fields[i] = escape(tostring(field)) end
  return table.concat(fields, ";")
end
local function fieldsOf(text)
  local fields = split(text, ";")
  for i, field in ipairs(fields) do fields[i] = unescape(field) end
  return fields
end

local function isId(text) return type(text) == "string" and #text <= 24 and string.find(text, "^[a-z0-9]+$") ~= nil end

-- "ROGUE,WARRIOR" or "tank": who a job is for, or nil when it says nothing we know.
function Assign.who(text)
  if WHO_NAME[text] then return text end
  local tokens = {}
  for token in string.gmatch(tostring(text or ""), "[^,]+") do
    if not Assign.CLASSES[token] then return nil end
    tokens[#tokens + 1] = token
  end
  return #tokens > 0 and table.concat(tokens, ",") or nil
end

-- "Tank", "Rogue, Warrior": who a job is for, in words.
function Assign.whoText(who)
  if WHO_NAME[who] then return WHO_NAME[who] end
  local names = {}
  for token in string.gmatch(tostring(who or ""), "[^,]+") do names[#names + 1] = Assign.CLASSES[token] and Assign.CLASSES[token].name or token end
  return table.concat(names, ", ")
end

-- The column a job is listed under, as the guild's sheet has it.
function Assign.group(who)
  if who == "tank" then return "Tanks" elseif who == "healer" then return "Heals" end
  return "Raid"
end

---------------------------------------------------------------------------------------------------------------
-- Classes, specs, who fits
---------------------------------------------------------------------------------------------------------------

-- The role of a class's spec ("tank", "healer", "melee" or "ranged"), or nil.
function Assign.roleOf(class, spec)
  for _, entry in ipairs(Assign.CLASSES[class] and Assign.CLASSES[class].specs or {}) do
    if entry[1] == spec then return entry[2] end
  end
end

-- Whether somebody of this class and role can do a job for `who`.
function Assign.fits(who, class, role)
  if who == "any" or who == nil then return true end
  if who == "dps" then return role == "melee" or role == "ranged" end
  if WHO_NAME[who] then return role == who end
  return class ~= nil and string.find("," .. who .. ",", "," .. class .. ",", 1, true) ~= nil
end

-- The people offered for a job: { { title = "MAIN SPEC", people = { ... } }, ... }, sections without people left out. A person is
-- { name, class, main, off, role (when the main spec is not known) }; each is in one section, and gets `spec`, the one that counts there.
function Assign.candidates(who, people)
  local main, off, rest = {}, {}, {}
  for _, person in ipairs(people) do
    local role, offRole = Assign.roleOf(person.class, person.main) or person.role, Assign.roleOf(person.class, person.off)
    local entry = { name = person.name, class = person.class, here = person.here, spec = person.main, rank = ROLE_RANK[role] or 5 }
    if Assign.fits(who, person.class, role) then
      main[#main + 1] = entry
    elseif person.off and Assign.fits(who, person.class, offRole) then
      entry.spec, entry.offSpec = person.off, true
      off[#off + 1] = entry
    else
      rest[#rest + 1] = entry
    end
  end
  local function order(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return keyOf(a.name) < keyOf(b.name)
  end
  local sections = {}
  local titles = { WHO_NAME[who] and who ~= "any" and "MAIN SPEC" or (who == "any" and "EVERYONE" or "CAN DO IT"), "OFF SPEC", "EVERYONE ELSE" }
  for i, list in ipairs({ main, off, rest }) do
    table.sort(list, order)
    if #list > 0 then sections[#sections + 1] = { title = titles[i], people = list } end
  end
  return sections
end

---------------------------------------------------------------------------------------------------------------
-- The documents as text
---------------------------------------------------------------------------------------------------------------

-- The parts of an id: kind and its fields, or nil when it is not one.
function Assign.parseId(id)
  if type(id) ~= "string" or #id > 90 then return nil end
  local raid, boss = string.match(id, "^B:([a-z0-9]+):([a-z0-9]+)$")
  if raid then return "B", raid, boss end
  local team, raid2, boss2 = string.match(id, "^T:([a-z0-9]+):([a-z0-9]+):([a-z0-9]+)$")
  if team then return "T", team, raid2, boss2 end
  local key = string.match(id, "^P:([^~%c]+)$")
  if key and Assign.keyOf(key) == key then return "P", key end
  local own = string.match(id, "^G:([a-z0-9]+)$")
  if own then return "G", own end
  local team3, raid3, boss3 = string.match(id, "^N:([a-z0-9]+):([a-z0-9]+):([a-z0-9]+)$")
  if team3 then return "N", team3, raid3, boss3 end
end

-- The book of an id: the ids that travel together ("b.barrow", "t.blue.barrow", "n.blue.barrow", "r" the roster, "g" the teams).
function Assign.bookOf(id)
  local kind, a, b = Assign.parseId(id)
  if kind == "B" then return "b." .. a elseif kind == "T" then return "t." .. a .. "." .. b elseif kind == "N" then return "n." .. a .. "." .. b end
  return kind == "P" and "r" or kind == "G" and "g" or nil
end

local WRITERS = {
  B = function(data)
    local records = { record(clean(data.name, Assign.MAX_NAME), string.format("%.0f", data.order or 0), data.gone and "x" or ""), escape(Assign.cleanNotes(data.notes)) }
    for i, job in ipairs(data.jobs or {}) do
      if i > Assign.MAX_JOBS then break end
      records[#records + 1] = record(job.id, clean(job.label, Assign.MAX_LABEL), Assign.who(job.who) or "any")
    end
    return records
  end,
  T = function(data)
    local ids, records = {}, {}
    for id in pairs(data.names or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local name = clean(data.names[id], Assign.MAX_NAME)
      if name ~= "" and #records < Assign.MAX_JOBS * 2 then records[#records + 1] = record(id, name) end
    end
    return records
  end,
  P = function(data)
    local teams = {}
    for team in pairs(data.teams or {}) do teams[#teams + 1] = team end
    table.sort(teams)
    return { record(clean(data.name, Assign.MAX_NAME), data.class or "", data.main or "", data.off or "", data.gone and "x" or ""), table.concat(teams, ",") }
  end,
  N = function(data) return { escape(Assign.cleanNotes(data.notes)) } end,
  G = function(data) -- (0.0.61 reads the first four fields)
    return { record(clean(data.name, 24), string.format("%.0f", data.size), string.format("%.0f", data.order or 0), data.gone and "x" or "", data.color) }
  end,
}

-- A document's text: who changed it, then its records.
function Assign.write(id, data, by)
  local kind = Assign.parseId(id)
  return table.concat({ escape(clean(by, Assign.MAX_NAME)), unpack(WRITERS[kind](data)) }, "^")
end

local READERS = {
  B = function(records)
    local head = fieldsOf(records[1] or "")
    local order = tonumber(head[2])
    if not head[1] or head[1] == "" or not order then return nil end
    local data = { name = clean(head[1], Assign.MAX_NAME), order = order, gone = head[3] == "x" or nil, notes = Assign.cleanNotes(unescape(records[2] or "")), jobs = {} }
    local seen = {}
    for i = 3, math.min(#records, Assign.MAX_JOBS + 2) do
      local job = fieldsOf(records[i])
      local who = Assign.who(job[3])
      if not isId(job[1]) or seen[job[1]] or not who then return nil end
      seen[job[1]] = true
      data.jobs[#data.jobs + 1] = { id = job[1], label = clean(job[2], Assign.MAX_LABEL), who = who }
    end
    return data
  end,
  T = function(records)
    local names = {}
    for _, text in ipairs(records) do
      if text ~= "" then
        local entry = fieldsOf(text)
        local name = clean(entry[2], Assign.MAX_NAME)
        if not isId(entry[1]) then return nil end
        if name ~= "" then names[entry[1]] = name end
      end
    end
    return { names = names }
  end,
  P = function(records, key)
    local head = fieldsOf(records[1] or "")
    if keyOf(head[1]) ~= key then return nil end
    local class = Assign.CLASSES[head[2]] and head[2] or nil
    local data = { name = clean(head[1], Assign.MAX_NAME), class = class, gone = head[5] == "x" or nil, teams = {},
      main = Assign.roleOf(class, head[3]) and head[3] or nil, off = Assign.roleOf(class, head[4]) and head[4] or nil }
    for team in string.gmatch(records[2] or "", "[^,]+") do
      if isId(team) then data.teams[team] = true end
    end
    return data
  end,
  G = function(records)
    local head = fieldsOf(records[1] or "")
    local size, order = tonumber(head[2]), tonumber(head[3])
    if not head[1] or head[1] == "" or not order or not (size == 10 or size == 20 or size == 40) then return nil end
    return { name = clean(head[1], 24), size = size, order = order, gone = head[4] == "x" or nil, color = COLOR_NAME[head[5]] and head[5] or nil }
  end,
  N = function(records) return { notes = Assign.cleanNotes(unescape(records[1] or "")) } end,
}

-- A document's content and who changed it, or nil when it does not read: it may come from another computer.
function Assign.read(id, text)
  local kind, key = Assign.parseId(id)
  if not kind or type(text) ~= "string" or #text > Assign.MAX_TEXT then return nil end
  local records = split(text, "^")
  local by = unescape(table.remove(records, 1) or "")
  local ok, data = pcall(READERS[kind], records, key)
  if not ok or not data then return nil end
  return data, clean(by, Assign.MAX_NAME)
end

---------------------------------------------------------------------------------------------------------------
-- The store
---------------------------------------------------------------------------------------------------------------

local function copyJobs(jobs)
  local list = {}
  for i, job in ipairs(jobs) do list[i] = { id = job.id or job[1], label = job.label or job[2], who = job.who or job[3] } end
  return list
end

-- Whether two sheets say the same: name, jobs and notes.
function Assign.sameSheet(a, b)
  if clean(a.name, Assign.MAX_NAME) ~= clean(b.name, Assign.MAX_NAME) or #a.jobs ~= #b.jobs or Assign.cleanNotes(a.notes) ~= Assign.cleanNotes(b.notes) then
    return false
  end
  for i, job in ipairs(a.jobs) do
    local other = b.jobs[i]
    if job.id ~= other.id or job.who ~= other.who or clean(job.label, Assign.MAX_LABEL) ~= clean(other.label, Assign.MAX_LABEL) then return false end
  end
  return true
end

function Assign.raid(id)
  for _, raid in ipairs(Assign.RAIDS) do
    if raid.id == id then return raid end
  end
end

-- The addon's own sheet of a boss, or nil for a boss somebody added.
local function builtIn(raidId, bossId)
  local raid = Assign.raid(raidId)
  for i, boss in ipairs(raid and raid.bosses or {}) do
    if boss[1] == bossId then
      local sheet = Assign.SHEETS[bossId]
      return { name = boss[2], order = i * 10, jobs = copyJobs(sheet and sheet.jobs or USUAL), notes = sheet and sheet.notes or "" }
    end
  end
end

function Assign.store(db, options)
  db.assign = type(db.assign) == "table" and db.assign or {}
  local saved = db.assign
  saved.docs = type(saved.docs) == "table" and saved.docs or {}
  local self = { changed = nil } -- changed(id, mine): set by the owner
  local parsed = {} -- id -> { text, data, by, sum }
  local digests = {} -- book -> digest, until one of its documents changes
  local undo = {} -- { { { id, data, after }, ... }, ... }: what this player's last changes replaced, one list for each press
  local batch -- the list of the change being made, while self.together runs

  local function now() return options.now() end

  -- A document kept: { at, by, data, sum, text }, or nil.
  local function get(id)
    local doc = saved.docs[id]
    if type(doc) ~= "table" or type(doc.at) ~= "number" or type(doc.text) ~= "string" then return nil end
    local memo = parsed[id]
    if not memo or memo.text ~= doc.text then
      local data, by = Assign.read(id, doc.text)
      memo = { text = doc.text, data = data, by = by, sum = ns.Crc32.hex(doc.text) }
      parsed[id] = memo
    end
    if not memo.data then return nil end
    return { at = doc.at, by = memo.by, data = memo.data, sum = memo.sum, text = doc.text }
  end
  self.get = get

  local function keep(id, at, text, mine)
    saved.docs[id] = { at = at, text = text }
    digests[Assign.bookOf(id)] = nil
    if self.changed then self.changed(id, mine) end
  end

  -- What a document says now, the addon's own sheet when nobody changed it: a fresh table each time.
  local function dataOf(id)
    local doc = get(id)
    if doc then return Assign.read(id, doc.text) end
    local kind, a, b = Assign.parseId(id)
    if kind == "B" then return builtIn(a, b) end
    if kind == "T" then return { names = {} } end
    if kind == "N" then return { notes = "" } end
    if kind == "G" then
      for i, team in ipairs(Assign.TEAMS) do
        if team.id == a then return { name = team.name, size = team.size, order = i * 10 } end
      end
    end
  end

  -- This player changed a document. Returns true when it says something new.
  local function put(id, data, quiet)
    local before, current = dataOf(id), get(id)
    local text = Assign.write(id, data, options.me() or "")
    if before and Assign.write(id, before, "") == Assign.write(id, data, "") then return false end
    if not quiet then
      if not before then -- (a new one: undoing it takes it away again)
        before = Assign.read(id, text)
        before.gone = true
      end
      local list = batch
      if not list or #list == 0 then
        list = list or {}
        undo[#undo + 1] = list
        if #undo > 50 then table.remove(undo, 1) end
      end
      list[#list + 1] = { id = id, data = before, after = Assign.write(id, data, "") }
    end
    keep(id, math.max(now(), current and current.at + 1 or 0), text, true)
    return true
  end

  -- A document from another addon: true when it was taken; else false and "bad", "future" or "older".
  function self.take(id, at, text)
    if type(at) ~= "number" or at < 1 or at ~= math.floor(at) or not Assign.read(id, text) then return false, "bad" end
    if at > now() + Assign.AHEAD then return false, "future" end
    local mine = get(id)
    if mine and (at < mine.at or (at == mine.at and ns.Crc32.hex(text) <= mine.sum)) then return false, "older" end
    keep(id, at, text, false)
    return true
  end

  function self.canUndo() return #undo > 0 end
  -- Take back this player's last change. What somebody else changed since stays: false then.
  function self.undo()
    local last, done = table.remove(undo), false
    for i = #(last or {}), 1, -1 do
      local entry = last[i]
      if Assign.write(entry.id, dataOf(entry.id), "") == entry.after then done = put(entry.id, entry.data, true) or done end
    end
    return done
  end
  -- Every change `fn` makes is one for Undo.
  function self.together(fn)
    batch = {}
    local ok, err = pcall(fn)
    batch = nil
    if not ok then error(err, 0) end
  end

  -- What the sync compares ------------------------------------------------------------------------------------

  -- The ids of a book, in order.
  function self.book(book)
    local ids = {}
    for id in pairs(saved.docs) do
      if Assign.bookOf(id) == book and get(id) then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
  end

  function self.bookDigest(book)
    if not digests[book] then
      local parts = {}
      for i, id in ipairs(self.book(book)) do
        local doc = get(id)
        parts[i] = id .. "=" .. string.format("%.0f", doc.at) .. "=" .. doc.sum
      end
      digests[book] = #parts > 0 and ns.Crc32.hex(table.concat(parts, "\n")) or "0"
    end
    return digests[book]
  end

  -- Every book this addon holds something of: { ["b.barrow"] = "1a2b3c4d", ... }
  function self.index()
    local index = {}
    for id in pairs(saved.docs) do
      local book = Assign.bookOf(id)
      if book and index[book] == nil then
        local digest = self.bookDigest(book)
        if digest ~= "0" then index[book] = digest end
      end
    end
    return index
  end

  function self.digest()
    local parts = {}
    for book, digest in pairs(self.index()) do parts[#parts + 1] = book .. "=" .. digest end
    table.sort(parts)
    return #parts > 0 and ns.Crc32.hex(table.concat(parts, "\n")) or "0"
  end

  -- Bosses ----------------------------------------------------------------------------------------------------

  function self.boss(raidId, bossId)
    local data = dataOf("B:" .. raidId .. ":" .. bossId)
    if not data or data.gone then return nil end
    data.id, data.raid = bossId, raidId
    return data
  end

  -- The bosses of a raid, in order: the addon's, changed by the officers, and those they added.
  function self.bosses(raidId)
    local list, seen = {}, {}
    local function add(bossId)
      if seen[bossId] then return end
      seen[bossId] = true
      list[#list + 1] = self.boss(raidId, bossId)
    end
    local raid = Assign.raid(raidId)
    for _, boss in ipairs(raid and raid.bosses or {}) do add(boss[1]) end
    for _, id in ipairs(self.book("b." .. raidId)) do
      local _, _, bossId = Assign.parseId(id)
      add(bossId)
    end
    table.sort(list, function(a, b)
      if a.order ~= b.order then return a.order < b.order end
      return a.id < b.id
    end)
    return list
  end

  -- When the sheet of a boss last changed (0: it is the addon's own).
  function self.bossAt(raidId, bossId)
    local doc = get("B:" .. raidId .. ":" .. bossId)
    return doc and doc.at or 0, doc and doc.by or nil
  end

  -- `boss` = { name, jobs = { { id (nil: a new one), label, who }, ... }, notes }. Jobs without a label are left out.
  function self.saveBoss(raidId, bossId, boss)
    local before = self.boss(raidId, bossId)
    local jobs, taken = {}, {}
    for _, job in ipairs(boss.jobs) do
      if job.id then taken[job.id] = true end
    end
    for _, job in ipairs(boss.jobs) do
      local label = clean(job.label, Assign.MAX_LABEL)
      if label ~= "" and #jobs < Assign.MAX_JOBS then
        local id = job.id
        if not id then
          id = self.newId(taken)
          taken[id] = true
        end
        jobs[#jobs + 1] = { id = id, label = label, who = job.who or "any" }
      end
    end
    local name = clean(boss.name, Assign.MAX_NAME)
    if name == "" then name = before and before.name or "Boss" end
    return put("B:" .. raidId .. ":" .. bossId, { name = name, order = boss.order or before and before.order or 0, jobs = jobs, notes = boss.notes })
  end

  -- An id nobody has: letters and digits of the time and a count.
  local made = 0
  function self.newId(taken)
    local digits = "0123456789abcdefghijklmnopqrstuvwxyz"
    while true do
      made = made + 1
      local n, text = math.floor(now()) * 40 + made % 40, ""
      while n > 0 do
        local digit = n % 36
        text = string.sub(digits, digit + 1, digit + 1) .. text
        n = (n - digit) / 36
      end
      if not (taken and taken["x" .. text]) then return "x" .. text end
    end
  end

  -- A new boss (or trash, or anything with jobs) at the end of a raid: its id.
  function self.addBoss(raidId, name)
    local list, taken = self.bosses(raidId), {}
    for _, boss in ipairs(list) do taken[boss.id] = true end
    local id = self.newId(taken)
    put("B:" .. raidId .. ":" .. id, { name = clean(name, Assign.MAX_NAME), order = (#list > 0 and list[#list].order or 0) + 10, jobs = {}, notes = "" })
    return id
  end

  function self.removeBoss(raidId, bossId)
    local boss = self.boss(raidId, bossId)
    if not boss then return false end
    boss.gone = true
    return put("B:" .. raidId .. ":" .. bossId, boss)
  end

  -- One place up (-1) or down (1): the two bosses trade places.
  function self.moveBoss(raidId, bossId, step)
    local list = self.bosses(raidId)
    for i, boss in ipairs(list) do
      local other = list[i + step]
      if boss.id == bossId and other then
        local mine, theirs = boss.order, other.order
        if mine == theirs then theirs = mine + step end
        boss.order, other.order = theirs, mine
        self.together(function()
          put("B:" .. raidId .. ":" .. boss.id, boss)
          put("B:" .. raidId .. ":" .. other.id, other)
        end)
        return true
      end
    end
    return false
  end

  -- Names -----------------------------------------------------------------------------------------------------

  function self.names(teamId, raidId, bossId) return dataOf("T:" .. teamId .. ":" .. raidId .. ":" .. bossId).names end

  -- Put `name` (a player, or any words; nil or "": nobody) on a job.
  function self.setName(teamId, raidId, bossId, jobId, name)
    local names = self.names(teamId, raidId, bossId)
    name = clean(name, Assign.MAX_NAME)
    names[jobId] = name ~= "" and name or nil
    return put("T:" .. teamId .. ":" .. raidId .. ":" .. bossId, { names = names })
  end

  -- A team's own notes on a boss ("": none), and when they last changed (0: never).
  function self.teamNotes(teamId, raidId, bossId)
    local id = "N:" .. teamId .. ":" .. raidId .. ":" .. bossId
    local doc = get(id)
    return dataOf(id).notes, doc and doc.at or 0
  end
  function self.setTeamNotes(teamId, raidId, bossId, notes)
    return put("N:" .. teamId .. ":" .. raidId .. ":" .. bossId, { notes = notes })
  end

  -- What `name` does in a raid with a team: { { boss (name), id, jobs = { { label, who }, ... } }, ... }.
  function self.jobsOf(teamId, raidId, name)
    local key, list = keyOf(name), {}
    for _, boss in ipairs(self.bosses(raidId)) do
      local names, jobs = self.names(teamId, raidId, boss.id), {}
      for _, job in ipairs(boss.jobs) do
        if names[job.id] and keyOf(names[job.id]) == key then jobs[#jobs + 1] = job end
      end
      if #jobs > 0 then list[#list + 1] = { boss = boss.name, id = boss.id, jobs = jobs } end
    end
    return list
  end

  -- Teams -----------------------------------------------------------------------------------------------------

  -- The teams of a size (nil: all), in order: { { id, name, size, order, color (when one was picked: Assign.colorOf) }, ... }.
  function self.teams(size)
    local list, seen = {}, {}
    local function add(teamId)
      if seen[teamId] then return end
      seen[teamId] = true
      local data = dataOf("G:" .. teamId)
      if data and not data.gone and (size == nil or data.size == size) then
        data.id = teamId
        list[#list + 1] = data
      end
    end
    for _, team in ipairs(Assign.TEAMS) do add(team.id) end
    for _, id in ipairs(self.book("g")) do
      local _, teamId = Assign.parseId(id)
      add(teamId)
    end
    table.sort(list, function(a, b)
      if a.order ~= b.order then return a.order < b.order end
      return a.id < b.id
    end)
    return list
  end
  function self.team(teamId)
    for _, team in ipairs(self.teams()) do
      if team.id == teamId then return team end
    end
  end
  function self.addTeam(name, size)
    local list, taken = self.teams(), {}
    for _, team in ipairs(list) do taken[team.id] = true end
    local id = self.newId(taken)
    put("G:" .. id, { name = clean(name, 24), size = size, order = (#list > 0 and list[#list].order or 0) + 10 })
    return id
  end
  function self.renameTeam(teamId, name)
    local team = self.team(teamId)
    name = clean(name, 24)
    if not team or name == "" then return false end
    team.name = name
    return put("G:" .. teamId, team)
  end
  function self.setTeamColor(teamId, color)
    local team = self.team(teamId)
    if not team or not COLOR_NAME[color] then return false end
    team.color = color
    return put("G:" .. teamId, team)
  end
  function self.removeTeam(teamId)
    local team = self.team(teamId)
    if not team then return false end
    team.gone = true
    return put("G:" .. teamId, team)
  end

  -- Players ---------------------------------------------------------------------------------------------------

  -- A player of the roster: { name, class, main, off, teams = { blue = true } }, or nil.
  function self.player(name)
    local key = keyOf(name)
    if not key or key == "" or string.find(key, "[~%c]") then return nil end
    local data = dataOf("P:" .. key)
    if data and not data.gone then return data end
  end
  -- The players of a team (nil: everybody), tanks first, then healers, melee and ranged.
  function self.roster(teamId)
    local list = {}
    for _, id in ipairs(self.book("r")) do
      local data = dataOf(id)
      if not data.gone and (teamId == nil or data.teams[teamId]) then
        data.rank = ROLE_RANK[Assign.roleOf(data.class, data.main)] or 5
        list[#list + 1] = data
      end
    end
    table.sort(list, function(a, b)
      if a.rank ~= b.rank then return a.rank < b.rank end
      return keyOf(a.name) < keyOf(b.name)
    end)
    return list
  end

  -- Change a player: change = { class, main, off (false: none), team (put on it), leave (taken off it) }. A player not on the roster yet is added.
  function self.setPlayer(name, change)
    local key = keyOf(name)
    if not key or key == "" or string.find(key, "[~%c]") or #key > Assign.MAX_NAME then return false end
    local data = self.player(name) or { name = clean(name, Assign.MAX_NAME), teams = {} }
    if change.class and Assign.CLASSES[change.class] and change.class ~= data.class then
      data.class, data.main, data.off = change.class, nil, nil
    end
    for _, field in ipairs({ "main", "off" }) do
      if change[field] == false then
        data[field] = nil
      elseif change[field] and Assign.roleOf(data.class, change[field]) then
        data[field] = change[field]
      end
    end
    if change.team then data.teams[change.team] = true end
    if change.leave then data.teams[change.leave] = nil end
    return put("P:" .. key, data)
  end

  -- The first team of `size` this player is on.
  function self.teamOf(name, size)
    local player = self.player(name)
    for _, team in ipairs(player and self.teams(size) or {}) do
      if player.teams[team.id] then return team.id end
    end
  end

  return self
end

---------------------------------------------------------------------------------------------------------------
-- Raid chat
---------------------------------------------------------------------------------------------------------------

-- `text` in lines of raid chat of at most Assign.CHAT bytes, each starting with `head`, cut between words.
local function chatLines(head, text, separator)
  local lines, line = {}, nil
  for _, piece in ipairs(text) do
    piece = string.gsub(piece, "|", "/") -- (the game refuses a "|" in chat)
    if line and #line + #separator + #piece <= Assign.CHAT then
      line = line .. separator .. piece
    else
      if line then lines[#lines + 1] = line end
      line = head .. piece
    end
  end
  lines[#lines + 1] = line
  return lines
end

-- The jobs of a boss for raid chat ("Sonya Darkhallow - Tank 1: Jorren Ashvale; Heals the raid: ..."), people with the same job
-- together, as many as fit on a line. Jobs nobody has are left out.
function Assign.jobLines(boss, names)
  local pieces, at = {}, {}
  local head = string.gsub(boss.name, "|", "/") .. " - "
  for _, job in ipairs(boss.jobs) do
    local name = names[job.id]
    if name then
      local before = at[job.label] and pieces[at[job.label]]
      if before and #head + #before + #", " + #name <= Assign.CHAT then
        pieces[at[job.label]] = pieces[at[job.label]] .. ", " .. name
      else
        at[job.label] = #pieces + 1
        pieces[#pieces + 1] = job.label .. ": " .. name
      end
    end
  end
  return chatLines(head, pieces, "; ")
end

-- The notes of a boss for raid chat: a line for each of theirs, longer ones in several. With `team` (its name) and `notes`, that team's
-- own ("Sonya Darkhallow, Blue - ...").
function Assign.noteLines(boss, team, notes)
  local lines = {}
  local head = string.gsub(boss.name .. (team and ", " .. team or ""), "|", "/") .. " - "
  for note in string.gmatch(team and notes or boss.notes, "[^\n]+") do
    local words = {}
    for word in string.gmatch(note, "%S+") do words[#words + 1] = word end
    for _, line in ipairs(chatLines(head, words, " ")) do lines[#lines + 1] = line end
  end
  return lines
end
