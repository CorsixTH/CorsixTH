--[[ Copyright (c) 2013 Alan Woolley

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
local UIResizable = cth_require("dialogs.resizable")

--! Options window used in the main menu and ingame.
class "UIUpdate" (UIResizable)

---@class UIUpdate: UIResizable
---@overload fun(ui: UI, this_version: string, new_version: string, brief_description: string, download_url: string): UIUpdate
local UIUpdate = _G["UIUpdate"] ---@type UIUpdate

---@type THRgba
local col_bg = {
  red = 154,
  green = 146,
  blue = 198,
}

---@type THRgba
local col_old_version = {
  red = 255,
  green = 0,
  blue = 0,
}

---@type THRgba
local col_new_version = {
  red = 0,
  green = 255,
  blue = 0,
}

---@type THRgba
local col_shadow = {
  red = 134,
  green = 126,
  blue = 178,
}

---@type THRgba
local col_caption = {
  red = 174,
  green = 166,
  blue = 218,
}

---@param ui UI
---@param this_version string
---@param new_version string
---@param brief_description string
---@param download_url string
function UIUpdate:UIUpdate(ui, this_version, new_version, brief_description, download_url)
  self:UIResizable(ui, 320, 320, col_bg)

  local app = ui.app
  self.modal_class = "main"
  self.on_top = true
  self.esc_closes = true
  self.resizable = false
  self:setDefaultPosition(0.5, 0.25)
  self.default_button_sound = "selectx.wav"
  self.description_text = brief_description
  self.app = app
  self.white_font = app.gfx:loadFontAndSpriteTable("QData", "Font01V", nil, nil, { apply_ui_scale = true })
  self.download_url = download_url

  self:addBevelPanel(20, 50, 140, 20, col_shadow, col_bg, col_bg)
    :setLabel(_S.update_window.current_version).lowered = true
  self:addBevelPanel(20, 70, 140, 20, col_shadow, col_bg, col_bg)
    :setLabel(_S.update_window.new_version).lowered = true

  self:addBevelPanel (160,50,140,20, col_old_version, col_bg, col_bg):setLabel(this_version)
  self:addBevelPanel (160,70,140,20, col_new_version, col_bg, col_bg):setLabel(new_version)

  -- Title
  self:addBevelPanel(80, 10, 160, 20, col_caption):setLabel(_S.update_window.caption)
    .lowered = true

  -- Download button
  self:addBevelPanel(20, 225, 280, 40, col_bg):setIcon("download"):setLabel(_S.update_window.download)
    :makeButton(0, 0, 280, 40, nil, self.buttonDownload):setTooltip(_S.tooltip.update_window.download)

  -- Ignore button
  self:addBevelPanel(20, 270, 280, 40, col_bg):setIcon("close"):setLabel(_S.update_window.ignore)
    :makeButton(0, 0, 280, 40, nil, self.buttonIgnore):setTooltip(_S.tooltip.update_window.ignore)
end

function UIUpdate:draw(canvas, x, y)
  -- Draw window components
  UIResizable.draw(self, canvas, x, y)

  local s = TheApp.gfx:getUIScale()

  -- Draw description
  x, y = self.x * s + x, self.y * s + y
  self.white_font:drawWrapped(canvas, self.description_text, x + 20 * s, y + 100 * s, (self.width - 20) * s)
end

function UIUpdate:buttonDownload()
  util.openURL(self.download_url)
end

function UIUpdate:buttonIgnore()
  self:close()
end

return UIUpdate
