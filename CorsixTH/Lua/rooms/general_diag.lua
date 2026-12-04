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
local needed_staff = {Doctor = 1}

---@type RoomProperties
local room_properties = {
  id = "general_diag",
  vip_must_visit = false,
  level_config_id = 27,
  class = "GeneralDiagRoom",
  name = _S.rooms_short.general_diag,
  long_name = _S.rooms_long.general_diag,
  tooltip = _S.tooltip.rooms.general_diag,
  objects_additional = { "extinguisher", "radiator", "plant", "bin" },
  objects_needed = { screen = 1, crash_trolley = 1 },
  build_preview_animation = 916,
  categories = {
    diagnosis = 2,
  },
  minimum_size = 5,
  wall_type = "green",
  floor_tile = 21,
  required_staff = needed_staff,
  maximum_staff = needed_staff,
  call_sound = "reqd021.wav",
}

class "GeneralDiagRoom" (Room)

---@class GeneralDiagRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): GeneralDiagRoom
local GeneralDiagRoom = _G["GeneralDiagRoom"] ---@type GeneralDiagRoom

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
function GeneralDiagRoom:GeneralDiagRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function GeneralDiagRoom:commandEnteringPatient(patient)
  local screen, sx, sy = self.world:findObjectNear(patient, "screen")
  -- Patient walks to screen
  patient:walkTo(sx, sy)

  local after_use_screen1 = --[[persistable:general_diag_screen_after_use1]] function()
    local after_use_screen2 = --[[persistable:general_diag_screen_after_use2_next]] function() end
    local staff = self:getStaffMember()
    if staff then
      local trolley, cx, cy = self.world:findObjectNear(patient, "crash_trolley")

      -- Doctor walks to trolley
      local ox, oy = trolley:getSecondaryUsageTile()
      local staff_prepare = WalkAction(ox, oy)
          :setMustHappen(true)
          :disableTruncate()
          :setUninterruptible(true)
      staff:setNextAction(staff_prepare)

      -- Doctor waits for patient near trolley
      local staff_idle = IdleAction()
          :setMustHappen(true)
          :disableTruncate()
          :setUninterruptible(true)
      staff:queueAction(staff_idle)

      -- Patient walks to trolley
      local go_to_trolley = WalkAction(cx, cy)
          :setMustHappen(true)
          :disableTruncate()
      patient:queueAction(go_to_trolley)

      local after_use_trolley = --[[persistable:general_diag_trolley_after_use]] function()
        -- Release doctor after procedure and finish his IdleAction() near trolley
        staff:queueAction(MeanderAction())
        staff:finishAction(staff_idle)
      end

      -- Patient uses trolley (trolly animation with patient and doctor)
      local use_trolley = MultiUseObjectAction(trolley, staff)
          :disableTruncate()
          :setMustHappen(true)
          :setProlongedUsage(false)
          :setAfterUse(after_use_trolley)
      patient:queueAction(use_trolley)

      -- Patient walks back to screen
      local go_to_screen2 = WalkAction(sx, sy)
          :setIsLeaving(true)
          :setMustHappen(true)
          :disableTruncate()
      patient:queueAction(go_to_screen2)

      after_use_screen2 = --[[persistable:general_diag_screen_after_use2]] function()
        if #patient.action_queue == 1 then
          self:dealtWithPatient(patient)
        end
      end
    else
      -- Patient didn't get served
      self:makeHumanoidLeave(patient)
      patient:queueAction(SeekRoomAction(self.room_info.id))
    end

    -- Patient dresses back to their clothes
    local dress_back = UseScreenAction(screen)
        :setIsLeaving(true)
        :setMustHappen(true)
        :setAfterUse(after_use_screen2)
    patient:queueAction(dress_back)
  end

  -- Patient undresses for procedure
  local undress = UseScreenAction(screen):setAfterUse(after_use_screen1)
  patient:queueAction(undress)

  return Room.commandEnteringPatient(self, patient)
end

function GeneralDiagRoom:makeHumanoidLeave(humanoid)
  self:makeHumanoidDressIfNecessaryAndThenLeave(humanoid)
end

function GeneralDiagRoom:shouldHavePatientReenter(patient)
  return not patient:isLeaving()
end

return room_properties
