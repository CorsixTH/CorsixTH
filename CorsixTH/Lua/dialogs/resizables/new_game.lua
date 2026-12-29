--[[ Copyright (c) 2010 Edvin "Lego3" Linge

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
local UIDropdown = cth_require("dialogs.resizables.dropdown")
local UIResizable = cth_require("dialogs.resizable")

--! Class for the difficulty choice window.
class "UINewGame" (UIResizable)

---@class UINewGame: UIResizable
---@overload fun(ui: UI): UINewGame
local UINewGame = _G["UINewGame"] ---@type UINewGame

---@alias UINewGameColours
---| "bg"
---| "button"
---| "settng"
---| "setting_active"
---| "scrollbar"
---| "title"
---| "caption"
---| "textbox"

---@type table<UINewGameColours, THRgba>
local col = {
  bg             = Colours.PanelDefault,
  button         = Colours.PanelDefault,
  setting        = Colours.Setting,
  setting_active = Colours.SettingActive,
  scrollbar      = Colours.Scrollbar,
  title          = Colours.Title,
  caption        = Colours.Caption,
  textbox        = Colours.Textbox,
}

---@param ui UI
function UINewGame:UINewGame(ui)
  self:UIResizable(ui, 320, 220, col.bg)

  local app = ui.app
  self.esc_closes = true
  self.resizable = false
  self.modal_class = "main menu"
  self.on_top = true
  self:setDefaultPosition(0.5, 0.25)
  self.border_sprites = app.gfx:loadSpriteTable("Bitmap", "aux_ui", true)
  self.start_tutorial = false
  self.difficulty = 1

  local avail_diff = {
    {text = _S.new_game_window.medium, tooltip = { _S.tooltip.new_game_window.medium,
     nil, 130 }, param = "full"}
  }

  if TheApp.using_demo_files then
    -- We're using the demo version of TH. There is only full (medium) difficulty.
    -- They probably want the tutorial
    self.start_tutorial = true
  else
    if TheApp.fs:fileExists("Levels", "Easy01.SAM") then
      table.insert(avail_diff, 1, {text = _S.new_game_window.easy, tooltip = { _S.tooltip.new_game_window.easy,
       nil, 100 }, param = "easy"})
      self.difficulty = 2
    end
    if TheApp.fs:fileExists("Levels", "Hard01.SAM") then
      avail_diff[#avail_diff + 1] = {text = _S.new_game_window.hard, tooltip = { _S.tooltip.new_game_window.hard,
       nil, 175 }, param = "hard"}
    end
  end
  self.available_difficulties = avail_diff

  self.default_button_sound = "selectx.wav"
  -- Window parts definition
  -- Title
  self:addBevelPanel(80, 10, 160, 20, col.title):setLabel(_S.new_game_window.caption).lowered = true

  local pname = app.config.player_name
  self.player_name = (pname and pname:len() > 0) and pname or os.getenv("USER") or os.getenv("USERNAME") or "PLAYER"
  self:addBevelPanel(20, 45, 140, 30, col.caption, col.bg, col.bg)
    :setLabel(_S.new_game_window.player_name).lowered = true
  self.name_textbox = self:addBevelPanel(165, 45, 140, 30, col.textbox, col.bg, col.bg)
    :setTooltip(_S.tooltip.new_game_window.player_name):setAutoClip(true)
    :makeTextbox(
    --[[persistable:new_game_confirm_name]]function()
      local name = self.name_textbox.text
      if not name:find("%S") then
        self.name_textbox:setText(self.player_name)
      else
        self.player_name = name
        self:saveToConfig()
      end
    end,
    --[[persistable:new_game_abort_name]]function() self.name_textbox:setText(self.player_name) end)
    :allowedInput({"alpha", "numbers", "misc"}):characterLimit(15):setText(self.player_name)

  if TheApp.using_demo_files then
    -- Time limited demo with a lose condition reached after one year
    self:addBevelPanel(20, 80, 140, 30, col.caption, col.bg, col.bg)
      :setTooltip(_S.tooltip.new_game_window.demo_time_limit)
      :setLabel(_S.new_game_window.demo_time_limit)
    self:addBevelPanel(165, 80, 140, 30, col.setting)
      :setLabel(_S.new_game_window.option_off)
      :makeToggleButton(0, 0, 135, 40, nil, self.buttonTimeLimit)
      :setTooltip(_S.tooltip.new_game_window.demo_time_limit)
  else
    -- Difficulty
    self:addBevelPanel(20, 80, 140, 30, col.caption, col.bg, col.bg)
      :setLabel(_S.new_game_window.difficulty).lowered = true
    self:addBevelPanel(165, 80, 140, 30, col.setting, nil, nil, nil, col.setting_active)
      :setLabel(self.available_difficulties[self.difficulty].text)
      :makeToggleButton(0, 0, 135, 30, nil, self.dropdownDifficulty)
      :setTooltip(_S.tooltip.new_game_window.difficulty)
  end

  -- Tutorial
  self:addBevelPanel(20, 115, 140, 30, col.caption, col.bg, col.bg)
    :setLabel(_S.new_game_window.tutorial).lowered = not self.start_tutorial
  self:addBevelPanel(165, 115, 140, 30, col.setting):setLabel(_S.new_game_window.option_off)
    :makeToggleButton(0, 0, 135, 30, nil, self.buttonTutorial)
    :setLabel(_S.new_game_window[self.start_tutorial and "option_on" or "option_off"])
    :setToggleState(self.start_tutorial)

  -- Start and Cancel
  self:addBevelPanel(165, 165, 140, 40, col.button):setIcon("confirm"):setLabel(_S.new_game_window.start)
    :makeButton(0, 0, 135, 40, nil, self.buttonStart):setTooltip(_S.tooltip.new_game_window.start)
  self:addBevelPanel(20, 165, 140, 40, col.button):setIcon("cancel"):setLabel(_S.new_game_window.cancel)
    :makeButton(0, 0, 135, 40, nil, self.buttonCancel):setTooltip(_S.tooltip.new_game_window.cancel)
end

function UINewGame:saveToConfig()
  self.ui.app.config.player_name = self.player_name
  self.ui.app:saveConfig()
end

function UINewGame:buttonTutorial(checked, button)
  self.start_tutorial = checked
  button.panel_for_sprite:setLabel(checked and _S.new_game_window.option_on or _S.new_game_window.option_off)
end

function UINewGame:buttonTimeLimit(checked, button)
  self.time_limit = checked
  button.panel_for_sprite:setLabel(checked and _S.new_game_window.option_on or _S.new_game_window.option_off)
end

function UINewGame:dropdownDifficulty(activate, button)
  if activate and #self.available_difficulties > 1 then
    self.difficulty_dropdown = UIDropdown(self.ui, self, button,
        self.available_difficulties, self.selectDifficulty,
        col.setting_active, col.scrollbar)
    self:addWindow(self.difficulty_dropdown)
  else
    if self.difficulty_dropdown then
      self.difficulty_dropdown:close()
      self.difficulty_dropdown = nil
    end
  end
end

function UINewGame:selectDifficulty(number)
  self.difficulty_dropdown = nil
  if number == nil then
    return
  end
  self.difficulty = number
end

function UINewGame:buttonStart()
  self.name_textbox:confirm()
  print("starting game with difficulty " .. self.available_difficulties[self.difficulty].param)
  self:startGame(self.available_difficulties[self.difficulty].param)
end

function UINewGame:startGame(difficulty)
  if self.ui.app:loadLevel(1, difficulty, nil, nil, nil, nil,
      _S.errors.load_level_prefix, nil, self.time_limit)  and self.ui.app.world then
    self.ui.app.moviePlayer:playAdvanceMovie(1)

    -- Initiate campaign progression. The UI above may now have changed.
    if not TheApp.using_demo_files then
      TheApp.world.campaign_info = "TH.campaign"
    end
    if self.start_tutorial then
      TheApp.ui.start_tutorial = true
      TheApp.ui:startTutorial()
    end
  end
end

function UINewGame:buttonCancel()
  self.name_textbox:confirm()
  self:close()
end

function UINewGame:close()
  UIResizable.close(self)
  local UIMainMenu = cth_require("dialogs.resizables.main_menu")
  self.ui:addWindow(UIMainMenu(self.ui))
end

return UINewGame
