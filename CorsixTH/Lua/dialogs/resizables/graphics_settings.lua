--[[ Copyright (c) 2026 Stephen Baker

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
local UIConfirmDialog = cth_require("dialogs.confirm_dialog")
local UIDropdown = cth_require("dialogs.resizables.dropdown")
local UIInformation = cth_require("dialogs.information")
local UIResizable = cth_require("dialogs.resizable")

local App = _G['App'] ---@type App

local col = {
  bg             = Colours.PanelDefault,
  button         = Colours.PanelDefault,
  setting        = Colours.Setting,
  setting_active = Colours.SettingActive,
  scrollbar      = Colours.Scrollbar,
  disabled       = Colours.Disabled,
  title          = Colours.Title,
  caption        = Colours.Caption,
  textbox        = Colours.Textbox,
}

---Determine if given resolution would result in integer scaling on fullscreen
---@param width integer resolution width
---@param height integer resolution height
---@return boolean
local best_override_resolution = function(width, height)
  local dw, dh = TheApp.video:getDisplayRenderSize()
  local sw = dw / width
  local sh = dh / height

  if sw == math.floor(sw) then
    -- Exactly matches integer scale ratio
    if sw == sh then
      return true
    end

    -- letter boxes with integer scale ratio
    if height * sw < dh then
      return true
    end
  end

  if sh == math.floor(sh) then
    -- pillar boxes with integer scale ratio
    if width * sh < dw then
      return true
    end
  end

  return false
end

local available_override_resolutions = function()
  local opts = {
    {text = _S.graphics_window.option_off },
    {text = "640x480 (4:3)",     width = 640,  height = 480  },
    {text = "720x540 (4:3)",     width = 720,  height = 540  },
    {text = "800x600 (4:3)",     width = 800,  height = 600  },
    {text = "960x720 (4:3)",     width = 800,  height = 600  },
    {text = "720x480 (3:2)",     width = 720,  height = 480  },
    {text = "640x512 (5:4)",     width = 640,  height = 512  },
    {text = "960x540 (16:9)",    width = 960,  height = 540  },
    {text = "1280x720 (16:9)",   width = 1280, height = 720  },
    {text = "960x600 (16:10)",   width = 960,  height = 600  },
    {text = "1280x800 (16:10)",  width = 1280, height = 800  },
  }
  for _, v in ipairs(opts) do
    if v.width and best_override_resolution(v.width, v.height) then
      v.text = v.text .. "*"
    end
  end
  return opts
end

local available_override_resolution_scale_modes = function()
  local sm = {
    { text = _S.graphics_window.scale_mode_none, tooltip = _S.tooltip.graphics_window.scale_mode_none, id = 0 },
    { text = _S.graphics_window.scale_mode_integer, tooltip = _S.tooltip.graphics_window.scale_mode_integer, id = 1 },
    { text = _S.graphics_window.scale_mode_nearest, tooltip = _S.tooltip.graphics_window.scale_mode_nearest, id = 2 },
    { text = _S.graphics_window.scale_mode_linear, tooltip = _S.tooltip.graphics_window.scale_mode_linear, id = 3 },
  }
  return sm
end

-- Generate predefined window sizes the player can choose from; as well as
-- including the custom option at the bottom. Where UI scaling prevents a
-- window size option from being selected, grey it out instead and move to
-- the bottom of the list.
local available_window_sizes = function()
  local suggested_window_sizes = {
    {text = "640x480 (4:3)",     width = 640,  height = 480  },
    {text = "800x600 (4:3)",     width = 800,  height = 600  },
    {text = "1024x768 (4:3)",    width = 1024, height = 768  },
    {text = "1280x960 (4:3)",    width = 1280, height = 960  },
    {text = "1600x1200 (4:3)",   width = 1600, height = 1200 },
    {text = "1920x1440 (4:3)",   width = 1920, height = 1440 },
    {text = "1280x1024 (5:4)",   width = 1280, height = 1024 },
    {text = "1280x720 (16:9)",   width = 1280, height = 720  },
    {text = "1366x768 (16:9)",   width = 1366, height = 768  },
    {text = "1600x900 (16:9)",   width = 1600, height = 900  },
    {text = "1920x1080 (16:9)",  width = 1920, height = 1080 },
    {text = "2560x1440 (16:9)",  width = 2560, height = 1440 },
    {text = "3840x2160 (16:9)",  width = 3840, height = 2160 },
    {text = "1280x800 (16:10)",  width = 1280, height = 800  },
    {text = "1440x900 (16:10)",  width = 1440, height = 900  },
    {text = "1680x1050 (16:10)", width = 1680, height = 1050 },
    {text = "1920x1200 (16:10)", width = 1920, height = 1200 },
  }

  local enable_list, disable_list = {}, {}
  local max_window_width, max_window_height = TheApp.video:getMaxWindowSize()

  -- It is possible that getMaxWindowSize could fail to detect the actual
  -- available display space, in which case it will return 0, 0.
  -- In that case we don't have any information to hide a window size from the
  -- user, so set the maximum to large enough values that nothing in the list
  -- will be disabled. The numbers below are arbitrarily large.
  if max_window_width == 0 or max_window_height == 0 then
    max_window_width = 4000
    max_window_height = 3000
  end

  for _, opt in ipairs(suggested_window_sizes) do
    local enabled = opt.width <= max_window_width and opt.height <= max_window_height
    opt.disabled = not enabled
    opt.tooltip = opt.disabled and { _S.tooltip.graphics_window.window_size_does_not_fit }
    if enabled then
      enable_list[#enable_list + 1] = opt
    else
      disable_list[#disable_list + 1] = opt
    end
  end

  local res = enable_list
  -- Show custom button before disabled items
  res[#res + 1] = {
    text = _S.graphics_window.custom_window_size, custom = true
  }

  for i = 1, #disable_list do
    res[#res + 1] = disable_list[i]
  end

  return res
end

local available_ui_scales = function()
  local res = {}
  res[1] = { text = _S.graphics_window.scale_auto, scale = 0 }
  for s = 1, 4 do
    res[#res + 1] = { text = tostring(s * 100) .. '%', scale = s }
  end
  return res
end

local available_cursor_scales = function()
  local res = {}
  res[1] = { text = _S.graphics_window.scale_auto, scale = 0 }
  for s = 1, 4 do
    res[#res + 1] = { text = tostring(s * 100) .. '%', scale = s }
  end
  return res
end

--! A custom window size selection window
class "UIWindowSize" (UIResizable)

---@alias WindowSizeCallBack fun(new_width: integer, new_height: integer)

---@class UIWindowSize: UIResizable
---@overload fun(ui: UI, callback: WindowSizeCallBack): UIWindowSize
local UIWindowSize = _G["UIWindowSize"] ---@type UIWindowSize

---@param ui UI
---@param callback WindowSizeCallBack? Callback with the new size.
function UIWindowSize:UIWindowSize(ui, callback)
  self:UIResizable(ui, 200, 140, col.bg)

  local app = ui.app
  self.modal_class = "window_size"
  self.modern_ui = true
  self.on_top = true
  self.esc_closes = true
  self.resizable = false
  self:setDefaultPosition(0.5, 0.5)
  self.default_button_sound = "selectx.wav"

  self.callback = callback

  -- Window parts definition
  -- Title
  self:addBevelPanel(20, 10, 160, 20, col.title):setLabel(_S.graphics_window.window_size)
    .lowered = true

  -- Textboxes
  self:addBevelPanel(20, 40, 80, 20, col.caption, col.bg, col.bg):setLabel(_S.graphics_window.width)
  self.width_textbox = self:addBevelPanel(100, 40, 80, 20, col.textbox, col.bg, col.bg)
    :setTooltip(_S.tooltip.graphics_window.width)
    :makeTextbox():allowedInput("numbers"):characterLimit(4):setText(tostring(app.config.width))

  self:addBevelPanel(20, 60, 80, 20, col.caption, col.bg, col.bg):setLabel(_S.graphics_window.height)
  self.height_textbox = self:addBevelPanel(100, 60, 80, 20, col.textbox, col.bg, col.bg)
    :setTooltip(_S.tooltip.graphics_window.height)
    :makeTextbox():allowedInput("numbers"):characterLimit(4):setText(tostring(app.config.height))

  -- Apply and cancel
  self:addBevelPanel(100, 90, 80, 40, col.button):setIcon("confirm"):setLabel(_S.graphics_window.apply)
    :makeButton(0, 0, 80, 40, nil, self.ok):setTooltip(_S.tooltip.graphics_window.apply)
  self:addBevelPanel(20, 90, 80, 40, col.button):setIcon("cancel"):setLabel(_S.graphics_window.cancel)
    :makeButton(0, 0, 80, 40, nil, self.cancel):setTooltip(_S.tooltip.graphics_window.cancel)
end

function UIWindowSize:cancel()
  self:close(false)
end

function UIWindowSize:ok()
  local width, height = tonumber(self.width_textbox.text) or 0, tonumber(self.height_textbox.text) or 0
  local min_w = App.MIN_WINDOW_WIDTH
  local min_h = App.MIN_WINDOW_HEIGHT
  if width < min_w or height < min_h then
    local err = {_S.errors.minimum_screen_size:format(min_w, min_h)}
    self.ui:addWindow(UIInformation(self.ui, err))
  elseif width > 3000 or height > 2000 then
    self.ui:addWindow(UIConfirmDialog(self.ui, false,
      _S.confirmation.maximum_screen_size,
      --[[persistable:maximum_screen_size_confirm_dialog]]function()
      self:close(true)
      self:close(false)
      end
      ))
  else
    self:close(true)
  end
end

function UIWindowSize:onMouseUp(button, x, y)
  if not self:hitTest(x, y) then
    self:close(false)
  end
  UIResizable.onMouseUp(self, button, x, y)
end

--- Closes the window size dialog
--- @param ok (boolean?) whether the window size entry was confirmed (true) or aborted (false)
function UIWindowSize:close(ok)
  UIResizable.close(self)
  if ok and self.callback then
    self.callback(tonumber(self.width_textbox.text) or 0, tonumber(self.height_textbox.text) or 0)
  end
end

class "UIGraphicSettings" (UIResizable)

---@alias GraphicSettingsMode "menu" At least the "menu" string literal.
---@class UIGraphicSettings: UIResizable
---@overload fun(ui: UI, mode: GraphicSettingsMode): UIGraphicSettings
local UIGraphicSettings = _G["UIGraphicSettings"] ---@type UIGraphicSettings

---@param ui UI
---@param mode GraphicSettingsMode
function UIGraphicSettings:UIGraphicSettings(ui, mode)
  self:UIResizable(ui, 305, 370, col.bg)

  local app = _G['TheApp']

  self.app = app
  self.mode = mode
  self.modal_class = mode == "menu" and "main menu" or "options" or "graphics"
  self.strings_ref = "graphics_window"
  self.parent = "UIMainMenu"

  self.entry_list = {
    { name = "fullscreen", func = self.buttonFullscreen },
    { name = "window_size", func = self.dropdownWindowSize, raised = true },
    { name = "ui_scale", func = self.dropdownUIScale, raised = true },
    { name = "cursor_scale", func = self.dropdownCursorScale, raised = true },
    { name = "original_aspect_ratio", func = self.buttonOriginalAspectRatio, raised = true },
    { name = "hidpi", func = self.buttonHidpi, raised = true },
    { name = "override_resolution", func = self.dropdownOverrideResolution, raised = true },
    { name = "override_resolution_scale_mode", func = self.dropdownOverrideResolutionScaleMode, raised = true },
  }

  self:buildDialog()

  local config = app.config

  -- Post dialog build
  -- Set the window size button and scale labels
  self:_processWindowResizeEvent()
  self.buttons.ui_scale:setLabel(config.ui_scale == 0 and
      _S.graphics_window.scale_auto or config.ui_scale * 100 .. "%")
  self.buttons.cursor_scale:setLabel(config.cursor_scale == 0 and
      _S.graphics_window.scale_auto or config.cursor_scale * 100 .. "%")
  self.buttons.hidpi:setLabel(config.hidpi and _S.graphics_window.option_on or _S.graphics_window.option_off)
  self.buttons.original_aspect_ratio:setLabel(TheApp.modes.aspect_ratio_4_3 and _S.graphics_window.option_on or _S.graphics_window.option_off)
  self:_processOverrideResolution()
  self:_setOverrideResolutionScaleModeLabel()
end

function UIGraphicSettings:_setOverrideResolutionScaleModeLabel()
  for _, v in ipairs(available_override_resolution_scale_modes()) do
    if v.id == self.app.config.override_resolution_scale_mode then
      self.buttons.override_resolution_scale_mode:setLabel(v.text)
      return
    end
  end
  return ""
end

function UIGraphicSettings:buttonFullscreen()
  if not self.ui:toggleVideoMode("fullscreen") then
    local err = {_S.errors.unavailable_screen_size}
    self.ui:addWindow(UIInformation(self.ui, err))
    self.buttons.fullscreen:toggle()
  end
  self.buttons.fullscreen:setLabel(self.ui.app.modes.fullscreen and _S.graphics_window.option_on or _S.graphics_window.option_off)
  self.buttons.window_size:enable(not self.ui.app.modes.fullscreen)
end

function UIGraphicSettings:buttonOriginalAspectRatio()
  if not self.ui:toggleVideoMode("aspect_ratio_4_3") then
    local err = {_S.errors.unavailable_screen_size}
    self.ui:addWindow(UIInformation(self.ui, err))
    self.buttons.original_aspect_ratio:toggle()
  end
  self.buttons.original_aspect_ratio:setLabel(self.ui.app.modes.aspect_ratio_4_3 and _S.graphics_window.option_on or _S.graphics_window.option_off)
  self.ui:onChangeResolution()
end

function UIGraphicSettings:buttonHidpi()
  self.app.config.hidpi = not self.app.config.hidpi
  self.buttons.hidpi:toggle()
  self.app:saveConfig()
  self.buttons.hidpi:setLabel(TheApp.config.hidpi and _S.graphics_window.option_on or _S.graphics_window.option_off)
  local msg = {_S.graphics_window.restart_required}
  self.ui:addWindow(UIInformation(self.ui, msg))
end

function UIGraphicSettings:dropdownWindowSize(activate)
  if activate and not self.window_size_dropdown then
    self.available_window_sizes = available_window_sizes()
    self:dropdownUIScale(false)
    self:dropdownCursorScale(false)
    self:dropdownOverrideResolution(false)
    self:dropdownOverrideResolutionScaleMode(false)
    self.window_size_dropdown = UIDropdown(self.ui, self, self.buttons.window_size, self.available_window_sizes, self.selectWindowSize, col.setting_active, col.scrollbar, col.disabled)
    self:addWindow(self.window_size_dropdown)
  else
    self.buttons.window_size:setToggleState(false)
    if self.window_size_dropdown then
      self.window_size_dropdown:close()
      self.window_size_dropdown = nil
    end
  end
end

function UIGraphicSettings:selectWindowSize(number)
  self.window_size_dropdown = nil
  if number == nil then
    return
  end
  local res = self.available_window_sizes[number]

  local callback = --[[persistable:options_resolution_callback]] function(width, height)
    self.app.modes.maximised = false
    if not self.ui:changeWindow(width, height) then
      local err = {_S.errors.unavailable_screen_size}
      self.ui:addWindow(UIInformation(self.ui, err))
    end
  end

  if res.custom then
    self.buttons.window_size:setLabel(self.ui.app.config.width .. "x" .. self.ui.app.config.height)
    self.ui:addWindow(UIWindowSize(self.ui, callback))
  else
    callback(res.width, res.height)
  end
end

function UIGraphicSettings:dropdownUIScale(activate)
  if activate and not self.scale_ui_dropdown then
    self.available_ui_scales = available_ui_scales()
    self:dropdownWindowSize(false)
    self:dropdownCursorScale(false)
    self:dropdownOverrideResolution(false)
    self:dropdownOverrideResolutionScaleMode(false)
    self.scale_ui_dropdown = UIDropdown(self.ui, self, self.buttons.ui_scale, self.available_ui_scales, self.selectUIScale, col.setting_active, col.scrollbar)
    self:addWindow(self.scale_ui_dropdown)
  else
    self.buttons.ui_scale:setToggleState(false)
    if self.scale_ui_dropdown then
      self.scale_ui_dropdown:close()
      self.scale_ui_dropdown = nil
    end
  end
end

function UIGraphicSettings:dropdownCursorScale(activate)
  if activate and not self.cursor_scale_dropdown then
    self.available_cursor_scales = available_cursor_scales()
    self:dropdownWindowSize(false)
    self:dropdownUIScale(false)
    self:dropdownOverrideResolution(false)
    self:dropdownOverrideResolutionScaleMode(false)
    self.cursor_scale_dropdown = UIDropdown(self.ui, self, self.buttons.cursor_scale, self.available_cursor_scales, self.selectCursorScale, col.setting_active, col.scrollbar)
    self:addWindow(self.cursor_scale_dropdown)
  else
    self.buttons.cursor_scale:setToggleState(false)
    if self.cursor_scale_dropdown then
      self.cursor_scale_dropdown:close()
      self.cursor_scale_dropdown = nil
    end
  end
end

-- Check the maximum available UI scale, and update the tooltip.
function UIGraphicSettings:updateUIScaleAvailabilityState()
  local max_scale = TheApp.gfx:getMaxUIScale() / TheApp.gfx:getWindowDisplayScale()
  self.buttons.ui_scale:setTooltip(max_scale >= 4 and
      _S.tooltip.graphics_window.select_ui_scale or
      _S.tooltip.graphics_window.select_ui_scale_capped:format(math.floor(max_scale * 100)))
end

function UIGraphicSettings:selectUIScale(number)
  self.scale_ui_dropdown = nil
  if number == nil then
    return
  end
  local res = self.available_ui_scales[number]
  TheApp.config.ui_scale = res.scale
  TheApp:saveConfig()
  self.buttons.ui_scale:setLabel(res.text)
  TheApp.gfx:onChangeUIScale()
  self.ui:onChangeResolution()
end

function UIGraphicSettings:selectCursorScale(number)
  self.cursor_scale_dropdown = nil
  if number == nil then
    return
  end
  local res = self.available_cursor_scales[number]
  TheApp.config.cursor_scale = res.scale
  TheApp:saveConfig()
  self.buttons.cursor_scale:setLabel(res.text)
end

function UIGraphicSettings:dropdownOverrideResolution(activate)
  if activate and not self.override_resolution_dropdown then
    self.override_resolutions = available_override_resolutions()
    self:dropdownWindowSize(false)
    self:dropdownUIScale(false)
    self:dropdownCursorScale(false)
    self:dropdownOverrideResolutionScaleMode(false)
    self.override_resolution_dropdown = UIDropdown(self.ui, self, self.buttons.override_resolution, self.override_resolutions, self.selectOverrideResolution, col.setting_active, col.scrollbar, col.disabled)
    self:addWindow(self.override_resolution_dropdown)
  else
    self.buttons.override_resolution:setToggleState(false)
    if self.override_resolution_dropdown then
      self.override_resolution_dropdown:close()
      self.override_resolution_dropdown = nil
    end
  end
end

function UIGraphicSettings:selectOverrideResolution(number)
  self.override_resolution_dropdown = nil
  if number == nil then
    return
  end
  local res = self.override_resolutions[number]
  local config = TheApp.config

  if res.width then
    config.override_resolution_width = res.width
    config.override_resolution_height = res.height
    self.ui:setVideoMode('override_resolution', true)
  else
    self.ui:setVideoMode('override_resolution', false)
  end
  self.ui:onChangeResolution()
  self:_processOverrideResolution()
end

function UIGraphicSettings:_processOverrideResolution()
  local config = TheApp.config
  self.buttons.override_resolution:setLabel(
        not config.override_resolution and
            _S.graphics_window.option_off or
            config.override_resolution_width .. 'x' .. config.override_resolution_height)

  self.buttons.original_aspect_ratio:enable(not config.override_resolution)
end

function UIGraphicSettings:dropdownOverrideResolutionScaleMode(activate)
  if activate and not self.override_resolution_scale_mode_dropdown then
    self.override_resolution_scale_modes = available_override_resolution_scale_modes()
    self:dropdownWindowSize(false)
    self:dropdownCursorScale(false)
    self:dropdownUIScale(false)
    self:dropdownOverrideResolution(false)
    self.override_resolution_scale_mode_dropdown = UIDropdown(self.ui, self, self.buttons.override_resolution_scale_mode, self.override_resolution_scale_modes, self.selectOverrideResolutionScaleMode, col.setting_active, col.scrollbar)
    self:addWindow(self.override_resolution_scale_mode_dropdown)
  else
    self.buttons.override_resolution_scale_mode:setToggleState(false)
    if self.override_resolution_scale_mode_dropdown then
      self.override_resolution_scale_mode_dropdown:close()
      self.override_resolution_scale_mode_dropdown = nil
    end
  end
end

function UIGraphicSettings:selectOverrideResolutionScaleMode(number)
  self.override_resolution_scale_mode_dropdown = nil
  if number == nil then
    return
  end
  local res = self.override_resolution_scale_modes[number]
  self.ui:setVideoOption("resolution_scale_mode", res.id, "override_resolution_scale_mode")
  self:_setOverrideResolutionScaleModeLabel()
end

function UIGraphicSettings:onChangeResolution()
  self:_processWindowResizeEvent()
  self:setDefaultPosition(0.5, 0.25)
end

-- Handle required button changes from a window resize event from the user (via UI
-- or adjusting window boundaries)
function UIGraphicSettings:_processWindowResizeEvent()
  self:updateUIScaleAvailabilityState()
  local window_w, window_h = TheApp.video:getWindowSize()
  self.buttons.window_size:setLabel(window_w .. "x" .. window_h)
end

--! Close window
function UIGraphicSettings:close()
  UIResizable.close(self)
  local UIOptions = cth_require("dialogs.resizables.options")
  local window = UIOptions(self.ui, "menu")
  self.ui:addWindow(window)
end

return UIGraphicSettings
