--[[ Copyright (c) 2009 Edvin "Lego3" Linge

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
  id = "slack_tongue",
  vip_must_visit = false,
  level_config_id = 20,
  class = "SlackTongueRoom",
  name = _S.rooms_short.tongue_clinic,
  long_name = _S.rooms_long.tongue_clinic,
  tooltip = _S.tooltip.rooms.tongue_clinic,
  objects_additional = { "extinguisher", "radiator", "plant", "bin" },
  objects_needed = { slicer = 1 },
  build_preview_animation = 932,
  categories = {
    clinics = 2,
  },
  minimum_size = 4,
  wall_type = "blue",
  floor_tile = 17,
  required_staff = needed_staff,
  maximum_staff = needed_staff,
  call_sound = "reqd005.wav",
  handyman_call_sound = "maint004.wav",
}

class "SlackTongueRoom" (Room)

---@class SlackTongueRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): SlackTongueRoom
local SlackTongueRoom = _G["SlackTongueRoom"] ---@type SlackTongueRoom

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
function SlackTongueRoom:SlackTongueRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function SlackTongueRoom:commandEnteringPatient(patient)
  local staff = self.staff_member
  local slicer, pat_x, pat_y = self.world:findObjectNear(patient, "slicer")
  local stf_x, stf_y = slicer:getSecondaryUsageTile()

  staff:setNextAction(WalkAction(stf_x, stf_y))
  staff:queueAction(IdleAction():setDirection(slicer.direction == "north" and "east" or "south"))

  patient:setNextAction(WalkAction(pat_x, pat_y))

  local after_use_slack_tongue = --[[persistable:slack_tongue_after_use]] function()
    if patient:isType("Slack Male Patient") then
      patient:setType "Standard Male Patient" -- Change to normal head
    else
      patient:setLayer(0, patient.layers[0] - 8) -- Change to normal head
    end
    -- if no other actions for staff member meander in room
    if #staff.action_queue == 1 then
      staff:setNextAction(MeanderAction())
    else
      staff:finishAction(staff:getCurrentAction())
    end
    self:dealtWithPatient(patient)
  end

  patient:queueAction(MultiUseObjectAction(slicer, staff):setAfterUse(after_use_slack_tongue))
  return Room.commandEnteringPatient(self, patient)
end

return room_properties
