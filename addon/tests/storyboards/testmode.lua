-- Test mode's window (ui/TestPanel.lua): the leader's and a raider's. The window is the addon's real code; names invented.

return function(story)
  story.describe("Test mode",
    "For the group loot test. The leader (Officer Alt or higher) turns it on and off; every raider's window has one button that makes "
    .. "their own addon pass. Nobody's addon passes before they press it.")

  local function open(model, options)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs({ "ui/Kit", "ui/TestPanel" }) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    ns.UI.TestPanel.new(ns.UI.Kit.new(options or {}), { model = function() return model end }).show()
  end

  local rows = {
    { who = "Jorren Ashvale", class = "PALADIN", text = "Need, 4 sent", tone = "good" },
    { who = "Mirelle Dunmore", class = "MAGE", text = "passing, 4 sent", tone = "good" },
    { who = "Bram Tollet", class = "WARRIOR", text = "passing, 4 sent, 1 open", tone = "good" },
    { who = "Ness Coyle", class = "PRIEST", text = "not passing", tone = "warn" },
    { who = "Wren Calloway", class = "ROGUE", text = "no answer", tone = "warn" },
  }
  open({ title = "Test mode is off.", tone = "text", action = "on", enabled = true, rows = {}, officer = true })
  story.snap("The leader, before the test")
  open({ title = "Test mode is off.", tone = "text", action = "on", enabled = false, rows = {}, officer = true, note = "Ness Coyle is not in your guild." })
  story.snap("The leader, with somebody from outside the guild in the group")
  open({ title = "Test mode is on.", tone = "good", action = "off", enabled = true, rows = rows, officer = true })
  story.snap("The leader, while it is on: who is passing")
  open({ title = "Jorren Ashvale turned on test mode.", tone = "text", action = "pass", enabled = true, rows = {}, officer = false, asked = true })
  story.snap("A raider: it opened by itself")
  open({ title = "Passing on every roll. Don't click the roll windows.", tone = "good", action = "stop", enabled = true, rows = {}, officer = false, asked = true,
    note = "The game blocked it. Click Pass yourself." })
  story.snap("A raider who passes, and the game blocked one")
  open({ title = "Test mode is on.", tone = "good", action = "off", enabled = true, rows = rows, officer = true,
    note = "The loot method is not Group Loot: nobody rolls." }, { density = "roomy" })
  story.snap("The leader, roomy")
end
