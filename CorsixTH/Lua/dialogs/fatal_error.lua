--[[ Copyright (c) 2025-2026 "lewri"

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
local Colours = util.Colours
local Window = cth_require("window")

--- The UIFatalError window should be presented only when a fatal, non-recoverable error
--- of the program occurs and needs to be restarted.
class "UIFatalError" (Window)

---@class UIFatalError: Window
---@overload fun(ui: UI, gamelog_dir: string, can_reset: boolean): UIFatalError
local UIFatalError = _G["UIFatalError"] ---@type UIFatalError

local col = { bg = Colours.FatalError }


--- Constructor for the Fatal Error dialog.
---@param ui (UI)
---@param gamelog_dir (string) Path to this session's gamelog.
---@param can_reset (boolean) Determine if this crash allows for an app reset.
function UIFatalError:UIFatalError(ui, gamelog_dir, can_reset)
  self:Window()
  local app = ui.app
  self.modal_class = "information"
  self.esc_closes = false
  self.on_top = true
  self.ui = ui
  self.draggable = false
  self.must_pause = true
  self.panel_sprites = app.gfx:loadSpriteTable("Data", "PulldV", true)
  self.white_font = app.gfx:loadMenuFont() -- Preferably Font01V
  --    but we currently show a url with a forward slash
  self.file_path_font = app.gfx:loadMenuFont()
  self.default_cursor = app.gfx:loadMainCursor("default")
  self.file_path_cursor = app.gfx:loadMainCursor("kill_rat")
  self.file_path_cursor_active = app.gfx:loadMainCursor("kill_rat_hover")

  local last_save = app.last_save_name or "N/A"

  -- Work out what error message to show
  local error_text
  if not can_reset then
    -- Fully unusable state
    error_text = _S.errors.fatal_cant_reset:format(last_save)
  elseif app.config.debug then
    -- Some key handlers are still working, some debugging may be possible
    error_text = _S.errors.fatal_can_debug:format(last_save)
  else
    -- Some key handlers are working, as player is not in debug we can reset the program
    error_text = _S.errors.fatal_can_reset:format(last_save)
  end
  self.text = {error_text, gamelog_dir}
  self.can_reset = can_reset

  -- Window size parameters
  self.text_width = 480
  self.spacing = {
    l = 15,
    r = 15,
    t = 15,
    b = self.can_reset and 18 + 15 or 15, -- Size of close button + padding
  }

  self:onChangeLanguage()
end

function UIFatalError:mustPause()
  return self.must_pause
end

function UIFatalError:onChangeLanguage()
  local s = TheApp.gfx:getUIScale()
  local _, req_height_a = self.white_font:sizeOf(
      self.text[1], self.text_width * s
  )
  local req_width_b, req_height_b = self.file_path_font:sizeOf(
      self.text[2], self.text_width * s
  )
  local text_height_a = math.ceil(req_height_a / s)
  local text_width_b = math.min(math.ceil(req_width_b / s), self.text_width)
  local text_height_b = math.ceil(req_height_b / s)
  local total_req_height = text_height_a + text_height_b

  self.width = self.spacing.l + self.text_width + self.spacing.r
  self.height = self.spacing.t + total_req_height + self.spacing.b
  self:setDefaultPosition(0.5, 0.5)

  self:removeAllPanels()

  self:addColourPanel(
    4, 4, self.width - 8, self.height - 8,
    col.bg.red, col.bg.green, col.bg.blue
  )

  for x = 4, self.width - 4, 4 do
    self:addPanel(12, x, 0, 0, 0, 1)  -- Dialog top and bottom borders
    self:addPanel(16, x, self.height - 4, 0, 0, 1)
  end
  for y = 4, self.height - 4, 4 do
    self:addPanel(18, 0, y, 0, 0, 1)  -- Dialog left and right borders
    self:addPanel(14, self.width - 4, y, 0, 0, 1)
  end
  self:addPanel(11, 0, 0, 0, 0, 1)  -- Border top left corner
  self:addPanel(17, 0, self.height - 4, 0, 0, 1)  -- Border bottom left corner
  self:addPanel(13, self.width - 4, 0, 0, 0, 1)  -- Border top right corner
  self:addPanel(15, self.width - 4, self.height - 4, 0, 0, 1)  -- Border bottom right corner

  -- Work out whether to show the file path link and close button
  if not self.can_reset then return end

  self.file_path_panel = self:addColourPanel(
      self.spacing.l, self.spacing.t + text_height_a,
      text_width_b, text_height_b, col.bg["red"], col.bg["green"], col.bg["blue"]
  )
  self.file_path_button = self.file_path_panel:makeButton(
      0, 0, text_width_b, text_height_b, nil, self.openFilePath
  )

  self:addPanel(19, self.width - 28, self.height - 28, 18, 18, 1):makeButton(0, 0, 18, 18, 20, self.close)
  .panel_for_sprite.custom_draw = --[[persistable:fatal_error_close_button]] function(panel, canvas, x, y)
      local ds = TheApp.gfx:getUIScale()
      x = x + panel.x * ds
      y = y + panel.y * ds
      panel.window.panel_sprites:draw(canvas, panel.sprite_index, x, y, { scaleFactor = ds })
      if self.active_hover then
        self.panel_sprites:draw(canvas, 20, x, y, { scaleFactor = ds })
      end
    end
end

--- Open the gamelog in the operating system's default application.
function UIFatalError:openFilePath()
  local file_path = self.text[2]:gsub('"', '\\"')
  util.openURL(file_path)
end

--- Override: Change the cursor when hovering over the gamelog path.
--- We must also restore the default cursor manually if another window
--- affects the cursor.
function UIFatalError:onMouseMove(x, y)
  local s = TheApp.gfx:getUIScale()
  self.active_hover = self:hoverTest(
      self.active_hover, x, y,
      self.width * s - 29 * s, self.width * s - 10 * s,
      self.height * s - 29 * s, self.height * s - 10 * s
  )

  Window.onMouseMove(self, x, y)

  if self.file_path_button and self:hitTestPanel(x, y, self.file_path_panel) then
    self.ui:setCursor(self.ui.down_count == 0 and self.file_path_cursor or self.file_path_cursor_active)
  else
    self.ui:setCursor(self.default_cursor)
  end
end

--- Override: Change cursor on clicking gamelog path
function UIFatalError:onMouseDown(button, x, y)
  if self.file_path_button and self:hitTestPanel(x, y, self.file_path_panel) then
    self.ui:setCursor(self.file_path_cursor_active)
  end
  return Window.onMouseDown(self, button, x, y)
end

--- Diverges from Window:onMouseUp(button, x, y)
--- Play an error sound if user clicks outside dialog
function UIFatalError:onMouseUp(button, x, y)
  local s = TheApp.gfx:getUIScale()
  if x < 0 or y < 0 or x >= self.width * s or y >= self.height * s then
    self.ui:playSound("wrong2.wav")
  end
  return Window.onMouseUp(self, button, x, y)
end

--- Override: Always hit this window
function UIFatalError:hitTest(x, y)
  return true
end

function UIFatalError:draw(canvas, x, y)
  local s = TheApp.gfx:getUIScale()
  local dx, dy = x + self.x * s, y + self.y * s

  Window.draw(self, canvas, x, y)

  local last_y = dy + self.spacing.t * s
  last_y = self.white_font:drawWrapped(
      canvas, self.text[1], dx + self.spacing.l * s, last_y, self.text_width * s
  )

  self.file_path_font:drawWrapped(
      canvas, self.text[2], dx + self.spacing.l * s, last_y, self.text_width * s
  )
end

--- Closing this dialog must be via the 'x' button (if available)
function UIFatalError:close()
  Window.close(self)
  if TheApp.config.debug then return end -- Debug mode re-enters the game
  self.ui:resetApp()
end

function UIFatalError:afterLoad(old, new)
  Window.afterLoad(self, old, new)
end

return UIFatalError
