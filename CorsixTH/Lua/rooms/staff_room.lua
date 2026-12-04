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

---@type RoomProperties
local room_properties = {
  id = "staff_room",
  vip_must_visit = false,
  level_config_id = 25,
  class = "StaffRoom",
  name = _S.rooms_short.staffroom,
  long_name = _S.rooms_long.staffroom,
  tooltip = _S.tooltip.rooms.staffroom,
  objects_additional = { "extinguisher", "radiator", "plant", "sofa", "pool_table", "tv", "video_game" },
  objects_needed = { sofa = 1 },
  build_preview_animation = 5066,
  categories = {
    facilities = 1,
  },
  minimum_size = 4,
  wall_type = "green",
  floor_tile = 17,
  has_no_queue_dialog = true,
}

class "StaffRoom" (Room)

---@class StaffRoom: Room
---@overload fun(x: integer, y: integer, w: integer, h: integer, id: any, room_info: any, world: World, door: Object, door2: Object?): StaffRoom
local StaffRoom = _G["StaffRoom"] ---@type StaffRoom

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
function StaffRoom:StaffRoom(x, y, w, h, id, room_info, world, hospital, door, door2)
  self:Room(x, y, w, h, id, room_info, world, hospital, door, door2)
end

function StaffRoom:onHumanoidEnter(humanoid)
  self.humanoids[humanoid] = true
  self:tryAdvanceQueue()
  humanoid:setDynamicInfoText("")
  -- Other humanoids shouldn't be entering, so don't worry about them
  if class.is(humanoid, Staff) then
    -- Receptionists cannot enter, so we do not have to worry about them
    -- If it is a handyman and he is here to do a job, let him pass
    if not humanoid.on_call then
      humanoid:setNextAction(UseStaffRoomAction())
      self.door.queue.visitor_count = self.door.queue.visitor_count + 1
    end
  end
end

function StaffRoom:testStaffCriteria(criteria, extra_humanoid)
  -- The staff room always accept more tired staff members.
  if extra_humanoid then
    return true
  else
    return false
  end
end

return room_properties
