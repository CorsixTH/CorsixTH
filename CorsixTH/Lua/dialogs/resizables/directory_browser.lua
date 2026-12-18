--[[ Copyright (c) 2010 Peter "Corsix" Cawley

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

local lfs = require("lfs")
local TH = require("TH")
local FileSystem = cth_require("filesystem")
local TreeControl = cth_require("dialogs.tree_ctrl")
local UIResizable = cth_require("dialogs.resizable")
local DummyRootNode = TreeControl.DummyRootNode
local FileTreeNode = TreeControl.FileTreeNode
local iso_fs = TH.iso_fs
local lfsext = TH.lfsExt()

--! A tree node representing a directory in the physical file-system.
class "DirTreeNode" (FileTreeNode)

---@class DirTreeNode: FileTreeNode
---@overload fun(path: string): DirTreeNode
local DirTreeNode = _G["DirTreeNode"] ---@type DirTreeNode

---@param path string
function DirTreeNode:DirTreeNode(path)
  self:FileTreeNode(path)
end

function DirTreeNode:isValidFile(name)
  -- Check parent criteria and that it's a directory.
  if FileTreeNode.isValidFile(self, name) and
      lfs.attributes(self:childPath(name), "mode") == "directory" then
    -- Make sure that we are allowed to read the directory.
    local status, _, dir_obj = pcall(lfs.dir, self:childPath(name))
    if status then
      dir_obj:close()
    end
    return status
  end
end

function DirTreeNode:getSelectColour(canvas)
  if self.is_valid_directory then
    return self.highlight_colour
  else
    return canvas:mapRGB(174, 166, 218)
  end
end




--! This tree only shows directories and highlights valid TH directories.
class "InstallDirTreeNode" (DirTreeNode)

---@class InstallDirTreeNode: DirTreeNode
---@overload fun(path: string): InstallDirTreeNode
local InstallDirTreeNode = _G["InstallDirTreeNode"] ---@type InstallDirTreeNode

---@param path string
function InstallDirTreeNode:InstallDirTreeNode(path)
  self:FileTreeNode(path)
end

function InstallDirTreeNode:createNewNode(path)
  return InstallDirTreeNode(path)
end

--! Test whether this file node is a directory or iso file.
--
--!return (bool) true if directory or iso, false otherwise
function InstallDirTreeNode:isValidFile(name)
  -- Check parent criteria and that it's a directory.
  if FileTreeNode.isValidFile(self, name) then
    return DirTreeNode.isValidFile(self, name) or FileSystem:isIso(name)
  end
  return false
end


function InstallDirTreeNode:select()
  -- Do nothing as an override. getHighlightColour solves this instead.
end

--! Check whether this node is a valid install selection.
--
-- Sets self.is_valid_directory to true if the selection is valid.
--
--!return (colour) A highlight colour if the node is a valid selection, or nil
-- otherwise.
function InstallDirTreeNode:getHighlightColour(canvas)
  local highlight_colour = self.highlight_colour
  if highlight_colour == nil then
    highlight_colour = false

    if self:getLevel() == 0 and not self.has_looked_for_children then
      -- Assume root-level things are not TH directories, unless we've already
      -- got a list of their children.
      highlight_colour = nil
    elseif self:getChildCount() >= 3 and TheApp:isThemeHospitalPath(self.path) then
      highlight_colour = canvas:mapRGB(0, 255, 0)
      self.is_valid_directory = true
    elseif FileSystem:isIso(self.path) and iso_fs.isValidRoot(self.path) then
      highlight_colour = canvas:mapRGB(0, 255, 0)
      self.is_valid_directory = true
    end
    self.highlight_colour = highlight_colour
  end
  return highlight_colour or nil
end

--! Prompter for Theme Hospital install directory
class "UIDirectoryBrowser" (UIResizable)

---@alias DirectoryBrowserMode "menu" | "dir_browser"
---@alias DirectoryBrowserCallback fun(path: string)

---@class UIDirectoryBrowser: UIResizable
---@overload fun(ui: UI, mode: DirectoryBrowserMode, instruction: THStringProxy, treenode_class: TreeNode, callback: DirectoryBrowserCallback, path: string?): UIDirectoryBrowser
local UIDirectoryBrowser = _G["UIDirectoryBrowser"] ---@type UIDirectoryBrowser

--- Creates a new directory browser window
---@param ui UI The active UI to hook into.
---@param mode DirectoryBrowserMode Whether the dialog has been opened from the main_menu or somewhere else. Currently valid are "menu" or "dir_browser".
---@param instruction THStringProxy The textual instruction what the user should do in the dialog.
---@param treenode_class TreeNode What TreeNode subclass the nodes will be built from. E.g. "InstallDirTreeNode"
---@param callback DirectoryBrowserCallback The function that is called when the user has chosen a directory. Gets a path string as argument.
---@param path (string?) Try to locate this path.
function UIDirectoryBrowser:UIDirectoryBrowser(ui, mode, instruction, treenode_class, callback, path)
  self.col_bg = {
    red = 154,
    green = 146,
    blue = 198,
  }
  self.col_scrollbar = {
    red = 164,
    green = 156,
    blue = 208,
  }

  self:UIResizable(ui, 500, 423, self.col_bg, mode == nil and true or false)
  self.ui = ui
  self.mode = mode
  self.instruction = instruction
  self:setSize(500, 423)
  self:addColourPanel(0, 0, self.width, self.height, self.col_bg.red, self.col_bg.green, self.col_bg.blue)

  self.modal_class = mode == "menu" and "main menu" or "dir browser"
  self.resizable = false
  self.exit_button = self:addBevelPanel(260, 400, 100, 18, self.col_bg)

  if mode ~= nil then
    self.font = TheApp.gfx:loadFontAndSpriteTable("QData", "Font01V", nil, nil, { apply_ui_scale = true })
    self:setDefaultPosition(0.5, 0.25)
    self.on_top = true
    self.esc_closes = true
    self.exit_button:setLabel(_S.install.cancel, self.font):makeButton(0, 0, 100, 18, nil, self.close)
  else
    self.font = ui.app.gfx:loadBuiltinFont()
    self:setDefaultPosition(0.05, 0.5)
    self:addKeyHandler("global_cancel", self.exit)
    self:addKeyHandler("global_cancel_alt", self.exit)
    self.exit_button:setLabel(_S.install.exit, self.font):makeButton(0, 0, 100, 18, nil, self.exit)
  end

  -- Create the root item (or items, on Windows), and set it as the
  -- first_visible_node.
  local root
  local roots = lfsext.volumes()
  if #roots > 1 then
    for k, v in pairs(roots) do
      roots[k] = _G[treenode_class](v)
    end
    root = DummyRootNode(roots)
  else
    root = _G[treenode_class](roots[1])
  end

  local select_function = function(node)
    if node.is_valid_directory then
      callback(node.path)
      self:close()
    end
  end

  local control = TreeControl(root, 5, 55, 490, 340, self.col_bg, self.col_scrollbar, 0, false, path)
    :setSelectCallback(select_function)
  self.control = control

  local ok_function = function()
    if control.selected_node then
      select_function(control.selected_node)
    end
  end
  self.ok_button = self:addBevelPanel(130, 400, 100, 18, self.col_bg)
    :setLabel(_S.install.ok, self.font):makeButton(0, 0, 100, 18, nil, ok_function)

  self:addWindow(control)
  self:registerKeyHandlers()
end

--! Add the key handlers for navigating the tree with the arrow keys.
function UIDirectoryBrowser:registerKeyHandlers()
  self:addKeyHandler("ingame_scroll_up", self.selectPrevNode)
  self:addKeyHandler("ingame_scroll_down", self.selectNextNode)
  self:addKeyHandler("ingame_scroll_left", self.collapseSelectedNode)
  self:addKeyHandler("ingame_scroll_right", self.expandSelectedNode)
  self:addKeyHandler("ingame_scroll_page_up", self.selectPrevPageNode)
  self:addKeyHandler("ingame_scroll_page_down", self.selectNextPageNode)
  self:addKeyHandler("ingame_scroll_home", self.selectFirstNode)
  self:addKeyHandler("ingame_scroll_end", self.selectLastNode)
  self:addKeyHandler("global_confirm", self.confirmSelection)
end

function UIDirectoryBrowser:selectPrevNode()
  return self.control:selectPrevNode()
end

function UIDirectoryBrowser:selectNextNode()
  return self.control:selectNextNode()
end

function UIDirectoryBrowser:collapseSelectedNode()
  return self.control:collapseSelectedNode()
end

function UIDirectoryBrowser:expandSelectedNode()
  return self.control:expandSelectedNode()
end

function UIDirectoryBrowser:selectPrevPageNode()
  return self.control:selectPrevPageNode()
end

function UIDirectoryBrowser:selectNextPageNode()
  return self.control:selectNextPageNode()
end

function UIDirectoryBrowser:selectFirstNode()
  return self.control:selectFirstNode()
end

function UIDirectoryBrowser:selectLastNode()
  return self.control:selectLastNode()
end

function UIDirectoryBrowser:confirmSelection()
  return self.control:confirmSelection()
end

function UIDirectoryBrowser:exit()
  self.ui.app:exit()
end

function UIDirectoryBrowser:close()
  UIResizable.close(self)
  if self.mode == "menu" then
    local UIFolder = cth_require("dialogs.resizables.folder_settings")
    self.ui:addWindow(UIFolder(self.ui, "menu"))
  end
end

function UIDirectoryBrowser:draw(canvas, x, y)
  UIResizable.draw(self, canvas, x, y)
  local s = TheApp.gfx:getUIScale()
  x, y = self.x * s + x, self.y * s + y
  if not self.mode then
    self.font:drawWrapped(canvas, _S.install.title, x + 5 * s, y + 5 * s, self.width * s - 10 * s, "center")
    self.font:drawWrapped(canvas, self.instruction, x + 5 * s, y + 15 * s, self.width * s - 10 * s)
  else
    self.font:drawWrapped(canvas, self.instruction, x + 5 * s, y + 15 * s, self.width * s - 10 * s)
  end
end

return UIDirectoryBrowser
