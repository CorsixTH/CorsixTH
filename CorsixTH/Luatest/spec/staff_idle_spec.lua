--[[ Copyright (c) 2026 Jan Bakalar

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

require("class_test_base")
require("corsixth")
require("utility")

require("entity")
require("entities.humanoid")
require("humanoid_action")
require("humanoid_actions.walk")
require("entities.humanoids.staff")

local Staff = _G["Staff"]
local WalkAction = _G["WalkAction"]

--[[ A doctor in the corridor whose last room is the training room (or the
  research department) counted as "going back there" and so was never free:
  no call for staff took him. Only the meander of a free doctor sends him
  back, so a doctor sent out of the training room while it was edited (or
  with no chair left) wandered for good, even with patients waiting in a
  GP's office that had no doctor. He is only busy while actually on his way
  in. ]]
describe("Staff:isIdle in the corridor", function()
  local function makeRoom(id)
    return {
      room_info = {id = id},
      door = {tile_x = 10, tile_y = 19},
      getEntranceXY = function() return 10, 20 end,
    }
  end

  local function makeDoctor(last_room, actions)
    local doctor = {
      hospital = {},
      last_room = last_room,
      action_queue = actions or {},
      getRoom = function() return nil end,
    }
    return setmetatable(doctor, {__index = Staff})
  end

  it("is free when wandering with the training room as his last room", function()
    local doctor = makeDoctor(makeRoom("training"), {{name = "meander"}})
    assert.is_true(doctor:isIdle())
  end)

  it("is free when wandering with the research department as his last room", function()
    local doctor = makeDoctor(makeRoom("research"), {{name = "walk", x = 3, y = 4}, {name = "meander"}})
    assert.is_true(doctor:isIdle())
  end)

  it("is busy while walking into the training room", function()
    local room = makeRoom("training")
    local doctor = makeDoctor(room, {WalkAction(10, 20):setIsEntering(true)})
    assert.is_false(doctor:isIdle())
  end)

  it("is free when his last room's door is off the map (the room edited or deleted)", function()
    local room = makeRoom("training")
    room.door = {}
    room.getEntranceXY = function() error("no door tile") end
    local doctor = makeDoctor(room, {WalkAction(10, 20):setIsEntering(true)})
    assert.is_true(doctor:isIdle())
    room.door = nil
    assert.is_true(doctor:isIdle())
  end)

  it("is free while walking into another room's door tile without entering", function()
    local doctor = makeDoctor(makeRoom("research"), {WalkAction(10, 20)})
    assert.is_true(doctor:isIdle())
  end)

  it("is free when his last room was an ordinary one", function()
    local doctor = makeDoctor(makeRoom("gp"), {{name = "meander"}})
    assert.is_true(doctor:isIdle())
  end)

  it("is busy on a call", function()
    local doctor = makeDoctor(nil, {{name = "meander"}})
    doctor.on_call = {}
    assert.is_false(doctor:isIdle())
  end)
end)
