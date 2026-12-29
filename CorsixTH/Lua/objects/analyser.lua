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

local util = require("utility")
local Object = cth_require("entities.object")

local function copy_north_to_south(t)
  t.south = t.north
  return t
end

---@type ObjectProperties
local object = {
  id = "analyser",
  thob = 41,
  research_category = "cure",
  research_fallback = 45,
  name = _S.object.atom_analyser,
  tooltip = _S.tooltip.objects.atom_analyser,
  ticks = true,
  class = "AtomAnalyser",
  build_preview_animation = 5092,
  show_in_town_map = true,
  idle_animations = {
    north = 2134,
    south = 2134,
  },
  usage_animations = copy_north_to_south {
    north = {
      in_use = {
        Doctor =  {4878, object_visible = true}
      },
    },
  },
  orientations = {
    north = {
      footprint = { {-1, -1}, {0, -1}, {1, -1}, {-1, 0}, {0, 0, only_passable = true}, {1, 0} },
      use_position = {0, 0},
    },
    east = {
      footprint = { {-1, -1}, {0, -1}, {-1, 0}, {0, 0, only_passable = true}, {-1, 1}, {0, 1} },
      use_position = {0, 0},
    },
  }
}

class "AtomAnalyser" (Object)

---@class AtomAnalyser: Object
---@overload fun(hospital: Hospital, object_type: any, x:integer, y:integer, direction: CompassDirection | integer, etc: string?): AtomAnalyser
local AtomAnalyser = _G["AtomAnalyser"] ---@type AtomAnalyser

---@param hospital Hospital The hospital owning the object.
---@param object_type any
---@param x integer X position of the object.
---@param y integer Y position of the object.
---@param direction (CompassDirection | integer) Direction of the object.
---@param etc (string?)
function AtomAnalyser:AtomAnalyser(hospital, object_type, x, y, direction, etc)
  self:Object(hospital, object_type, x, y, direction, etc)
end

function AtomAnalyser:getDrawingLayer()
  return util.DrawingLayers.AtomAnalyser
end

return object
