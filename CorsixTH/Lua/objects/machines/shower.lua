--[[ Copyright (c) 2010 Manuel "Roujin" Wolf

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
  id = "shower",
  thob = 54,
  research_category = "cure",
  research_fallback = 6,
  name = _S.object.shower,
  tooltip = _S.tooltip.objects.shower,
  ticks = false,
  build_preview_animation = 5100,
  default_strength = 10,
  crashed_animation = 3380,
  show_in_town_map = true,
  smoke_animation = 3448,
  idle_animations = copy_north_to_south {
    north = 2014,
  },

  usage_animations = copy_north_to_south {
    north = {
      begin_use  = {
        ["Standard Male Patient"] = 2018,
        ["Standard Female Patient"] = 2852,
        ["Handyman"] = 3534,
      },
      in_use  = {
        ["Standard Male Patient"] = 2150,
        ["Standard Female Patient"] = 2856,
        ["Handyman"] = 3538,
      },
      finish_use  = {
        ["Standard Male Patient"] = 2026,
        ["Standard Female Patient"] = 2860,
        ["Handyman"] = 3542,
      },
    },
  },

  orientations = {
    north = {
      use_position = {-1, 1},
      footprint = { {-2, -2, complete_cell = true}, {-1, -2, complete_cell = true}, {0, -2},
                    {-2, -1, complete_cell = true}, {-1, -1, complete_cell = true}, {0, -1, complete_cell = true},
                    {-2,  0, complete_cell = true}, {-1,  0, complete_cell = true}, {0,  0, complete_cell = true},
                    {-1,  1, only_passable = true}, },
      render_attach_position = {-1, 0},
      smoke_position = {0, 0},
    },
    east = {
      use_position = {1, -1},
      footprint = { {-2, -2, complete_cell = true}, {-1, -2, complete_cell = true}, {0, -2, complete_cell = true},
                    {-2, -1, complete_cell = true}, {-1, -1, complete_cell = true},
                    {0, -1, complete_cell = true}, {1, -1, only_passable = true},
                    {-2,  0}, {-1,  0, complete_cell = true}, {0,  0, complete_cell = true}, },
      render_attach_position = {-1, 0},
      smoke_position = {0, 0},
    },
  },
}

return object
