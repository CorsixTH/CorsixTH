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

local function copy_north_to_south(t)
  t.south = t.north
  return t
end

---@type MachineProperties
local object = {
  id = "inflator",
  thob = 9,
  research_category = "cure",
  research_fallback = 2,
  name = _S.object.inflator,
  tooltip = _S.tooltip.objects.inflator,
  ticks = false,
  build_preview_animation = 908,
  default_strength = 10,
  crashed_animation = 3362,
  show_in_town_map = true,
  smoke_animation = 3424,
  idle_animations = copy_north_to_south {
    north = 572,
  },
  multi_usage_animations = {
    ["Standard Male Patient - Doctor"] = copy_north_to_south {
      north = {
        begin_use   = 464, -- Patient invited onto machine
        begin_use_2 = 478, -- Doctor pops patient's head
        begin_use_3 = 482, -- Doctor moves to other side of machine
        in_use      = 496, -- Doctor re-inflates head (do not loop)
        finish_use  = 576, -- Patients walks off machine
      },
    },
  },
  usage_animations = copy_north_to_south {
    north = {in_use = {["Handyman"] = 3480}}
  },

  orientations = {
    north = {
      handyman_position = {1, -1},
      use_position = {0, 1},
      use_position_secondary = {-1, 1},
      finish_use_position = {1, 0},
      finish_use_position_secondary = {1, -1},
      footprint = { {-1, -1}, {0, -1, need_north_side = true}, {1, -1, only_passable = true},
                    {-1, 0}, {0, 0}, {1, 0, only_passable = true},
                    {-1, 1, only_passable = true}, {0, 1, only_passable = true}, {1, 1, only_passable = true} },
      smoke_position = {0, 0},
    },
    east = {
      handyman_position = {-1, 1},
      use_position = {1, 0},
      use_position_secondary = {1, -1},
      finish_use_position = {0, 1},
      finish_use_position_secondary = {-1, 1},
      footprint = { {-1, -1}, {0, -1}, {1, -1, only_passable = true},
                    {-1, 0, need_west_side = true}, {0, 0}, {1, 0, only_passable = true},
                    {-1, 1, only_passable = true}, {0, 1, only_passable = true}, {1, 1, only_passable = true} },
      smoke_position = {0, 0},
    },
  },
}

local anim_mgr = TheApp.animation_manager
local kf1, kf2 = {0, 1}, {0, 0}
anim_mgr:setPatientMarker(object.multi_usage_animations["Standard Male Patient - Doctor"].north.begin_use, 0, kf1, 5, kf2)
kf1, kf2 = {0, 0}, {1, 0}
anim_mgr:setPatientMarker(object.multi_usage_animations["Standard Male Patient - Doctor"].north.finish_use, 1, kf1, 11, kf2)
anim_mgr:setPatientMarker(object.idle_animations.north, {-0.9, -1.0})

anim_mgr:setStaffMarker(object.usage_animations.north.in_use.Handyman, {59, -3, "px"})
anim_mgr:setStaffMarker(object.usage_animations.south.in_use.Handyman, {59, -3, "px"})

return object
