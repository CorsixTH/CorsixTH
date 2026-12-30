--[[ Copyright (c) 2026 David "yangfl" Yang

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

local UIResizable = cth_require("dialogs.resizable")

--! Common base class of the directory and file browser dialogs
class "UIPathBrowser" (UIResizable)

---@class UIPathBrowser: UIResizable
---@field control TreeControl? The tree control showing the file system.
---@overload fun(mode: FolderMode, modal_class: string, on_top: boolean, esc_closes: boolean): UIPathBrowser
local UIPathBrowser = _G["UIPathBrowser"] ---@type UIPathBrowser

--- Creates a new path browser window.
---@param mode (FileBrowserMode) Either "menu" or "game" depending on which mode the game is in right now.
---@param modal_class (string) The modal class to use when the browser was not opened from the main menu.
---@param on_top (boolean) Whether the window is kept on top.
---@param esc_closes (boolean) Whether Esc closes the window.
function UIPathBrowser:UIPathBrowser(mode, modal_class, on_top, esc_closes)
  ---@type THRgba
  self.col_bg = {
    red = 154,
    green = 146,
    blue = 198,
  }
  ---@type THRgba
  self.col_scrollbar = {
    red = 164,
    green = 156,
    blue = 208,
  }

  self.mode = mode
  self.modal_class = mode == "menu" and "main menu" or modal_class
  self.on_top = on_top
  self.esc_closes = esc_closes
end

function UIPathBrowser:selectPrevNode()
  return self.control:selectPrevNode()
end

function UIPathBrowser:selectNextNode()
  return self.control:selectNextNode()
end

function UIPathBrowser:collapseSelectedNode()
  return self.control:collapseSelectedNode()
end

function UIPathBrowser:expandSelectedNode()
  return self.control:expandSelectedNode()
end

function UIPathBrowser:selectPrevPageNode()
  return self.control:selectPrevPageNode()
end

function UIPathBrowser:selectNextPageNode()
  return self.control:selectNextPageNode()
end

function UIPathBrowser:selectFirstNode()
  return self.control:selectFirstNode()
end

function UIPathBrowser:selectLastNode()
  return self.control:selectLastNode()
end

function UIPathBrowser:confirmSelection()
  return self.control:confirmSelection()
end

--- Register key handlers. Derived classes must assign a TreeControl (or a
--- subclass of it) to self.control before calling self:registerKeyHandlers().
function UIPathBrowser:registerKeyHandlers()
  -- Bind to literal arrow keys to avoid confusion with jumping to the letters
  -- like native file managers
  self:addKeyHandler({"up"}, self.selectPrevNode)
  self:addKeyHandler({"down"}, self.selectNextNode)
  self:addKeyHandler({"left"}, self.collapseSelectedNode)
  self:addKeyHandler({"right"}, self.expandSelectedNode)
  self:addKeyHandler({"pageup"}, self.selectPrevPageNode)
  self:addKeyHandler({"pagedown"}, self.selectNextPageNode)
  self:addKeyHandler({"home"}, self.selectFirstNode)
  self:addKeyHandler({"end"}, self.selectLastNode)
  self:addKeyHandler({"enter"}, self.confirmSelection)
end

return UIPathBrowser
