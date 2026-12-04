--[[ Copyright (c) 2009 Peter "Corsix" Cawley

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
local needed_staff = { Nurse = 1, }

---@type RoomProperties
local room_properties = {
  id = "pharmacy",
  vip_must_visit = false,
  level_config_id = 11,
  class = "PharmacyRoom",
  name = _S.rooms_short.pharmacy,
  long_name = _S.rooms_long.pharmacy,
  tooltip = _S.tooltip.rooms.pharmacy,
  objects_additional = { "extinguisher", "radiator", "plant", "bin" },
  objects_needed = { pharmacy_cabinet = 1 },
  build_preview_animation = 5088,
  categories = {
    treatment = 4,
  },
  minimum_size = 4,
  wall_type = "white",
  floor_tile = 19,
  required_staff = needed_staff,
  maximum_staff = needed_staff,
  call_sound = "reqd012.wav",
}

class "PharmacyRoom" (Room)

---@class PharmacyRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): PharmacyRoom
local PharmacyRoom = _G["PharmacyRoom"] ---@type PharmacyRoom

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
function PharmacyRoom:PharmacyRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function PharmacyRoom:roomFinished()
  if self.hospital:countStaffOfCategory("Nurse", 1) == 0 then
    self.hospital:giveAdvice({ _A.room_requirements.pharmacy_need_nurse })
  end
  return Room.roomFinished(self)
end

function PharmacyRoom:commandEnteringPatient(patient)
  local staff = self.staff_member
  local cabinet, stf_x, stf_y = self.world:findObjectNear(patient, "pharmacy_cabinet")
  local pat_x, pat_y
  local orientation = cabinet.object_type.orientations[cabinet.direction]
  pat_x = stf_x - orientation.use_position[1] + orientation.use_position_secondary[1]
  pat_y = stf_y - orientation.use_position[2] + orientation.use_position_secondary[2]

  local layer3
  local patient_class = patient.humanoid_class
  if patient_class == "Standard Female Patient" or patient_class == "Transparent Female Patient" then
    -- Female patients cannot use flask colour 2, as in their idle animation,
    -- layer 3 item 2 is a bandage.
    layer3 = math.random(0, 1) * 4
  else
    layer3 = math.random(0, 2) * 2
  end

  patient:setNextAction(WalkAction(pat_x, pat_y))
  patient:queueAction(IdleAction():setDirection(cabinet.direction == "north" and "east" or "south"))

  staff:setNextAction(WalkAction(stf_x, stf_y))

  local after_use_pharmacy = --[[persistable:pharmacy_after_use]] function()
    --if we haven't tried to edit the room while she's animating, meander
    if #staff.action_queue == 1 then
      staff:setNextAction(MeanderAction())
    end
    if patient_class == "Invisible Patient" or patient_class == "Transparent Male Patient" then
      patient:setType "Standard Male Patient"
    elseif patient_class == "Transparent Female Patient" then
      patient:setType "Standard Female Patient"
    end
    self:dealtWithPatient(patient)
  end

  staff:queueAction(MultiUseObjectAction(cabinet, patient):setAfterUse(after_use_pharmacy)
      :setLayer3(layer3))

  return Room.commandEnteringPatient(self, patient)
end

return room_properties
