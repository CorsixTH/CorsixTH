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

local Window = cth_require("window")

--! Base class for 640x480px dialogs (fullscreen in original game resolution).
class "UIFullscreen" (Window)

---@class UIFullscreen: Window
---@overload fun(ui: UI): UIFullscreen
local UIFullscreen = _G["UIFullscreen"] ---@type UIFullscreen

---@param ui UI
function UIFullscreen:UIFullscreen(ui)
  self:Window()

  self.esc_closes = true
  self.ui = ui
  self.modal_class = "fullscreen"

  self.width = 640
  self.height = 480

  -- The border strips reach outside the window rectangle by 9px, so the
  -- render buffer (see Window:draw) must cover them too.
  self.buffer_margins = {left = 9, upper = 9, right = 9, lower = 9}

  self:onChangeResolution()
end

-- Cause all fullscreen windows to share a common saved window position.
function UIFullscreen:getSavedWindowPositionName()
  return "UIFullscreen"
end

function UIFullscreen:onChangeResolution()
  local app = self.ui.app
  local sw, sh = app.video:getRenderSize()
  local s = app.gfx:getUIScale()
  sw = sw / s
  sh = sh / s
  if sw > self.width or sh > self.height then
    if not self.border_sprites then
      self.border_sprites = app.gfx:loadSpriteTable("Bitmap", "aux_ui", true)
    end
  else
    self.border_sprites = nil
  end
  -- not draggable in actual fullscreen mode
  self.draggable = not not self.border_sprites

  local config = self.ui.app.runtime_config.window_position
  if config then
    config = config[self:getSavedWindowPositionName()]
    if config and config.x and config.y then
      return self:setPosition(config.x, config.y)
    end
  end

  self.x = math.floor((sw - self.width) / 2)

  -- NB: Bottom panel is 48 pixels high
  if sh > 480 + 48 then
    self.y = math.floor((sh - 48 - self.height) / 2)
  elseif app.config.height >= 480 then
    self.y = 0
  else
    self.y = math.floor((sh - self.height) / 2)
  end
end

--! Draw the border strips of the fullscreen window. Called from
--! Window:drawOwnContent with the window origin and scale already adapted
--! for buffered rendering when one is active.
--!param canvas (THRenderTarget) The canvas to draw on
--!param ox (number) Window origin x coordinate
--!param oy (number) Window origin y coordinate
--!param s (number) Scale factor
function UIFullscreen:drawBorders(canvas, ox, oy, s)
  if self.background then
    -- The window background (a raw bitmap) must be drawn into the same
    -- buffer as the border strips so that it covers the strips' inner
    -- transparent texels before the stretch.
    canvas:scale(s, "bitmap")
    self.background:draw(canvas, ox, oy)
    canvas:scale(1, "bitmap")
  end
  local sprites = self.border_sprites
  if not sprites then
    return
  end
  local draw = sprites.draw
  canvas:nonOverlapping(true)
  draw(sprites, canvas, 10, ox - 9 * s, oy - 9 * s, { scaleFactor = s })
  draw(sprites, canvas, 12, ox + 600 * s, oy - 9 * s, { scaleFactor = s })
  draw(sprites, canvas, 15, ox - 9 * s, oy + 440 * s, { scaleFactor = s })
  draw(sprites, canvas, 17, ox + 600 * s, oy + 440 * s, { scaleFactor = s })
  for loop_x = ox + 40 * s, ox + 560 * s, 40 * s do
    draw(sprites, canvas, 11, loop_x, oy - 9 * s, { scaleFactor = s })
    draw(sprites, canvas, 16, loop_x, oy + 480 * s, { scaleFactor = s })
  end
  for loop_y = oy + 40 * s, oy + 400 * s, 40 * s do
    draw(sprites, canvas, 13, ox - 9 * s, loop_y, { scaleFactor = s })
    draw(sprites, canvas, 14, ox + 640 * s, loop_y, { scaleFactor = s })
  end
  canvas:nonOverlapping(false)
end

function UIFullscreen:onMouseDown(button, x, y)
  local repaint = Window.onMouseDown(self, button, x, y)
  local s = TheApp.gfx:getUIScale()
  if button == "left" and not repaint and not (x >= 0 and y >= 0 and
      x < self.width * s and y < self.height * s) and self:hitTest(x, y) then
    return self:beginDrag(x, y)
  end
  return repaint
end

function UIFullscreen:hitTest(x, y)
  local s = TheApp.gfx:getUIScale()
  if x >= 0 and y >= 0 and x < self.width * s and y < self.height * s then
    return true
  end
  local sprites = self.border_sprites
  if not sprites then
    return false
  end
  if x < -9 * s or y < -9 * s or x >= self.width * s + 9 * s or y >= self.height * s + 9 * s then
    return false
  end
  if (0 <= x and x < self.width * s) or (0 <= y and y < self.height * s) then
    return true
  end

  return sprites.hitTest(sprites, 10, x + 9 * s,   y + 9 * s) or
         sprites.hitTest(sprites, 12, x - 600 * s, y + 9 * s) or
         sprites.hitTest(sprites, 15, x + 9 * s,   y - 440 * s) or
         sprites.hitTest(sprites, 17, x - 600 * s, y - 440 * s)
end

function UIFullscreen:afterLoad(old, new)
  Window.afterLoad(self, old, new)
  if old < 22 then
    self.draggable = not not self.border_sprites
  end
end

return UIFullscreen
