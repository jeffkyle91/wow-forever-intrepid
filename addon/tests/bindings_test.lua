-- The key binding: IntrepidManager/Bindings.xml (the game reads it by itself) and the names and the function it needs from
-- IntrepidManager.lua. Whether the game shows it in Key Bindings can only be seen in the game. See AGENTS.md.

local PATH = "IntrepidManager/Bindings.xml"

-- The entry point loaded with stand-ins for the few client names it touches when it loads (as tests/main_test.lua does).
local function loadEntry()
  local env = setmetatable({
    print = function() end,
    SlashCmdList = {},
    CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end,
    C_AddOns = { GetAddOnMetadata = function() return "9.9.9" end },
  }, { __index = _G })
  local chunk = assert(loadfile("IntrepidManager/IntrepidManager.lua"))
  setfenv(chunk, env)
  chunk("IntrepidManager", {})
  return env
end

test("Bindings.xml is plain ASCII with LF line endings", function()
  local text = read_file(PATH)
  eq(string.find(text, "\r", 1, true), nil)
  eq(string.find(text, "[\128-\255]"), nil)
  eq(string.sub(text, -1), "\n")
end)

test("Bindings.xml has the header Intrepid Manager and one binding that calls the global toggle function", function()
  local text = read_file(PATH)
  is_true(string.find(text, "^<Bindings>\n") ~= nil)
  is_true(string.find(text, "</Bindings>\n$") ~= nil)
  local bindings = {}
  for attributes, body in string.gmatch(text, "<Binding%s+([^>]*)>(.-)</Binding>") do
    bindings[#bindings + 1] = { attributes = attributes, body = string.match(body, "^%s*(.-)%s*$") }
  end
  eq(#bindings, 1)
  eq(string.match(bindings[1].attributes, 'name="([^"]*)"'), "INTREPIDMANAGER_TOGGLE")
  eq(string.match(bindings[1].attributes, 'header="([^"]*)"'), "INTREPIDMANAGER")
  eq(bindings[1].body, "IntrepidManager_ToggleMain()")
end)

test("the game loads Bindings.xml by itself: the TOC does not list it", function()
  local toc = read_file("IntrepidManager/IntrepidManager.toc")
  eq(string.find(string.lower(toc), "bindings", 1, true), nil)
end)

test("IntrepidManager.lua names the header and the binding, and defines the function the binding calls", function()
  local env = loadEntry()
  eq(env.BINDING_HEADER_INTREPIDMANAGER, "Intrepid Manager")
  eq(env.BINDING_NAME_INTREPIDMANAGER_TOGGLE, "Open or close Intrepid Manager")
  eq(type(env.IntrepidManager_ToggleMain), "function")
end)
