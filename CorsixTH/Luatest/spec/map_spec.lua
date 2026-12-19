--[[ Copyright (c) 2026 "catbalony"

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

require("corsixth")
require("class_test_base")
require("utility")
require("map")

local Map = _G["Map"]

describe("Map flags overlay", function()
it("marks avoided tiles whether or not they are passable", function()
    local sprites = {}
    local flags = {passable = true, avoidTile = true, thob = 0, roomId = 0}
    local map = setmetatable({
      width = 2,
      debug_flags = {[0] = flags},
      cell_outline = {draw = function(_, _, sprite)
        sprites[#sprites + 1] = sprite
      end},
    }, {__index = Map})
    map:_drawDebugTiles(nil, 0, 0, 0, 0)
    assert.same({27}, sprites)

    sprites = {}
    flags.passable = false
    map:_drawDebugTiles(nil, 0, 0, 0, 0)
    assert.same({27}, sprites)

    sprites = {}
    flags.avoidTile = false
    map:_drawDebugTiles(nil, 0, 0, 0, 0)
    assert.same({}, sprites)

    sprites = {}
    flags.passable = true
    map:_drawDebugTiles(nil, 0, 0, 0, 0)
    assert.same({3}, sprites)
  end)

  it("draws hospital and directional flags over an avoided yellow tile", function()
    local sprites = {}
    local map = setmetatable({
      width = 2, height = 2,
      debug_flags = {
        [0] = {
          passable = true, avoidTile = true, hospital = true,
          buildable = true, travelEast = true, travelSouth = true,
          thob = 0, roomId = 0,
        },
        [1] = {passable = true},
        [2] = {passable = true},
      },
      cell_outline = {draw = function(_, _, sprite)
        sprites[#sprites + 1] = sprite
      end},
    }, {__index = Map})

    map:_drawDebugTiles(nil, 0, 0, 0, 0)
    assert.same({27, 8, 9, 5, 6}, sprites)
  end)
end)
