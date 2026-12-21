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

---@type ObjectProperties
local object = {
  id = "couch",
  thob = 18,
  research_category = "diagnosis",
  name = _S.object.couch,
  tooltip = _S.tooltip.objects.couch,
  ticks = false,
  build_preview_animation = 5064,
  idle_animations = copy_north_to_south {
    north = 2540,
  },
  usage_animations = copy_north_to_south {
    north = {
      begin_use = {
        ["Elvis Patient"          ] = 1014,
        ["Standard Male Patient"  ] = 2528,
        ["Standard Female Patient"] = 3180,
      },
      in_use = {
        ["Elvis Patient"          ] =  942,
        ["Standard Male Patient"  ] = 2536,
        ["Standard Female Patient"] = 3330,
      },
      finish_use = {
        ["Elvis Patient"          ] =  938,
        ["Standard Male Patient"  ] = 2532,
        ["Standard Female Patient"] = 3326,
      },
    },
  },
  orientations = {
    north = {
      footprint = { {-1, -1, complete_cell = true}, {-1, 0, complete_cell = true}, {0, -1, only_passable = true}, {0, 0, only_passable = true} },
      render_attach_position = {-1, 0},
    },
    east = {
      footprint = { {-1, -1, complete_cell = true}, {-1, 0, only_passable = true}, {0, -1, complete_cell = true}, {0, 0, only_passable = true} }
    },
  }
}

return object
