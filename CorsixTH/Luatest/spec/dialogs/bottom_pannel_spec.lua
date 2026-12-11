--[[ Copyright (c) 2018 Stephen E. Baker

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE. --]]

describe("Bottom Panel:", function()
  local bottom_panel;
  local mock_canvas;
  local font;
  local default_hotkeys
  math.round = function(input)
    return math.floor(input + 0.5)
  end

  setup(function()
    require("corsixth")
    require("class_test_base")
    require("TH")
    require('utility')

    require("window")
    require("dialogs/bottom_panel")
    require("dialogs/message")
    default_hotkeys = require("config_finder").hotkeys_defaults()
  end)

  before_each(function()
    TheApp.world.gameLog = function() end

    font = {
      draw = function() end,
      drawWrapped = function() end,
    }
    TheApp.gfx.loadFontAndSpriteTable = function() return font end

    local mock_ui = {}
    mock_ui.app = _G['TheApp']
    mock_ui.addKeyHandler = function() end

    mock_canvas = {}

    bottom_panel = UIBottomPanel(mock_ui)

    mock(font, 'draw')
    mock(font, 'drawWrapped')
    mock(TheApp.world, 'gameLog')
    TheApp.hotkeys = default_hotkeys
  end)

  it("Set nil dynamic info", function()
    bottom_panel:setDynamicInfo(nil)
    bottom_panel:drawDynamicInfo(mock_canvas, 0, 0)

    assert.stub(TheApp.world.gameLog).was_not.called_with(TheApp.world, "Dynamic info is missing text!")
  end)

  it("Set dynamic info without text", function()
    local dynamic_info = {}

    bottom_panel:setDynamicInfo(dynamic_info)
    bottom_panel:drawDynamicInfo(mock_canvas, 0, 0)

  assert.stub(TheApp.world.gameLog).was.called_with(TheApp.world, "Dynamic info is missing text!")
  end)

  it("Set dynamic info with text", function()
    local dynamic_info = { text = { "test text" } }

    bottom_panel:setDynamicInfo(dynamic_info)
    bottom_panel:drawDynamicInfo(mock_canvas, 0, 0)

    assert.stub(TheApp.world.gameLog).was_not.called_with(TheApp.world, "Dynamic info is missing text!")
    assert.stub(font.drawWrapped).was.called_with(font, mock_canvas, "test text", 20, 10, 240)
  end)

  it("Show the icon of a given queued message", function()
    local function icon() return {setXLimit = function() end} end
    local win, later = icon(), icon()
    bottom_panel.ui.playSound = function() end
    bottom_panel.message_queue = {{drawer_icon = win}, {drawer_icon = later}}

    -- The given one, not the last one queued.
    assert.equal(win, bottom_panel:showMessageIcon(win))
    assert.same({win}, bottom_panel.message_windows)
    assert.equal(1, #bottom_panel.message_queue)
    assert.equal(later, bottom_panel.message_queue[1].drawer_icon)
    -- Shown already, or gone.
    assert.equal(win, bottom_panel:showMessageIcon(win))
    assert.same({win}, bottom_panel.message_windows)
    assert.is_nil(bottom_panel:showMessageIcon(icon()))
  end)

  describe("Message deadlines:", function()
    -- A drawer icon that counts how often its deadline was counted down.
    local function queueMessage(msg_type)
      local icon = {type = msg_type, count_downs = 0, extra_hours = 0}
      icon.setXLimit = function() end
      icon.onWorldTick = function() end
      icon.countDown = function(self) self.count_downs = self.count_downs + 1 end
      icon.extendDeadline = function(self, hours)
        self.extra_hours = self.extra_hours + hours
      end
      local queue = bottom_panel.message_queue
      queue[#queue + 1] = {type = msg_type, drawer_icon = icon}
      return icon
    end

    local function started()
      local list = {}
      for _, fax_msg in ipairs(bottom_panel.message_queue) do
        if fax_msg.started then list[#list + 1] = fax_msg.drawer_icon end
      end
      return list
    end

    before_each(function()
      bottom_panel.ui.playSound = function() end
    end)

    it("The door shows nothing before a game hour makes a message ready", function()
      local icon = queueMessage("report")
      for _ = 1, 100 do bottom_panel:_messageDoorTick() end
      assert.same({}, bottom_panel.message_windows)

      bottom_panel:onWorldTick()
      assert.same({icon}, started())
      for _ = 1, 100 do bottom_panel:_messageDoorTick() end
      assert.same({icon}, bottom_panel.message_windows)
      assert.equal(0, #bottom_panel.message_queue)
    end)

    it("A ready message counts down game hours, not door ticks", function()
      local icon = queueMessage("emergency")
      bottom_panel:onWorldTick() -- ready, its deadline starts now
      assert.equal(0, icon.count_downs)
      bottom_panel:onWorldTick()
      bottom_panel:onWorldTick()
      assert.equal(2, icon.count_downs)
      -- Once shown, the icon counts down itself (UIMessage:onWorldTick).
      for _ = 1, 100 do bottom_panel:_messageDoorTick() end
      bottom_panel:onWorldTick()
      assert.equal(2, icon.count_downs)
    end)

    it("A message gets 7 more hours for the door once, when it gets ready", function()
      local icon = queueMessage("emergency")
      local waiting = queueMessage("emergency")
      bottom_panel:onWorldTick()
      assert.equal(7, icon.extra_hours)
      bottom_panel:onWorldTick()
      assert.equal(7, icon.extra_hours)
      assert.equal(0, waiting.extra_hours)
    end)

    it("Only a deadline of more than 0 hours gets more hours", function()
      local function extended(timer)
        local message = {timer = timer}
        UIMessage.extendDeadline(message, 7)
        return message.timer
      end
      assert.equal(807, extended(800))
      assert.equal(0, extended(0))
      assert.is_nil(extended(nil))
    end)

    it("At most five messages are ready or shown, one of each type", function()
      local report1 = queueMessage("report")
      local report2 = queueMessage("report")
      local emergency = queueMessage("emergency")
      local disease = queueMessage("disease")
      local information = queueMessage("information")
      local personality = queueMessage("personality")
      local strike = queueMessage("strike")
      bottom_panel:onWorldTick()
      assert.same({report1, emergency, disease, information, personality}, started())

      -- The first report is answered: the second one may come, still five.
      bottom_panel:deleteMessage(nil, report1)
      bottom_panel:onWorldTick()
      assert.same({report2, emergency, disease, information, personality}, started())
      assert.equal(0, report2.count_downs)
      assert.equal(1, emergency.count_downs)
      assert.equal(0, strike.count_downs)
    end)

    it("Shown messages count towards the five", function()
      for i = 1, 5 do
        bottom_panel.message_windows[i] = {type = "type" .. i}
      end
      local icon = queueMessage("report")
      bottom_panel:onWorldTick()
      assert.same({}, started())
      assert.equal(0, icon.count_downs)
    end)

    it("A message removed by another one's choice is not counted down", function()
      local first = queueMessage("report")
      local second = queueMessage("emergency")
      bottom_panel:onWorldTick()
      first.countDown = function() bottom_panel:deleteMessage(nil, second) end
      bottom_panel:onWorldTick()
      assert.equal(0, second.count_downs)
      assert.same({first}, started())
    end)
  end)
end)
