--[[ Copyright (c) 2010 Peter "Corsix" Cawley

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

local function copy_north_to_south(t)
  t.south = t.north
  return t
end

local object = {
  id = "operating_table_b",
  class = "OperatingTable",
  thob = 12,
  name = _S.object.operating_table,
  tooltip = _S.tooltip.objects.operating_table,
  ticks = false,
  crashed_animation = 0,
  show_in_town_map = true,
  idle_animations = copy_north_to_south {
    north = 2310,
  },
  usage_animations = copy_north_to_south {
    north = {
      begin_use = { Surgeon = 2306 },
      begin_use_2 = { Surgeon = 2330 },
      in_use = { Surgeon = {4890, 2326} },
      finish_use = { Surgeon = 2334 },
      finish_use_2 = { Surgeon = 2342 },
    }
  },

  orientations = {
    north = {
      use_position = {0, 0},
      footprint = {},
    },
    east = {
      use_position = {0, 0},
      footprint = {},
    },
  },
}

local anim_mgr = TheApp.animation_manager
local kf1, kf2 = {0, 0}, {-0.7, -0.4}
anim_mgr:setStaffMarker({2306, 2342}, kf1)
anim_mgr:setStaffMarker(2330, kf1, kf2)
anim_mgr:setStaffMarker({4890, 2326}, kf2)
anim_mgr:setStaffMarker(2334, kf2, kf1)

return object
