--[[ Copyright (c) 2013 Mark (Mark L) Lawlor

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
local UIResizable = cth_require("dialogs.resizable")

--! Customise window used in the main menu and ingame.
class "UICustomise" (UIResizable)

---@alias CustomizeMode "menu" At least "menu".

---@class UICustomise: UIResizable
---@overload fun(ui: UI, mode: CustomizeMode): UICustomise
local UICustomise = _G["UICustomise"] ---@type UICustomise

---@type {["bg"] : THRgba}
local col = {
  bg = Colours.PanelDefault,
}

---@param ui UI
---@param mode CustomizeMode
function UICustomise:UICustomise(ui, mode)
  self:UIResizable(ui, 360, 375, col.bg)

  self.mode = mode
  self.modal_class = mode == "menu" and "main menu" or "options" or "customise"
  self.strings_ref = "customise_window"

  -- Window parts definition
  self.label_width = 165

  self.entry_list = {
    -- Movies, global switch
    { name = "movies" },
    -- Intro movie
    { name = "play_intro" },
    -- Allow user actions when paused
    { name = "allow_user_actions_while_paused" },
    -- Alien DNA from emergencies only/must stand/can knock on doors
    { name = "alien_dna_only_by_emergency", func = self.buttonAliens,
        custom_labels = true, err = true },
    -- Allow female patients with Fractured Bones
    { name = "disable_fractured_bones_females", custom_labels = true, err = true },
    -- Allow average contents when building rooms
    { name = "enable_avg_contents" },
    -- Allow removal of destroyed rooms
    { name = "remove_destroyed_rooms" },
    -- Allow machine menu button in a toolbar
    { name = "machine_menu_button" },
    -- Draw money paid by insurance in blue rather than green
    { name = "enable_insurance_blue_banknote" },
    -- Allow extra awards and trophies
    { name = "enable_extra_awards" },
    -- Show a staff member's attention to detail
    { name = "enable_attention_display" },
  }

  self:buildDialog()
end

function UICustomise:buttonAliens(app)
  app.config.alien_dna_only_by_emergency = not app.config.alien_dna_only_by_emergency
  app.config.alien_dna_must_stand = not app.config.alien_dna_must_stand
  app.config.alien_dna_can_knock_on_doors = not app.config.alien_dna_can_knock_on_doors
end

-- So that we can see the option has been changed reload the menu
function UICustomise:reload()
  local window = UICustomise(self.ui, "menu")
  self.ui:addWindow(window)
end

function UICustomise:close()
  UIResizable.close(self)
  local UIOptions = cth_require("dialogs.resizables.options")
  local window = UIOptions(self.ui, "menu")
  self.ui:addWindow(window)
end

return UICustomise
