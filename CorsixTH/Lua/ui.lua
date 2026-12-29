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

local util = require("utility")
local UIInformation = cth_require("dialogs.information")
local UIOptions = cth_require("dialogs.resizables.options")
local UILuaConsole = cth_require("dialogs.resizables.lua_console")
local Window = cth_require("window")
local pathsep = package.config:sub(1, 1)

--- Top-level container for all other user-interface components.
class "UI" (Window)

---@class UI: Window
---@field app App
---@field hospital Hospital The hospital of the user.
---@field public drag_mouse_move function? Assigned by window or resizable on mouse drag
---@overload fun(app: App, minimal: boolean): UI
local UI = _G["UI"] ---@type UI

local TH = require("TH")
local SDL = require("sdl")
local WM = SDL.wm
local lfs = require("lfs")

function UI:initKeyAndButtonCodes()
  local key_remaps = {}
  local key_norms = setmetatable({
    [" "] = "space",
    esc = "escape",
  }, {__index = function(t, k)
    k = tostring(k):lower()
    return rawget(t, k) or k
  end})

  local keypad = {
    ["Keypad 0"] = "insert",
    ["Keypad 1"] = "end",
    ["Keypad 2"] = "down",
    ["Keypad 3"] = "pagedown",
    ["Keypad 4"] = "left",
    ["Keypad 6"] = "right",
    ["Keypad 7"] = "home",
    ["Keypad 8"] = "up",
    ["Keypad 9"] = "pageup",
    ["Keypad ."] = "delete",
  }

  -- Apply keypad remapping
  for k, v in pairs(keypad) do
    key_remaps[key_norms[k]] = key_norms[v]
  end

  self.key_remaps = key_remaps

  self.button_codes = {
    [1] = "left",
    [2] = "middle",
    [3] = "right"
  }
end

local LOADED_DIALOGS = false

---Constructor of the UI class.
---@param app App
---@param minimal boolean
function UI:UI(app, minimal)
  self:Window()
  self:initKeyAndButtonCodes()

  -- UI draws the cursor sprite based on cursor_x/cursor_y. Read the real
  -- position so the sprite is not drawn at (0, 0).
  self.cursor_x, self.cursor_y = app.video:getMousePosition()

  self.app = app
  self.screen_offset_x = 0
  self.screen_offset_y = 0
  self.cursor = nil
  self.cursor_entity = nil
  self.debug_cursor_entity = nil
  -- through trial and error, this palette seems to give the desired result (white background, black text)
  -- NB: Need a palette present in both the full game and in the demo data
  if minimal then
    self.tooltip_font = app.gfx:loadBuiltinFont()
  else
    local palette = app.gfx:getPalette("Pref01V.pal")
    self.tooltip_font = app.gfx:loadFontAndSpriteTable("QData", "Font00V", false, palette, { apply_ui_scale = true })
  end
  self.tooltip = nil
  self.tooltip_counter = 0
  self.modern_ui = true
  self.background = false
  -- tick_scroll_amount will either hold a table containing x and y values, at
  -- at least one of which being non-zero. If both x and y are zero, then the
  -- value false should be used instead, so that tests to see if there is any
  -- scrolling to be done are quick and simple.
  self.tick_scroll_amount = false
  self.tick_scroll_amount_mouse = false
  self.tick_scroll_mult = 1
  self.modal_windows = {
    -- [class_name] -> window,
  }
  -- Windows can tell UI to pass specific codes forward to them. See addKeyHandler and removeKeyHandler
  self.key_handlers = {}
  -- For use in onKeyUp when assigning hotkeys in the "Assign Hotkeys" window.
  self.temp_button_down = false
  --
  self.key_noted = false
  self.mouse_released = false

  self.down_count = 0
  if not minimal then
    self.default_cursor = app.gfx:loadMainCursor("default")
    self.down_cursor = app.gfx:loadMainCursor("clicked")
    self.grab_cursor = app.gfx:loadMainCursor("grab")
    self.edit_room_cursor = app.gfx:loadMainCursor("edit_room")
    self.waiting_cursor = app.gfx:loadMainCursor("sleep")
  end
  self.editing_allowed = true

  if not LOADED_DIALOGS then
    app:loadLuaFolder("dialogs", false)
    app:loadLuaFolder("dialogs" .. pathsep .. "fullscreen", false)
    app:loadLuaFolder("dialogs" ..pathsep .. "resizables", false)
    app:loadLuaFolder("dialogs" ..pathsep .. "resizables" .. pathsep .. "menu_list_dialogs", false)
    app:loadLuaFolder("dialogs" ..pathsep .. "resizables" .. pathsep .. "file_browsers", false)
    LOADED_DIALOGS = true
  end

  self:setCursor(self.default_cursor)
  self:setupGlobalKeyHandlers()
  self.casebook_selected_disease = false
end

function UI:runDebugScript()
  -- luacheck: ignore 111 _ is set in debug code
  print("Executing Debug Script...")
  local debug_script = self.app:getFullPath({"Lua", "debug_script.lua"})
  _ = TheApp.ui and TheApp.ui.debug_cursor_entity
  local script = assert(loadfile(debug_script))
  script()
  -- Clear _ after the script to prevent save corruption
  _ = nil
end

function UI:setupGlobalKeyHandlers()
  -- Add some global keyhandlers
  self:addKeyHandler("global_cancel", self, self.closeWindow)
  self:addKeyHandler("global_cancel_alt", self, self.closeWindow)
  self:addKeyHandler("global_stop_movie", self, self.stopMovie)
  self:addKeyHandler("global_stop_movie_alt", self, self.stopMovie)
  self:addKeyHandler("global_pause_movie", self, self.pauseMovie)
  self:addKeyHandler("global_screenshot", self, self.makeScreenshot)
  self:addKeyHandler("global_fullscreen_toggle", self, self.fullscreenHotkey)
  self:addKeyHandler("global_exitApp", self, self.exitApplication)
  self:addKeyHandler("global_resetApp", self, self.resetApp)
  self:addKeyHandler("global_releaseMouse", self, self.releaseMouse)

  self:addOrRemoveDebugModeKeyHandlers()
end

--- Play a sound effect.
---
--- The fields are an implementation detail that should not be used outside of the Audio class.
--- @param name (string) The name of the sound to be played. Can include wildcards (*).
--- @param played_callback (function?) A function to be called when the sound has finished playing. Can be nil.
--- @param played_callback_delay (integer?) An optional delay in milliseconds before the played_callback is called.
--- @param loops (integer?) Number of times to play the audio. -1 for infinite.
--- @return (table?) # A `sound` table for passing into functions that act on the playing sound.
function UI:playSound(name, played_callback, played_callback_delay, loops)
  if self.app.config.play_sounds then
    return self.app.audio:playSound(name, nil, false, played_callback, played_callback_delay, loops)
  end
end

--- Stop the given sound
--- @see Audio:stopSound
--- @param sound (table) sound to stop
function UI:stopSound(sound)
  self.app.audio:stopSound(sound)
end

--- Stub with args for subclass GameUI.
function UI:playAnnouncement(name, priority, played_callback, played_callback_delay)
end

function UI:setDefaultCursor(cursor)
  if cursor == nil then
    cursor = "default"
  end
  if type(cursor) == "string" then
    cursor = self.app.gfx:loadMainCursor(cursor)
  end
  if self.cursor == self.default_cursor then
    self:setCursor(cursor)
  end
  self.default_cursor = cursor
end

function UI:setCursor(cursor)
  if cursor ~= self.cursor then
    self.cursor = cursor
    if cursor.use then
      -- Cursor is a true C cursor, perhaps even a hardware cursor.
      -- Make the real cursor visible, and use this as it.
      self.simulated_cursor = nil
      WM.showCursor(true)
      cursor:use(self.app.video)
    else
      -- Cursor is a Lua simulated cursor.
      -- Make the real cursor invisible, and simulate it with this.
      WM.showCursor(self.mouse_released)
      self.simulated_cursor = cursor
    end
  end
end

function UI:drawTooltip(canvas)
  if not self.tooltip or not self.tooltip_counter or self.tooltip_counter > 0 then
    return
  end

  local x, y = self.tooltip.x, self.tooltip.y
  if not self.tooltip.x then
    -- default to cursor position for (lower left corner of) tooltip
    x, y = self:getCursorPosition()
  end

  if self.tooltip_font then
    self.tooltip_font:drawTooltip(canvas, self.tooltip.text, x, y, 200 * TheApp.gfx:getUIScale())
  end
end

function UI:draw(canvas)
  if self.background then
    local bg_w, bg_h = self.background_width, self.background_height
    local screen_w, screen_h = canvas:getRenderSize()
    local factor = math.max(screen_w / bg_w, screen_h / bg_h)
    if canvas:scale(factor, "bitmap") or canvas:scale(factor) then
      self.background:draw(canvas, math.floor((screen_w - bg_w * factor) / 2), math.floor((screen_h - bg_h * factor) / 2))
      canvas:scale(1)
    else
      canvas:fillBlack()
      self.background:draw(canvas, math.floor((screen_w - bg_w) / 2), math.floor((screen_h - bg_h) / 2))
    end
  end
  Window.draw(self, canvas, 0, 0)
  self:drawTooltip(canvas)
  if self.simulated_cursor then
    self.simulated_cursor.draw(canvas, self.cursor_x, self.cursor_y)
  end
end

--- Register a key handler / hotkey for a window.
---
--- The `keys` is either a single key as string like `"left"` or `"z"` or `"F9"`,
--- or an array with modifier(s) and the key (e.g. {"ctrl", "s"}).
--- @param keys (string|string[]) The keyboard key which should trigger the callback (for
--- @param window (Window) The UI window which should receive the callback.
--- @param callback (function) The method to be called on `window` when `key` is pressed.
--- @param ... any Additional arguments to `callback`.
function UI:addKeyHandler(keys, window, callback, ...)
  -- It is necessary to clone the key table into another temporary table, as if we don't the original table that we take it from will lose
  -- the last key of that table permanently in the next line of code after this one, until the program is restarted.
  -- I.E. if the "ingame_quitLevel" hotkey from the "hotkeys_values" table in "config_finder.lua" is a table that looks like this:
  --   {"shift", "q"}
  -- We would lose the "q" element until we restarted the game and the "hotkey.txt" was read from again, causing the "ingame_quitLevel"
  -- table to be reset back to {"shift, "q"}
  local temp_keys = {}

  -- Check to see if "keys" key exist in the hotkeys table.
  if self.app.hotkeys[keys] ~= nil then
    if type(self.app.hotkeys[keys]) == "table" then
      temp_keys = util.shallowClone(self.app.hotkeys[keys])
    elseif type(self.app.hotkeys[keys]) == "string" then
      temp_keys = util.shallowClone({self.app.hotkeys[keys]})
    end
  else
    if type(keys) == "string" then
      print(string.format("\"%s\" does not exist in the hotkeys configuration file.", keys))
    else
      print("Usage of addKeyHandler() requires the first argument to be a string of a key that can be found in the hotkeys configuration file.")
    end
  end

  if temp_keys ~= nil then
    local has_enterOrPlus
    local temp_keys_copy = {}

    if type(temp_keys) == "table" then
      temp_keys_copy = util.shallowClone(temp_keys)
    elseif type(temp_keys) == "string" then
      temp_keys_copy = {temp_keys}
    end

    for _, v in pairs(temp_keys_copy) do
      if v == "enter" then
        has_enterOrPlus = true
      elseif v == "return" then
        has_enterOrPlus = true
      elseif v == "+" then
        has_enterOrPlus = true
      elseif v == "=" then
        has_enterOrPlus = true
      else
        has_enterOrPlus = false
      end
    end

    local key = table.remove(temp_keys, #temp_keys):lower()
    local modifiers = util.listToSet(temp_keys) -- SET of modifiers
    if not self.key_handlers[key] then
      -- No handlers for this key? Create a new table.
      self.key_handlers[key] = {}
    end

    table.insert(self.key_handlers[key], {
      modifiers = modifiers,
      window = window,
      callback = callback,
      ...
    })

    -- If the handler added has enter, return, plus, or minus in it...
    if has_enterOrPlus then
      for k, _ in pairs(temp_keys_copy) do
        if temp_keys_copy[k] == "enter" then
          temp_keys_copy[k] = "return"
        elseif temp_keys_copy[k] == "return" then
          temp_keys_copy[k] = "enter"
        elseif temp_keys_copy[k] == "+" then
          temp_keys_copy[k] = "="
        elseif temp_keys_copy[k] == "=" then
          temp_keys_copy[k] = "+"
        end
      end

      local key_02 = table.remove(temp_keys_copy, #temp_keys_copy):lower()
      local modifiers_02 = util.listToSet(temp_keys_copy) -- SET of modifiers
      if not self.key_handlers[key_02] then
        -- No handlers for this key? Create a new table.
        self.key_handlers[key_02] = {}
      end

      -- Then make the same handler, but with the complementary button.
      --  i.e. If it asks for "enter", it will also add "return".
      table.insert(self.key_handlers[key_02], {
        modifiers = modifiers_02,
        window = window,
        callback = callback,
        ...
      })
    end
  else
    print("addKeyHandler() failed.")
  end
end

--- Unregister a key handler previously registered by `addKeyHandler`.
--- @param keys (string | string[]) The key or list of modifiers+key of a key / window pair previously passed to `addKeyHandler`.
--- @param window (Window) The window of a key / window pair previously passed
function UI:removeKeyHandler(keys, window)
  local temp_keys = nil

  -- Check to see if "keys" key exist in the hotkeys table.
  if self.app.hotkeys[keys] ~= nil then
    if type(self.app.hotkeys[keys]) == "table" then
      temp_keys = util.shallowClone(self.app.hotkeys[keys])
    elseif type(self.app.hotkeys[keys]) == "string" then
      temp_keys = util.shallowClone({self.app.hotkeys[keys]})
    end
  else
    if type(keys) == "string" then
      print(string.format("\"%s\" does not exist in the \"ui.key_handlers\" table.", keys))
    else
      print("Usage of removeKeyHandler() requires the first argument to be a string of a key that can be found in the \"ui.key_handlers\" table.")
    end
  end

  if temp_keys ~= nil then
    local has_enterOrPlus
    local temp_keys_copy = {}

    if type(temp_keys) == "table" then
      temp_keys_copy = util.shallowClone(temp_keys)
    elseif type(temp_keys) == "string" then
      temp_keys_copy = util.shallowClone({temp_keys})
    end

    for _, v in pairs(temp_keys_copy) do
      if v == "enter" then
        has_enterOrPlus = true
      elseif v == "return" then
        has_enterOrPlus = true
      elseif v == "+" then
        has_enterOrPlus = true
      elseif v == "=" then
        has_enterOrPlus = true
      else
        has_enterOrPlus = false
      end
    end

    local key = table.remove(temp_keys, #temp_keys):lower()
    local modifiers = util.listToSet(temp_keys) -- SET of modifiers
    if self.key_handlers[key] then
      for index, info in ipairs(self.key_handlers[key]) do
        if info.window == window and util.compareTables(info.modifiers, modifiers) then
          table.remove(self.key_handlers[key], index)
        end
      end
      -- If last key handler was removed, delete the (now empty) list.
      if #self.key_handlers[key] == 0 then
        self.key_handlers[key] = nil
      end
    end

    -- If the handler added has enter, return, plus, or minus in it...
    if has_enterOrPlus then
      for k, _ in pairs(temp_keys_copy) do
        if temp_keys_copy[k] == "enter" then
          temp_keys_copy[k] = "return"
        elseif temp_keys_copy[k] == "return" then
          temp_keys_copy[k] = "enter"
        elseif temp_keys_copy[k] == "+" then
          temp_keys_copy[k] = "="
        elseif temp_keys_copy[k] == "=" then
          temp_keys_copy[k] = "+"
        end
      end

      local key_02 = table.remove(temp_keys_copy, #temp_keys_copy):lower()
      local modifiers_02 = util.listToSet(temp_keys_copy) -- SET of modifiers
      if self.key_handlers[key_02] then
        for index, info in ipairs(self.key_handlers[key_02]) do
          if info.window == window and util.compareTables(info.modifiers, modifiers_02) then
            table.remove(self.key_handlers[key_02], index)
          end
        end
        -- If last key handler was removed, delete the (now empty) list.
        if #self.key_handlers[key_02] == 0 then
          self.key_handlers[key_02] = nil
        end
      end
    end
  end
end

--- Choose a menu background.
--- Background images use the name format mainmenu_option_width_height.png.
--- A background option is chosen at random. The largest image no taller than
--- the current render height is selected. If all images are taller, the
--- smallest image for that option is selected.
---@return table? background # The selected background, or nil if none exist
function UI:_chooseMenuBackground()
  local _, screen_h = self.app.video:getRenderSize()
  local bitmap_dir = self.app:getFullPath("Bitmap", true)

  local backgrounds = {} -- Usable backgrounds
  local option_lookup = {} -- Helps group background sizes by option

  local function findBackgrounds()
    for filename in lfs.dir(bitmap_dir) do
      local option, width, height =
          filename:match("^mainmenu_(%d+)_(%d+)_(%d+)%.png$")

      if option and width and height then
        option = tonumber(option)
        width = tonumber(width)
        height = tonumber(height)

        local background = option_lookup[option]

        if not background then
          background = {
            option = option,
            images = {},
          }

          option_lookup[option] = background
          backgrounds[#backgrounds + 1] = background
        end

        background.images[#background.images + 1] = {
          filename = filename:sub(1, -5),
          width = width,
          height = height,
        }
      end
    end
  end

  local success, err = pcall(findBackgrounds)

  if not success then
    print("Warning: Unable to retrieve contents of Bitmap directory: " .. err)
    return nil
  end

  if #backgrounds == 0 then
    print("Warning: No menu background images were available.")
    return nil
  end

  -- Keep result deterministic
  table.sort(backgrounds, function(a, b)
    return a.option < b.option
  end)

  local background =
      backgrounds[math.cosmetic_random(1, #backgrounds)]

  table.sort(background.images, function(a, b)
    if a.height == b.height then
      return a.width < b.width
    end

    return a.height < b.height
  end)

  local selected_image = background.images[1]

  for _, image in ipairs(background.images) do
    if screen_h >= image.height then
      selected_image = image
    else
      break
    end
  end

  return selected_image
end

--- Set the menu background image.
function UI:setMenuBackground()
  local background = self:_chooseMenuBackground()

  if not background then
    self.background = nil
    self.background_width = 0
    self.background_height = 0
    return
  end

  self.background_width = background.width
  self.background_height = background.height
  self.background = self.app.gfx:loadPNG(
      background.filename, background.width, background.height
  )
end

function UI:onChangeResolution()
  TheApp.gfx:onChangeResolution()

  -- Redraw cursor
  local cursor = self.cursor
  self.cursor = nil
  self:setCursor(cursor)

  -- If we are in the main menu (== no world), reselect the background
  if not self.app.world then
    self:setMenuBackground()
  end
  -- Inform windows of resolution change
  if not self.windows then
    return
  end
  for _, window in ipairs(self.windows) do
    window:onChangeResolution()
  end
  self.app.audio:setSoundStage()
end

function UI:registerTextBox(box)
  self.textboxes[#self.textboxes + 1] = box
end

function UI:unregisterTextBox(box)
  for num, b in ipairs(self.textboxes) do
    if b == box then
      table.remove(self.textboxes, num)
      break
    end
  end
end

function UI:registerHotkeyBox(box)
  self.hotkeyboxes[#self.hotkeyboxes + 1] = box
end

function UI:unregisterHotkeyBox(box)
  for num, b in ipairs(self.hotkeyboxes) do
    if b == box then
      table.remove(self.hotkeyboxes, num)
      break
    end
  end
end

function UI:changeWindow(width, height)
  self.app:prepareVideoUpdate()
  local error_message = self.app.video:update(
      self.app:getVideoOptions({width = width, height = height}))
  self.app:finishVideoUpdate()

  if error_message then
    print("Warning: Could not change window size to " .. width .. "x" .. height .. ".")
    print("The error was: ")
    print(error_message)
    return false
  end

  -- If changing the aspect ratio when fullscreen the window is not resized and
  -- the pixel size doesn't change so we need to handle updating the config and
  -- the render dimensions ourselves.
  if self.app.config.fullscreen then
    self.app.config.width = width
    self.app.config.height = height
    self.app:saveConfig()

    self:onChangeResolution()
  end

  return true
end

--- Called when a change to something will not apply without a reset of the application.
---@param no_prompt? (boolean) When true, do not ask for confirmation.
function UI:promptForAppReset(no_prompt)
  if no_prompt then
    TheApp:reset()
    return
  end
  local reset_string = _S.confirmation.prompt_for_reset
  self:addWindow(UIConfirmDialog(self, false, reset_string,
      --[[persistable:app_confirm_reset]] function() TheApp:reset() end))
end

function UI:setMouseReleased(released)
  if released == self.mouse_released then
    return
  end

  self.mouse_released = released

  -- If we are using a software cursor, show the hardware cursor on release
  -- and hide it again on capture.
  if self.cursor and not self.cursor.use then
    WM.showCursor(released)
  end

  self.app.video:setCaptureMouse(self.app.capturemouse and not self.app.mouse_released)
end

function UI:releaseMouse()
  self:setMouseReleased(true)
end

--- Dedicated hotkey function for toggling fullscreen
function UI:fullscreenHotkey()
  local toggle = self:toggleVideoMode("fullscreen")
  if not toggle then
    local err = {_S.errors.unavailable_screen_size}
    self:addWindow(UIInformation(self, err))
  end
  -- Update the Options window, if open
  local window = self:getWindow(UIOptions)
  if window then
    if toggle then window.fullscreen_button:toggle() end
    window.fullscreen_panel:setLabel(self.app.modes.fullscreen and _S.options_window.option_on or _S.options_window.option_off)
  end
end

--- Turns a video mode on if off and vice versa
--- @return (boolean) success true if toggle succeeded
function UI:toggleVideoMode(mode)
  local modes = self.app.modes
  local value = not modes[mode]

  return self:setVideoMode(mode, value)
end

--- Turns a video mode on and off
--- @return (boolean) success true if toggle succeeded
function UI:setVideoMode(mode, value)
  local modes = self.app.modes
  local oldval = modes[mode]
  modes[mode] = value

  local success = true
  self.app:prepareVideoUpdate()
  local error_message = self.app.video:update(self.app:getVideoOptions())
  self.app:finishVideoUpdate()

  if error_message then
    success = false
    local on_off = modes[mode] and "on" or "off"
    print("Warning: Could not set " .. mode .. " " .. on_off .. " with window size of " .. self.app.config.width .. "x" .. self.app.config.height .. ".")
    -- Revert fullscreen mode modifications
    modes[mode] = oldval
  end

  if success then
    -- Save new setting in config
    self.app.config.fullscreen = modes.fullscreen
    self.app.config.original_aspect_ratio = modes.aspect_ratio_4_3
    self.app.config.override_resolution = modes.override_resolution
    self.app:saveConfig()
  end

  return success
end

--- Set one of the video options (not modes) to the given value
---@param option (string) The option to set
---@param value (integer) The value to set the option to
---@param config_key (string?) The key in config for the option, defaults to the value set for option
function UI:setVideoOption(option, value, config_key)
  config_key = config_key or option

  self.app:prepareVideoUpdate()
  local video_opts = self.app:getVideoOptions({ [option] = value })
  local error_message = self.app.video:update(video_opts)
  self.app:finishVideoUpdate()

  if error_message then
    print("Warning: Could not set " .. option .. " to " .. value)
  else
    self.app.config[config_key] = value
    self.app:saveConfig()
  end
end

--- Private function to determine the key pressed based on current modifiers
--- @param rawchar (string) The key pressed as given by SDL
--- @param modifiers (table) Current key modifiers, e.g. numlock
--- @return (string) # Modified raw or original character
--- @return (string) # And lowercase or remapped key
--- @private
function UI:_determineKeyPressed(rawchar, modifiers)
  -- Apply key-remapping and normalisation
  rawchar = string.sub(rawchar,1,6) == "Keypad" and
            modifiers["numlockactive"] and string.sub(rawchar,8) or rawchar
  local key = rawchar:lower()
  key = self.key_remaps[key] or key

  return rawchar, key
end

--- Called when the user presses a key on the keyboard
---@param rawchar string
---@param modifiers KeyModifiers
---@param _is_repeat boolean Key event is repeating (e.g. from held down key)
---@return boolean? do_frame If true request a draw call
function UI:onKeyDown(rawchar, modifiers, _is_repeat)
  local handled = false
  local rawchar_transformed, key = self:_determineKeyPressed(rawchar, modifiers)

  -- Remove numlock modifier
  modifiers["numlockactive"] = nil
  -- If there is one, the current textbox gets the key.
  -- It will not process any text at this point though.
  for _, box in ipairs(self.textboxes) do
    if box.enabled and box.active and not handled then
      handled = box:keyInput(key, rawchar_transformed)
    end
  end

  -- If there is a hotkey box
  for _, hotkeybox in ipairs(self.hotkeyboxes) do
    if hotkeybox.enabled and hotkeybox.active and not handled then
      handled = hotkeybox:keyInput(key, rawchar_transformed, modifiers)
    end
  end

  -- Otherwise, if there is a key handler bound to the given key, then it gets
  -- the key.
  if not handled then
    local keyHandlers = self.key_handlers[key]
    if keyHandlers then
      -- Iterate over key handlers and call each one whose modifier(s) are pressed
      -- NB: Only if the exact correct modifiers are pressed will the shortcut get processed.
      for _, handler in ipairs(keyHandlers) do
        if util.compareTables(handler.modifiers, modifiers) then
          handler.callback(handler.window, unpack(handler))
          handled = true
        end
      end
    end
  end

  -- Store information about the key
  self.buttons_down[key] = true
  self.modifiers_down = modifiers
  self.key_press_handled = handled
  return handled
end

--- Called when the user releases a key on the keyboard
--- @param rawchar (string) The name of the key the user pressed.
--- @param modifiers (table) The current applied modifiers to key input e.g. numlock
---@return boolean? do_frame If true request a draw call
function UI:onKeyUp(rawchar, modifiers)
  local _, key = self:_determineKeyPressed(rawchar, modifiers)
  self.buttons_down[key] = nil

  -- Go through all the hotkeyboxes.
  for _, hotkeybox in ipairs(self.hotkeyboxes) do
    -- If one is enabled and active...
    if hotkeybox.enabled and hotkeybox.active then
      -- If the key lifted is escape...
      if(key == "escape") then
        hotkeybox:abort()
        hotkeybox.noted_keys = {}
      else
        -- Check if the current key lifted has already been noted.
        self.key_noted = false
        for _, v in pairs(hotkeybox.noted_keys) do
          if v == key then
            self.key_noted = true
          end
        end

        -- If the current key hasn't been noted...
        if self.key_noted == false then
          hotkeybox.noted_keys[#hotkeybox.noted_keys + 1] = key
        end

        -- Says if there is still a button being pressed.
        self.temp_button_down = false

        -- Go through and check if there are still any buttons pressed. If so...
        for _, _ in pairs(self.buttons_down) do
          -- Then toggle the corresponding bool.
          self.temp_button_down = true
        end

        --If there ISN'T still a button down when a button was released...
        if self.temp_button_down == false then
          -- Activate the confirm function on the hotkey box.
          hotkeybox:confirm()
          hotkeybox.noted_keys = {}
        end
      end
    end
  end

  -- Clean up
  self.modifiers_down = nil
  self.key_press_handled = nil
end

---@param text string The editing text
---@param start integer The cursor position of the edit, -1 if not set
---@param length integer The length of selected text, -1 if not set
---@return boolean? do_frame If true request a draw call
function UI:onEditingText(text, start, length)
  -- Does nothing at the moment. We are handling text input ourselves.
end

--- Called in-between onKeyDown and onKeyUp. The argument 'text' is a
--- string containing the input localized according to the keyboard layout
--- the user uses.
---@param text string
---@return boolean? do_frame If true request a draw call
function UI:onTextInput(text)
  -- It's time for any active textbox to get input.
  for _, box in ipairs(self.textboxes) do
    if box.enabled and box.active then
      box:textInput(text)
    end
  end

  -- Finally it might happen that a hotkey was not recognized because of
  -- differing local keyboard layout. Give it another shot.
  if not self.key_press_handled then
    local keyHandlers = self.key_handlers[text]
    if keyHandlers then
      -- Iterate over key handlers and call each one whose modifier(s) are pressed
      -- NB: Only if the exact correct modifiers are pressed will the shortcut get processed.
      for _, handler in ipairs(keyHandlers) do
        if util.compareTables(handler.modifiers, self.modifiers_down) then
          handler.callback(handler.window, unpack(handler))
        end
      end
    end
  end
end

---@param code integer Mouse button index
---@param x number X coordinate
---@param y number Y coordinate
---@return boolean? do_frame If true request a draw call
function UI:onMouseDown(code, x, y)
  self:setMouseReleased(false)
  local repaint = false
  local button = self.button_codes[code] or tostring(code)
  if self.app.moviePlayer.playing then
    self.app.moviePlayer:onMouseDown(button, x, y)
    self.movie_click = true
    return true
  end
  if self.cursor_entity == nil and self.down_count == 0 and
      self.cursor == self.default_cursor then
    self:setCursor(self.down_cursor)
    repaint = true
  end
  local scr_w, scr_h = self.app.video:getRenderSize()
  self.down_count = self.down_count + 1
  if x >= 3 and y >= 3 and x < scr_w - 3 and y < scr_h - 3 then
    self.buttons_down["mouse_"..button] = true
  end

  self:updateTooltip()
  return Window.onMouseDown(self, button, x, y) or repaint
end

---@param code integer Mouse button index
---@param x number X coordinate
---@param y number Y coordinate
---@return boolean? do_frame If true request a draw call
function UI:onMouseUp(code, x, y)
  local repaint = false
  local button = self.button_codes[code] or tostring(code)
  self.down_count = self.down_count - 1
  if self.down_count <= 0 then
    if self.cursor_entity == nil and self.cursor == self.down_cursor then
      self:setCursor(self.default_cursor)
      repaint = true
    end
    self.down_count = 0
  end
  self.buttons_down["mouse_"..button] = nil

  -- The release of a click on a movie goes to the movie (the win letter's
  -- buttons act on it), not to the game behind it.
  if self.movie_click then
    self.movie_click = nil
    if self.app.moviePlayer.playing then
      self.app.moviePlayer:onMouseUp(button, x, y)
    end
    return repaint
  end

  if Window.onMouseUp(self, button, x, y) then
    repaint = true
  else
    if self:ableToClickEntity(self.cursor_entity) then
      self.cursor_entity:onClick(self, button)
      repaint = true
    end
  end

  self:updateTooltip()
  return repaint
end

---@param x number Horizontal scroll amount (negative for left)
---@param y number Vertical scroll amount (negative for towards user)
---@param _touch boolean Triggered by touch device like trackpad
---@param _flipped boolean x and y are reversed
---@return boolean? do_frame If true request a draw call
function UI:onMouseWheel(x, y, _touch, _flipped)
  -- Give the scroll to the topmost window only, otherwise windows below may
  -- react despite being covered by another window.
  if self.windows then
    for _, window in ipairs(self.windows) do
      local wx, wy = window:getRealXY()
      if window:hitTest(self.cursor_x - wx, self.cursor_y - wy) then
        return window:onMouseWheel(x, y)
      end
    end
  end
  return false
end

--- Determines if a cursor entity can be clicked
--- @param entity (Entity?) cursor entity clicked on if any
--- @return (boolean) # true if can be clicked on, false otherwise (boolean)
function UI:ableToClickEntity(entity)
  if self.cursor_entity and self.cursor_entity.onClick then
    local hospital = entity.hospital
    local epidemic = hospital and hospital.epidemic

    return self.app.world.user_actions_allowed and not epidemic or
      (epidemic and not epidemic.vaccination_mode_active)
  else
    return false
  end
end

local tooltip_ticks = 30 -- Amount of ticks until a tooltip is displayed

function UI:updateTooltip()
  if self.buttons_down.mouse_left then
    -- Disable tooltips altogether while left button is pressed.
    self.tooltip = nil
    self.tooltip_counter = nil
    return
  elseif self.tooltip_counter == nil then
    self.tooltip_counter = tooltip_ticks
  end
  local tooltip = self:getTooltipAt(self.cursor_x, self.cursor_y)
  if tooltip then
    -- NB: Do not set counter if tooltip changes here. This allows quick tooltip reading of adjacent buttons.
    self.tooltip = tooltip
  else
    -- Not hovering over any button with tooltip -> reset
    self.tooltip = nil
    self.tooltip_counter = tooltip_ticks
  end
end

local UpdateCursorPosition = TH.cursor.setPosition

--- Called when focus changes on game window.
---@param gain (number) 1 for in-focus, 0 for out-of-focus
function UI:onWindowActive(gain)
  self:setWindowActiveStatus(gain == 1)
end

--- Stores the game window active status
---@param state (boolean) true for in-focus, false for out-of-focus
function UI:setWindowActiveStatus(state)
  self.app.window_active_status = state
end

--- Gets the game window active status
--- @return true for in-focus, false for out-of-focus
function UI:getWindowActiveStatus()
  return self.app.window_active_status
end

--- Ticks to wait before saving config for window resizing
-- Any non-zero delay works, but we want the user to have actually stopped
-- dragging rather than just pausing mid-drag. 5 seconds seems reasonable.
local config_save_delay = 300
local config_save_counter = 0

--- Window has been resized by the user
---@param width (integer) New window width
---@param height (integer) New window height
---@param state (SDLWindowState) Window state: 0 - window, 1 - fullscreen, 2 - maximised, 3 - minimised
function UI:onWindowResized(width, height, state)
  if state == 0 then
    self.app.config.width = width
    self.app.config.height = height
    self.app.config.maximised = false

    -- Delay new config saving so it's not saved for every tick while resizing
    config_save_counter = config_save_delay
  end
end

--- Render area size has been changed
--- This could be because the user resized the window or updated the size
--- through settings, or on a system where the window size is independent of the
--- render size the window could have been dragged from a HiDPI monitor to a
--- standard DPI monitor.
---@param width (integer) New renderer width
---@param height (integer) New renderer height
function UI:onWindowPixelSizeChanged(width, height)
  self:onChangeResolution()
end

--- Display scale changed for the window
---@param scale number New display scale
function UI:onWindowDisplayScaleChanged(scale)
  self.app.gfx:onChangeWindowDisplayScale(scale)

  -- Redundant if the windowing system preserves the size of the window and
  -- calls onWindowPixelSizeChanged, but I was testing by setting the
  -- display scale in the KDE Plasma 6.7.4 (Wayland) and in that situation the
  -- window resized instead so the pixel size didn't change resulting in the
  -- bottom panel moving. This is a rare event so the duplicate call is fine.
  self:onChangeResolution()
end

function UI:onWindowMaximised()
  self.app.config.maximised = true
  self.app.modes['maximised'] = true
  self.app:saveConfig()
end

function UI:onWindowRestored()
  -- The restored event fires when the window transitions from maximised to
  -- full screen. We want to ignore that event so when we disable full screen
  -- the window returns to a maximised state.
  if self.app.config.fullscreen == true then
    return
  end

  -- Otherwise record that the window is no longer maximised
  self.app.config.maximised = false
  self.app.modes['maximised'] = false
  self.app:saveConfig()
end

---@param x number X coordinate
---@param y number Y coordinate
---@param dx number X coordinate relative to last position
---@param dy number Y coordinate relative to last position
---@return boolean? do_frame If true request a draw call
function UI:onMouseMove(x, y, dx, dy)
  if self.mouse_released then
    return false
  end

  -- When using a soft cursor: show the hardware cursor when out of bounds
  if self.cursor and not self.cursor.use then
    local scrw, scrh = self.app.video:getRenderSize()
    WM.showCursor(x < 0 or y < 0 or x > scrw or y > scrh)
  end

  local repaint = UpdateCursorPosition(self.app.video, x, y)

  self.cursor_x = x
  self.cursor_y = y

  if self.drag_mouse_move then
    self.drag_mouse_move(x, y)
    return true
  end

  if Window.onMouseMove(self, x, y, dx, dy) then
    repaint = true
  end

  self:updateTooltip()

  return repaint
end

---@return boolean? do_frame If true request a draw call
function UI:onPinchBegin()
  return false
end

---@param _scale number Scale change since the last pinch update
---@return boolean? do_frame If true request a draw call
function UI:onPinchUpdate(_scale)
  return false
end

---@return boolean? do_frame If true request a draw call
function UI:onPinchEnd()
  return false
end

function UI:onTick()
  Window.onTick(self)
  local repaint = false
  if self.tooltip_counter and self.tooltip_counter > 0 then
    self.tooltip_counter = self.tooltip_counter - 1
    repaint = (self.tooltip_counter == 0)
  end
  -- If a tooltip is currently shown, update each tick (may be dynamic)
  if self.tooltip then
    self:updateTooltip()
  end
  if config_save_counter > 0 then
    config_save_counter = config_save_counter - 1
    if config_save_counter == 0 then
      self.app:saveConfig()
    end
  end
  return repaint
end

--- Adds a window to the game.
--- This also handles pause and permitted interaction behaviour as required
--- @param window (Window) What is to be displayed
function UI:addWindow(window)
  if window.closed then
    return
  end
  if window.modal_class then
    -- NB: while instead of if in case of another window being created during the close function
    while self.modal_windows[window.modal_class] do
      self.modal_windows[window.modal_class]:close()
    end
    self.modal_windows[window.modal_class] = window
  end
  if window.modal_class == "main" or window.modal_class == "fullscreen" then
    self.editing_allowed = false -- do not allow editing rooms if main windows (build, furnish, hire) are open
  end
  Window.addWindow(self, window)
  self:_onAddWindow(window)
end

--- Remove a window from the game.
--- This also handles pause and permitted interaction behaviour as required
--- @param closing_window (Window) What is to be removed
function UI:removeWindow(closing_window)
  if Window.removeWindow(self, closing_window) then
    local class = closing_window.modal_class
    if class and self.modal_windows[class] == closing_window then
      self.modal_windows[class] = nil
    end
    if closing_window.modal_class == "main" or closing_window.modal_class == "fullscreen" then
      self.editing_allowed = true -- allow editing rooms again when main window is closed
    end
    self:_onRemoveWindow(closing_window)
    return true
  else
    return false
  end
end

--- Function for signaling that the window is added.
--- To pause game if the necessary requirements are met.
--- @param window (Window) window added
function UI:_onAddWindow(window)
  if self.app.world and window:mustPause() then
    self.app.world:mustPauseWindowAdd()
  end
end

--- Function for signaling that the window is to be removed.
--- To unpause game if the necessary requirements are met.
--- @param window (Window) window to be removed
function UI:_onRemoveWindow(window)
  if self.app.world and window:mustPause() then
    self.app.world:mustPauseWindowRemoved()
  end
end

--- Function to check if we have any must pause windows open
--- @return (boolean) Returns true if a must pause window is found
function UI:anyMustPauseWindowOpen()
  if not self.windows then return false end
  for _, window in pairs(self.windows) do
    if window:mustPause() then return true end
  end
  return false
end

function UI:getCursorPosition(window)
  -- Given no argument, returns the cursor position in screen space
  -- Otherwise, returns the cursor position in the space of the given window
  local x, y = self.cursor_x, self.cursor_y
  while window ~= nil and window ~= self do
    x = x - window.x
    y = y - window.y
    window = window.parent
  end
  return x, y
end

function UI:addOrRemoveDebugModeKeyHandlers()
  self:removeKeyHandler("global_showLuaConsole", self)
  self:removeKeyHandler("global_runDebugScript", self)
  if self.app.config.debug then
    self:addKeyHandler("global_showLuaConsole", self, self.showLuaConsole)
    self:addKeyHandler("global_runDebugScript", self, self.runDebugScript)
  end
end

function UI:afterLoad(old, new)
  -- Get rid of old key handlers from save file.
  self.key_handlers = {}

  if old < 5 then
    self.editing_allowed = true
  end
  if old < 179 then
    if self.app.good_install_folder and not self.app.using_demo_files then
      local gfx = self.app.gfx
      gfx.cache.raw = {}
      gfx.cache.tabled = {}
      gfx.cache.language_fonts = {}
      gfx.builtin_font = nil
    end
  end
  if old < 236 then
    local gfx = self.app.gfx
    local palette = gfx:getPalette("Pref01V.pal")
    self.tooltip_font = gfx:loadFontAndSpriteTable("QData", "Font00V", false, palette, { apply_ui_scale = true })
  end

  self:setupGlobalKeyHandlers()

  -- Cancel any saved screen movement from edge scrolling
  self.tick_scroll_amount_mouse = nil

  Window.afterLoad(self, old, new)
end

-- Stub to allow the function to be called in e.g. the information
-- dialog without having to worry about a GameUI being present
function UI:tutorialStep(...)
end

-- Perform the Screenshot action (usually by key bind 'global_screenshot')
function UI:makeScreenshot()
  -- Generate filename
  local timestamp = os.date("%Y%m%d-%H%M%S")
  local filename = TheApp.screenshot_dir .. ("Screenshot_%s.png"):format(timestamp)

  -- It's very unlikely you intentionally want multiple screenshots a second
  if lfs.attributes(filename, "size") ~= nil then
    print("Screenshot failed: File already exists")
    return
  end

  -- Take screenshot
  local res, err = self.app.video:takeScreenshot(filename)
  if not res then
    print("Screenshot failed: " .. err)
  else
    self.app.audio:playSound("SNAPSHOT.WAV")
  end
end

--- Closes one window (the topmost / active window, if possible)
--- @return (boolean) true if a window was closed
function UI:closeWindow()
  if not self.windows then
    return false
  end

  -- Stop the lose message being closed prematurely because we pressed "Escape" on the lose movie
  if self.app.moviePlayer.playing then
    return false
  end

  -- Close the topmost window first
  local first = self.windows[1]
  if first.on_top and first.esc_closes then
    first:close()
    return true
  end
  for i = #self.windows, 1, -1 do
    local window = self.windows[i]
    if window.esc_closes then
      window:close()
      return true
    end
  end
end

--- Shows the Lua console
function UI:showLuaConsole()
  self:addWindow(UILuaConsole(self))
end

--- Triggers reset of the application (reloads .lua files)
function UI:resetApp()
  self.app:reset()
end

-- Added this function as quit does not exit the application, it only exits the game to the menu screen
function UI:exitApplication()
  self.app:abandon()
end

--- Triggers quitting the application
function UI:quit()
  self.app:exit()
end

--- Tries to stop a video, if one is currently playing
function UI:stopMovie()
  if self.app.moviePlayer.playing then
    self.app.moviePlayer:stop()
  end
end

function UI:pauseMovie()
  if self.app.moviePlayer.playing then
    self.app.moviePlayer:togglePause()
  end
end

----- BEGIN Save game compatibility -----
-- This function are merely for save game compatibility.
-- And they does not participate in the current game logic.
--- Stub for compatibility with savegames r1896-1921
function UI:stopVideo() end
--- Stub for compatibility with 0.65 savegames and below.
function UI:toggleFullscreen() end
----- END Save game compatibility -----

return UI
