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
local needed_staff = { Psychiatrist = 1, }

---@type RoomProperties
local room_properties = {
  id = "psych",
  vip_must_visit = false,
  level_config_id = 8,
  class = "PsychRoom",
  name = _S.rooms_short.psychiatric,
  long_name = _S.rooms_long.psychiatric,
  tooltip = _S.tooltip.rooms.psychiatry,
  objects_additional = { "extinguisher", "radiator", "plant", "bin", "bookcase", "skeleton" },
  objects_needed = { screen = 1, couch = 1, comfortable_chair = 1 },
  build_preview_animation = 924,
  categories = {
    treatment = 1,
    diagnosis = 8,
  },
  minimum_size = 5,
  wall_type = "white",
  floor_tile = 18,
  required_staff = needed_staff,
  maximum_staff = needed_staff,
  call_sound = "reqd003.wav",
}

class "PsychRoom" (Room)

---@class PsychRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): PsychRoom
local PsychRoom = _G["PsychRoom"] ---@type PsychRoom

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
function PsychRoom:PsychRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function PsychRoom:roomFinished()
  if self.hospital:countStaffOfCategory("Psychiatrist", 1) == 0 then
    self.hospital:giveAdvice({_A.room_requirements.psychiatry_need_psychiatrist})
  end
  return Room.roomFinished(self)
end

function PsychRoom:commandEnteringStaff(staff)
  self.staff_member = staff
  local obj, ox, oy = self.world:findFreeObjectNearToUse(staff, "bookcase", "near")
  if not obj then
    staff:setNextAction(MeanderAction())
  else
    staff:walkTo(ox, oy)
    staff:queueAction(UseObjectAction(obj))
    local num_meanders = math.random(2, 8)
    local loop_callback_meanders = --[[persistable:psych_meander_loop_callback]] function()
      num_meanders = num_meanders - 1
      if num_meanders == 0 then
        self:commandEnteringStaff(staff)
      end
    end
    staff:queueAction(MeanderAction():setLoopCallback(loop_callback_meanders))
  end
  return Room.commandEnteringStaff(self, staff, true)
end

function PsychRoom:commandEnteringPatient(patient)
  local staff = self.staff_member

  local obj, ox, oy = self.world:findObjectNear(patient, "couch")
  patient:walkTo(ox, oy)
  patient:queueAction(UseObjectAction(obj))

  local duration = math.random(16, 72)
  local bookcase, bx, by
  local --[[persistable:psych_loop_callback]] function loop_callback()
    if bookcase == nil then
      bookcase, bx, by = self.world:findObjectNear(staff, "bookcase")
    end
    if patient and patient.user_of and patient.user_of.object_type.id == "couch" then
      duration = duration - 1
    end
    if duration == 0 then
      if patient.diagnosed and patient.disease.id == "king_complex" then
        -- Diagnosed patients (Elvis) need to change clothes
        local after_use_screen = --[[persistable:psych_screen_after_use]] function()
          if self:getStaffMember() then
            self:getStaffMember():setNextAction(MeanderAction())
          end
          self:dealtWithPatient(patient)
        end

        obj, ox, oy = self.world:findObjectNear(patient, "screen")
        patient:walkTo(ox, oy)
        patient:queueAction(UseScreenAction(obj):setAfterUse(after_use_screen))
      else
        if self:getStaffMember() then
          self:getStaffMember():setNextAction(MeanderAction())
        end
        self:dealtWithPatient(patient)
      end
      return
    else
      if patient:getRoom() ~= self and self:getStaffMember() then
        self:getStaffMember():setNextAction(MeanderAction())
        return
      end
    end
    if bookcase and (duration % 10) == 0 and math.random(1, 2) == 1 then
      staff:walkTo(bx, by)
      staff:queueAction(UseObjectAction(bookcase))
      staff:queueAction(WalkAction(ox, oy))
      staff:queueAction(UseObjectAction(obj):setLoopCallback(loop_callback))
      duration = math.max(8, duration - 72)
    end
  end
  obj, ox, oy = self.world:findObjectNear(staff, "comfortable_chair")
  staff:walkTo(ox, oy)
  staff:queueAction(UseObjectAction(obj):setLoopCallback(loop_callback))

  return Room.commandEnteringPatient(self, patient)
end


return room_properties
