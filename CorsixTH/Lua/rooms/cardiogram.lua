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

local room = {}
room.id = "cardiogram"
room.vip_must_visit = false
room.level_config_id = 12
room.class = "CardiogramRoom"
room.name = _S.rooms_short.cardiogram
room.long_name = _S.rooms_long.cardiogram
room.tooltip = _S.tooltip.rooms.cardiogram
room.objects_additional = { "extinguisher", "radiator", "plant", "bin" }
room.objects_needed = { cardio = 1, screen = 1 }
room.build_preview_animation = 918
room.categories = {
  diagnosis = 3,
}
room.minimum_size = 4
room.wall_type = "yellow"
room.floor_tile = 19
room.required_staff = {
  Doctor = 1,
}
room.maximum_staff = room.required_staff
room.call_sound = "reqd001.wav"
room.handyman_call_sound = "maint010.wav"

class "CardiogramRoom" (Room)

---@class CardiogramRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): CardiogramRoom
local CardiogramRoom = _G["CardiogramRoom"] ---@type CardiogramRoom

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
function CardiogramRoom:CardiogramRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function CardiogramRoom:commandEnteringPatient(patient)
  local screen, sx, sy = self.world:findObjectNear(patient, "screen")
  patient:walkTo(sx, sy)

  local screen_after_use = --[[persistable:cardiogram_screen_after_use1]] function()
    local staff = self.staff_member
    local cardio, cx, cy = self.world:findObjectNear(patient, "cardio")
    staff:walkTo(cardio:getSecondaryUsageTile())
    local staff_idle = IdleAction()
    staff:queueAction(staff_idle)
    patient:walkTo(cx, cy)

    local timer = 6
    local phase = -2
    local cardio_loop_callback = --[[persistable:cardiogram_cardio_loop_callback]] function(action)
      if not action.on_interrupt then
        action.prolonged_usage = false
        patient.num_animation_ticks = 1
        return
      end
      timer = timer - 1
      if timer == 0 then
        phase = phase + 1
        if phase == 3 then
          action.prolonged_usage = false
        else
          patient.num_animation_ticks = 3 - math.abs(phase)
        end
        timer = 6
      else
        action.secondary_anim = 1030
      end
    end

    local cardio_after_use = --[[persistable:cardiogram_cardio_after_use]] function()
      if #staff.action_queue == 1 then
        staff:setNextAction(MeanderAction())
      else
        staff:finishAction(staff_idle)
      end
    end

    patient:queueAction(MultiUseObjectAction(cardio, staff):setMustHappen(false)
        :setProlongedUsage(true):setLoopCallback(cardio_loop_callback):setAfterUse(cardio_after_use))
    patient:queueAction(WalkAction(sx, sy):setIsLeaving(true):setMustHappen(false):disableTruncate())

    local leaving_after_use = --[[persistable:cardiogram_screen_after_use2]] function()
      if #patient.action_queue == 1 then
        self:dealtWithPatient(patient)
      end
    end
    patient:queueAction(UseScreenAction(screen):setIsLeaving(true):setMustHappen(true):setAfterUse(leaving_after_use))
  end

  patient:queueAction(UseScreenAction(screen):setAfterUse(screen_after_use))
  return Room.commandEnteringPatient(self, patient)
end

function CardiogramRoom:makeHumanoidLeave(humanoid)
  self:makeHumanoidDressIfNecessaryAndThenLeave(humanoid)
end

function CardiogramRoom:onHumanoidLeave(humanoid)
  if self.staff_member == humanoid then
    self.staff_member = nil
  end
  Room.onHumanoidLeave(self, humanoid)
end

function CardiogramRoom:shouldHavePatientReenter(patient)
  return not patient:isLeaving()
end

return room
