--[[ Copyright (c) 2026 Jan Bakalar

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

require("class_test_base")
require("earthquake")

local Earthquake = _G["Earthquake"]

describe("Earthquake:tick", function()
  -- An active earthquake in a world at Speed Up (8 game hours per tick). The
  -- player's hospital writes down each earthquake effect with the number of
  -- the call it came in.
  local function makeQuake(fields)
    local log = {}
    local calls = 0
    local hospital = {
      patients = {},
      tickEarthquake = function(_, stage) log[#log + 1] = calls .. " " .. stage end,
    }
    local world = {
      hours_per_tick = 8,
      rooms = {},
      getLocalPlayerHospital = function() return hospital end,
    }
    local quake = {world = world, active = true, size = 3, remaining_damage = 3,
        damage_timer = 16, warning_timer = 600}
    for k, v in pairs(fields or {}) do quake[k] = v end
    setmetatable(quake, {__index = Earthquake})
    local function tick(play_sound)
      calls = calls + 1
      quake:tick(play_sound)
    end
    return quake, log, tick
  end

  local function stagesOf(log, stage)
    local found = {}
    for _, entry in ipairs(log) do
      if entry:find(" " .. stage .. "$") then found[#found + 1] = entry end
    end
    return found
  end

  it("shakes for 25 game hours of warning and again from game hour 601", function()
    local _, log, tick = makeQuake()

    for _ = 1, 601 do tick(false) end

    assert.same({"1 warning_start"}, stagesOf(log, "warning_start"))
    assert.same({"26 end"}, stagesOf(log, "end"))
    local shakes = stagesOf(log, "small_damage")
    assert.are.equal(26, #shakes)
    assert.are.equal("25 small_damage", shakes[25])
    assert.are.equal("601 small_damage", shakes[26])
  end)

  it("does damage every 16 game hours, whatever the speed", function()
    local quake, _, tick = makeQuake({warning_timer = 0})

    for _ = 1, 15 do tick(false) end
    assert.are.equal(3, quake.remaining_damage)
    tick(false)
    assert.are.equal(2, quake.remaining_damage)
    for _ = 1, 16 do tick(false) end
    assert.are.equal(1, quake.remaining_damage)
  end)

  it("plays the sound only when asked to", function()
    local _, log, tick = makeQuake({warning_timer = 0})

    tick(true)
    tick(false)
    tick(false)

    assert.same({"1 sound"}, stagesOf(log, "sound"))
    assert.are.equal(3, #stagesOf(log, "small_damage") + #stagesOf(log, "large_damage"))
  end)
end)
