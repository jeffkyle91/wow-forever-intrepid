-- A stand-in for the game writing the saved variables and reading them back, for tests of what survives a /reload. The game writes
-- WTF/Account/<account>/SavedVariables/IntrepidManager.lua at /reload, logout or exit, as Lua text, and the next load reads it: this
-- does the same with one table. What the game could not write raises here: a function, a userdata or a thread, a table that holds
-- itself, a key that is not a string, a number or a boolean, a number that is not finite. A table that sits in two places comes back
-- as two tables, as in the game.
--
--   local Saved = dofile("tests/support/saved_variables.lua")
--   local db = Saved.roundTrip(game.env.IntrepidManagerDB)   -- what the next load sees
--   local text = Saved.write(value)                           -- the Lua text (an expression)

local Saved = {}

local function number(value)
  if value ~= value or value == math.huge or value == -math.huge then error("the game cannot save " .. tostring(value), 0) end
  if value % 1 == 0 and math.abs(value) < 2 ^ 53 then return string.format("%.0f", value) end
  return string.format("%.17g", value)
end

local function write(value, open, path)
  local kind = type(value)
  if kind == "string" then return string.format("%q", value) end
  if kind == "number" then return number(value) end
  if kind == "boolean" or kind == "nil" then return tostring(value) end
  if kind ~= "table" then error("the game cannot save a " .. kind .. " at " .. path, 0) end
  if open[value] then error("a table holds itself at " .. path, 0) end
  open[value] = true
  local parts = {}
  for key, item in pairs(value) do
    local keyKind = type(key)
    if keyKind ~= "string" and keyKind ~= "number" and keyKind ~= "boolean" then
      error("the game cannot save a " .. keyKind .. " key at " .. path, 0)
    end
    local keyText = keyKind == "number" and number(key) or (keyKind == "string" and string.format("%q", key) or tostring(key))
    parts[#parts + 1] = "[" .. keyText .. "] = " .. write(item, open, path .. "." .. tostring(key))
  end
  open[value] = nil
  table.sort(parts)
  return "{\n" .. table.concat(parts, ",\n") .. "\n}"
end

function Saved.write(value)
  return write(value, {}, "IntrepidManagerDB")
end

function Saved.read(text)
  local chunk = assert(loadstring("return " .. text))
  setfenv(chunk, {})
  return chunk()
end

function Saved.roundTrip(value)
  return Saved.read(Saved.write(value))
end

return Saved
