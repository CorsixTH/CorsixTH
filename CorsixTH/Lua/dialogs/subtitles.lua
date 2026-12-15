--[[ Copyright (c) 2026 Fraggenard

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

local Window = cth_require("window")

--! First in, first out queue for concurrently displayed subtitles
class "SubtitleQueue"

---@class SubtitleQueue
---@overload fun(): SubtitleQueue
local SubtitleQueue = _G["SubtitleQueue"] ---@type SubtitleQueue

--! SubtitleQueue constructor
function SubtitleQueue:SubtitleQueue()
  self.count = 0
  self.subtitles = {}
end

--! Pushes subtitle text to the queue for display
--!param subtitle (string) Subtitle text to display
function SubtitleQueue:push(subtitle)
  table.insert(self.subtitles, subtitle)
  self.count = self.count + 1
end

--! Removes subtitle text at the top of the queue
function SubtitleQueue:pop()
  if self.subtitles[1] ~= nil then
    table.remove(self.subtitles, 1)
    self.count = self.count - 1
  end
end

--! Returns true if the queue is empty, false otherwise
function SubtitleQueue:isEmpty()
  return self.count == 0
end

--! UI display area for announcer subtitles
class "Subtitles" (Window)

---@class Subtitles: Window
---@overload fun(): Subtitles
local Subtitles = _G["Subtitles"] ---@type Subtitles

--! Subtitles constructor
function Subtitles:Subtitles()
  self:Window()
  self.x = 0
  self.y = 0
  self.white_font = TheApp.gfx:loadFontAndSpriteTable("QData", "Font01V", nil, nil, { apply_ui_scale = true })

  self.queue = SubtitleQueue()
end

local wilcard_cache = {}

--- Resolves subtitle name containing wildcard character from its associated variants
---@param name (string) Filename containing wildcard character to resolve
function Subtitles:resolveFilenameWildcard(name)
  if not name:find("*", 1, true) then
    return name
  end
  local subtitles = _S.subtitles
  if subtitles == nil then
    return
  end

  local list = wilcard_cache[name]
  if not list then
    list = {}
    wilcard_cache[name] = list

    local pattern = ("^" .. name:gsub("%*", ".*") .. "$"):upper()
    for filename in pairs(subtitles) do
      filename = filename .. ".wav"
      if filename:upper():find(pattern) then
        list[#list + 1] = filename
      end
    end
  end

  return list[1] and list[math.cosmetic_random(1, #list)]
end

--- Pushes an announcer audio file's associated subtitle text to the queue for display
---@param name (string) Filename of the announcer sound to display
---@return (integer?) Display time of the subtitle in ticks, or nil if it is not displayed
function Subtitles:queueSubtitle(name)
  if _S.subtitles ~= nil then
    local subtitleString = _S.subtitles[string.gsub(string.lower(name), ".wav", "")]
    if subtitleString ~= nil then
      --Second field of subtitle object is the subtitle's display lifetime, measured in ticks
      local duration = 280 -- ~5 seconds in ticks
      self.queue:push({subtitleString, duration})
      -- Subtitles are only drawn when enabled in the settings
      if TheApp.config.enable_announcer_subtitles then
        return duration
      end
    end
  end
end

function Subtitles:draw(canvas, x, y)
  Window.draw(self, canvas, x, y)
  local s = TheApp.gfx:getUIScale()

  if not self.queue:isEmpty() then
    if TheApp.config.enable_announcer_subtitles then
      local displayIndex = 1
      for _, subtitle in ipairs(self.queue.subtitles) do
        self.white_font:draw(canvas, subtitle[1], 5, (5 + 16 * s) * displayIndex, 0, 16)
        displayIndex = displayIndex + 1
      end
    end
  end
end

--- Subtitle area's tick handler
--- Removes a subtitle from the queue if it has reached its tick lifetime
function Subtitles:onTick()
  if not self.queue:isEmpty() then
    for _, subtitle in ipairs(self.queue.subtitles) do
      local subtitleLifetime = subtitle[2]
      if subtitleLifetime <= 1 then
        self.queue:pop()
      else
        subtitle[2] = subtitleLifetime - 1
      end
    end
  end
end

function Subtitles:afterLoad(old, new)
  self.queue = SubtitleQueue()
end

return Subtitles
