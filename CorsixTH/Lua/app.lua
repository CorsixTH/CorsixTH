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

local pathsep = package.config:sub(1, 1)
local rnc = require("rnc")
local lfs = require("lfs")
local TH = require("TH")
local SDL = require("sdl")
local util = require("utility")

-- Load string globals early
  strict_declare_global "_S"
  strict_declare_global "_A"

-- Increment each time a savegame break would occur
-- and add compatibility code in afterLoad functions
-- Recommended: Also replace/Update the summary comment

-- Keep what the insurance companies paid, for the bank manager's graphs
local SAVEGAME_VERSION = 276

--- Controls the main CorsixTH application
class "App"

---@class App
---@overload fun(): App
local App = _G["App"] ---@type App

App.MIN_WINDOW_WIDTH = 640
App.MIN_WINDOW_HEIGHT = 480

function App:App()
  self.command_line = {}
  self.config = {}
  self.hotkeys = {}
  self.runtime_config = {}
  self.key_modifiers = {}
  self.gfx = {}
  self.eventHandlers = {
    frame = self.drawFrame,
    timer = self.onTick,
    keydown = self.onKeyDown,
    keyup = self.onKeyUp,
    textediting = self.onEditingText,
    textinput = self.onTextInput,
    buttonup = self.onMouseUp,
    buttondown = self.onMouseDown,
    mousewheel = self.onMouseWheel,
    motion = self.onMouseMove,
    active = self.onWindowActive,
    window_resized = self.onWindowResized,
    window_pixel_size_changed = self.onWindowPixelSizeChanged,
    window_display_scale_changed = self.onWindowDisplayScaleChanged,
    window_maximised = self.onWindowMaximised,
    window_restored = self.onWindowRestored,
    music_over = self.onMusicOver,
    movie_over = self.onMovieOver,
    sound_over = self.onSoundOver,
    pinch_begin = self.onPinchBegin,
    pinch_update = self.onPinchUpdate,
    pinch_end = self.onPinchEnd,
  }
  self.strings = {}
  self.savegame_version = SAVEGAME_VERSION
  self.check_for_updates = TH.GetCompileOptions().update_check
  self.idle_tick = 0
  self.mainloop_started = false
  self.window_active_status = false -- whether window is in focus, set after App:init
  self.last_save_name = nil
end

function App:setCommandLine(...)
  self.command_line = { ... }
  for _, arg in ipairs(self.command_line) do
    local setting, value = arg:match("^%-%-([^=]*)=(.*)$") --setting=value
    if value then
      self.command_line[setting] = value
    end
  end
end

--- Returns the full path of the local path given
--- @param folders? (string | table) A string of one segment or an set of many segments of the path. Defaults to empty.
--- @param trailing_slash? (boolean) Whether the path needs to end with a local path separator. Defaults to false.
--- @return (string) fullpath The OS dependent full path
function App:getFullPath(folders, trailing_slash)
  if type(folders) ~= "table" then folders = {folders} end
  local ending = trailing_slash and pathsep or ""
  return debug.getinfo(1, "S").source:sub(2, -12) .. table.concat(folders, pathsep) .. ending
end

function App:_initDiseases()
  local res = {}
  local diseases = cth_require('diseases.all')
  local diagnosis = cth_require('diagnosis.all')
  for _, v in ipairs(diseases) do
    res[#res + 1] = v
    res[v.id] = v
  end
  for _, v in ipairs(diagnosis) do
    res[#res + 1] = v
    res[v.id] = v
  end
  self.diseases = res
end

function App:_initObjects()
  local Object = _G["Object"] ---@type Object

  local objects = cth_require("objects.all")
  local machines = cth_require("objects.machines.all")
  local doors = cth_require("objects.doors.all")

  local res = {}
  for _, v in ipairs(objects) do
    res[#res + 1] = v
  end
  for _, v in ipairs(machines) do
    res[#res + 1] = v
  end
  for _, v in ipairs(doors) do
    res[#res + 1] = v
  end

  for _, v in ipairs(res) do
    res[v.id] = v
  end

  for _, v in ipairs(res) do
    if v.slave_id then
      v.slave_type = res[v.slave_id]
      v.slave_type.master_type = v
    end
    Object.processTypeDefinition(v)
  end

  self.objects = res
end

function App:_initRooms()
  local res = {}
  local rooms = cth_require("rooms.all")
  for _, v in ipairs(rooms) do
    res[#res + 1] = v
    res[v.id] = v
  end
  self.rooms = res
end

function App:init()
  -- App initialisation 1st goal: Get the loading screen up

  print("")
  print("")
  print("---------------------------------------------------------------")
  print("")
  print("Welcome to CorsixTH " .. self:getReleaseString() .. "!")
  print("")
  print("---------------------------------------------------------------")
  print("")
  print("This window will display useful information if an error occurs.")
  print("")
  print("---------------------------------------------------------------")
  print("")

  -- Prereq 1: C++ and lua sides are compatible
  local compile_opts = TH.GetCompileOptions()
  local api_version = cth_require("api_version")
  if api_version ~= compile_opts.api_version then
    api_version = api_version or 0
    compile_opts.api_version = compile_opts.api_version or 0
    if api_version < compile_opts.api_version then
      print("Notice: Compiled binary is more recent than Lua scripts.")
    elseif api_version > compile_opts.api_version then
      print("Warning: Compiled binary is out of date. CorsixTH will likely" ..
        " fail to run until you recompile the binary.")
    end
  end

  -- Prereq 2: Config file (for screen width / height / TH folder)
  -- Note: These errors cannot be translated, as the config file specifies the language
  local conf_path = self.command_line["config-file"] or "config.txt"
  local _, conf_err = require('config_finder').load_config(conf_path, self.config)
  if conf_err then
    error("Unable to load the config file. Please ensure that CorsixTH " ..
      "has permission to read/write " .. conf_path .. ", or use the " ..
      "--config-file=filename command line option to specify a writable file. " ..
      "For reference, the error loading the config file was: " .. conf_err)
  end
  self:fixConfig()
  cth_require("filesystem")
  local good_install_folder, error_message, charset = self:checkInstallFolder()
  self.good_install_folder = good_install_folder
  self.level_dir = self:getFullPath("Levels", true)
  self.campaign_dir = self:getFullPath("Campaigns", true)
  self:initUserDirectories()
  self:initSavegameDir()
  self:initScreenshotsDir()

  -- Create the window
  if not SDL.init("video", "audio") then
    return false, "Cannot initialise SDL"
  end

  -- Report operating system (possible values: "windows", "macos", "unix")
  self.os = compile_opts.os

  self.modes = {
    fullscreen = self.config.fullscreen,
    maximised = self.config.maximised,
    present_immediate = self.config.track_fps,
    direct_zoom = self.config.direct_zoom == nil or self.config.direct_zoom,
    aspect_ratio_4_3 = self.config.original_aspect_ratio,
    hidpi = self.config.hidpi,
    override_resolution = self.config.override_resolution
  }
  self.video = assert(TH.surface(self:getVideoOptions()))
  self.video:setBlueFilterActive(false)
  SDL.wm.setIconWin32()

  self.caption = "CorsixTH"
  if self.config.track_fps then
    SDL.trackFPS(true)
    SDL.limitFPS(false)
  end

  -- Create gamelog file.
  self:initGamelogFile()

  -- Prereq 2: Load and initialise the graphics subsystem
  cth_require("persistence")
  local Graphics = cth_require("graphics")

  local gfx_set = good_install_folder and (self.using_demo_files and "demo" or "full") or "base"
  self.gfx = Graphics(self, gfx_set, charset)

  local scr_w, scr_h = self.video:getRenderSize()

  -- Put up the loading screen
  if good_install_folder then
    self.video:startFrame()
    self.gfx:loadRaw("Load01V", 640, 480):draw(self.video,
      math.floor((scr_w - 640) / 2), math.floor((scr_h - 480) / 2))
    self.video:endFrame()
    -- Add some notices to the loading screen
    local notices = {}
    local font = self.gfx:loadBuiltinFont()
    if self.gfx:hasLanguageFont("unicode") then
      notices[#notices + 1] = TH.freetype_font.getCopyrightNotice()
      font = self.gfx:loadLanguageFont("unicode", font:getSheet(), { ttf_language = "" })
    end
    local notices_text = table.concat(notices)
    if notices_text ~= "" then
      self.video:startFrame()
      self.gfx:loadRaw("Load01V", 640, 480):draw(self.video,
        math.floor((scr_w - 640) / 2), math.floor((scr_h - 480) / 2))
      font:drawWrapped(self.video, notices_text, 32,
        math.floor((scr_h + 400) / 2), math.floor(scr_w - 64), "center")
      self.video:endFrame()
    end
  end

  -- App initialisation 2nd goal: Load remaining systems and data in an appropriate order

  math.randomseed(os.time() + SDL.getTicks())

  -- Choices that only change what the player sees or hears (screen shake,
  -- sounds, tips, ...) draw from their own stream, so that drawing and audio
  -- leave the game's random numbers alone. See cosmetic_random.lua.
  strict_declare_global "math.cosmetic_random"
  local newCosmeticRandom = cth_require("cosmetic_random")
  math.cosmetic_random = newCosmeticRandom(os.time() + SDL.getTicks())

  -- The following psuedo-random number generators are based on different
  -- disritubtion algorithms. For explanations and how to use them see the Wiki

  -- Add math.t_random globally.
  -- It generates pseudo random triangular distributed numbers in interval (a, b)
  -- mostly around c between a and b.
  strict_declare_global "math.t_random"
  math.t_random = function(a, c, b)
    assert(a < c, "Left boundary a should be less than center c.")
    assert(c < b, "Right boundary b should more than center c.")
    -- normalize c (a -> 0, b -> 1)
    local range = b - a
    c = (c - a) / range

    local u = math.random()
    if u <= c then
      return a + math.sqrt(c * u) * range
    else
      return a + (1 - math.sqrt((1 - c) * (1 - u))) * range
    end
  end

  -- Add math.n_random globally. It generates pseudo random normally distributed
  -- numbers using the Box-Muller transform.
  strict_declare_global "math.n_random"
  math.n_random = function(mean, variance)
    return mean + math.sqrt(-2 * math.log(math.random()))
        * math.cos(2 * math.pi * math.random()) * variance
  end

  -- Add math.p_random globally.
  -- It generates pseudo random Poisson distributed numbers.
  -- Algorithm by Junhao for large mean value support, based on Knuths algorithm.
  -- See also: https://en.wikipedia.org/wiki/Poisson_distribution
  strict_declare_global "math.p_random"
  math.p_random = function(mean)
    local STEP = 500
    local mean_left = mean
    local k = 0
    local p = 1
    while true do
      k = k + 1
      -- Draw a non-zero random value.
      local u = 0
      while u == 0 do u = math.random() end
      p = p * u

      while p < 1 and mean_left > 0 do
        if mean_left > STEP then
          p = p * math.exp(STEP)
          mean_left = mean_left - STEP
        else
          p = p * math.exp(mean_left)
          mean_left = 0
        end
      end

      if p <= 1 then break end
    end
    return k - 1
  end

  -- Intentionally replacing math.round with engine implementation.
  strict_declare_global "math.round"
  ---@diagnostic disable-next-line: duplicate-set-field
  math.round = function(input)
    return math.floor(input + 0.5)
  end

  -- Load audio
  local Audio = cth_require("audio")
  self.audio = Audio(self)
  if not self:verifyPlayerMusicDir() then
    self.config.audio_music = nil
    self.config.play_own_music = false
  end
  self.audio:init()

  -- Load movie player
  local MoviePlayer = cth_require("movie_player")
  self.moviePlayer = MoviePlayer(self, self.audio, self.video)
  if good_install_folder then
    self.moviePlayer:init()
  end

  -- Load strings before UI and before additional Lua
  local Strings = cth_require("strings")
  cth_require("string_extensions")
  self.strings = Strings(self)
  self.strings:init()
  local language_load_success, language_error = self:initLanguage()
  if (self.command_line.dump or ""):match("strings") then
    -- Specify --dump=strings on the command line to dump strings
    -- (or insert "true or" after the "if" in the above)
    self:dumpStrings()
  end

  -- Load/setup hotkeys.
  local hotkeys_path = self.command_line["hotkeys-file"] or "hotkeys.txt"
  local _, hotkeys_err = require('config_finder').load_hotkeys(hotkeys_path, self.hotkeys)
  if hotkeys_err then
    error(_S.hotkeys_file_err.file_err_01 .. hotkeys_path .. _S.hotkeys_file_err.file_err_02 .. hotkeys_err)
  end
  self:fixHotkeys()

  -- Load map before world
  cth_require("map")

  -- Load additional Lua before world
  if good_install_folder then
    local AnimationManager = _G["AnimationManager"] ---@type AnimationManager

    self.anims = self.gfx:loadAnimations("Data", "V")
    self.animation_manager = AnimationManager(self.anims)
    self.walls = cth_require("walls.all")
    cth_require("entity")
    cth_require("entities.humanoid")
    cth_require("entities.object")
    cth_require("entities.machine")

    self:_initObjects()
    self:_initRooms()
    self.humanoid_actions = cth_require("humanoid_actions.all")
    self:_initDiseases()

    -- Load world before UI
    cth_require("world")
  end

  -- Load UI
  local UI = cth_require("ui")
  if good_install_folder then
    cth_require("game_ui")
    self.ui = UI(self, true)
  else
    self.ui = UI(self, true)
    self.ui:setMenuBackground()
    local function callback(path)
      TheApp.config.theme_hospital_install = path
      TheApp:saveConfig()
      TheApp:reset()
    end

    local UIDirectoryBrowser = _G["UIDirectoryBrowser"] ---@type UIDirectoryBrowser
    self.ui:addWindow(UIDirectoryBrowser(self.ui, nil, _S.install.th_directory,
        "InstallDirTreeNode", callback, TheApp.config.theme_hospital_install))
    return true
  end


  -- Load main menu (which creates UI)
  self.callback_after_movie = function ()
    self:loadMainMenu()
    self.audio:playRandomBackgroundTrack()

    -- If we couldn't properly load the language, show an information dialog
    if not language_load_success then
      -- At this point we know the language is english, so no use having
      -- localized strings.
      local UIInformation = _G["UIInformation"] ---@type UIInformation
      self.ui:addWindow(UIInformation(self.ui, { language_error }))
    end

    -- If the player wants to continue then load the youngest file in the Autosaves folder
    -- If they give a month number then load that month's autosave
    if self.command_line.continue then
      local num = self.command_line.continue
      local file = "Autosaves" .. pathsep .. "Autosave" .. num .. ".sav"
      if num >= "1" and num <= "12" and lfs.attributes(self.savegame_dir .. file, "size") then
        self.command_line.load = file
      else
        local FileTreeNode = _G["FileTreeNode"] ---@type FileTreeNode
        self.command_line.load = "Autosaves" .. pathsep ..
            FileTreeNode(self.savegame_dir .. "Autosaves"):getMostRecentlyModifiedChildFile(".%.sav$").label
      end
    end
    -- If a savegame was specified, load it
    if self.command_line.load then
      local status, err = pcall(self.load, self, self.savegame_dir .. self.command_line.load)
      if not status then
        err = _S.errors.load_prefix .. err
        print(err)
        local UIInformation = _G["UIInformation"] ---@type UIInformation
        self.ui:addWindow(UIInformation(self.ui, { err }))
      end
    end
    -- There might also be a message from the earlier initialization process that should be shown.
    -- Show it using the built-in font in case the game's font is messed up.
    if error_message then
      local UIInformation = _G["UIInformation"] ---@type UIInformation
      self.ui:addWindow(UIInformation(self.ui, error_message, true))
    end
  end

  -- Finished init, save any config changes applied
  TheApp:saveConfig()
  TheApp:saveHotkeys()

  if self.config.play_intro then
    self.moviePlayer:playIntro(self.callback_after_movie)
  end
  return true
end

--- Create the gamelog, using the launch time in the filename, and write the system information.
function App:initGamelogFile()
  self.gamelog_path = self.user_log_dir .. os.date("%y-%m-%d--%H-%M-%S--gamelog.txt", os.time(os.date("*t")))
  local fi, success = self:writeToFileOrTmp(self.gamelog_path)
  local sysinfo = self:gamelogHeader()
  fi:write(sysinfo)
  fi:close()
  if success then self:trimLogs() end -- Only trim logs if logs folder is writable
end

--- Trims the logs folder of old game logs down to ten files.
function App:trimLogs()
  local log_retention, log_table = 11, {}
  for node in lfs.dir(self.user_log_dir) do
    local file = self.user_log_dir .. pathsep .. node
    if node:sub(-12) == "-gamelog.txt" then
      table.insert(log_table, file)
    end
  end
  table.sort(log_table,
      function(a, b) return lfs.attributes(a, "modification") > lfs.attributes(b, "modification") end)
  for i=log_retention, #log_table do os.remove(log_table[i]) end
end

function App:getConfigPath()
  return self.command_line["config-file"] or "config.txt"
end

function App:getDefaultScreenshotsDir()
  local conf_path = self:getConfigPath()
  return conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Screenshots"
end

function App:getDefaultSavegameDir()
  local conf_path = self:getConfigPath()
  return conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Saves"
end

--- Tries to initialize the user level and campaign directories
-- TODO: Integrate other directory initialisations into this function
function App:initUserDirectories()
  local conf_path = self:getConfigPath()

  -- Attempt to set the user's directory choice
  -- param dir (path) The defined path of the folder by the user
  -- param label (string) What folder was being set if there was an error
  -- return The fully qualified path
  local function setUserDir(dir, label)
    dir = dir:sub(-1, -1) == pathsep and dir:sub(1, -2) or dir
    if lfs.attributes(dir, "mode") ~= "directory" and not lfs.mkdir(dir) then
      -- A failed directory creation does not result in a crash. But the user may lose
      -- the ability to load/save properly.
      print("Warning: " .. label .. " directory does not exist and could not be created.")
    end
    dir = dir:sub(-1, -1) ~= pathsep and dir .. pathsep or dir
    return dir
  end

  self.user_level_dir = self.config.levels or
      conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Levels"
  self.user_level_dir = setUserDir(self.user_level_dir, "User Levels")
  self.user_campaign_dir = self.config.campaigns or
      conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Campaigns"
  self.user_campaign_dir = setUserDir(self.user_campaign_dir, "User Campaigns")
  self.user_log_dir = self.config.logs or
      conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Logs"
  self.user_log_dir = setUserDir(self.user_log_dir, "Gamelogs")
  self.user_background_dir = self.config.backgrounds or
      conf_path:match("^(.-)[^" .. pathsep .. "]*$") .. "Backgrounds"
  self.user_background_dir = setUserDir(self.user_background_dir, "User Backgrounds")
  self:initBackgroundsDirHelperFile()
end

--- Add the helper file to the user Backgrounds directory if one does not exist
function App:initBackgroundsDirHelperFile()
  if not self.user_background_dir then return end
  local readme_path = self.user_background_dir .. "readme.txt"
  local readme = io.open(readme_path, "r")
  local readme_text = [[
To add your own main menu backgrounds (in png format only) to CorsixTH name them in the format background_x_width_height where:
  -- 'x' is the background number (e.g. 1)
  -- 'width' is the image width (e.g. 1920)
  -- 'height' is the image height (e.g. 1080)

You can use this to add your background in multiple sizes, and CorsixTH will choose the best size for your window.
]]
  if readme then
    readme:close()
  else
    readme = io.open(readme_path, "w")
    if readme then
      readme:write(readme_text)
      readme:close()
    end
  end
end

--- Tries to initialize the savegame directory, returns true on success and
--- false on failure.
function App:initSavegameDir()
  local default_savegame_dir = self:getDefaultSavegameDir()
  self.savegame_dir = self.config.savegames or default_savegame_dir

  if self.savegame_dir:sub(-1, -1) == pathsep then
    self.savegame_dir = self.savegame_dir:sub(1, -2)
  end
  if lfs.attributes(self.savegame_dir, "mode") ~= "directory" then
    if not lfs.mkdir(self.savegame_dir) then
      print("Notice: Savegame directory does not exist and could not be created.")
      return false
    end
  end
  if self.savegame_dir:sub(-1, -1) ~= pathsep then
    self.savegame_dir = self.savegame_dir .. pathsep
  end
  return true
end

function App:initScreenshotsDir()
  local default_screenshots_dir = self:getDefaultScreenshotsDir()
  self.screenshot_dir = self.config.screenshots or default_screenshots_dir

  if self.screenshot_dir:sub(-1, -1) == pathsep then
    self.screenshot_dir = self.screenshot_dir:sub(1, -2)
  end
  if lfs.attributes(self.screenshot_dir, "mode") ~= "directory" then
    if not lfs.mkdir(self.screenshot_dir) then
      print("Notice: Screenshot directory does not exist and could not be created.")
      return false
    end
  end
  if self.screenshot_dir:sub(-1, -1) ~= pathsep then
    self.screenshot_dir = self.screenshot_dir .. pathsep
  end
  return true
end

--! Check specified music directory is OK.
--!param path Optional directory to check instead of configuration value
--!return whether music folder is valid, and additional error message if not
function App:verifyPlayerMusicDir(path)
  -- Checks if the specified directory has music files
  local function dirHasMusic(music_path)
    -- Build a lookup table of allowed extensions (waveform + instructional)
    local waveform = util.listToSet(self.audio.allowed_waveform_formats)
    local instructional = util.listToSet(self.audio.allowed_instructional_formats)

    -- Scan directory for files with matching extensions
    for file in lfs.dir(music_path) do
      local ext = file:match("%.([^.]+)$")
      if ext and (waveform[ext:upper()] or instructional[ext:upper()]) then
        return true
      end
    end

    return false
  end

  local dir_to_check = path or self.config.audio_music
  local msg
  if not dir_to_check then return false end
  if not util.isDirectory(dir_to_check) then
      msg = _S and
          _S.errors.custom_music_bad_path:format(path) or
          print("Warning: Custom Music directory at '" .. dir_to_check ..
          "' is not a valid directory!")
      return false, msg
    end
  if not dirHasMusic(dir_to_check) then
    msg = _S and
        _S.errors.custom_music_no_tracks:format(path) or
        print("Warning: Custom Music directory at '" .. dir_to_check ..
        "' contains no playable music files!")
    return false, msg
  end
  return true
end

function App:getLangCode(language)
  return self.strings:getLangCode(language)
end

--- Initialises the application's language based on the player's choice.
--- @return boolean # Whether successful and possibly an error message
--- @return string? # Possibly an error message
function App:initLanguage()
  -- Make sure that we can actually show the desired language.
  -- If we can't, work out the most common issue and reset to a revert to a
  -- language that is likely to be supported for the version of Theme Hospital
  -- the player has.
  local success, err = true, nil
  local language = self.config.language

  -- Revert to Russian for the Russian regional release of Theme Hospital or
  -- English otherwise.
  --
  -- When we support more regional versions of Theme Hospital this function
  -- should be extended to cover those as well.
  local function revertToSupportedLanguage()
    local l
    if self.gfx:hasLanguageFont("cp437") then
      l = [[English]]
    elseif self.gfx:hasLanguageFont("mik") then
      l = [[Russian]]
    else
      print("Warning: No suitable font found. Defaulting to English, but the game may be broken.")
      l = [[English]]
    end
    self.config.language = l
    self:saveConfig()
    success = false
  end

  local exists = self.strings:checkLanguageExists(language)
  if not exists then
    revertToSupportedLanguage()
    err = "The game language set in the configuration file '" .. language ..
          "' was not valid. It has been reverted to '" .. self.config.language ..
          "'. Please select your desired language from the Settings screen again."
    language = self.config.language
  end

  local font = self.strings:getFont(language)
  if self.gfx:hasLanguageFont(font) then
    self.gfx.language_font = font
  else
    revertToSupportedLanguage()
    err = "The game language has been reverted to '" .. self.config.language ..
          "' because the desired language '" .. language .. "' could not be loaded." ..
          " Please make sure you have specified a font file in Settings-Folders-Font or the" ..
          " configuration file."
    self.gfx.language_font = self.strings:getFont(self.config.language)
    language = self.config.language
  end

  local strings, speech_file = self.strings:load(language)
  local old_S = _S
  _S = strings
  -- For immediate compatibility:
  getmetatable(_S).__call = function(_, sec, str, ...)
    assert(_S.deprecated[sec] and _S.deprecated[sec][str],
      "_S(" .. sec .. ", " .. str .. ") does not exist!")

    str = _S.deprecated[sec][str]
    if ... then
      str = str:format(...)
    end
    return str
  end
  if old_S then
    unpermanent "_S"
  end
  _S = permanent("_S", TH.stringProxy(_S))
  if old_S then
    TH.stringProxy.reload(old_S, _S)
  end
  _A = self.strings:setupAdviserMessage(_S.adviser)

  self.gfx:onChangeLanguage()
  if self.ui then
    self.ui:onChangeLanguage()
  end
  self.audio:initSpeech(speech_file)
  return success, err
end

function App:worldExited()
  self.last_save_name = nil
  self.audio:clearCallbacks()
end

--- Initialise CorsixTH's main menu screen including relevant windows
--- @param message? (string) Something to display to the user
function App:loadMainMenu(message)
  if self.world then
    self:worldExited()
  end

  -- Make sure there is no blue filter active.
  self.video:setBlueFilterActive(false)

  -- Unload ui, world and map
  self.ui = nil
  self.world = nil
  self.map = nil

  local UI = cth_require("ui")
  local UIMainMenu = _G["UIMainMenu"] ---@type UIMainMenu
  local UITipOfTheDay = _G["UITipOfTheDay"] ---@type UITipOfTheDay
  local UIInformation = _G["UIInformation"] ---@type UIInformation

  self.ui = UI(self, false)
  self.ui:setMenuBackground()
  self.ui:addWindow(UIMainMenu(self.ui))
  self.ui:addWindow(UITipOfTheDay(self.ui))

  -- Show update window if there's an update
  self:checkForUpdates()

  -- If a message was supplied, show it
  if message then
    self.ui:addWindow(UIInformation(self.ui, message))
  end

  -- Reset the idle tick counter
  self:resetIdle()
end

--- Sets the mouse capture to the state set within `app.config.capture_mouse`.
function App:setCaptureMouse()
  self.video:setCaptureMouse(self.config.capture_mouse)
end

function App:startTextInput()
  SDL.startTextInput(self.video)
end

function App:stopTextInput()
  SDL.stopTextInput(self.video)
end

--- Loads the first level of the specified campaign and prepares the world
--- to be able to progress through that campaign.
--- @param campaign_file (string) Full path of a CorsixTH Campaign definition Lua file.
function App:loadCampaign(campaign_file)
  local UIInformation = _G["UIInformation"] ---@type UIInformation

  local campaign_info, level_info, errors, _
  campaign_info, errors = self:readCampaignFile(campaign_file)
  if not campaign_info then
    self.ui:addWindow(UIInformation(self.ui, { _S.errors.could_not_load_campaign:format(errors) }))
    return
  end
  campaign_info.folder = campaign_file:match("(.*" .. pathsep .. ")")

  level_info, errors = self:readLevelFile(campaign_info.levels[1], campaign_info.folder)
  if not level_info then
    self.ui:addWindow(UIInformation(self.ui, { _S.errors.could_not_find_first_campaign_level:format(errors) }))
    return
  end

  _, errors = self:readMapDataFile(level_info.map_file)
  if errors then
    self.ui:addWindow(UIInformation(self.ui, { errors }))
    return
  end

  -- Use localised description and winning text, if available
  campaign_info.description = self.strings:getLocalisedText(campaign_info.description,
      campaign_info.description_table)
  campaign_info.winning_text = self.strings:getLocalisedText(campaign_info.winning_text,
      campaign_info.winning_text_table)

  if self:loadLevel(level_info.path, nil, level_info.name,
      level_info.map_file, level_info.briefing, nil, _S.errors.load_level_prefix, campaign_info) and self.world then
    -- The new world needs to know which campaign to continue on.
    self.world.campaign_info = campaign_info

    -- Play the level advance movie from a position where this campaign will end at 12
    if campaign_info.movie then
      local n = math.max(1, 12 - #campaign_info.levels)
      self.moviePlayer:playAdvanceMovie(n)
    end
  end
end

--- Reads the given file name as a Lua chunk from the Campaign folders
--- A correct campaign definition contains "name", "description", "levels", and "winning_text".
--- @param campaign_file (string) Full path of the file to read.
--- @return (table?) file_content
--- @return (string?) error_message
function App:readCampaignFile(campaign_file)
  local chunk, err = util.loadfileEnvCall(campaign_file)
  if not chunk then
    return nil, "Error loading " .. campaign_file .. ":\n" .. tostring(err)
  else
    local result = {}
    chunk(result)
    return result
  end
end

--- Opens the given file name and returns all Level definitions in a table.
--- Values in the returned table: "path", "level_file", "name", "map_file", "briefing", and "end_praise".
--- @param level (string) Full path or name of the file to read.
--- @param campaign_dir (string) Folder of the parent campaign file
--- @return (table?) level_info
--- @return (string?) error_message
function App:readLevelFile(level, campaign_dir)
  local filename = self:_checkOrFind(level, campaign_dir)
  if not filename then
    return nil, "Could not find level file for " .. level
  end
  local file, err = io.open(filename)
  if not file then
    return nil, "Could not open the specified level file (" .. level .. "): " .. err
  end
  local contents = file:read("*all")
  file:close()

  local level_info = {}
  level_info.path = filename
  level_info.level_file = level
  level_info.name = contents:match("%Name ?= ?\"(.-)\"") or "Unknown name"
  local map_file = contents:match("%MapFile ?= ?\"(.-)\"")
  if not map_file then
    -- The old way of defining the Map File has been deprecated, but a warning is enough.
    map_file = contents:match("%LevelFile ?= ?\"(.-)\"")
    if map_file then
      print("\nWarning: The level '" .. level_info.name .. "' contains a deprecated variable definition in the level file." ..
        "'%LevelFile' has been renamed to '%MapFile'. Please advise the map creator to update the level.\n")
    end
    level_info.deprecated_variable_used = true
  end
  -- Find the full path of the map file, unless it is a CorsixTH additional config or a Theme Hospital map
  if filename:match(self.level_dir .. "original%d%d%.level") then
    level_info.map_file = map_file
  elseif map_file then
    if map_file:lower():match("^level%.l%d+$") then
      level_info.map_file = map_file
    else
      level_info.map_file = self:_checkOrFind(map_file, campaign_dir)
    end
  else
    return nil, _S.errors.map_file_missing:format(map_file)
  end

  -- Pick a localised set of briefings, if available
  local lang_code = self.strings:getLangCode()
  local local_briefing = contents:match("%LevelBriefingTable%." .. lang_code .. " ?= ?\"(.-)\"")
  local en_briefing = contents:match("%LevelBriefingTable%.en ?= ?\"(.-)\"")
  local standard_briefing = contents:match("%LevelBriefing ?= ?\"(.-)\"")
  level_info.briefing = local_briefing or en_briefing or standard_briefing

  local local_end_praise = contents:match("%LevelDebriefingTable%." .. lang_code .. " ?= ?\"(.-)\"")
  local en_end_praise = contents:match("%LevelDebriefingTable%.en ?= ?\"(.-)\"")
  local standard_end_praise = contents:match("%LevelDebriefing ?= ?\"(.-)\"")
  level_info.end_praise = local_end_praise or en_end_praise or standard_end_praise
  return level_info
end

--- Searches in the given folders for the given filename
--- @param search_paths (table) List of folders (strings) to look through
--- @param filename (string) Filename to search for.
--- @return (string?) full_path_to_file
function App:findFileInDirs(search_paths, filename)
  for _, parent_path in ipairs(search_paths) do
    local check_path = parent_path .. filename
    local file, _ = io.open(check_path, "rb")
    if file then
      file:close()
      return check_path
    end
  end
end

--- Invokes a protected call of App:_loadLevel(...). See that function for more information.
--- This function should always be called to catch errors and properly pass the
--- error to the player
--- @param error_prefix (string) (Optional) Prefixes the error relevant to what was loaded
--- return (boolean) The outcome of the pcall
function App:loadLevel(level, difficulty, level_name, level_file, level_intro, map_editor,
    error_prefix, campaign_info, time_limit)
  local status, err = pcall(self._loadLevel, self, level, difficulty, level_name,
      level_file, level_intro, map_editor, campaign_info, time_limit)
  tracy.Message("Loading level: " .. (level_name or level or "map editor"))
  if not status then
    err = error_prefix and error_prefix .. err or "Error while loading level: " .. err
    print(err)
    self:loadMainMenu() -- We need to unload all level elements that succeeded.

    local UIInformation = _G["UIInformation"] ---@type UIInformation
    self.ui:addWindow(UIInformation(self.ui, { err }))
  end
  return status
end

--- Private Function to load the level. Call via `App:loadLevel(...)`
--- Loads the specified level.
--- @private
--- @param level (string) Full path of a custom level, name of a TH level, or nil for mapeditor
--- @param difficulty (string) One of "easy, full, hard", or nil for custom levels
--- @param level_name (string) Display name of the level
--- @param level_file (string) Full path of a custom map, name of a TH level,
--  or nil for TH campaign or mapeditor
--- @param level_intro (string) Introduction text displayed to the player
--- @param map_editor (boolean) True for opening the map editor
--- @param campaign_info (string[]) Information about campaign in case loading level
-- is a part of a campaign. if not part of a campaign then campaign_info is nil.
--- @param time_limit (boolean) True for the demo player's choice of a time limit in the new game window
--- @private
function App:_loadLevel(level, difficulty, level_name, level_file, level_intro, map_editor,
    campaign_info, time_limit)
  if self.world then
    self:worldExited()
  end

  -- Check that we can load the data before unloading current map
  local Map = _G["Map"] ---@type Map
  local new_map = Map(self)
  local map_objects, errors = new_map:load(level, difficulty, level_name, level_file,
      level_intro, map_editor, time_limit)
  if not map_objects then
    local UIInformation = _G["UIInformation"] ---@type UIInformation
    self.ui:addWindow(UIInformation(self.ui, { errors }))
    return
  end
  -- If going from another level, save progress.
  local campaign_data = self.world and self.world:getCampaignData()

  -- Make sure there is no blue filter active.
  self.video:setBlueFilterActive(false)

  -- Unload ui, world and map
  self.ui = nil
  self.world = nil
  self.map = nil

  -- Load map
  self.map = new_map
  self.map:setBlocks(self.gfx:loadSpriteTable("Data", "VBlk-0"))
  self.map:setDebugFont(self.gfx:loadFontAndSpriteTable("QData", "Font01V"))

  local function determineFreeBuildMode()
    local is_main_campaign = tonumber(new_map.level_number)
    local is_custom_campaign = campaign_info ~= nil
    return self.config.free_build_mode and not (is_main_campaign or is_custom_campaign)
  end

  -- Load world
  local World = _G["World"] ---@type World
  self.world = World(self, determineFreeBuildMode())
  self.world:createMapObjects(map_objects)

  -- Enable / disable SoundEffects
  self.audio:playSoundEffects(self.config.play_sounds)

  -- Load UI
  local GameUI = cth_require("game_ui")
  self.ui = GameUI(self, self.world:getLocalPlayerHospital(), map_editor)
  self.world:setUI(self.ui) -- Function call allows world to set up its keyHandlers

  -- Now restore progress from previous levels.
  if campaign_data then
    self.world:setCampaignData(campaign_data)
  end

  -- Log if we're playing with the demo or full graphics set
  -- TODO: Adjust for new_gfx set when implemented
  self.world.gfx_set = self.using_demo_files and "demo" or "full"
end

-- This is a useful debug and development aid
function App:dumpStrings()
  -- Accessors to reach through the userdata proxies on strings
  local LUT = debug.getregistry().StringProxyValues
  local function val(o)
    if type(o) == "userdata" then
      return LUT[o]
    else
      return o
    end
  end

  local function is_table(o)
    return type(val(o)) == "table"
  end

  local dir = self.command_line["config-file"] or ""
  dir = string.sub(dir, 0, -11)
  local fi = assert(io.open(dir .. "debug-strings-orig.txt", "w"))
  for i, sec in ipairs(_S.deprecated) do
    for j, str in ipairs(sec) do
      fi:write("[" .. i .. "," .. j .. "] " .. ("%q\n"):format(val(str)))
    end
    fi:write("\n")
  end
  fi:close()

  local function dump_by_line(file, obj, prefix)
    for n, o in pairs(obj) do
      if n ~= "deprecated" then
        local new_prefix
        if type(n) == "number" then
          new_prefix = prefix .. "[" .. n .. "]"
        else
          new_prefix = (prefix == "") and n or (prefix .. "." .. n)
        end
        if is_table(o) then
          dump_by_line(file, o, new_prefix)
        else
          file:write(new_prefix .. " = " .. "\"" .. val(o) .. "\"\n")
        end
      end
    end
  end

  local function dump_grouped(file, obj, prefix)
    for n, o in pairs(obj) do
      if n ~= "deprecated" then
        local n1 = type(n) == "number" and "[" .. n .. "]" or n
        if is_table(o) then
          file:write(prefix .. n1 .. " = {\n")
          dump_grouped(file, o, prefix .. "  ")
          file:write(prefix .. "}")
        else
          file:write(prefix .. n1 .. " = " .. "\"" .. val(o) .. "\"")
        end
        if prefix ~= "" then
          file:write(",")
        end
        file:write("\n")
      end
    end
  end

  fi = assert(io.open(dir .. "debug-strings-new-lines.txt", "w"))
  dump_by_line(fi, _S, "")
  fi:close()

  fi = assert(io.open(dir .. "debug-strings-new-grouped.txt", "w"))
  dump_grouped(fi, _S, "")
  fi:close()

  self:checkMissingStringsInLanguage(dir, self.config.language)
  -- Uncomment these lines to get diffs for all languages in the game
  -- for _, lang in pairs(self.strings.languages_english) do
  --   self:checkMissingStringsInLanguage(dir, lang)
  -- end
  print("")
  print("------------------------------------------------------")
  print("Dumped strings to default configuration file directory")
  print("------------------------------------------------------")
  print("")
end

--- Compares strings provided by language file of given language WITHOUT inheritance
-- with strings provided by english language with inheritance (i.e. all strings).
-- This will give translators an idea which strings are missing in their translation.
--- @param dir (string) The directory where the file to write to should be.
--- @param language (string) The language to check against.
function App:checkMissingStringsInLanguage(dir, language)
  -- Accessors to reach through the userdata proxies on strings
  local LUT = debug.getregistry().StringProxyValues
  local function val(o)
    if type(o) == "userdata" then
      return LUT[o]
    else
      return o
    end
  end

  local function is_table(o)
    return type(val(o)) == "table"
  end

  local ltc = self.strings.language_to_chunk
  if ltc[language] ~= ltc["english"] then
    local str_en = self.strings:load("english", true)
    local str_cur = self.strings:load(language, true, true)
    local function dump_diff(file, obj1, obj2, prefix)
      for n, o in pairs(obj1) do
        if n ~= "deprecated" then
          local new_prefix
          if type(n) == "number" then
            new_prefix = prefix .. "[" .. n .. "]"
          else
            new_prefix = (prefix == "") and n or (prefix .. "." .. n)
          end
          if is_table(o) then
            -- if obj2 is already nil (i.e. whole table does not exist in current language), carry over nil
            dump_diff(file, o, obj2 and obj2[n], new_prefix)
          else
            if not (obj2 and obj2[n]) then
              -- does not exist in current language
              file:write(new_prefix .. " = " .. "\"" .. val(o) .. "\"\n")
            end
          end
        end
      end
    end

    -- if possible, use the English name of the language for the file name.
    local language_english = language
    for _, lang_eng in pairs(self.strings.languages_english) do
      if ltc[language] == ltc[lang_eng:lower()] then
        language_english = lang_eng
        break
      end
    end

    local fi = assert(io.open(dir .. "debug-strings-diff-" .. language_english:lower() .. ".txt", "w"))
    fi:write("------------------------------------\n")
    fi:write("MISSING STRINGS IN LANGUAGE \"" .. language:upper() .. "\":\n")
    fi:write("------------------------------------\n")
    dump_diff(fi, str_en, str_cur, "")
    fi:write("------------------------------------\n")
    fi:write("SUPERFLUOUS STRINGS IN LANGUAGE \"" .. language:upper() .. "\":\n")
    fi:write("------------------------------------\n")
    dump_diff(fi, str_cur, str_en, "")
    fi:close()
  end
end

function App:fixConfig()
  for key, value in pairs(self.config) do
    -- Trim whitespace from beginning and end string values - it shouldn't be
    -- there (at least in any current configuration options).
    if type(value) == "string" then
      if value:match("^[%s]") or value:match("[%s]$") then
        self.config[key] = value:match("^[%s]*(.-)[%s]*$")
      end
    end

    -- For language, make language name lower case
    if key == "language" and type(value) == "string" then
      self.config[key] = value:lower()

    -- Clamp window size to at least 640x480
    elseif key == "width" and (type(value) ~= "number" or value < App.MIN_WINDOW_WIDTH) then
      self.config[key] = App.MIN_WINDOW_WIDTH

    elseif key == "height" and (type(value) ~= "number" or value < App.MIN_WINDOW_HEIGHT) then
      self.config[key] = App.MIN_WINDOW_HEIGHT

    -- For scale, clamp to number >= 0
    elseif key == "ui_scale" then
      if type(value) == "number" then
        self.config[key] = math.max(value, 0)
      else
        self.config[key] = 0
      end

    elseif key == "cursor_scale" then
      if type(value) == "number" then
        self.config[key] = math.max(value, 0)
      else
        self.config[key] = 0
      end

    elseif (key == "scroll_speed" or key == "shift_scroll_speed") and
        type(value) == "number" then
      if value > 10 then
        self.config[key] = 10
      elseif value < 1 then
        self.config[key] = 1
      end

    -- For player name, trim spaces or fill in from environment
    elseif key == "player_name" then
      value = value:match('^%s*(.*%S)') or "" -- Trim spaces
      if value:len() == 0 then -- If empty, use computer user's name,
        value = os.getenv("USER") or os.getenv("USERNAME")
      end
      value = value and value:match('^%s*(.*%S)') or ""
      if value:len() == 0 then -- unless that is also empty
        value = "PLAYER"
      end
      self.config[key] = value
    end
  end

  if not self.config.debug_fractional_scaling then
    self.config.ui_scale = math.floor(self.config.ui_scale)
    self.config.cursor_scale = math.floor(self.config.cursor_scale)
  end
end

function App:saveConfig()
  local conf_path = self.command_line["config-file"] or "config.txt"
  require('config_finder').save_config(conf_path, self.config)
end

--- Tries to open the given file or a file in OS's temp dir.
--- Returns the file handler, and true if it was written to the intended file.
--- @param file (string) The full path of the intended file
--- @param mode? (string) The mode in which the file is opened, defaults to write
--- @return any # File handle if data was written.
--- @return boolean handle_is_valid
function App:writeToFileOrTmp(file, mode)
  local f, err = io.open(file, mode or "w")
  if err then
    local tmp_file = os.tmpname()
    f = io.open(tmp_file, mode or "w")
    if self.ui then
      local UIInformation = _G["UIInformation"] ---@type UIInformation
      self.ui:addWindow(UIInformation(self.ui,
        { _S.errors.save_to_tmp:format(file, tmp_file, err) }))
    else
      print("Attempt to write to " .. file .. " failed. File was written instead to temporary location " .. tmp_file .. " because of the error: " .. err)
    end
  end
  assert(f, "Error: cannot write to filesystem")
  return f, not err
end

function App:fixHotkeys()
  for key, value in pairs(self.hotkeys) do
    -- Trim whitespace from beginning and end string values - it shouldn't be
    -- there (at least in any current configuration options).
    if type(value) == "string" then
      if value:match("^[%s]") or value:match("[%s]$") then
        self.hotkeys[key] = value:match("^[%s]*(.-)[%s]*$")
      end
    end
  end
end

--- Save the current hotkeys in the user-specified file.
function App:saveHotkeys()
  -- Load lines from config file
  local hotkeys_filename = self.command_line["hotkeys-file"] or "hotkeys.txt"
  require('config_finder').save_hotkeys(hotkeys_filename, self.hotkeys)
end

function App:errorHandler(last_dispatch_type, st)
  print("An error has occurred!")
  print("Almost anything can be the cause, but the detailed information " ..
          "below can help the developers find the source of the error.")
  print("Running: The " .. last_dispatch_type .. " handler.")
  print("A stack trace is included below, and the handler has been disconnected.")
  print(st)
  print("")

  -- Free the mouse, so the user can eg close the window.
  self.video:setCaptureMouse(false)

  if self.world then
    self.world:gameLog("Error in " .. last_dispatch_type .. " handler: ")
    self.world:gameLog(st)
    self.world:dumpGameLog()
  end

  if self.world and last_dispatch_type == "timer" and
      self.world.current_tick_entity then
    -- Disconnecting the tick handler is quite a drastic measure, so give
    -- the option of just disconnecting the offending entity and attempting
    -- to continue.

    local Patient = _G["Patient"] ---@type Patient
    local Staff = _G["Staff"] ---@type Staff
    local UIPatient = _G["UIPatient"] ---@type UIPatient
    local UIStaff = _G["UIStaff"] ---@type UIStaff
    local UIConfirmDialog = _G["UIConfirmDialog"] ---@type UIConfirmDialog

    local handler = self.eventHandlers[last_dispatch_type]
    local entity = self.world.current_tick_entity
    self.world.current_tick_entity = nil

    if class.is(entity, Patient) then
      self.ui:addWindow(UIPatient(self.ui, entity))
    elseif class.is(entity, Staff) then
      self.ui:addWindow(UIStaff(self.ui, entity))
    end

    self.ui:addWindow(UIConfirmDialog(
      self.ui,
      true,
      _S.errors.recoverable,
      --[[persistable:app_attempt_recovery]] function()
        self.world:gameLog("Recovering from error in timer handler...")
        entity.ticks = false
        self.eventHandlers.timer = handler
      end
    ))
  elseif self.world then
    local can_reset = last_dispatch_type ~= "buttonup" and
      last_dispatch_type ~= "buttondown" and
      last_dispatch_type ~= "motion"

    self.ui:addWindow(UIFatalError(
      self.ui,
      self.gamelog_path,
      can_reset
    ))
  end

  self.eventHandlers[last_dispatch_type] = nil

  if last_dispatch_type ~= "frame" then
    -- If it wasn't the drawing code which failed, then it would be useful
    -- to ensure that a draw happens, as with events disconnected, a frame
    -- might not otherwise be drawn for a while.
    pcall(self.drawFrame, self)
  end
end

local done_no_handler_warning = {}

function App:dispatch(evt_type, ...)
  local handler = self.eventHandlers[evt_type]
  if handler then
    return handler(self, ...)
  else
    if not done_no_handler_warning[evt_type] then
      print("Warning: No event handler for " .. evt_type)
      done_no_handler_warning[evt_type] = true
    end
    return false
  end
end

---@return boolean? do_frame If true request a draw call
function App:onTick()
  if not self.mainloop_started then
    self.mainloop_started = true
    if not self.config.play_intro then
      self.callback_after_movie()
    end
  end
  if (not self.moviePlayer.playing) then
    if self.world then
      self.world:onTick()
    end
    self.ui:onTick()
  end
  return true -- tick events always result in a repaint
end

--- Function for handling idle time in the main menu, which leads to playing the
--- demo gameplay trailer if left long enough
function App:idle()
  if not self.config.play_demo then return end
  -- Check if we are in a proper 'idle' state and solely on the main menu

  local UIMainMenu = _G["UIMainMenu"] ---@type UIMainMenu
  local UIUpdate = _G["UIUpdate"] ---@type UIUpdate
  local UIConfirmDialog = _G["UIConfirmDialog"] ---@type UIConfirmDialog
  if not self.ui:getWindowActiveStatus() or not self.ui:getWindow(UIMainMenu) or
      self.ui:getWindow(UIUpdate) or self.ui:getWindow(UIConfirmDialog) then
    self:resetIdle()
    return
  end
  -- Have we been idle enough (~30s, based on SDL tick rate of 18ms)
  if self.idle_tick > 1680 then
    -- User is idle, play the demo gameplay movie
    self.moviePlayer:playDemoMovie()
    self:resetIdle()
  else
    self.idle_tick = self.idle_tick + 1
  end
end

-- Reset the idle count
function App:resetIdle()
  self.idle_tick = 0
end

local fps_history = {} -- Used to average FPS over the last thirty frames
for i = 1, 30 do fps_history[i] = 0 end
local fps_sum = 0 -- Sum of fps_history array
local fps_next = 1 -- Used to loop through fps_history when [over]writing

function App:drawFrame()
  self.video:startFrame()
  if (self.moviePlayer.playing) then
    self.key_modifiers = {}
    self.moviePlayer:refresh()
  else
    self.key_modifiers = SDL.getKeyModifiers()
    self.ui:draw(self.video)
  end
  self.video:endFrame()

  if self.config.track_fps then
    fps_sum = fps_sum - fps_history[fps_next]
    fps_history[fps_next] = SDL.getFPS()
    fps_sum = fps_sum + fps_history[fps_next]
    fps_next = (fps_next % #fps_history) + 1
  end
end

function App:getFPS()
  if self.config.track_fps then
    return fps_sum / #fps_history
  end
end

---@param key string Raw key
---@param modifiers KeyModifiers Modifiers held, such as shift, ctrl, alt
---@param is_repeat boolean Key event is repeating (e.g. from held down key)
---@return boolean? do_frame If true request a draw call
function App:onKeyDown(key, modifiers, is_repeat)
  return self.ui:onKeyDown(key, modifiers, is_repeat)
end

---@param key string Raw key
---@param modifiers KeyModifiers Modifiers held, such as shift, ctrl, alt
---@return boolean? do_frame If true request a draw call
function App:onKeyUp(key, modifiers)
  return self.ui:onKeyUp(key, modifiers)
end

---@param text string The editing text
---@param start integer The cursor position of the edit, -1 if not set
---@param length integer The length of selected text, -1 if not set
---@return boolean? do_frame If true request a draw call
function App:onEditingText(text, start, length)
  return self.ui:onEditingText(text, start, length)
end

---@param text string The input text (utf-8)
---@return boolean? do_frame If true request a draw call
function App:onTextInput(text)
  return self.ui:onTextInput(text)
end

---@param btn integer Mouse button index
---@param x number X coordinate
---@param y number Y coordinate
---@return boolean? do_frame If true request a draw call
function App:onMouseUp(btn, x, y)
  return self.ui:onMouseUp(btn, x, y)
end

---@param btn integer Mouse button index
---@param x number X coordinate
---@param y number Y coordinate
---@return boolean? do_frame If true request a draw call
function App:onMouseDown(btn, x, y)
  return self.ui:onMouseDown(btn, x, y)
end

---@param x number X coordinate
---@param y number Y coordinate
---@param dx number X coordinate relative to last position
---@param dy number Y coordinate relative to last position
---@return boolean? do_frame If true request a draw call
function App:onMouseMove(x, y, dx, dy)
  return self.ui:onMouseMove(x, y, dx, dy)
end

---@param x number Horizontal scroll amount (negative for left)
---@param y number Vertical scroll amount (negative for towards user)
---@param touch boolean Triggered by touch device like trackpad
---@param flipped boolean x and y are reversed
---@return boolean? do_frame If true request a draw call
function App:onMouseWheel(x, y, touch, flipped)
  return self.ui:onMouseWheel(x, y, touch, flipped)
end

---@param active integer 1 if focus is gained and 0 if it is lost
---@return boolean? do_frame If true request a draw call
function App:onWindowActive(active)
  return self.ui:onWindowActive(active)
end

--- Window has been resized by the user.
--- Call the UI to report the new window size
---@param w integer Width in window pixels
---@param h integer Height in window pixels
---@param state SDLWindowState The state of the window
---@return boolean? do_frame If true request a draw call
function App:onWindowResized(w, h, state)
  return self.ui:onWindowResized(w, h, state)
end

--- Render size has changed.
--- Call the UI to adjust to the new render size
---@param w integer New renderer width
---@param h integer New renderer height
---@return boolean? do_frame If true request a draw call
function App:onWindowPixelSizeChanged(w, h)
  return self.ui:onWindowPixelSizeChanged(w, h)
end

--- Display scale changed for the window
---@param scale number New display scale
---@return boolean? do_frame If true request a draw call
function App:onWindowDisplayScaleChanged(scale)
  return self.ui:onWindowDisplayScaleChanged(scale)
end

--- Window has been maximize by the user.
--- Call the UI to report the new window mode
---@return boolean? do_frame If true request a draw call
function App:onWindowMaximised()
  return self.ui:onWindowMaximised()
end

--- Window has been restored (remove maximize/minimize) by the user.
--- Call the UI to report the new window mode
---@return boolean? do_frame If true request a draw call
function App:onWindowRestored()
  return self.ui:onWindowRestored()
end

---@return boolean? do_frame If true request a draw call
function App:onMusicOver()
  return self.audio:onMusicOver()
end

---@return boolean? do_frame If true request a draw call
function App:onMovieOver()
  self.moviePlayer:onMovieOver()
end

---@param callback_id integer ID that was passed in when the sound was played
---@return boolean? do_frame If true request a draw call
function App:onSoundOver(callback_id)
  return self.audio:onSoundPlayed(callback_id)
end

---@return boolean? do_frame If true request a draw call
function App:onPinchBegin()
  return self.ui:onPinchBegin()
end

---@param scale number Scale change since the last pinch update
---@return boolean? do_frame If true request a draw call
function App:onPinchUpdate(scale)
  return self.ui:onPinchUpdate(scale)
end

---@return boolean? do_frame If true request a draw call
function App:onPinchEnd()
  return self.ui:onPinchEnd()
end

function App:isThemeHospitalPath(path)
  local ngot = 0
  for obj, _ in lfs.dir(path) do
    for _, thing in ipairs({ "data", "levels", "qdata" }) do
      if obj:lower() == thing and
          lfs.attributes(path .. pathsep .. obj, "mode") == "directory" then
        ngot = ngot + 1
      end
    end
  end
  if ngot == 3 then
    return true
  end
end

function App:checkInstallFolder()
  local FileSystem = _G["FileSystem"] ---@type FileSystem

  self.fs = FileSystem()
  local status, _
  if self.config.theme_hospital_install then
    status, _ = self.fs:setRoot(self.config.theme_hospital_install)
  end
  local message = "Please make sure that you point the game to" ..
      " a valid copy of the data files from the original game," ..
      " as said files are required for graphics and sounds."
  if not status then
    -- Table of predictable places. First three are platform independent,
    -- then macOS app and its parent folder, GOG bundle,
    -- then linux Filesystem Hierarchy Standard, then Windows Program Files
    -- mac_app_dir is the macOS app base directory named CorsixTH.app
    local mac_app_dir = debug.getinfo(1).short_src:match("(.*)/Contents/.")
    local user_dir = os.getenv("HOME") or os.getenv("USERPROFILE")
    local win_home_dir = nil;
    local config_path =
        cth_require("config_finder").config_filename:match("(.*[/\\])")
    if os.getenv("HOMEDRIVE") and os.getenv("HOMEPATH") then
      win_home_dir = os.getenv("HOMEDRIVE") .. os.getenv("HOMEPATH")
      if win_home_dir == user_dir then win_home_dir = nil; end
    end
    local possible_locations = {
      user_dir,
      user_dir and (user_dir .. pathsep .. "Documents"),
      win_home_dir,
      config_path and config_path:sub(1, -2) or "",
      mac_app_dir,
      mac_app_dir and mac_app_dir:match("(.*)/.*%.app"),
      "/Applications/Theme Hospital.app/Contents/Resources/game/Theme Hospital.app/" ..
          "Contents/Resources/Theme Hospital.boxer/C.harddisk",
      "/usr/share/games/corsix-th",
      "/usr/local/share/games/corsix-th",
      os.getenv("ProgramFiles"),
      os.getenv("ProgramFiles(x86)"),
      [[C:]], [[D:]], [[E:]], [[F:]], [[G:]], [[H:]] }
    local possible_folders = { "ThemeHospital", "Theme Hospital", "HOSP", "TH97",
      [[GOG Galaxy\Games\Theme Hospital]], [[GOG.com\Theme Hospital]],
      [[GOG Games\Theme Hospital]], [[Origin Games\Theme Hospital\data\Game]],
      [[EA Games\Theme Hospital\data\Game]], [[Steam\steamapps\common\Theme Hospital]],
      [[SteamLibrary\steamapps\common\Theme Hospital]]
    }
    for _, dir in pairs(possible_locations) do
      if status then break end
      for _, folder in pairs(possible_folders) do
        local _
        local path = (dir == "") and folder or (dir .. pathsep .. folder)
        if lfs.attributes(path, "mode") == "directory" and self:isThemeHospitalPath(path) then
          print("Game data found at: " .. path)
          print("This will be written to the config file")
          self.config.theme_hospital_install = path
          status, _ = self.fs:setRoot(path)
          break
        end
      end
    end
    if not status then
      -- If the given directory didn't exist, then likely the config file hasn't
      -- been changed at all from the default, and we looked unsuccessfully in
      -- some likely folders for the game data, so we continue to initialise the
      -- app, and give the user a dialog asking for the correct directory.
      return false
    end
  end

  -- Check that a few core files are present
  local missing = {}
  local function check(path)
    if not self.fs:readContents(path) then
      missing[#missing + 1] = path
    end
  end

  check("Data" .. pathsep .. "VBlk-0.tab")
  check("Levels" .. pathsep .. "Level.L1")
  check("QData" .. pathsep .. "SPointer.dat")
  if #missing ~= 0 then
    local missing_text = table.concat(missing, ", ")
    message = "Invalid Theme Hospital folder specified in config file, " ..
        "as at least the following files are missing: " .. missing_text .. ".\n" ..
        message
    print(message)
    print("Trying to let the user select a new one.")
    return false, { message }
  end

  -- Check for demo version
  if self.fs:readContents("DataM", "Demo.dat") then
    self.using_demo_files = true
    print("Notice: Using data files from demo version of Theme Hospital.")
    print("Consider purchasing a full copy of the game to support EA.")
  end

  -- Do a few more checks to make sure that commonly corrupted files are OK.
  local corrupt = {}

  -- Check for file corruption for local files.
  -- No check is done if the game is loaded from an ISO
  local function check_corrupt(path, correct_size, allow_missing)
    -- If the file exists but is smaller than usual it is probably corrupt
    if self.fs:fileExists(path) then
      local real_size = self.fs:fileSize(path)
      if real_size + 1024 < correct_size or real_size - 1024 > correct_size then
        corrupt[#corrupt + 1] = path .. " (Size: " .. math.floor(real_size / 1024) .. " kB / Correct: about " .. math.floor(correct_size / 1024) .. " kB)"
      end
    elseif not allow_missing then
      corrupt[#corrupt + 1] = path .. " (This file is missing)"
    end
  end

  if self.using_demo_files then
    check_corrupt("ANIMS" .. pathsep .. "WINLEVEL.SMK", 243188, true)
    check_corrupt("LEVELS" .. pathsep .. "LEVEL.L1", 163948)
    check_corrupt("DATA" .. pathsep .. "BUTTON01.DAT", 252811)
  else
    check_corrupt("ANIMS" .. pathsep .. "AREA01V.SMK", 251572, true)
    check_corrupt("ANIMS" .. pathsep .. "WINGAME.SMK", 2066656, true)
    check_corrupt("ANIMS" .. pathsep .. "WINLEVEL.SMK", 335220, true)
    check_corrupt("INTRO" .. pathsep .. "INTRO.SM4", 33616520, true)
    check_corrupt("ANIMS" .. pathsep .. "LOSE1.SMK", 1009728, true)
  end

  if #corrupt ~= 0 then
    table.insert(corrupt, 1, "There appears to be corrupt files in your Theme Hospital folder, " ..
      "so don't be surprised if CorsixTH crashes. At least the following files are wrong:")
    table.insert(corrupt, message)
  end

  local fontData = assert(self.fs:readContents("QData" .. pathsep .. "Font00V.dat"))
  local fontcrc = TH.CRC32File(fontData)

  local charset
  if fontcrc == 0x0033FA05 then
    charset = "mik"
  else
    charset = "cp437"
  end

  return true, #corrupt ~= 0 and corrupt or nil, charset
end

---@return string?
function App:findSoundFont()
  local data_dir = self:getFullPath()

  local possible_locations = {
    self.config.soundfont or false,
    data_dir .. "GeneralUser-GS.sf2",
    data_dir .. "FluidR3_GM.sf2",
    data_dir .. "FluidR3.sf3",
    "/usr/share/soundfonts/default.sf2", -- default linux
    "/usr/share/soundfonts/FluidR3_GM.sf2", -- archlinux and others
    "/usr/share/sounds/sf2/default-GM.sf2", -- debian alternatives system
    "/usr/share/sounds/sf2/FluidR3_GM.sf2", -- gentoo
  }

  for _, sf_path in ipairs(possible_locations) do
    if sf_path and lfs.attributes(sf_path) then
      return sf_path
    end
  end

  return nil
end

--- Get the directory containing the bitmap files.
---@return (string) # Name of the directory containing the bitmap files, ending with a directory path separator.
function App:getBitmapDir()
  return (self.command_line["bitmap-dir"] or "Bitmap") .. pathsep
end

--- Load bitmap data into memory. This also loads user backgrounds
--- in PNG format.
---@param filename (string) Name of the file to load.
---@param dir (string) "Bitmap" or the user backgrounds directory.
---@return string data # The loaded data.
function App:readBitmapDataFile(filename, dir)
  filename = dir == "Bitmap" and self:getBitmapDir() .. filename or dir .. filename
  local file = assert(io.open(filename, "rb"))
  local data = file:read("*a")
  file:close()
  if data:sub(1, 3) == "RNC" then
    data = assert(rnc.decompress(data))
  end
  return data
end

--- Read a data file of the application into memory (possibly with decompression).
---@param dir (string) Directory to read from. "Bitmap" and "Levels" are meta-directories, and get resolved to real directories in the function.
---@param filename (string) The file to load.
---@return string data # The loaded data
function App:readDataFile(dir, filename)
  if dir == "Bitmap" or dir == self.user_background_dir then
    return self:readBitmapDataFile(filename, dir)
  elseif dir == "Levels" then
    return self:readMapDataFile(filename)
  end

  local data = assert(self.fs:readContents(dir .. pathsep .. filename))
  if data:sub(1, 3) == "RNC" then
    data = assert(rnc.decompress(data))
  end
  return data
end

--- Get a level file.
--- @param path (string) Full path of the level file, or a Theme Hospital level filename
--- @return string? # If the file could be found, the data of the file, else `nil`.
--- @return string? # An error description in case the file could not be found.
function App:readMapDataFile(path)
  local data
  if path:match(pathsep) then
    local file = io.open(path, "rb")
    if file then
      data = file:read("*a")
      file:close()
    end
  else
    data = self.fs:readContents("Levels" .. pathsep .. path)
    if not data then
      return nil, _S.errors.missing_th_data_file:format(path)
    end
  end
  if data then
    if data:sub(1, 3) == "RNC" then
      data = assert(rnc.decompress(data))
    end
  else
    -- Could not find the file
    return nil, _S.errors.map_file_missing:format(path)
  end
  return data
end

function App:loadLuaFolder(dir, no_results, append_to)
  if dir:sub(-1) ~= pathsep then dir = dir .. pathsep end
  local path = self:getFullPath({"Lua", dir}, true)
  local results = no_results and "" or (append_to or {})
  local dotdir = dir:gsub(pathsep, '.')

  for file in lfs.dir(path) do
    if file:match("%.lua$") then
      local status, result = pcall(cth_require, dotdir .. file:sub(1, -5))
      if not status then
        print("Error loading " .. dir .. file .. ":\n" .. tostring(result))
      else
        if result == nil then
          if not no_results then
            print("Warning: " .. dir .. file .. " returned no value")
          end
        else
          if no_results then
            print("Warning: " .. dir .. file .. " returned a value:", result)
          else
            if type(result) == "table" and result.id then
              results[result.id] = result
            elseif type(result) == "function" then
              results[file:match("(.*)%.")] = result
            end
            results[#results + 1] = result
          end
        end
      end
    end
  end
  if no_results then
    return
  else
    return results
  end
end

--[[
  CorsixTH versioning follows a convention similar to semantic versioning but it
  does not accurately follow its standard. As we are currently <1.0.0 the major
  integer is not at play. Instead:
  Minor - denotes an new milestone of the program that often encompassses multiple
  patches that could break savegames without in-situ afterLoads
  Revision - denotes a revised hotfix release of the program that patches a major
  bug before the next milestone. The bug is then patched for the next milestone.
  Moving forward, revisions should have a savegame_version bump of 1, as 10
  savegame versions are reserved each release for patching.
  All beta versions must have a savegame increment each time
  Each patch note must begin with a '-'
--]]
local release_table = {
  -- Format: major, minor, revision, patch (string), savegame_version
  {major = 0, minor = 0, revision = 8, patch = "", version = 0}, -- Beta 8 or below
  {major = 0, minor = 1, revision = 0, patch = "", version = 51},
  {major = 0, minor = 10, revision = 0, patch = "", version = 53},
  {major = 0, minor = 11, revision = 0, patch = "", version = 54},
  {major = 0, minor = 20, revision = 0, patch = "", version = 66},
  {major = 0, minor = 21, revision = 0, patch = "", version = 72},
  {major = 0, minor = 30, revision = 0, patch = "", version = 78},
  {major = 0, minor = 40, revision = 0, patch = "", version = 91},
  {major = 0, minor = 50, revision = 0, patch = "", version = 105},
  {major = 0, minor = 60, revision = 0, patch = "", version = 111},
  {major = 0, minor = 61, revision = 0, patch = "", version = 122},
  {major = 0, minor = 62, revision = 0, patch = "", version = 127},
  {major = 0, minor = 63, revision = 0, patch = "", version = 134},
  {major = 0, minor = 64, revision = 0, patch = "", version = 138},
  {major = 0, minor = 65, revision = 0, patch = "", version = 156},
  -- There was also 0.65.1, not differentiated by version number
  {major = 0, minor = 66, revision = 0, patch = "", version = 170},
  {major = 0, minor = 67, revision = 0, patch = "", version = 180},
  {major = 0, minor = 68, revision = 0, patch = "", version = 194},
  {major = 0, minor = 69, revision = 0, patch = "-beta1", version = 216},
  {major = 0, minor = 69, revision = 0, patch = "-beta2", version = 218},
  {major = 0, minor = 69, revision = 0, patch = "-rc1", version = 219},
  {major = 0, minor = 69, revision = 0, patch = "", version = 220},
  {major = 0, minor = 69, revision = 1, patch = "", version = 221},
  {major = 0, minor = 69, revision = 2, patch = "", version = 222},
  {major = 0, minor = 70, revision = 0, patch = "-beta1", version = 247},
  {major = 0, minor = 70, revision = 0, patch = "-beta2", version = 248},
  {major = 0, minor = 70, revision = 0, patch = "-rc1", version = 251},
  {major = 0, minor = 70, revision = 0, patch = "-rc2", version = 252},
  {major = 0, minor = 70, revision = 0, patch = "", version = 253},
  {major = 0, minor = 70, revision = 1, patch = "", version = 254},
  {major = 0, minor = 70, revision = 2, patch = "", version = 255},
  {major = 0, minor = 70, revision = 3, patch = "", version = 256},
}

--- Retrieve the current savegame version as defined in the application.
function App:getCurrentVersion()
  return self.savegame_version
end

--- Requests data regarding a given savegame version
--- @param savegame_version (number?) What to lookup, uses application version if blank
--- @return { major: integer, minor: integer, release: integer, path: integer? }
-- If no releases match it returns the base release with the savegame version
-- inserted
function App:getReleaseData(savegame_version)
  savegame_version = savegame_version or self:getCurrentVersion()
  local release_data
  for i = #release_table, 1, -1 do
    local release = release_table[i]
    if release.version == savegame_version then
      release_data = release
      break
    elseif (release.version - savegame_version) < 0 then
      -- we're not on a release version
      local develop = util.shallowClone(release) -- prevent recursion
      develop.version = savegame_version
      develop.patch = release.patch .. "-dev" .. savegame_version
      release_data = develop
      break
    end
  end
  return release_data
end

--- Provides the release (or development) string for a given savegame version
--- @param savegame_version (number?) The version to look up
--- @return string # A string in the format `v<major>.<minor>.<revision>[patch]`. The `patch` is for development versions.
function App:getReleaseString(savegame_version)
  local release = self:getReleaseData(savegame_version)
  local release_string = "v" .. release.major .. "." .. release.minor .. "." ..
      release.revision
  release_string = release_string .. release.patch
  return release_string
end

--- Reports a difference between two versions based on requested methodology.
--- * Method `release` reports the difference between the matching releases in steps,
---   revisions are not counted.
---   For development builds it will use the base release it started from when using
---   the release method.
--- * Method(version) reports the difference between two savegame versions.
--- @param version_a (number | table) The first (usually newer) version to test
--- @param version_b (number | table) The second (usually older) version to test
--- @param method (string) What method to compare by
--- @return integer # The step difference between release a and release b for release method or The raw savegame version difference for version method
function App:compareVersions(version_a, version_b, method)
  assert(type(version_a) == "table" or type(version_a) == "number",
      "version_a requires savegame version or an entry from the version table to compare")
  assert(type(version_b) == "table" or type(version_b) == "number",
      "version_b requires savegame version or an entry from the version table to compare")
  assert(method == "release" or method == "version",
      "Not using a valid compare method")

  if method == "release" then
    local function countBackward(version_to_check)
      local step = 0
      for i = #release_table, 1, -1 do
        local release = release_table[i]
        if release.version == version_to_check then
          break
        elseif (release.version - version_to_check) < 0 then
          -- we're not on a release version
          if step == 0 then step = 1 break end -- working from current development
          break
        end
        if release.revision == 0 and release.patch == "" then
          step = step - 1
        end
      end
      return step
    end

    if type(version_a) == "number" then version_a = self:getReleaseData(version_a) end
    if type(version_b) == "number" then version_b = self:getReleaseData(version_b) end
    return countBackward(version_a.version) - countBackward(version_b.version)
  end

  if method == "version" then
    local a = version_a.version or version_a
    local b = version_b.version or version_b
    return a - b
  end
end

function App:setLastSaveName(filename)
  -- Eliminate full path and file extension
  local name = (filename
      :match("([^" .. pathsep .. "]+)$") or filename)
      :gsub("%.[^.]*$", "")
  self.last_save_name = name
end

function App:save(filename)
  return SaveGameFile(filename)
end

-- Omit the usual file extension so this file cannot be seen from the normal load and save screen and cannot be overwritten
function App:quickSave()
  local filename = "quicksave.qs"
  return SaveGameFile(self.savegame_dir .. filename)
end

function App:load(filepath)
  tracy.Message("Loading game from " .. filepath)
  if self.world then
    self:worldExited()
  end
  return LoadGameFile(filepath)
end

function App:quickLoad()
  local filename = "quicksave.qs"
  if lfs.attributes(self.savegame_dir .. filename) then
    self:load(self.savegame_dir .. filename)
  else
    self:quickSave()
    local UIInformation = _G["UIInformation"] ---@type UIInformation
    self.ui:addWindow(UIInformation(self.ui, { _S.errors.load_quick_save }))
  end
end

--- Function to check the loaded game is compatible with the program
--- @param save_version (integer)
--- @param gfx_set (string) What graphics set is used
--- @return boolean is_compatible
function App:checkCompatibility(save_version, gfx_set)
  local app_version = self.savegame_version
  local err

  -- First check the graphics set matches with the game files
  if (gfx_set == "demo" and not self.using_demo_files) then
    err = _S.errors.compatibility_error.demo_in_full
  elseif (gfx_set == "full" and self.using_demo_files) then
    err = _S.errors.compatibility_error.full_in_demo

    -- if that's all good, check the save and app version
  elseif app_version >= save_version or self.config.debug then
    return true
  else -- savegame newer than application
    err = _S.errors.compatibility_error.new_in_old
  end

  local UILoadGame = _G["UILoadGame"] ---@type UILoadGame
  UILoadGame:loadError(err)
  return false
end

--- Check that a file at a full path exists, or find it, or expand filename to full paths
--- @param test_file (string) A full path or a filename of a level or map file
--- @return (string?) # A full path that exists
--- @private
function App:_checkOrFind(test_file, campaign_dir)
  -- Check if test_file is a full path (file in a subfolder)
  local folder_name, filename = test_file:match(".+[\\/](.+)[\\/](.+)")
  local partial_folder, partial_file = test_file:match("(.+)[\\/](.+)")
  if folder_name and folder_name:len() > 0 then
    -- Full path to the file is known, check file is present
    local file_handler, _ = io.open(test_file)
    if file_handler then
      file_handler:close()
      return test_file
    end
    -- File not found, prepare to search with the found filename
    test_file = filename
    -- Add path separator of current computer
    folder_name = folder_name .. pathsep
  elseif partial_folder and partial_file then
    -- A partial path is known
    folder_name, test_file = partial_folder, partial_file
  else
    folder_name = ""
  end
  -- Filename, and possibly folder name, are known, search for file
  local level = self.map and self.map.level_number:match("(.+[\\/])") or ""
  local campaign_folder = (self.world and self.world.campaign_info and self.world.campaign_info.folder) or ""
  local search_paths = {
    -- The folder of the campaign or level file, if known
    campaign_dir or campaign_folder,
    level,
    self.user_campaign_dir .. folder_name,
    self.user_campaign_dir,
    self.user_level_dir,
    self.campaign_dir .. folder_name,
    self.campaign_dir,
    self.level_dir,
  }
  return self:findFileInDirs(search_paths, test_file)
end

--- Restarts the current level (offers confirmation window first)
--- @param message? (string) Optional message to the player
function App:restart(message)
  assert(self.map, "Trying to restart while no map is loaded.")
  local UIConfirmDialog = _G["UIConfirmDialog"] ---@type UIConfirmDialog
  self.ui:addWindow(UIConfirmDialog(self.ui, true, message or _S.confirmation.restart_level,
    --[[persistable:app_confirm_restart]] function()
    self:worldExited()
    local campaign_info = self.world.campaign_info
    local level = self.map.level_filename or self.map.level_number
    local difficulty = self.map.difficulty
    local name, file, intro = self.map.level_name, self.map.map_file, self.map.level_intro
    if tonumber(level) then -- TH campaign
      self:loadLevel(level, difficulty, name, file, intro, nil, _S.errors.load_level_prefix, campaign_info)
      return
    end
    level = self:_checkOrFind(level)
    if not file:match("^LEVEL%.L%d") then -- Map file might be a TH map filename
      file = self:_checkOrFind(file)
    end
    if level and file then
      self:loadLevel(level, difficulty, name, file, intro, nil, _S.errors.load_level_prefix, campaign_info)
    else
      local UIInformation = _G["UIInformation"] ---@type UIInformation
      self.ui:addWindow(UIInformation(self.ui, { _S.errors.cannot_restart_missing_files
          :format(self.map.level_number, self.map.map_file) }))
    end
  end))
end

--- Begin the map editor
function App:mapEdit()
  self:loadLevel("", nil, nil, nil, nil, true, _S.errors.load_map_prefix, nil)
end

--- Exits the game completely (no confirmation window)
function App:exit()
  -- Save config before exiting
  self:saveConfig()
  self:saveHotkeys()
  SDL.quit()
end

--- Exits the game completely without saving the config i.e. Alt+F4 for Quit Application
function App:abandon()
  SDL.quit()
end

function App:reset()
  debug.getregistry()._RESTART = true
  SDL.quit()
end

--- This function is automatically called after loading a game and serves for compatibility.
function App:afterLoad()
  self.ui:addOrRemoveDebugModeKeyHandlers()
  local old = self.world.savegame_version or 0
  local new = self.savegame_version

  if old == 0 then
    -- Game log was not present before introduction of savegame versions, so create it now.
    self.world.game_log = {}
    self.world:gameLog("Created Gamelog on load of old (pre-versioning) savegame.")
  end
  if not self.world.original_savegame_version then
    self.world.original_savegame_version = old
  end
  local first = self.world.original_savegame_version

  -- Generate the human-readable version number (old [loaded save], new [program], first [original])
  local first_version = first .. " (" .. self:getReleaseString(first) .. ")"
  local old_version = old .. " (" .. self:getReleaseString(old) .. ")"
  local new_version = new .. " (" .. self:getReleaseString(new) .. ")"

  if new == old then
    local msg_same = "Savegame version is %s, originally it was %s."
    self.world:gameLog(msg_same:format(new_version, first_version))
    self.world:playLoadedEntitySounds()
  elseif new > old then
    local msg_older = "Savegame changed from %s to %s. The save was created using %s."
    self.world:gameLog(msg_older:format(old_version, new_version, first_version))
  else -- Save is newer than the game and can only proceed in debug mode
    local get_old_release_version = self.world.release_version or "Trunk" -- For compatibility
    old_version = old .. " (" .. get_old_release_version .. ")"
    local msg_newer = "Warning: loaded savegame version %s in older version %s."
    self.world:gameLog(msg_newer:format(old_version, new_version))
    local UIInformation = _G["UIInformation"] ---@type UIInformation
    self.ui:addWindow(UIInformation(self.ui, { _S.warnings.newersave }))
  end
  self.world.release_version = self:getReleaseString(new)
  self.world.savegame_version = new

  local Object = _G["Object"] ---@type Object
  if old < 87 then
    local new_object = cth_require("objects.gates_to_hell")
    Object.processTypeDefinition(new_object)
    self.objects[new_object.id] = new_object
    self.world:newObjectType(new_object)
  end

  if old < 114 then
    local rathole_type = cth_require("objects.rathole")
    Object.processTypeDefinition(rathole_type)
    self.objects[rathole_type.id] = rathole_type
    self.world:newObjectType(rathole_type)
  end

  --[[Information only:
  if old < 166 then
    Graphics set type was introduced at this version.
    Nothing to do here as it is handled by persistence.
    However, it introduces compatibility limitations between the demo and full game
    and should be noted.
  end

  if old < 272 then
    From this version, saves made with Lua 5.3 or later keep integers and
    floats apart. Nothing to do here as it is handled by persistence.
    Numbers in older saves may still be floats where an integer is expected.
    Saves from this version cannot be loaded by older versions.
  end
  ]] --

  self.map:afterLoad(old, new)
  self.ui:afterLoad(old, new)
  self.world:afterLoad(old, new)
end

--- Runs a comparison between the current (installed) version and the reported
--- update table hosted by Github. If the update table is newer, it will generate
--- an update window.
--- As pre-releases are not announced on the update table, the checker also assumes
--- that any current version with a patch in its name (Beta, RC, etc) will be older
--- than the update table's version if their major, minor, and revision components match.
function App:checkForUpdates()
  -- Only check for updates once per application launch
  if not self.check_for_updates or not self.config.check_for_updates then return end
  self.check_for_updates = false

  -- Default language to use for the changelog if no localised version is available
  local default_language = "en"
  local current_version = self:getReleaseString()

  -- Only check for updates against released versions
  if string.find(current_version, "dev") then
    print("Will not check for updates since this is a development version.")
    return
  end

  print("Checking for CorsixTH updates...")
  local update_body, err = TH.FetchLatestVersionInfo()

  if not update_body then
    print("Couldn't check for updates: " .. err)
    return
  end

  local update_table = util.loadstringEnvCall(update_body, "@updatechecker") {}
  update_table.revision = update_table.revision or 0
  local changelog = update_table["changelog_" .. default_language]
  local new_version = update_table.major .. '.' .. update_table.minor .. '.' .. update_table.revision

  -- Semantic version comparison of the current and update version numbers
  -- A return value of true means the current version is newer
  local function compare_versions()
    local current_major, current_minor, current_revision, current_patch =
        string.match(current_version, "(%d+)%.(%d+)%.?(%d*) ?(.*)")
    current_major, current_minor = tonumber(current_major), tonumber(current_minor)
    if current_major > update_table.major then return true
    elseif current_major < update_table.major then return false
    end
    if current_minor > update_table.minor then return true
    elseif current_minor < update_table.minor then return false
    end

    current_revision = tonumber(current_revision) or 0
    current_patch = string.len(current_patch) > 0 and current_patch
    if current_patch then return current_revision > update_table.revision end
    return current_revision >= update_table.revision
  end
  if compare_versions() then
    print("You are running the latest version of CorsixTH.")
    return
  end

  -- Check to make sure download URL is trusted
  local download_url = update_table.download_url
  local trusted_url = false
  local trusted_prefixes = { 'https://corsixth.com/', 'https://github.com/', 'https://corsixth.github.io/' }

  for _, v in ipairs(trusted_prefixes) do
    if download_url:sub(1, #v) == v then
      trusted_url = true
      break
    end
  end
  if not trusted_url then
    print("Update download url is not on the trusted domains list (" .. download_url .. ")")
    return
  end

  -- Check to see if there's a changelog in the user's language
  local current_langs = self.strings:getLanguageNames(self.config.language)
  for _, v in ipairs(current_langs) do
    if (update_table["changelog_" .. v]) then
      changelog = update_table["changelog_" .. v]
      break
    end
  end

  print("New version found: " .. new_version)
  -- Display the update window
  local UIUpdate = _G["UIUpdate"] ---@type UIUpdate
  self.ui:addWindow(UIUpdate(self.ui, current_version, new_version, changelog, download_url))
end

-- Free up / stop any resources relying on the current video object
function App:prepareVideoUpdate()
  self.video:endFrame()
  self.moviePlayer:deallocatePictureBuffer()
end

-- Update / start any resources relying on a video object
function App:finishVideoUpdate()
  self.gfx:updateTarget(self.video)
  self.moviePlayer:updateRenderer()
  self.moviePlayer:allocatePictureBuffer()
  self.video:startFrame()
end

function App:isUpdateCheckDisabledByConfig()
  return TH.GetCompileOptions().update_check and not self.config.check_for_updates
end

function App:isUpdateCheckAvailable()
  return TH.GetCompileOptions().update_check
end

function App:getVideoOptions(overrides)
  overrides = overrides or {}
  return {
      width = overrides.width or self.config.width,
      height = overrides.height or self.config.height,
      min_width = overrides.min_width or App.MIN_WINDOW_WIDTH,
      min_height = overrides.min_height or App.MIN_WINDOW_HEIGHT,
      modes = overrides.modes or self.modes,
      resolution_width = overrides.resolution_width or self.config.override_resolution_width,
      resolution_height = overrides.resolution_height or self.config.override_resolution_height,
      resolution_scale_mode = overrides.resolution_scale_mode or self.config.override_resolution_scale_mode,
    }
end

--- Generate information about user's system and the program
--- @return string # System and program info as a string
function App:gamelogHeader()
  local compile_opts = TH.GetCompileOptions()
  local comp_details = {}
  for key, value in pairs(compile_opts) do
    table.insert(comp_details, key .. ": " .. tostring(value))
  end
  table.sort(comp_details)
  local compiled = string.format("Compiled with %s\nSDL renderer: %s\n",
      table.concat(comp_details, ", "), self.video:getRendererDetails())
  local running = string.format("%s run with api version: %s, game version: %s, savegame version: %s\n",
      compile_opts.jit or _VERSION, tostring(cth_require("api_version")),
      self:getReleaseString(), tostring(SAVEGAME_VERSION))
  return (compiled .. running)
end

-- Do not remove, for savegame compatibility < r1891
local app_confirm_quit_stub = --[[persistable:app_confirm_quit]] function()
end

return App
