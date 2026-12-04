--[[ Copyright (c) 2009 Manuel König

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

local Room = _G['Room'] ---@type Room

---@type StaffRequirements
local needed_staff = { Doctor = 1, }

---@type RoomProperties
local room_properties = {
  id = "blood_machine",
  vip_must_visit = false,
  level_config_id = 15,
  class = "BloodMachineRoom",
  name = _S.rooms_short.blood_machine,
  long_name = _S.rooms_long.blood_machine,
  tooltip = _S.tooltip.rooms.blood_machine,
  objects_additional = { "extinguisher", "radiator", "plant", "bin" },
  objects_needed = { blood_machine = 1 },
  build_preview_animation = 5094,
  categories = {
    diagnosis = 6,
  },
  minimum_size = 4,
  wall_type = "yellow",
  floor_tile = 19,
  required_staff = needed_staff,
  maximum_staff = needed_staff,
  call_sound = "reqd006.wav",
  handyman_call_sound = "maint015.wav"
}

class "BloodMachineRoom" (Room)

---@class BloodMachineRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): BloodMachineRoom
local BloodMachineRoom = _G["BloodMachineRoom"] ---@type BloodMachineRoom

---@param x integer X position of the base corner of the room.
---@param y integer Y Position of the base corner of the room.
---@param w integer Width of the room.
---@param h integer Height of the room.
---@param id any ID of the room.
---@param room_info any
---@param world World World object
---@param hospital Hospital Hospital owning the room.
---@param door Object  Primary door for room
---@param door2 Object? Optional secondary door (e.g. swing doors)
function BloodMachineRoom:BloodMachineRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function BloodMachineRoom:commandEnteringPatient(patient)
  local staff = self.staff_member
  local machine, stf_x, stf_y = self.world:findObjectNear(patient, "blood_machine")
  local pat_x, pat_y = machine:getSecondaryUsageTile()

  staff:setNextAction(WalkAction(stf_x, stf_y))
  patient:setNextAction(WalkAction(pat_x, pat_y))
  patient:queueAction(IdleAction():setDirection(machine.direction == "north" and "west" or "north"))

  local length = math.random(2, 4)
  local loop_callback = --[[persistable:blood_machine_loop_callback]] function(action)
    if length <= 0 then
      action.prolonged_usage = false
    end
    length = length - 1
  end

  local after_use = --[[persistable:blood_machine_after_use]] function()
    staff:setNextAction(MeanderAction())
    self:dealtWithPatient(patient)
  end

  staff:queueAction(MultiUseObjectAction(machine, patient):setProlongedUsage(true)
      :setInvisiblePhaseSpan({-3, 3}):setLoopCallback(loop_callback):setAfterUse(after_use))

  return Room.commandEnteringPatient(self, patient)
end

return room_properties
