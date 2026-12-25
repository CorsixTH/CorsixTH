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

cth_require("persistance")

--- Base class for user-interface dialogs.
class "Window"

---@class Window
---@field Panel Panel
---@field Button Button
---@field Scrollbar Scrollbar
---@field Textbox Textbox
---@field HotkeyBox HotkeyBox
---@field x integer
---@field y integer
---@field width integer
---@field height integer
---@field private x_original integer Saved x value for recalculating position after resolution change.
---@field private y_original integer Saved y value for recalculating position after resolution change.
---@field protected  parent Window
---@field private dragging boolean
---@field on_top boolean
---@field modern_ui boolean? Whether this is a CorsixTH-drawn UI (not TH97 HUD).
---@field protected ui UI
---@overload fun(): Window
local Window = _G["Window"] ---@type Window

-- NB: pressed mouse buttons are denoted with a "mouse_" prefix in buttons_down,
-- i.e. mouse_left, mouse_middle, mouse_right
Window.buttons_down = permanent"Window.buttons_down" {}

function Window:Window()
  self.x = 0
  self.y = 0

  self.cursor_x = 0
  self.cursor_y = 0

  self.panels = {
  }
  self.buttons = {
  }
  self.tooltip_regions = {
  }
  self.scrollbars = {
  }
  self.textboxes = { -- list of textboxes in that window. NB: (Game)UI also uses this.
  }                  -- Take care not to handle things twice as UI is subclass of window!
  self.hotkeyboxes = {
  }
  self.key_handlers = {--[[a set]]}
  self.windows = false -- => {} when first window added
  self.active_button = false
  self.blinking_button = false
  self.blink_counter = 0
  self.panel_sprites = false
  self.visible = true
  self.draggable = true
  self.apply_ui_scale = true
end

--- Set if window needs to pause the game.
--- Most windows don't pause the game. Specific windows: fax, annual report, staff rise, and errors do pause and are set in the specific files
function Window:mustPause()
  return false
end

--- Set the size of the window.
--- Width and height may be exact pixel sizes, unless apply_ui_scale applies
--- in which case dimensions represent unscaled data and are transformed by
--- the current ui scale. Ergo, a width of 100 would become 200 at a ui_scale
--- of 2.
---@param width (integer) in pixels
---@param height (integer) in pixels
---@param apply_ui_scale? (boolean) If true, will adjust based on set scaling level
function Window:setSize(width, height, apply_ui_scale)
  self.apply_ui_scale = apply_ui_scale ~= nil and apply_ui_scale or self.apply_ui_scale
  self.width = width
  self.height = height
end

--- Sets the window's onscreen position. Each of x and y can be:
--- Integers >= 0 - Absolute pixel positions of top/left edge of window relative
--- to top/left edge of screen
--- Integers < 0 - Absolute pixel positions of right/bottom edge of window
--- relative to right/bottom edge of screen. Use -0.1 to mean -0.
--- Reals in [0, 1]
---@param x (number) co-ordinate
---@param y (number) co-ordinate
function Window:setPosition(x, y)
  -- Save values to recalculate x and y on screen resolution change
  self.x_original = x
  self.y_original = y
  -- Convert x and y to absolute pixel positions with regard to top/left
  local w, h = TheApp.video:getRenderSize()
  if self.apply_ui_scale then
    local s = TheApp.gfx:getUIScale()
    w = w / s
    h = h / s
  end
  if x < 0 then
    x = math.ceil(w - self.width + x)
  elseif x < 1 then
    x = math.floor((w - self.width) * x + 0.5)
  end
  if y < 0 then
    y = math.ceil(h - self.height + y)
  elseif y < 1 then
    y = math.floor((h - self.height) * y + 0.5)
  end
  self.x = x
  self.y = y
end

--- Sets the window's default onscreen position and onscreen position.
--- The given x and y are interpreted as for setPosition(x, y), and are the
--- default position for the window. If the user has previously repositioned a
--- window of the same type, then setDefaultPosition() will set the window to
--- that previous position, otherwise it sets it to the default position.
---@param x (number) co-ordinate
---@param y (number) co-ordinate
function Window:setDefaultPosition(x, y)
  if self.ui then
    local config = self.ui.app.runtime_config.window_position
    if config then
      config = config[self:getSavedWindowPositionName()]
      if config then
        return self:setPosition(config.x, config.y)
      end
    end
  end
  return self:setPosition(x, y)
end

--- Called after the resolution of the game window changes
function Window:onChangeResolution()
  if self.x_original and self.y_original then
    self:setPosition(self.x_original, self.y_original)
  end
end

--- Called before the window is closed
function Window:close()
  if self.dragging then
    self.dragging = false
    self.ui.drag_mouse_move = nil
  end
  if self.parent then
    self.parent:removeWindow(self)
  end
  for key in pairs(self.key_handlers) do
    self.ui:removeKeyHandler(key, self)
  end
  for _, box in pairs(self.textboxes) do
    self.ui:unregisterTextBox(box)
  end
  for _, box in pairs(self.hotkeyboxes) do
    self.ui:unregisterHotkeyBox(box)
  end
  self.closed = true
end

--- Add the various key handlers for the window
---@param key (table) Each key to press as a string in an array
---@param handler (function)
---@param ... (any)
function Window:addKeyHandler(key, handler, ...)
  self.ui:addKeyHandler(key, self, handler, ...)
  self.key_handlers[key] = true
end

--- Remove a key handler from the window previously declared
---@param keys (string|table) The key or a list containing the key and its modifiers
function Window:removeKeyHandler(keys)
  self.ui:removeKeyHandler(keys, self)
end


--- The basic component which makes up most 'Window's.
class "Panel"

---@class Panel
---@field x integer
---@field y integer
---@field width integer
---@field height integer
---@field private colour THRgba
---@field private custom_draw any
---@overload fun(): Panel
local Panel = _G["Panel"] ---@type Panel

--- The visual parts of most ingame dialogs are sprites from a sprite sheet.
--- 'A Panel' is an instance of a particular sprite, consisting of a sprite
--- index and a position. It is advantageous to construct dialogs out of panels
--- (using 'Window:addPanel') as the common operations on panels (like drawing
--- them and hit-testing against them) are implemented in the 'Window' class,
--- thus reducing the amount of work that each individual dialog has to do.
function Panel:Panel()
  self.window = nil
  self.x = nil
  self.y = nil
  self.w = nil
  self.h = nil
  self.colour = nil
  self.custom_draw = nil
  self.visible = nil
  self.wrap_text = false
end

local panel_mt = permanent("Window.<panel_mt>", getmetatable(Panel()))

--- Makes a panel into a button
---@see Window:makeButtonOnPanel
---@param ... (any)
function Panel:makeButton(...)
  return self.window:makeButtonOnPanel(self, ...)
end

--- Makes a panel into a toggle button
---@see Window:makeButtonOnPanel
---@see Window:makeToggle
---@param ... (any)
function Panel:makeToggleButton(...)
  return self.window:makeButtonOnPanel(self, ...):makeToggle()
end

--- Makes a panel into a repeat pbutton
---@see Window:makeButtonOnPanel
---@see Window:makeRepeat
---@param ... (any)
function Panel:makeRepeatButton(...)
  return self.window:makeButtonOnPanel(self, ...):makeRepeat()
end

--- Makes a panel into a scrollbar
---@see Window:makeScrollbarOnPanel
---@param ... (any)
function Panel:makeScrollbar(...)
  return self.window:makeScrollbarOnPanel(self, ...)
end

--- Makes a panel into a textbox
---@see Window:makeTextboxOnPanel
---@param ... (any)
function Panel:makeTextbox(...)
  return self.window:makeTextboxOnPanel(self, ...)
end

--- Makes a panel into a hotkey box
---@see Window:makeHotkeyBoxOnPanel
---@param ... (any)
function Panel:makeHotkeyBox(...)
  return self.window:makeHotkeyBoxOnPanel(self, ...)
end

local function sanitize(colour)
  if colour > 255 then
    colour = 255
  elseif colour < 0 then
    colour = 0
  end
  return colour
end

--- Set the colour of a panel
--- Note: This works only with ColourPanel and BevelPanel, not normal (sprite) panels.
---@param col? (THRgba) Colour given as a table with three fields red, green and blue, each an integer value in [0, 255].
---@param preserve_disable? (boolean) If true, do not adjust the panel's disabled colour.
---@return Panel
function Panel:setColour(col, preserve_disable)
  self.colour = self.colour and TheApp.video:mapRGB(col.red, col.green, col.blue)
  self.highlight_colour = self.highlight_colour and TheApp.video:mapRGB(
    sanitize(col.red + 60),
    sanitize(col.green + 60),
    sanitize(col.blue + 60))
  self.shadow_colour = self.shadow_colour and TheApp.video:mapRGB(
    sanitize(col.red - 60),
    sanitize(col.green - 60),
    sanitize(col.blue - 60))
  if preserve_disable then return self end
  self.disabled_colour = self.disabled_colour and TheApp.video:mapRGB(
    sanitize(math.floor((col.red + 100) / 2)),
    sanitize(math.floor((col.green + 100) / 2)),
    sanitize(math.floor((col.blue + 100) / 2)))
  return self
end

--- Specify a tooltip to be displayed when hovering this panel. Co-ordinates
--- set position of bottom left of the tooltip; otherwise defaults to the
--- current mouse position.
---@param tooltip (string) text to display
---@param x? (number) co-ordinate position
---@param y? (number) co-ordinate position
---@return Panel
function Panel:setTooltip(tooltip, x, y)
  self.tooltip = {
    text = tooltip,
    tooltip_x = x,
    tooltip_y = y,
  }
  return self
end

--- Makes a dynamic tooltip when hovering this panel.
--- set position of bottom left of the tooltip; otherwise defaults to the
--- current mouse position.
---@param callback (function)
---@param x? (number) co-ordinate position
---@param y? (number) co-ordinate position
---@return Panel
function Panel:setDynamicTooltip(callback, x, y)
  self.tooltip = {
    callback = callback,
    tooltip_x = x,
    tooltip_y = y,
  }
  return self
end

--- Specify a label to be drawn on top of the panel.
--- Note: This works only with ColourPanel and BevelPanel, not normal (sprite) panels.
--- Alignment values can be set to either of "left", "center", "right".
--- Defaults to "left"
---@param label (string) The text to be drawn on top of the label.
---@param font? (THFont) The font to use. Default is Font01V in QData.
---@param align? (THFontAlign)
---@return Panel
function Panel:setLabel(label, font, align)
  self.label = label or ""
  self.label_font = font or self.label_font or TheApp.gfx:loadFontAndSpriteTable("QData", "Font01V", nil, nil, {ttf_shadow = true, apply_ui_scale = true})
  self.align = align or self.align
  return self
end

--- Specifies whether auto clip (clipping text at the end so it fits) is enabled for this panel
---@param mode (boolean) true to activate, false to deactivate.
function Panel:setAutoClip(mode)
  self.auto_clip = mode
  return self
end

--- Checks if a given line drawn with the panel's label font would be longer than the given limit
--- and if so, shortens it enough to fit including "..." at the end
---@param line (string) the line to modify
---@param limit (integer) the maximum length in pixels the line should have
---@return string line # the possibly modified line
function Panel:clipLine(line, limit)
  local _, last_x = self.label_font:draw(nil, line, 0, 0)
  if last_x > limit then
    limit = limit - self.label_font:sizeOf("..._")
    while last_x > limit do
      line = line:sub(1, -2)
      _, last_x = self.label_font:draw(nil, line, 0, 0)
    end
    line = line .. "..."
  end
  return line
end

--- Draw function for the label on a panel
---@param canvas (THRenderTarget?) The canvas to draw on (can be nil for test)
---@param x (number) x position to start drawing on
---@param y (number) y position to start drawing on
---@param limit (number[]) limit after which line and which character on that line to stop drawing in format (integer, integer)
---@return number next_y # End position after drawing
---@return number last_x # End positions after drawing
function Panel:drawLabel(canvas, x, y, limit)
  local text = self.label
  local center_y = false
  local wrapped = not self.auto_clip

  local multi_line = type(text) == "table"
  if not multi_line then
    text = {text}
    center_y = true
    wrapped = (self.wrap_text ~= nil) and self.wrap_text or false
  end

  local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  local label_offset = self.icon and self.icon.label_offset or 0
  local text_x = math.floor(x + self.x * s + (2 + label_offset) * s)
  local text_w = math.floor(self.w * s - (4 + label_offset) * s)
  local next_y = y + self.y * s + s
  local last_x = x + self.x * s + 2 * s
  for i, line in ipairs(text) do
    local old_y = next_y
    if limit and limit[1] == i then
      line = line:sub(1, limit[2])
    end
    if self.auto_clip then
      line = self:clipLine(line, text_w)
    end

    if wrapped then
      next_y, last_x = self.label_font:drawWrapped(canvas, line, text_x, old_y, text_w, self.align)
    else
      next_y, last_x = self.label_font:draw(canvas, line, text_x, old_y, text_w, (center_y and self.h * s or 0), self.align)
    end
    if not line:find("%S") then
      -- Special handling for empty lines or lines with only space
      next_y = self.label_font:draw(nil, "A", text_x, old_y, text_w, (center_y and self.h * s or 0), self.align)
    end
    if limit and limit[1] == i then
      break
    end
  end
  return next_y, last_x
end

--- Set the position of a panel.
---@param x (number) New horizontal position of the panel.
---@param y (number) New vertical position of the panel.
function Panel:setPosition(x, y)
  self.x = x
  self.y = y
end

--- Set the size of a panel.
---@param width (integer) New width of the panel.
---@param height (integer) New height of the panel.
function Panel:setSize(width, height)
  self.w = width
  self.h = height
end

--- Set the visibility of the panel.
---@param visibility (boolean) New visibility of the panel.
---@return Panel
function Panel:setVisible(visibility)
  self.visible = visibility
  return self
end

--- Set whether text wrapping is enabled for this panel.
---@param enabled (boolean)
---@return Panel
function Panel:setTextWrap(enabled)
  self.wrap_text = enabled
  return self
end

local icon_styles = {
  confirm = "icons/baseline_check_black_48dp",
  cancel = "icons/baseline_close_black_48dp",
}

--- Set a icon for the panel.
---@param bitmap (THbitmap|string) The icon bitmap, or the icon name.
---@param size (number?) The icon size. Default 32.
---@return Panel
function Panel:setIcon(bitmap, size)
  if type(bitmap) == "string" then
    local png = icon_styles[bitmap]
    if not png then
      error("Unknown icon name: " .. bitmap)
    end
    -- The icon files may not be available; continue without the icon.
    local ok, icon = pcall(TheApp.gfx.loadPNG, TheApp.gfx, png)
    if not ok then
      return self
    end
    bitmap = icon
  end
  if not bitmap then
    return self
  end

  local w, h = bitmap:size()

  size = size or 32
  local scale = math.min(
      math.min(self.w - 2, size) / w, math.min(self.h - 2, size) / h)

  local icon = {
    bitmap = bitmap,
    x = math.max((self.h - w * scale) / 2, 1), -- avoid the border
    y = math.max((self.h - h * scale) / 2, 1),
    src_w = w,
    src_h = h,
    scale = scale,
  }
  icon.label_offset = icon.x + w * scale
  self.icon = icon
  return self
end

--- Add a 'Panel' to the window.
--- Panels form the basic building blocks of most windows. A panel is a small
--- bitmap coupled with a position, and by combining several panels, a window can
--- be made. By using panels to construct windows, all of the common tasks like
--- drawing and hit-testing are provided for you by the base class methods, thus
--- reducing the amount of code required elsewhere.
---@param sprite_index (integer) Index into the window's sprite table of the bitmap to be displayed.
---@param x (integer) The X pixel position to display the bitmap at.
---@param y (integer) The Y pixel position to display the bitmap at.
---@param w (integer?) If the panel is totally opaque, and the width of the panel (in pixels) is known, it should be specified here to speed up hit-tests.
---@param h (integer?) If the panel is totally opaque, and the height of the panel (in pixels) is known, it should be specified here to speed up hit-tests.
---@param apply_ui_scale (boolean?) If true apply the ui_scale to the dimensions when doing the draw and hit test. If nil then apply_ui_scale if enabled for the parent window.
---@param draw_flags (integer?) Draw flags to apply to the sprite
---@return Panel
function Window:addPanel(sprite_index, x, y, w, h, apply_ui_scale, draw_flags)

  local panel = setmetatable({
    window = self,
    apply_ui_scale = apply_ui_scale ~= nil and apply_ui_scale or self.apply_ui_scale,
    draw_flags = draw_flags,
    x = x,
    y = y,
    w = w,
    h = h,
    sprite_index = sprite_index,
    visible = true,
  }, panel_mt)
  self.panels[#self.panels + 1] = panel
  return panel
end

--- Remove all panels from a window
function Window:removeAllPanels()
  self.panels = {}
  self.buttons = {} -- Buttons cannot live without a panel
end

local --[[persistable: window_panel_colour_draw]] function panel_colour_draw(panel, canvas, x, y)
  local s = panel.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  canvas:drawRect(panel.colour, x + panel.x * s, y + panel.y * s, panel.w * s, panel.h * s)
  if panel.label then
    panel:drawLabel(canvas, x, y)
  end
end

--- Add a solid-colour 'Panel' to the window.
--- A solid-colour panel is like a normal panel, expect it displays a solid
--- colour rather than a bitmap.
---@param x (integer) The X pixel position to start the panel at.
---@param y (integer) The Y pixel position to start the panel at.
---@param w (integer) The width of the panel, in pixels.
---@param h (integer) The height of the panel, in pixels.
---@param r (integer) Value in [0, 255] giving the red component of the colour.
---@param g (integer) Value in [0, 255] giving the green component of the colour.
---@param b (integer) Value in [0, 255] giving the blue component of the colour.
---@param apply_ui_scale? (boolean) Whether to apply UI scale to position and size. Default is to match window.
---@return Panel
function Window:addColourPanel(x, y, w, h, r, g, b, apply_ui_scale)
  local panel = setmetatable({
    window = self,
    apply_ui_scale = apply_ui_scale ~= nil and apply_ui_scale or self.apply_ui_scale,
    x = x,
    y = y,
    w = w,
    h = h,
    colour = TheApp.video:mapRGB(r, g, b),
    custom_draw = panel_colour_draw,
    visible = true,
  }, panel_mt)
  self.panels[#self.panels + 1] = panel
  return panel
end

local --[[persistable: window_panel_bevel_draw]] function panel_bevel_draw(panel, canvas, x, y)
  local s = panel.apply_ui_scale and TheApp.gfx:getUIScale() or 1

  if panel.lowered then
    canvas:drawRect(panel.highlight_colour, x + panel.x * s, y + panel.y * s, panel.w * s, panel.h * s)
    canvas:drawRect(panel.shadow_colour, x + panel.x * s, y + panel.y * s, panel.w * s - s, panel.h * s - s)
    canvas:drawRect(panel.lowered_colour, x + panel.x * s + s, y + panel.y * s + s, panel.w * s - 2 * s, panel.h * s - 2 * s)
  else
    canvas:drawRect(panel.shadow_colour, x + panel.x * s + s, y + panel.y * s + s, panel.w * s - s, panel.h * s - s)
    canvas:drawRect(panel.highlight_colour, x + panel.x * s, y + panel.y * s, panel.w * s - s, panel.h * s - s)
    canvas:drawRect(panel.colour, x + panel.x * s + s, y + panel.y * s + s, panel.w * s - 2 * s, panel.h * s - 2 * s)
  end
  if panel.icon then
    panel.icon.bitmap:draw(canvas,
        x + (panel.x + panel.icon.x) * s, y + (panel.y + panel.icon.y) * s,
        0, 0, panel.icon.src_w, panel.icon.src_h, s * panel.icon.scale)
  end
  if panel.label then
    panel:drawLabel(canvas, x, y)
  end
end

--- Add a beveled `Panel` to the window.
--- A bevel panel is similar to a solid colour panel, except that it
--- features a highlight and a shadow that makes it appear either
--- lowered or raised.
--- Colours are passed as table of {red = x, green = y, blue = z}
---@param x (integer) The X pixel position to start the panel at.
---@param y (integer) The Y pixel position to start the panel at.
---@param w (integer) The width of the panel, in pixels.
---@param h (integer) The height of the panel, in pixels.
---@param colour (THRgba) The colour for the panel in for .red, .green, and .blue.
---@param highlight_colour? (THRgba) The colour for the highlight.
---@param shadow_colour? (THRgba) The colour for the shadow.
---@param disabled_colour? (THRgba) The colour for the disabled panel.
---@param lowered_colour? (THRgba) The colour for the lowered (toggled) panel.
---@param apply_ui_scale? (boolean) If true, will adjust based on set scaling level
---@return Panel
function Window:addBevelPanel(x, y, w, h, colour, highlight_colour, shadow_colour, disabled_colour, lowered_colour, apply_ui_scale)
  highlight_colour = highlight_colour or {
    red = sanitize(colour.red + 60),
    green = sanitize(colour.green + 60),
    blue = sanitize(colour.blue + 60),
  }
  shadow_colour = shadow_colour or {
    red = sanitize(colour.red - 60),
    green = sanitize(colour.green - 60),
    blue = sanitize(colour.blue - 60),
  }
  disabled_colour = disabled_colour or {
    red = sanitize(math.floor((colour.red + 100) / 2)),
    green = sanitize(math.floor((colour.green + 100) / 2)),
    blue = sanitize(math.floor((colour.blue + 100) / 2)),
  }
  lowered_colour = lowered_colour or colour

  local panel = setmetatable({
    window = self,
    apply_ui_scale = apply_ui_scale ~= nil and apply_ui_scale or self.apply_ui_scale,
    x = x,
    y = y,
    w = w,
    h = h,
    colour = TheApp.video:mapRGB(colour.red, colour.green, colour.blue),
    highlight_colour = TheApp.video:mapRGB(highlight_colour.red, highlight_colour.green, highlight_colour.blue),
    shadow_colour = TheApp.video:mapRGB(shadow_colour.red, shadow_colour.green, shadow_colour.blue),
    disabled_colour = TheApp.video:mapRGB(disabled_colour.red, disabled_colour.green, disabled_colour.blue),
    lowered_colour = TheApp.video:mapRGB(lowered_colour.red, lowered_colour.green, lowered_colour.blue),
    custom_draw = panel_bevel_draw,
    visible = true,
    lowered = false,
  }, panel_mt)
  self.panels[#self.panels + 1] = panel
  return panel
end

--- Adds a window to the main window array
---@param window (Window)
function Window:addWindow(window)
  if window.closed then
    return
  end
  if not self.windows then
    self.windows = {}
  end
  window.parent = self
  if window.on_top then
    -- As self.windows array is ordered from top to bottom and drawn by the end, a "On Top" window has be added at start
    table.insert(self.windows, 1, window)
  else
    -- Normal windows, are added in the first position after on_top windows
    local pos = 0
    for i = 1, #self.windows do
      if not self.windows[i].on_top then
        pos = i
        break
      end
    end
    pos = pos > 0 and pos or #self.windows + 1
    table.insert(self.windows, pos, window)
  end
end

--- Removes a window from the window array
---@param window (Window) The window to remove
---@return boolean # Whether removal was successful
function Window:removeWindow(window)
  if self.windows then
    for n = 1, #self.windows do
      if self.windows[n] == window then
        if #self.windows == 1 then
          self.windows = false
        else
          table.remove(self.windows, n)
        end
        return true
      end
    end
  end
  return false
end

--- Searches (direct) child windows for window of the given class, and returns
--- one (or nil if there weren't any at all).
---@param window_class (any) The class of window to search for.
---@return Window? # Found window, or nil if none exist
function Window:getWindow(window_class)
  if self.windows then
    for _, window in ipairs(self.windows) do
      if class.is(window, window_class) then
        return window
      end
    end
  end
end

--- Searches (direct) child windows for window of the given class, and returns
--- a (potentially empty) list of matching windows.
---@param window_class (any) The class of window to search for.
---@return table matching_windows # A list of found windows (can be empty)
function Window:getWindows(window_class)
  local matching_windows = {}
  if self.windows then
    for _, window in ipairs(self.windows) do
      if class.is(window, window_class) then
        matching_windows[#matching_windows+1] = window
      end
    end
  end
  return matching_windows
end

--- A region of a 'Panel' which causes some action when clicked.
class "Button"

---@class Button
---@overload fun(): Button
local Button = _G["Button"] ---@type Button

function Button:Button()
  self.ui = nil
  self.is_toggle = nil
  self.is_repeat = nil
  self.x = nil
  self.y = nil
  self.r = nil
  self.b = nil
  self.panel_for_sprite = nil
  self.sprite_index_normal = nil
  self.sprite_index_disabled = nil
  self.sprite_index_active = nil
  self.panel_lowered_normal = nil
  self.panel_lowered_active = nil
  self.on_click = nil
  self.on_click_self = nil
  self.on_rightclick = nil
  self.enabled = nil
end

local button_mt = permanent("Window.<button_mt>", getmetatable(Button()))

--- Sets the sprite for when a button is disabled
---@param index (integer) position on the spritesheet in use
---@return Button
function Button:setDisabledSprite(index)
  self.sprite_index_disabled = index
  return self
end

--- Set a bitmap icon to be drawn on the button face, before its label text.
--- See Panel:setIcon for the details of the placement.
---@param bitmap (THbitmap|string) The icon bitmap, or the icon name.
---@param size (number?) The icon size. Default 32.
---@return Button
function Button:setIcon(bitmap, size)
  self.panel_for_sprite:setIcon(bitmap, size)
  return self
end

--- Enable or disable a button.
---@param enable (boolean) Whether to enable (true) or disable (false) the button.
---@return Button
function Button:enable(enable)
  if enable and not self.enabled then
    self.enabled = true
    self.panel_for_sprite.sprite_index = self.sprite_index_normal
    if self.panel_for_sprite.colour_backup then
      self.panel_for_sprite.colour = self.panel_for_sprite.colour_backup
    end
  end
  if not enable and self.enabled then
    self.enabled = false
    self.panel_for_sprite.sprite_index = self.sprite_index_disabled
    if self.panel_for_sprite.disabled_colour then
      self.panel_for_sprite.colour_backup = self.panel_for_sprite.colour
      self.panel_for_sprite.colour = self.panel_for_sprite.disabled_colour
    end
  end
  return self
end

--- Sets a button to be toggleable
---@return Button
function Button:makeToggle()
  self.is_toggle = true
  self.is_repeat = false
  self.toggled = false
  return self
end

--- Sets a button to be repeating (cycling?)
---@return Button
function Button:makeRepeat()
  self.is_repeat = true
  self.is_toggle = false
  self.toggled = false
  return self
end

--- Flip the toggle state of the button (on -> off, or off -> on).
---@return boolean # Resulting state
function Button:toggle()
  self.sprite_index_normal, self.sprite_index_active =
    self.sprite_index_active, self.sprite_index_normal
  self.panel_lowered_active, self.panel_lowered_normal =
    self.panel_lowered_normal, self.panel_lowered_active
  self.panel_for_sprite.sprite_index = self.sprite_index_normal
  self.panel_for_sprite.lowered = self.panel_lowered_normal
  self.toggled = not self.toggled
  return self.toggled
end

--- Set the toggle state of the button to the provided state.
---@param state (boolean) Desired state of the toggle button.
---@return Button
function Button:setToggleState(state)
  if self.toggled ~= state then
    self:toggle()
  end
  return self
end

function Button:preservePanel()
  local window = self.panel_for_sprite.window
  self.panel_for_sprite = window:addPanel(0, self.x, self.y)
  self.sprite_index_normal = 0
  return self
end

--- Sets the sound the button should make when pressed
---@param name (string) soundfile with extension (e.g. .wav)
---@return Button
function Button:setSound(name)
  self.sound = name
  return self
end

--- Specify a tooltip to be displayed when hovering this button.
--- Coordinate set position of bottom left of the tooltip; otherwise
--- defaults to the top centre of the button.
---@param x? (number) co-ordinate position
---@param y? (number) co-ordinate position
---@return Button
function Button:setTooltip(tooltip, x, y)
  self.tooltip = {
    text = tooltip,
    tooltip_x = x or math.round((self.x + self.r) / 2),
    tooltip_y = y or self.y,
  }
  return self
end

--- Specify a dynamic tooltip to be displayed when hovering this button.
--- Coordinate set position of bottom left of the tooltip; otherwise
--- defaults to the top centre of the button.
---@param x? (number) co-ordinate position
---@param y? (number) co-ordinate position
---@return Button
function Button:setDynamicTooltip(callback, x, y)
  self.tooltip =  {
    callback = callback,
    tooltip_x = x or math.round((self.x + self.r) / 2),
    tooltip_y = y or self.y,
  }
  return self
end

--- Called whenever a click on the button should be handled. This depends on the type of button.
--- Normally this is called when a MouseUp occurs over the button (if the MouseDown occurred over
--- this or another button). However for repeat buttons, it is called once on MouseDown and, after
--- a short delay, repeatedly.
---@param mouse_button (string) either "left" or "right"
function Button:handleClick(mouse_button)
  local arg = nil
  if self.is_toggle then
    arg = self:toggle()
  end
  if self.sound then
    self.ui:playSound(self.sound)
  end
  local callback = mouse_button == "left" and self.on_click or self.on_rightclick
  if callback then
    callback(self.on_click_self, arg, self)
  else
    if mouse_button == "left" then
      print("Warning: No handler for button click")
      self.on_click = --[[persistable:button_on_click_handler_stub]] function() end
    end
  end
end

--- Set the position of a button.
---@param x (integer) New horizontal position of the button.
---@param y (integer) New vertical position of the button.
function Button:setPosition(x, y)
  self.panel_for_sprite:setPosition(x, y)
  self.r = self.r - self.x + x
  self.b = self.b - self.y + y
  self.x = x
  self.y = y
  if self.tooltip then
    self.tooltip.tooltip_x = math.round((self.x + self.r) / 2)
    self.tooltip.tooltip_y = self.y
  end
end

--- Set the size of a button.
---@param width (integer) New width of the button.
---@param height (integer) New height of the button.
function Button:setSize(width, height)
  self.panel_for_sprite:setSize(width, height)
  self.r = self.x + width
  self.b = self.y + height
  if self.tooltip then
    self.tooltip.tooltip_x = math.round((self.x + self.r) / 2)
    self.tooltip.tooltip_y = self.y
  end
end

--- Set the visibility of the button.
---@param visibility (boolean) New visibility of the button.
---@return Button
function Button:setVisible(visibility)
  self.panel_for_sprite:setVisible(visibility)
  return self
end

--- Convenience function to allow setLabel to be called on a button, not only its panel.
---@see Panel:setLabel
function Button:setLabel(label, font, align)
  self.panel_for_sprite:setLabel(label, font, align)
  return self
end

---Convert a static panel into a clickable button.
---@param panel (Panel) The panel to convert into a button.
---@param x (integer) The X coordinate of the clickable rectangle on the panel.
---@param y (integer) The Y coordinate of the clickable rectangle on the panel.
---@param w (integer) The width of the clickable rectangle on the panel.
---@param h (integer) The height of the clickable rectangle on the panel.
---@param sprite (integer) An index into the window's sprite sheet. The panel will display this sprite when the button is being pressed.
---@param on_click (function) The function to be run when the user left-clicks the button. Takes three arguments: 'on_click_self', the toggle state (nil for normal buttons, true/false for toggle buttons), the button itself.
---@param on_click_self (function?) The first value to pass to 'on_click'. If nil or not given, then the window is passed as the first argument.
---@param on_rightclick (function?) The function to be called when the user right-clicks the button.
---@return Button
function Window:makeButtonOnPanel(panel, x, y, w, h, sprite, on_click, on_click_self, on_rightclick)
  x = x + panel.x
  y = y + panel.y
  local button = setmetatable({
    ui = self.ui,
    is_toggle = false,
    is_repeat = false,
    x = x,
    y = y,
    r = x + w,
    b = y + h,
    panel_for_sprite = panel,
    sprite_index_normal = panel.sprite_index,
    sprite_index_disabled = panel.sprite_index,
    sprite_index_active = sprite,
    on_click = on_click,
    on_click_self = on_click_self or self,
    on_rightclick = on_rightclick,
    enabled = true,
    panel_lowered_normal = false,
    panel_lowered_active = true,
  }, button_mt)
  if self.ui and on_click == self.close then
    button.sound = "no4.wav"
  elseif self.default_button_sound then
    button.sound = self.default_button_sound
  end
  self.buttons[#self.buttons + 1] = button
  return button
end

--- A window element used to scroll in lists
class "Scrollbar"

---@class Scrollbar
---@overload fun(): Scrollbar
local Scrollbar = _G["Scrollbar"] ---@type Scrollbar

function Scrollbar:Scrollbar()
  self.base = nil
  self.slider = nil
  self.min_value = nil
  self.max_value = nil
  self.value = nil
  self.page_size = nil
  self.direction = nil
  self.visible = nil
end

--- Set the range of items to be scrolled by the scrollbar
---@param min_value (number)
---@param max_value (number)
---@param page_size (number)
---@param value (number)
---@return Scrollbar
function Scrollbar:setRange(min_value, max_value, page_size, value)
  page_size = math.min(page_size, max_value - min_value + 1) -- page size must be number of elements at most
  value = math.min(value or min_value, math.max(min_value, max_value - page_size + 1))

  self.min_value = min_value
  self.max_value = max_value
  self.page_size = page_size
  self.value = value

  local slider = self.slider
  slider.w = slider.max_w
  slider.h = slider.max_h
  slider.max_x = slider.min_x + slider.max_w - slider.w
  slider.max_y = slider.min_y + slider.max_h - slider.h

  if self.direction == "y" then
    slider.h = math.ceil((page_size / (max_value - min_value + 1)) * slider.max_h)
    slider.max_y = slider.min_y + slider.max_h - slider.h
    slider.y = math.floor((value - min_value) / (max_value - min_value - page_size + 2) * (slider.max_y - slider.min_y) + slider.min_y)
  else
    slider.w = math.ceil((page_size / (max_value - min_value + 1)) * slider.max_w)
    slider.max_x = slider.min_x + slider.max_w - slider.w
    slider.x = math.floor((value - min_value) / (max_value - min_value - page_size + 2) * (slider.max_x - slider.min_x) + slider.min_x)
  end

  return self
end

--- Get the pixel position of the slider in the axis which the slider can move
---@return number # X or Y position
function Scrollbar:getXorY()
  return self.slider[self.direction]
end

--- Set the pixel position of the slider in the axis which the slider can move
---@param xy (number) Position to go to
function Scrollbar:setXorY(xy)
  local dir = self.direction
  local min, max
  if dir == "x" then
    min = self.slider.min_x
    max = self.slider.max_x
  else
    min = self.slider.min_y
    max = self.slider.max_y
  end
  if xy < min then
    xy = min
  end
  if xy > max then
    xy = max
  end
  self.slider[dir] = xy
  local old_value = self.value
  self.value = math.floor(((xy - min) / (max - min + 1)) * (self.max_value - self.min_value - self.page_size + 2)) + 1
  if old_value ~= self.value then
    self.callback()
  end
end

local scrollbar_mt = permanent("Window.<scrollbar_mt>", getmetatable(Scrollbar()))

--- Convert a static panel into a scrollbar.
--- Scrollbars consist of a base panel (the panel given as a parameter)
--- and an additional slider panel (automatically created BevelPanel).
---@param panel (Panel) The panel that will serve as the scrollbar base.
---@param slider_colour (table) Colour of slider in form .red, .green, and .blue
---@param callback (function) Function that is called whenever the slider position changes.
---@param min_value (integer) The minimum value the scrollbar can represent.
---@param max_value (integer) The maximum value the scrollbar can represent.
---@param page_size (integer) The amount of objects represented on one page.
---@param value (integer?) The current value, or min_value if not specified.
function Window:makeScrollbarOnPanel(panel, slider_colour, callback, min_value, max_value, page_size, value)
  local slider = self:addBevelPanel(panel.x + 1, panel.y + 1, panel.w - 2, panel.h - 2, slider_colour)
  local scrollbar = setmetatable({
    base = panel,
    slider = slider,
    direction = "y",
    callback = callback,
    visible = true,
    enabled = true,
  }, scrollbar_mt)
  slider.min_x = slider.x
  slider.min_y = slider.y
  slider.max_w = slider.w
  slider.max_h = slider.h
  scrollbar:setRange(min_value, max_value, page_size, value)
  self.scrollbars[#self.scrollbars + 1] = scrollbar

  return scrollbar
end

--- A window element used to enter text
class "Textbox"

---@class Textbox
---@overload fun(): Textbox
local Textbox = _G["Textbox"] ---@type Textbox

function Textbox:Textbox()
  self.panel = nil
  self.confirm_callback = nil
  self.abort_callback = nil
  self.button = nil
  self.text = nil
  self.allowed_input = nil
  self.char_limit = nil
  self.visible = nil
  self.enabled = nil
  self.active = nil
  self.cursor_counter = nil
  self.cursor_state = nil
  self.cursor_pos = nil
end

local textbox_mt = permanent("Window.<textbox_mt>", getmetatable(Textbox()))

--- Function call on tick event in textbox
function Textbox:onTick()
  if self.active then
    self.cursor_counter = self.cursor_counter + 1
    if self.cursor_counter >= 40 then
      self.cursor_state = true
      self.cursor_counter = self.cursor_counter - 40
    elseif self.cursor_counter >= 20 then
      self.cursor_state = false
    end
  end
end

--- Draws the text cursor
---@param canvas (Textbox)
---@param x (integer) co-ordinate
---@param y (integer) co-ordinate
function Textbox:drawCursor(canvas, x, y)
  if self.cursor_state then
    local col = TheApp.video:mapRGB(255, 255, 255)
    local cursor_y, cursor_x = self.panel:drawLabel(nil, x, y, self.cursor_pos)
    local w, _ = self.panel.label_font:sizeOf("0")
    if self.panel.align == nil or self.panel.align == "center" then
      local _, text_x = self.panel:drawLabel(nil, x, y, {self.cursor_pos[1], #self.text})
      cursor_x = text_x - (text_x - cursor_x) * 2
    end
    cursor_y = cursor_y - 3
    -- Add x separation, but only if there was actually some text in this line.
    if self.text[self.cursor_pos[1]] ~= "" then
      cursor_x = cursor_x + 1
    end
    canvas:drawRect(col, cursor_x, cursor_y, w, 1)
  end
end

--- Set the box to not active and run confirm callback, if any
function Textbox:confirm()
  self:setActive(false)
  if self.confirm_callback then
    self.confirm_callback()
  end
end

--- Set the box to not active and run abort callback, if any
function Textbox:abort()
  self:setActive(false)
  if self.abort_callback then
    self.abort_callback()
  end
end

--- Set the textbox active status to true or false, taking care of any
-- additional things that need to be done: deactivate any other textboxes,
-- handle blinking cursor, keyboard repeat on/off, set button state accordingly
---@param active (boolean) whether to activate (true) or deactivate (false) the box
function Textbox:setActive(active)
  local ui = self.panel.window.ui
  if active then
    -- Unselect any other textbox
    for _, textbox in ipairs(ui.textboxes) do
      if textbox ~= self and textbox.active then
        textbox:abort()
      end
    end
    self.cursor_counter = 0
    self.cursor_state = true
    self.cursor_pos[1] = type(self.text) == "table" and #self.text or 1
    self.cursor_pos[2] = type(self.text) == "table" and string.len(self.text[#self.text]) or string.len(self.text)
    -- Update text
    self.panel:setLabel(self.text)
    TheApp:startTextInput()
  else
    self.cursor_state = false
    TheApp:stopTextInput()
  end

  self.active = active
  -- Update button if necessary
  if self.button.toggled ~= active then
    self.button:toggle()
  end
end

--- Process click event on a textbox. We either enter the textbox editing
--- mode, or complete the edit.
function Textbox:clicked()
  local active = self.button.toggled
  if active then
    self:setActive(true)
  else
    if self.text == "" then
      self:abort()
    else
      self:confirm()
    end
  end
end

--- Handles special characters such as Enter. Normal text input is processed in the textInput function.
--- Note though that this function still returns true if it appears to be a characters being entered.
---@param char (string) The key pressed
---@param rawchar (string)
---@return boolean handled # True if keypress has been dealt with
function Textbox:keyInput(char, rawchar)
  if not self.active then
    return false
  end
  local ui = self.panel.window.ui
  local line = type(self.text) == "table" and self.text[self.cursor_pos[1]] or self.text
  local pat = "%a%d_" -- which characters form "words" for ctrl+[left/right/backspace/delete]
  local new_line
  local handled = false
  if not self.char_limit or string.len(line) < self.char_limit then
    -- Upper- and lowercase letters
    if self.allowed_input.alpha then
      if #char == 1 and string.match(char, '%a') then
        handled = true
      end
    end
    -- Numbers
    if not handled and self.allowed_input.numbers then
      if #char == 1 and string.match(char, '%d') then
        handled = true
      end
    end
    -- Space, hyphen and plus sign
    if not handled and self.allowed_input.misc then
      if char == "space" or char == "-" or char == "+" then
        handled = true
      end
    end
  end
  -- Backspace (delete last char, or last word if ctrl is pressed)
  if not handled and char == "backspace" then
    if self.cursor_pos[2] == 0 then
      if type(self.text) == "table" and self.cursor_pos[1] > 1 then
        table.remove(self.text, self.cursor_pos[1])
        self.cursor_pos[1] = self.cursor_pos[1] - 1
        self.cursor_pos[2] = string.len(self.text[self.cursor_pos[1]])
        new_line = self.text[self.cursor_pos[1]] .. line
      end
    else
      local pos = self.cursor_pos[2] - 1
      if ui.app.key_modifiers.ctrl then
        pos = string.find(string.sub(line, 1, self.cursor_pos[2]),
            "[^" .. pat .. "][" .. pat .. "]+[^" .. pat .. "]*$") or 0
      end
      new_line = line:sub(1, pos) .. line:sub(self.cursor_pos[2] + 1, -1)
      self.cursor_pos[2] = pos
    end
    handled = true
  end
  -- Delete (delete next char, or next word if ctrl is pressed)
  if not handled and char == "delete" then
    if self.cursor_pos[2] == string.len(line) then
      if type(self.text) == "table" and self.cursor_pos[1] < #self.text then
        new_line = line .. self.text[self.cursor_pos[1] + 1]
        table.remove(self.text, self.cursor_pos[1] + 1)
      end
    else
      local pos = self.cursor_pos[2] + 2
      if ui.app.key_modifiers.ctrl then
        pos = (string.find(line, "[^" .. pat .. "][" .. pat .. "]",
            self.cursor_pos[2] + 1) or string.len(line)) + 1
      end
      new_line = line:sub(1, self.cursor_pos[2]) .. line:sub(pos, -1)
    end
    handled = true
  end
  -- Enter (newline or confirm)
  if not handled and (char == "return" or char == "enter") then
    if type(self.text) == "table" then
      local remainder = line:sub(self.cursor_pos[2] + 1, -1)
      self.text[self.cursor_pos[1]] = line:sub(1, self.cursor_pos[2])
      table.insert(self.text, self.cursor_pos[1] + 1, remainder)
      self.cursor_pos[1] = self.cursor_pos[1] + 1
      self.cursor_pos[2] = 0
      handled = true
    else
      self:confirm()
      return true
    end
  end
  -- Escape (abort)
  if not handled and char == "escape" then
    self:abort()
    return true
  end
  -- Arrow keys
  if not handled then
    if char == "up" then -- up
      if type(self.text) ~= "table" or self.cursor_pos[1] == 1 then
        -- to beginning of line
        self.cursor_pos[2] = 0
      else
        -- one line up
        self.cursor_pos[1] = self.cursor_pos[1] - 1
        self.cursor_pos[2] = math.min(self.cursor_pos[2], string.len(self.text[self.cursor_pos[1]]))
      end
      handled = true
    elseif char == "down" then -- down
      if type(self.text) ~= "table" or self.cursor_pos[1] == #self.text then
        -- to end of line
        self.cursor_pos[2] = string.len(line)
      else
        -- one line down
        self.cursor_pos[1] = self.cursor_pos[1] + 1
        self.cursor_pos[2] = math.min(self.cursor_pos[2], string.len(self.text[self.cursor_pos[1]]))
      end
      handled = true
    elseif char == "right" then -- right
      if self.cursor_pos[2] == string.len(line) then
        -- next line
        if type(self.text) == "table" and self.cursor_pos[1] < #self.text then
          self.cursor_pos[1] = self.cursor_pos[1] + 1
          self.cursor_pos[2] = 0
        end
      else
        if ui.app.key_modifiers.ctrl then
          -- to the right until next word or end of line
          self.cursor_pos[2] = string.find(line, "[^" .. pat .. "][" .. pat .. "]",
              self.cursor_pos[2] + 1) or string.len(line)
        else
          -- one to the right
          self.cursor_pos[2] = self.cursor_pos[2] + 1
        end
      end
      handled = true
    elseif char == "left" then -- left
      if self.cursor_pos[2] == 0 then
        -- previous line
        if type(self.text) == "table" and self.cursor_pos[1] > 1 then
          self.cursor_pos[1] = self.cursor_pos[1] - 1
          self.cursor_pos[2] = string.len(self.text[self.cursor_pos[1]])
        end
      else
        if ui.app.key_modifiers.ctrl then
          -- to the left until beginning of word or beginning of line
          self.cursor_pos[2] = string.find(string.sub(line, 1, self.cursor_pos[2]),
              "[^" .. pat .. "][" .. pat .. "]+[^" .. pat .. "]*$") or 0
        else
          -- one to the left
          self.cursor_pos[2] = self.cursor_pos[2] - 1
        end
      end
      handled = true
    end
  end
  -- Tab (reserved)
  if not handled and char == "tab" then
    handled = true
  end
  -- Home (beginning of line)
  if not handled and char == "home" then
    self.cursor_pos[2] = 0
    handled = true
  end
  -- End (end of line)
  if not handled and char == "end" then
    self.cursor_pos[2] = string.len(line)
    handled = true
  end
  if not self.char_limit or string.len(self.text) < self.char_limit then
    -- Experimental "all" category
    if not handled and self.allowed_input.all and
        not (char == "shift" or char == "ctrl" or char == "alt") then -- F-Keys
      handled = true
    end
  end
  if new_line then
    if type(self.text) == "table" then
      self.text[self.cursor_pos[1]] = new_line
    else
      self.text = new_line
    end
    -- update label
    self.panel:setLabel(self.text)
  end
  -- make cursor visible
  self.cursor_counter = 0
  self.cursor_state = true
  return handled
end

--- Handles actual text input.
---@param text (string|table) Text entered, or a table to set cursor position
function Textbox:textInput(text)
  if not self.active then
    return false
  end

  local line = type(self.text) == "table" and self.text[self.cursor_pos[1]] or self.text
  local new_line = line:sub(1, self.cursor_pos[2]) .. text .. line:sub(self.cursor_pos[2] + 1, -1)
  self.cursor_pos[2] = self.cursor_pos[2] + #text

  if type(self.text) == "table" then
    self.text[self.cursor_pos[1]] = new_line
  else
    self.text = new_line
  end

  -- update label
  self.panel:setLabel(self.text)
end

--- Limit input handled by textbox to specific classes of characters
--- For types, it is one of, or an table of any number of input types
---@param types (string|table)
---|"alpha" # Letters (lower and uppercase)
---|"numbers" # 0-9
---|"misc" # other characters, currently space and hyphen
---|"all" # experimental category that allows, theoretically, all input
---@return Textbox
function Textbox:allowedInput(types)
  if type(types) ~= "table" then types = {types} end
  self.allowed_input = {}
  for _, t in ipairs(types) do
    self.allowed_input[t] = true
  end
  return self
end

--- Limit input to a maximum of [limit] characters.
---@param limit (integer?) Number of characters until the textbox will stop accepting input, or nil to deactivate limit.
---@return Textbox
function Textbox:characterLimit(limit)
  self.char_limit = limit
  return self
end

---Set the text of the textbox to a given string or list of strings.
--- Use empty string to make textbox a single line textbox (default).
--- Use table with empty string {""} to make it a multiline textbox.
---@param text (string|table) The string or list of strings the textbox should contain.
---@return Textbox
function Textbox:setText(text)
  self.text = text
  self.panel:setLabel(self.text)
  return self
end

--- Set the textbox position
---@param x (integer) co-ordinate
---@param y (integer) co-ordinate
function Textbox:setPosition(x, y)
  self.button:setPosition(x, y)
end

--- Set the textbox size
---@param width (number) pixels
---@param height (number) pixels
function Textbox:setSize(width, height)
  self.button:setSize(width, height)
end

--- Convert a static panel into a textbox.
--- Textboxes consist of the panel given as a parameter, which is made into a
--- ToggleButton automatically, and handle keyboard input while active.
---@param panel (Panel) The panel that will serve as the textbox base.
---@param confirm_callback (function) The function to call when text is confirmed.
---@param abort_callback (function) The function to call when entering is aborted.
---@return Textbox
function Window:makeTextboxOnPanel(panel, confirm_callback, abort_callback)
  local textbox = setmetatable({
    panel = panel,
    confirm_callback = confirm_callback,
    abort_callback = abort_callback,
    button = nil, -- placeholder
    text = "",
    allowed_input = {
      alpha = true,
      numbers = true,
      misc = true,
    },
    char_limit = nil,
    visible = true,
    enabled = true,
    active = false,
    cursor_counter = 0,
    cursor_state = false,
    cursor_pos = {1, 1},
  }, textbox_mt)

  local button = panel:makeToggleButton(0, 0, panel.w, panel.h, nil, textbox.clicked, textbox)
  textbox.button = button

  self.textboxes[#self.textboxes + 1] = textbox
  self.ui:registerTextBox(textbox)
  return textbox
end

--- A window element used to accept hotkey configurations.
class "HotkeyBox"

---@class HotkeyBox
---@overload fun(): HotkeyBox
local HotkeyBox = _G["HotkeyBox"] ---@type HotkeyBox

function HotkeyBox:HotkeyBox()
  self.panel = nil
  self.confirm_callback = nil
  self.abort_callback = nil
  self.button = nil
  self.text = nil
  self.allowed_input = nil
  self.char_limit = nil
  self.visible = nil
  self.enabled = nil
  self.active = nil
  self.noted_keys = {}
end

local hotkeybox_mt = permanent("Window.<hotkeybox_mt>", getmetatable(HotkeyBox()))

--- Set the box to not active and run confirm callback, if any
function HotkeyBox:confirm()
  self:setActive(false)
  if self.confirm_callback then
    self.confirm_callback()
  end
  self.noted_keys = {}
end

--- Set the box to not active and run abort callback, if any
function HotkeyBox:abort()
  self:setActive(false)
  if self.abort_callback then
    self.abort_callback()
  end
  self.noted_keys = {}
end

--- Set the hotkeybox active status to true or false, taking care of any
--- additional things that need to be done: deactivate any other hotkeyboxes,
--- handle blinking cursor, keyboard repeat on/off, set button state accordingly
---@param active (boolean) whether to activate (true) or deactivate (false) the box
function HotkeyBox:setActive(active)
  local ui = self.panel.window.ui
  if active then
    -- Unselect any other hotkeybox
    for _, hotkeybox in ipairs(ui.hotkeyboxes) do
      if hotkeybox ~= self and hotkeybox.active then
        hotkeybox:abort()
      end
    end

    -- Update text
    self.panel:setLabel(self.text)
  end

  self.active = active
  -- Update button if necessary
  if self.button.toggled ~= active then
    self.button:toggle()
  end
end

--- Process click event on a hotkey box. We either enter the textbox editing
--- mode, or complete the edit.
function HotkeyBox:clicked()
  local active = self.button.toggled
  if active then
    self:setActive(true)
  else
    if self.text == "" then
      self:abort()
    else
      self:confirm()
    end
  end
end

--- Handle key input for hotkey box.
---@param char (string)
---@param rawchar (string)
---@param modifiers (any)
function HotkeyBox:keyInput(char, rawchar, modifiers)
  if not self.active then
    return false
  end
  -- Just return true so any key's we press aren't passed to anything else.
  return true
end

--- Limit input handled by textbox to specific classes of characters
--- For types, it is one of, or an table of any number of input types
---@param types (string|table)
---|"alpha" # Letters (lower and uppercase)
---|"numbers" # 0-9
---|"misc" # other characters, currently space and hyphen
---|"all" # experimental category that allows, theoretically, all input
---@return HotkeyBox
function HotkeyBox:allowedInput(types)
  if type(types) ~= "table" then types = {types} end
  self.allowed_input = {}
  for _, t in ipairs(types) do
    self.allowed_input[t] = true
  end
  return self
end

--- Set the text of the textbox to a given string or list of strings.
--- Use empty string to make textbox a single line textbox (default).
--- Use table with empty string {""} to make it a multiline textbox.
---@param text (string|table) The string or list of strings the textbox should contain.
function HotkeyBox:setText(text)
  self.text = text
  self.panel:setLabel(self.text)
  return self
end

--- Sets position of the hotkey box
---@see Button:setPosition
---@param x (integer) co-ordinate
---@param y (integer) co-ordinate
function HotkeyBox:setPosition(x, y)
  self.button:setPosition(x, y)
end

--- Set size of the hotkey box
---@see Button:setSize
---@param width (integer)
---@param height (integer)
function HotkeyBox:setSize(width, height)
  self.button:setSize(width, height)
end


--- Convert a static panel into a hotkeybox.
--- hotkeyboxes consist of the panel given as a parameter, which is made into a
--- ToggleButton automatically, and handle keyboard input while active.
---@param panel (Panel) The panel that will serve as the hotkeybox base.
---@param confirm_callback (function) The function to call when text is confirmed.
---@param abort_callback (function) The function to call when entering is aborted.
---@return HotkeyBox
function Window:makeHotkeyBoxOnPanel(panel, confirm_callback, abort_callback)
  local hotkeybox = setmetatable({
    panel = panel,
    confirm_callback = confirm_callback,
    abort_callback = abort_callback,
    button = nil, -- placeholder
    text = "",
    allowed_input = {
      alpha = true,
      numbers = true,
      misc = true,
    },
    char_limit = nil,
    visible = true,
    enabled = true,
    active = false,
    noted_keys = {},
  }, hotkeybox_mt)

  local button = panel:makeToggleButton(0, 0, panel.w, panel.h, nil, hotkeybox.clicked, hotkeybox)
  hotkeybox.button = button

  self.hotkeyboxes[#self.hotkeyboxes + 1] = hotkeybox
  self.ui:registerHotkeyBox(hotkeybox)
  return hotkeybox
end

--- Return the X and Y coordinates of the window as drawn on
--- the screen after factoring in the ui_scale.
---@return number # Scaled x co-ordinate
---@return number # Scaled y co-ordinate
function Window:getRealXY()
  local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  return self.x * s, self.y * s
end

--- Draw a single panel. ox/oy is the window origin, s the scale to draw
--- with.
---@param canvas (THRenderTarget) The canvas to draw on
---@param panel (Panel) The panel to draw
---@param ox (number) Window origin x coordinate
---@param oy (number) Window origin y coordinate
---@param s (number) Scale factor for panel positions and sprites
function Window:drawSinglePanel(canvas, panel, ox, oy, s)
  if not panel.visible then
    return
  end
  if panel.custom_draw then
    panel:custom_draw(canvas, ox, oy)
  else
    local panel_sprites = self.panel_sprites
    local panel_sprites_draw = panel_sprites and panel_sprites.draw
    if panel_sprites_draw then
      panel_sprites_draw(
          panel_sprites,
          canvas,
          panel.sprite_index,
          ox + panel.x * s,
          oy + panel.y * s,
          { flags = panel.draw_flags, scaleFactor = s })
    end
  end
end

--- Draw the window panels. ox/oy is the window origin, s the scale to draw
--- with; when called while a UI buffer is open the origin is buffer-local
--- and the scale is one. NB: deliberately not named drawPanels to avoid
--- clashing with subclass methods of the same name.
---@param canvas (THRenderTarget) The canvas to draw on
---@param ox (number) Window origin x coordinate
---@param oy (number) Window origin y coordinate
---@param s (number) Scale factor for panel positions and sprites
---@param skip_panel (Panel?) Panel to leave out, or nil
function Window:drawPanelSprites(canvas, ox, oy, s, skip_panel)
  local panel_sprites = self.panel_sprites
  local panel_sprites_draw = panel_sprites and panel_sprites.draw
  for _, panel in ipairs(self.panels) do
    if panel.visible and panel ~= skip_panel then
      if panel.custom_draw then
        panel:custom_draw(canvas, ox, oy)
      else
        panel_sprites_draw(
            panel_sprites,
            canvas,
            panel.sprite_index,
            ox + panel.x * s,
            oy + panel.y * s,
            { flags = panel.draw_flags, scaleFactor = s })
      end
    end
  end
end

--- Draw everything belonging to the window itself: border strips (via the
--- optional drawBorders hook), panels, and textbox cursors. ox/oy is the
--- window origin as expected by custom draw functions, s the scale to draw
--- with.
---@param canvas (THRenderTarget) The canvas to draw on
---@param ox (number) Window origin x coordinate
---@param oy (number) Window origin y coordinate
---@param s (number) Scale factor
function Window:drawOwnContent(canvas, ox, oy, s)
  local bg = self.background_panel
  local bg_underlay = bg ~= nil and self.drawBorders ~= nil
  if bg_underlay and bg.visible then
    -- The background underlays the border strips so that the strips' inner
    -- transparent texels read the background before the stretch.
    self:drawSinglePanel(canvas, bg, ox, oy, s)
  end
  if self.drawBorders then
    self:drawBorders(canvas, ox, oy, s)
  end
  if self.panels[1] then
    self:drawPanelSprites(canvas, ox, oy, s, bg_underlay and bg or nil)
  end
  if not class.is(self, UI) then -- prevent UI (sub)class from handling the textboxes too
    for _, box in ipairs(self.textboxes) do
      box:drawCursor(canvas, ox, oy)
    end
  end
  if not class.is(self, UI) then -- prevent UI (sub)class from handling the hotkeyboxes too
    for _, _ in ipairs(self.hotkeyboxes) do
      -- Empty right now. Don't know if I need it. -- LEIGET
    end
  end
end

--- Draw the child windows of this window, from top to bottom.
---@param canvas (THRenderTarget) The canvas to draw on
---@param x (number) Window origin x coordinate
---@param y (number) Window origin y coordinate
function Window:drawChildren(canvas, x, y)
  if self.windows then
    local windows = self.windows
    for i = #windows, 1, -1 do
      if windows[i].visible then
        windows[i]:draw(canvas, x, y)
      end
    end
  end
end

function Window:draw(canvas, x, y)
  local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  x, y = x + self.x * s, y + self.y * s
  local m = self.buffer_margins
  local ml, mu, mr, md = 0, 0, 0, 0
  if m then
    ml, mu = m.left or 0, m.upper or 0
    mr, md = m.right or 0, m.lower or 0
  end
  local has_content = self.panels[1] ~= nil or self.drawBorders ~= nil
  local opened = false
  if s > 1 and has_content and self.width and self.height and
      not self.no_render_buffer then
    -- Draw the window content at scale one into an offscreen buffer large
    -- enough for the border strips, which is composited with a single
    -- upscale when the buffer ends. Content drawn into the buffer covers
    -- earlier buffer content, so e.g. the window background hides the
    -- border strips' transparent texels before the stretch.
    opened = canvas:beginWindowBuffer(x - ml * s, y - mu * s,
        self.width + (ml + mr), self.height + (mu + md), s)
  end
  if opened then
    local gfx = TheApp.gfx
    local old_override = gfx.ui_scale_override
    gfx.ui_scale_override = true
    local ok, result = pcall(self.drawOwnContent, self, canvas, ml, mu, 1)
    gfx.ui_scale_override = old_override
    -- The buffer must always be closed before child windows are drawn, so
    -- that they composite on top of it.
    canvas:endWindowBuffer()
    if not ok then
      error(result, 0)
    end
  else
    self:drawOwnContent(canvas, x, y, s)
  end
  self:drawChildren(canvas, x, y)
end

--- Handle language change for window
function Window:onChangeLanguage()
  if self.windows then
    for _, window in ipairs(self.windows) do
      window:onChangeLanguage()
    end
  end
end

--- Handle change of cursor position (when in game?)
---@param x (integer) co-ordinate
---@param y (integer) co-ordinate
---@return boolean repaint # Where true, a repaint occurs
function Window:onCursorWorldPositionChange(x, y)
  local repaint = false
  if self.windows then
    for _, window in ipairs(self.windows) do
      if window:onCursorWorldPositionChange(x - window.x, y - window.y) then
        repaint = true
      end
    end
  end
  return repaint
end

--- Check if the cursor click hit a panel
---@param x (integer) co-ordinate relative to entire window
---@param y (integer) co-ordinate relative to entire window
---@param panel (Panel) Panel to be checked
---@return boolean # True if hit
function Window:hitTestPanel(x, y, panel)
  local s = panel.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  local xpos, ypos = x - panel.x * s, y - panel.y * s
  if panel.visible and xpos >= 0 and ypos >= 0 then
    if panel.w and panel.h then
      if xpos <= panel.w * s and ypos <= panel.h * s then
        return true
      end
    else
      if self.panel_sprites:hitTest(panel.sprite_index, math.floor(xpos / s), math.floor(ypos / s)) then
        return true
      end
    end
  end
  return false
end

--- Used to test if cursor is currently hovering over certain area in dialog.
---@param active_hover (boolean) Is cursor already hovers over it?
---@param mouse_x (integer) Mouse X coordinate
---@param mouse_y (integer) Mouse Y coordinate
---@param min_x (integer) Minimum X area
---@param max_x (integer) Maximum X area
---@param min_y (integer) Minimum Y area
---@param max_y (integer) Maximum Y area
---@return boolean # True if hovering in area
function Window:hoverTest(active_hover, mouse_x, mouse_y, min_x, max_x, min_y, max_y)
  local is_currently_hovering = mouse_x > min_x and mouse_x < max_x and mouse_y > min_y and mouse_y < max_y
  if is_currently_hovering then
    if not active_hover then
      self.ui:playSound("HLight5.wav")
    end
    return true
  end
  return false
end

--- Used to test if the window has a (non-transparent) pixel at the given position.
---@param x (integer) The X coordinate of the pixel to test, relative to the top-left corner of the window.
---@param y (integer) The Y coordinate of the pixel to test, relative to the top-left corner of the window.
---@return boolean # Hit result
function Window:hitTest(x, y)
  if self.panels[1] then
    for _, panel in ipairs(self.panels) do
      if self:hitTestPanel(x, y, panel) then
        return true
      end
    end
  end
  if self.windows then
    for _, child in ipairs(self.windows) do
      local s = child.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if child:hitTest(x - child.x * s, y - child.y * s) then
        return true
      end
    end
  end
  return false
end

--- Handle a mouse down event in a window
---@param button (string) Whether it is a left or right click
---@param x (integer) co-ordinate of click
---@param y (integer) co-ordinate of click
---@return boolean repaint # Specifies ia repaint is required
function Window:onMouseDown(button, x, y)
  local repaint = false
  if not self.visible then return false end
  if self.windows then
    for _, window in ipairs(self.windows) do
      local ws = window.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if window:onMouseDown(button, x - window.x * ws, y - window.y * ws) then
        repaint = true
        break
      end
    end
  end
  if not repaint and (button == "left" or button == "right") then
    for _, btn in ipairs(self.buttons) do
      local bs = btn.panel_for_sprite.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if btn.enabled and
          btn.x * bs <= x and x < btn.r * bs and btn.y * bs <= y and y < btn.b * bs and
          (button == "left" or btn.on_rightclick ~= nil) then
        btn.panel_for_sprite.sprite_index = btn.sprite_index_active
        self.active_button = btn
        btn.active = true
        btn.panel_for_sprite.lowered = btn.panel_lowered_active
        if btn.is_repeat then
          -- execute callback once, then wait some ticks before repeatedly executing
          btn:handleClick(button)
        end
        self.btn_repeat_delay = 10
        repaint = true
        break
      end
    end
    local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
    for _, bar in ipairs(self.scrollbars) do
      if bar.enabled and self:hitTestPanel(x, y, bar.slider) then
        self.active_scrollbar = bar
        bar.active = true
        bar.down_x = x / s - bar.slider.x
        bar.down_y = y / s - bar.slider.y
        repaint = true
        break
      end
    end
  end
  if self:hitTest(x, y) then
    if button == "left" and not repaint then
      self:beginDrag(x, y)
    end
    repaint = true
  end

  if repaint then
    self:bringToTop()
  end
  return repaint
end

--- Get the name of the saved window position group.
--- When the user drags a window, the new position of the window is saved, and
--- then when any windows in the same group are opened in the future, the position
--- of the new window is set to the saved position. By default, each window class
---is its own group, but by overriding this method, that can be changed.
---@return any # a class
function Window:getSavedWindowPositionName()
  return class.type(self)
end

--- Handle a mouse up event in a window
---@param button (string) Whether it is a left or right click
---@param x (integer) co-ordinate of click
---@param y (integer) co-ordinate of click
---@return boolean repaint # Specifies ia repaint is required
function Window:onMouseUp(button, x, y)
  local repaint = false

  if self.dragging then
    self.ui.drag_mouse_move = nil
    self.dragging = false
    local config = self.ui.app.runtime_config
    if not config.window_position then
      config.window_position = {}
    end
    config = config.window_position
    local name = self:getSavedWindowPositionName()
    if not config[name] then
      config[name] = {}
    end
    config = config[name]
    config.x = self.x_original
    config.y = self.y_original
    return false
  end

  if self.windows then
    for _, window in ipairs(self.windows) do
      local s = window.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if window:onMouseUp(button, x - window.x * s, y - window.y * s) then
        repaint = true
        break -- Click has been handled. No need to look any further.
      end
    end
  end

  if button == "left" or button == "right" then
    local btn = self.active_button
    if btn then
      local bs = btn.panel_for_sprite.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      btn.panel_for_sprite.sprite_index = btn.sprite_index_normal
      btn.active = false
      btn.panel_for_sprite.lowered = btn.panel_lowered_normal
      self.active_button = false
      self.btn_repeat_delay = nil
      if btn.enabled and not btn.is_repeat and btn.x * bs <= x and x < btn.r * bs and btn.y * bs <= y and y < btn.b * bs then
        btn:handleClick(button)
      end
      repaint = true
    end
    local bar = self.active_scrollbar
    if bar then
      self.active_scrollbar = nil
      bar.active = false
      bar.down_x = nil
      bar.down_y = nil
    end
  end

  return repaint
end

--- This function can be used to control mousewheel input (i.e. scrolling).
--- Override this function in derived classes, with what you'd like to happen
--- on this event.
---@param x (number) Mousewheel has moved on the horizontal axis (-1 is leftward movement, +1 is rightward movement)
---@param y (number) Mousewheel has moved on the vertical axis (-1 is downward movement, +1 is upward movement)
---@return boolean repaint # if screen is to be redrawn.
function Window:onMouseWheel(x, y)
  local repaint = false
  if self.windows then
    for _, window in ipairs(self.windows) do
      if window:onMouseWheel(x, y) then
        repaint = true
        break -- Scroll has been handled. No need to look any further.
      end
    end
  end
  return repaint
end

--- Choose a useful setPosition representation for the position of a window,
--- either in absolute offset if near the screen edge, or as the ratio to the
--- screen width (height).
---@param pos (number) Screen position of the window's left (top) edge.
---@param scale (number) UI scale.
---@param size (number) Unscaled width (height) of the window.
---@param dim_size (number) Width (height) of the render area in screen pixels.
---@return number # Position in Window:setPosition representation.
local --[[persistable:window_drag_position_representation]] function getNicestPositionRepresentation(pos, scale, size, dim_size)
  if size == dim_size then
    return 0.5
  end

  local left_rel = pos
  local right_rel = pos + size * scale - dim_size
  local rel = pos / (dim_size - size * scale)
  if 0.15 < rel and rel < 0.85 then
    return rel
  end
  if left_rel <= 0 then
    return 0
  end
  if right_rel >= 0 then
    return -0.1
  end
  -- Avoid Window:setPosition special representations for [0, 1)
  if left_rel <= -right_rel then
    return math.floor(left_rel / scale)
  else
    return math.floor(right_rel / scale)
  end
end

local --[[persistable:window_drag_round]] function round(value, amount)
  return amount * math.floor(value / amount + 0.5)
end

--- Initiate dragging of the window.
---@param x The X position of the cursor in window coordinates.
---@param y The Y position of the cursor in window coordinates.
---@return boolean? # False if drag not possible
function Window:beginDrag(x, y)
  if not self.width or not self.height or not self.ui or
      self.ui.app.runtime_config.lock_windows or not self.draggable then
    -- Need width, height and UI to do a drag
    return false
  end

  local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  self.dragging = true
  self.ui.drag_mouse_move = --[[persistable:window_drag_mouse_move]] function (sx, sy)
    -- sx and sy are cursor screen co-ords. Convert to window's new abs co-ords
    sx = sx - x
    sy = sy - y
    -- Calculate best positioning
    local w, h = TheApp.video:getRenderSize()
    if TheApp.key_modifiers.ctrl then
      local px = round(sx / (w - self.width * s), 0.1)
      local py = round(sy / (h - self.height * s), 0.1)
      if px >= 1 then
        px = -0.1
      elseif px < 0 then
        px = 0
      end
      if py >= 1 then
        py = -0.1
      elseif py < 0 then
        py = 0
      end
      self:setPosition(px, py)
    else
      local px = getNicestPositionRepresentation(sx, s, self.width, w)
      local py = getNicestPositionRepresentation(sy, s, self.height, h)
      self:setPosition(px, py)
    end
  end
  return true
end

--- Called when the user moves the mouse.
---@param x (integer) The new X coordinate of the cursor, relative to the top-left corner of the window.
---@param y (integer) The new Y coordinate of the cursor, relative to the top-left corner of the window.
---@param dx (integer) The number of pixels which the cursor moved horizontally.
---@param dy (integer) The number of pixels which the cursor moved vertically.
---@return boolean repaint # if screen is to be redrawn.
function Window:onMouseMove(x, y, dx, dy)
  local repaint = false

  self.cursor_x = x
  self.cursor_y = y

  if self.windows then
    for _, window in ipairs(self.windows) do
      local s = window.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if window:onMouseMove(x - window.x * s, y - window.y * s, dx, dy) then
        repaint = true
      end
    end
  end

  if self.active_button then
    local btn = self.active_button
    local index = btn.sprite_index_blink or btn.sprite_index_normal
    local bs = btn.panel_for_sprite.apply_ui_scale and TheApp.gfx:getUIScale() or 1
    if btn.x * bs <= x and x < btn.r * bs and btn.y * bs <= y and y < btn.b * bs then
      index = btn.sprite_index_active
      self.active_button.active = true
      btn.panel_for_sprite.lowered = btn.panel_lowered_active
    else
      self.active_button.active = false
      btn.panel_for_sprite.lowered = btn.panel_lowered_normal
      for _, button in ipairs(self.buttons) do
        bs = btn.panel_for_sprite.apply_ui_scale and TheApp.gfx:getUIScale() or 1
        if button.enabled and button.x * bs <= x and x < button.r * bs and button.y * bs <= y and y < button.b * bs then
          button.panel_for_sprite.sprite_index = button.sprite_index_active
          button.active = true
          button.panel_for_sprite.lowered = button.panel_lowered_active
          self.active_button = button
          repaint = true
          break
        end
      end
    end
    if btn.panel_for_sprite.sprite_index ~= index then
      btn.panel_for_sprite.sprite_index = index
      repaint = true
    end
  end

  if self.active_scrollbar then
    local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
    local bar = self.active_scrollbar
    if bar.direction == "x" then
      bar:setXorY(math.floor(x / s - bar.down_x))
    elseif bar.direction == "y" then
      bar:setXorY(math.floor(y / s - bar.down_y))
    end
  end

  return repaint
end

--- Called regularly at a rate independent of the game speed.
function Window:onTick()
  if self.active_button then
    local btn = self.active_button
    local mouse_btn = self.buttons_down.mouse_left and "left" or self.buttons_down.mouse_right and "right" or nil
    if mouse_btn then
      if self.btn_repeat_delay > 0 then
        self.btn_repeat_delay = self.btn_repeat_delay - 1
      else
        if btn.active and btn.is_repeat then
          self.btn_repeat_delay = 2
          btn:handleClick(mouse_btn)
        end
      end
    end
  end
  if self.blinking_button then
    self.blink_counter = self.blink_counter + 1
    if self.blink_counter == 20 then
      self.blink_counter = 0
      local btn = self.buttons[self.blinking_button]
      btn.sprite_index_blink = btn.sprite_index_blink == btn.sprite_index_active and btn.sprite_index_normal or btn.sprite_index_active
      if btn.enabled and not btn.active then
        btn.panel_for_sprite.sprite_index = btn.sprite_index_blink
      end
    end
  end
  if not class.is(self, UI) then -- prevent UI (sub)class from handling the textboxes too
    for _, box in ipairs(self.textboxes) do
      box:onTick()
    end
  end
  if self.windows then
    for _, window in ipairs(self.windows) do
      window:onTick()
    end
  end
end

--- Called regularly at the same rate that entities are ticked.
function Window:onWorldTick()
  if self.windows then
    for _, window in ipairs(self.windows) do
      window:onWorldTick()
    end
  end
end

--- Bring the window to the top of its parent
function Window:bringToTop()
  if self.parent then
    self.parent:sendToTop(self)
  end
end

--- Tell the window to bring the specified sub-window to its top
function Window:sendToTop(window)
  local window_index
  if self.windows then
    for i = 1, #self.windows do -- Search specified window in windows list
      if self.windows[i] == window then
        window_index = i -- Keep window index
        break
      end
    end
  end

  if window_index ~= nil then
    local insert_pos
    if window.on_top then
      insert_pos = 1
    else
      -- First position after any on_top windows
      for i = 1, #self.windows do
        if not self.windows[i].on_top then
          insert_pos = i
          break
        end
      end
      insert_pos = insert_pos or #self.windows + 1
    end
    table.remove(self.windows, window_index)       -- Remove the window from the list
    table.insert(self.windows, insert_pos, window) -- And reinsert it at the before computed position
  end
end

--- Tell the window to bring the specified sub-window to its bottom
function Window:sendToBottom(window)
  if self.windows then
    for i = 1, #self.windows do -- Search specified window in windows list
      if self.windows[i] == window then
        table.remove(self.windows, i)       -- Remove the window from the list
        table.insert(self.windows, #self.windows + 1, window) -- And reinsert it at the end
        break
      end
    end
  end
end

--- Make a button start a blink cycle
--- Note: Only one button can blink at a time for a window
---@param button_index (number)
function Window:startButtonBlinking(button_index)
  self.blinking_button = button_index
  self.blink_counter = 0
  local btn = self.buttons[button_index]
  btn.sprite_index_blink = btn.sprite_index_normal
end

--- End a button blink cycle
function Window:stopButtonBlinking()
  -- Does any button actually blink?
  if self.blinking_button then
    local btn = self.buttons[self.blinking_button]
    btn.panel_for_sprite.sprite_index = btn.sprite_index_normal
    btn.sprite_index_blink = nil
    self.blinking_button = false
    self.blink_counter = 0
  end
end

---@alias TooltipRegion {text: string?, callback: function?, x: number, y: number, r: number, b: number, tooltip_x: number, tooltip_y: number}

--- Create a static (non-changeable) tooltip to be displayed in a certain region.
--- tooltip_x and tooltip_y are optional; if not specified, it will default to top center of region.
---@param text (string) The string to display.
---@param x (integer) The X coordinate relative to the top-left corner.
---@param y (integer) The Y coordinate relative to the top-left corner.
---@param r (integer) The right (X + width) coordinate relative to the top-left corner.
---@param b (integer) The bottom (Y + height) coordinate relative to the top-left corner.
---@param tooltip_x (integer?) The X coordinate to display the tooltip at.
---@param tooltip_y (integer?) The Y coordinate to display the tooltip at.
---@return TooltipRegion region
function Window:makeTooltip(text, x, y, r, b, tooltip_x, tooltip_y, apply_ui_scale)
  local region = {
    text = text, x = x, y = y, r = r, b = b,
    tooltip_x = tooltip_x or math.round((x + r) / 2), -- optional
    tooltip_y = tooltip_y or y,                     -- optional
  }
  self.tooltip_regions[#self.tooltip_regions + 1] = region
  return region
end

--- Create a dynamic tooltip to be displayed in a certain region.
--- tooltip_x and tooltip_y are optional; if not specified, it will default to top center of region.
---@param callback (function) A function that returns the string to display or nil for no tooltip.
---@param x (integer) The X coordinate relative to the top-left corner.
---@param y (integer) The Y coordinate relative to the top-left corner.
---@param r (integer) The right (X + width) coordinate relative to the top-left corner.
---@param b (integer) The bottom (Y + height) coordinate relative to the top-left corner.
---@param tooltip_x (integer?) The X coordinate to display the tooltip at.
---@param tooltip_y (integer?) The Y coordinate to display the tooltip at.
---@return TooltipRegion region
function Window:makeDynamicTooltip(callback, x, y, r, b, tooltip_x, tooltip_y)
  local region = {
    callback = callback, x = x, y = y, r = r, b = b,
    tooltip_x = tooltip_x or math.round((x + r) / 2), -- optional
    tooltip_y = tooltip_y or y,                     -- optional
  }
  self.tooltip_regions[#self.tooltip_regions + 1] = region
  return region
end

--- Whether this is a CorsixTH-drawn UI (not TH97 HUD)
---@return boolean
function Window:isModernUI()
  local window = self
  while window do
    if window.modern_ui ~= nil then
      return window.modern_ui
    end
    window = window.parent
  end
  return false
end

--- Grab tooltip for specified window element.
--- An 'element' can either be a panel, a button, or a tooltip region.
---@see Window:getTooltipAt
---@param elem (Panel|Button|TooltipRegion) A panel, button, or tooltip region
---@param x (number) co-ordinate
---@param y (number) co-ordinate
---@return {text: string, x: number?, y: number?} # contains tooltip text, and position, nil for at the mouse cursor
function Window:getTooltipForElement(elem, x, y)
  local text
  if elem.callback then
    text = elem.callback(x, y)
  else
    text = elem.text
  end
  local apply_ui_scale = self.apply_ui_scale
  if elem.apply_ui_scale ~= nil then
    apply_ui_scale = elem.apply_ui_scale
  elseif elem.panel_for_sprite and elem.panel_for_sprite.apply_ui_scale ~= nil then
    apply_ui_scale = elem.panel_for_sprite.apply_ui_scale
  end
  local elem_scale = apply_ui_scale and TheApp.gfx:getUIScale() or 1
  local window_scale = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  local xpos, ypos
  -- NB: leaving both positions nil means position at mouse cursor.
  if not self:isModernUI() then
    xpos = elem.tooltip_x and elem.tooltip_x * elem_scale or nil
    ypos = elem.tooltip_y and elem.tooltip_y * elem_scale or nil
    if xpos then xpos = xpos + self.x * window_scale end
    if ypos then ypos = ypos + self.y * window_scale end
  end
  if text then
    return { text = text, x = xpos, y = ypos }
  end
end

--- Query the window for tooltip text to display for a particular position.
--- Tooltips are either associated with buttons, panels, or a region.
-- (see Button:setTooltip, Panel:setTooltip, Window:make[Dynamic]Tooltip)
--- Button tooltips take precedence over region tooltips, which again take precedence over panels.
-- Returns tooltip in form of { text = .. , x = .. , y = .. }, a nil position
-- meaning the tooltip is drawn at the mouse cursor, or nil for no tooltip.
---@param x (integer) The X coordinate relative to the top-left corner.
---@param y (integer) The Y coordinate relative to the top-left corner.
---@return {text: string, x: number?, y: number?}?
function Window:getTooltipAt(x, y)
  local s = self.apply_ui_scale and TheApp.gfx:getUIScale() or 1
  if x < 0 or y < 0 or (self.width and x >= self.width * s) or (self.height and y >= self.height * s) then
    return
  end
  if self.windows then
    for _, window in ipairs(self.windows) do
      local ws = window.apply_ui_scale and TheApp.gfx:getUIScale() or 1
      if window:hitTest(x - window.x * ws, y - window.y * ws) then
        return window:getTooltipAt(x - window.x * ws, y - window.y * ws)
      end
    end
  end
  for _, btn in ipairs(self.buttons) do
    local bs = btn.panel_for_sprite.apply_ui_scale and TheApp.gfx:getUIScale() or 1
    if btn.panel_for_sprite.visible ~= false and
        btn.tooltip and
        btn.x * bs <= x and x < btn.r * bs and btn.y * bs <= y and y < btn.b * bs then
      return self:getTooltipForElement(btn.tooltip, x, y)
    end
  end
  for _, region in ipairs(self.tooltip_regions) do
    if region.enabled ~= false and region.x * s <= x and x < region.r * s and region.y * s <= y and y < region.b * s then
      return self:getTooltipForElement(region, x, y)
    end
  end
  for _, pnl in ipairs(self.panels) do
    if pnl.tooltip and self:hitTestPanel(x, y, pnl) then
      return self:getTooltipForElement(pnl.tooltip, x, y)
    end
  end
end

--- Afterload handler for Panel
function Panel:afterLoad(old, new)
  if old < 160 then
    self.lowered_colour = self.colour
  end
  if old < 236 then
    self.apply_ui_scale = true
  end
end

--- Stub to be extended in subclasses, if needed.
function Window:afterLoad(old, new)
  if old < 2 then
    -- Scrollbars were added
    self.scrollbars = {}
  end
  if old < 3 then
    -- Textboxes were added
    self.textboxes = {}
  end
  if old < 22 then
    self.draggable = true
  end
  if old < 32 then
    -- ui added to buttons
    for _, btn in ipairs(self.buttons) do
      btn.ui = self.ui
    end
  end
  if old < 132 then
    -- Hotkey boxes were added.
    self.hotkeyboxes = {}
  end
  if old < 236 then
    self.apply_ui_scale = true
  end

  -- If a window or panel is asked to close during an afterLoad cycle we
  -- can skip entries so use backwards iteration here instead
  if self.windows then
    for i = #self.windows, 1, -1 do
      local window = self.windows[i]
      if window then
        window:afterLoad(old, new)
      end
    end
  end

  if self.panels then
    for i = #self.panels, 1, -1 do
      local panel = self.panels[i]
      if panel then
        panel:afterLoad(old, new)
      end
    end
  end
end

Window.Panel = Panel
Window.Button = Button
Window.Scrollbar = Scrollbar
Window.Textbox = Textbox
Window.HotkeyBox = HotkeyBox

return Window
