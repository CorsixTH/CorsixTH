--[[ Copyright (c) 2010 Manuel "Roujin" Wolf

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

local UIInformation = cth_require("dialogs.information")
local UIFileBrowser = cth_require("dialogs.resizables.file_browser")
local UIResizable = cth_require("dialogs.resizable")
local FilteredFileTreeNode = UIFileBrowser.FilteredFileTreeNode

--! Load Game Window
class "UILoadGame" (UIFileBrowser)

---@class UILoadGame: UIFileBrowser
---@overload fun(ui: UI, mode: FileBrowserMode): UILoadGame
local UILoadGame = _G["UILoadGame"] ---@type UILoadGame

---@param ui UI
---@param mode FileBrowserMode
function UILoadGame:UILoadGame(ui, mode)
  local treenode = FilteredFileTreeNode(ui.app.savegame_dir, ".sav")
  treenode.label = "Saves"
  self:UIFileBrowser(ui, mode, _S.load_game_window.caption:format(".sav"), 295,
      treenode, true, _S.load_game_window.load_button)
  -- The most probable preference of sorting is by date - what you played last
  -- is the thing you want to play soon again.
  self.control:sortByDate()
end

function UILoadGame:choiceMade(name)
  local app = self.ui.app
  -- Make sure there is no blue filter active.
  app.video:setBlueFilterActive(false)

  local status, err = pcall(app.load, app, name)
  if not status then
    err = _S.errors.load_prefix .. err
    self:loadError(err)
  end
end

--! Output the error when trying to load a game
--!param err The error given
function UILoadGame:loadError(err)
  print(err)
  TheApp:loadMainMenu()
  TheApp.ui:addWindow(UIInformation(TheApp.ui, {err}))
end

function UILoadGame:close()
  UIResizable.close(self)
  if self.mode == "menu" then
    local UIMainMenu = cth_require("dialogs.resizables.main_menu")
    self.ui:addWindow(UIMainMenu(self.ui))
  end
end

function UILoadGame:afterLoad()
  self:close()
end

return UILoadGame
