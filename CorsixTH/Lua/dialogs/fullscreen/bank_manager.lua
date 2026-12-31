--[[ Copyright (c) 2009 Edvin "Lego3" Linge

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
local UIFullscreen = cth_require("dialogs.fullscreen")
local TH = require("TH")

--! Bank manager (for loans / insurance companies) and bank statement fullscreen windows.
class "UIBankManager" (UIFullscreen)

---@class UIBankManager: UIFullscreen
---@overload fun(ui: UI): UIBankManager
local UIBankManager = _G["UIBankManager"] ---@type UIBankManager

---@param ui UI
function UIBankManager:UIBankManager(ui)
  self:UIFullscreen(ui)
  local gfx = ui.app.gfx
  self.world = ui.app.world
  if not pcall(function()
    self.background = gfx:loadRaw("Bank01V", 640, 480, "QData", "QData", "Bank01V.pal", true)
    self.stat_background = gfx:loadRaw("Stat01V", 640, 480, "QData", "QData", "Stat01V.pal", true)
    local palette = gfx:getPalette("Bank01V.pal")
    self.panel_sprites = gfx:loadSpriteTable("QData", "Bank02V", true, palette)
    self.font = gfx:loadFontAndSpriteTable("QData", "Font36V", false, palette, { apply_ui_scale = true })

    -- The statistics font
    palette = gfx:getPalette("Stat01V.pal")
    self.stat_font = gfx:loadFontAndSpriteTable("QData", "Font37V", false, palette, { apply_ui_scale = true })
  end) then
    ui:addWindow(UIInformation(ui, {_S.errors.dialog_missing_graphics}))
    self:close()
    return
  end
  -- counters for the animations of the bank manager
  self.counter = 0
  self.browsclk = 0
  self.smilesclk = 0
  self.eyesclk = 0

   -- sprites for the animation
  self.smiles = self:addPanel(12, 303, 199)
  self.eyesblink = self:addPanel(7, 298, 173)
  self.browslift = self:addPanel(9, 296, 165)

  -- Button so that the user can click in the middle and get the statistics page and
  -- vice versa
  self.stat_button = self:addPanel(0, 230, 100)
    :makeButton(0, 0, 160, 300, 0, self.showStatistics)
  self.return_from_stat_button = self:addPanel(0, 0, 0)
    :makeButton(0, 0, 640, 440, 0, self.hideStatistics)
  self.return_from_stat_button.enabled = false

  -- Buttons
  -- The close button needs to be movable
  self.close_panel = self:addPanel(0, 607, 448)
  self.close_button = self.close_panel:makeButton(0, 0, 26, 26, 4, self.close):setTooltip(_S.tooltip.bank_manager.close)

  self:addPanel(0, 250, 390):makeButton(0, 0, 200, 50, 0, self.openTownMap):setTooltip(_S.tooltip.toolbar.town_map
      :format(util.hotkeyValueLabel("ingame_panel_townMap", ui.app.hotkeys)))
  self:addPanel(0, 192, 265):makeButton(0, 0, 21, 21, 6, self.increaseLoan):setTooltip(_S.tooltip.bank_manager.borrow_5000)
  self:addPanel(0, 50, 265):makeButton(0, 0, 21, 21, 5, self.decreaseLoan):setTooltip(_S.tooltip.bank_manager.repay_5000)

  self.graph_buttons = {
    self:addPanel(0, 547, 157):makeButton(0, 0, 42, 23, 3, self.showGraph1):setTooltip(_S.tooltip.bank_manager.show_graph:format(self.ui.hospital.insurance[1])),
    self:addPanel(0, 547, 217):makeButton(0, 0, 42, 23, 3, self.showGraph2):setTooltip(_S.tooltip.bank_manager.show_graph:format(self.ui.hospital.insurance[2])),
    self:addPanel(0, 547, 277):makeButton(0, 0, 42, 23, 3, self.showGraph3):setTooltip(_S.tooltip.bank_manager.show_graph:format(self.ui.hospital.insurance[3]))
  }

  self.graph = self:addPanel(1, 417, 150)

  self.graph.visible = false
  self.graph.enabled = false
  self.return_from_graph_button = self:addPanel(0, 547, 277)
  self.return_from_graph_button:makeButton(0, 0, 42, 23, 2, self.returnFromGraph):setTooltip(_S.tooltip.bank_manager.graph_return)
  self.return_from_graph_button.visible = false
  self.return_from_graph_button.enabled = false

  self:makeTooltip(_S.tooltip.bank_manager.hospital_value,   60, 105, 203, 157)
  self:makeTooltip(_S.tooltip.bank_manager.balance,          60, 170, 203, 222)
  self:makeTooltip(_S.tooltip.bank_manager.current_loan,     60, 235, 203, 287)
  self:makeTooltip(_S.tooltip.bank_manager.interest_payment, 60, 300, 203, 352)

  local --[[persistable:insurance_tooltip_template]] function insurance_tooltip(i)
    return --[[persistable:insurance_tooltip]] function(x, y)
      if not self.graph.visible then
        local name = self.ui.hospital.insurance[i]
        return name and _S.tooltip.bank_manager.insurance_owed:format(name) or nil
      end
      -- A graph is shown: the month under the mouse and its payment
      return self:graphTooltip(x, y)
    end
  end

  self:makeDynamicTooltip(insurance_tooltip(1), 430, 128, 589, 180)
  self:makeDynamicTooltip(insurance_tooltip(2), 430, 188, 589, 240)
  self:makeDynamicTooltip(insurance_tooltip(3), 430, 248, 589, 300)
  -- Covers the gaps between the three regions above, for the graph's months
  self:makeDynamicTooltip(insurance_tooltip(0), 430, 150, 589, 270)

  self:makeTooltip(_S.tooltip.bank_manager.inflation_rate, 430, 308, 589, 331)
  self:makeTooltip(_S.tooltip.bank_manager.interest_rate, 430, 337, 589, 360)
end

function UIBankManager:afterLoad(old, new)
  if old < 36 then
    -- adds the new variables for bank manager animation
    self.browsclk = 0
    self.smilesclk = 0
    self.eyesclk = 0
    self.counter = 0
    self.smiles = self:addPanel(12, 303, 199)
    self.eyesblink = self:addPanel(7, 298, 173)
    self.browslift = self:addPanel(9, 296, 165)
  end
  if old < 236 then
    local gfx = TheApp.gfx
    self.background = gfx:loadRaw("Bank01V", 640, 480, "QData", "QData", "Bank01V.pal", true)
    self.stat_background = gfx:loadRaw("Stat01V", 640, 480, "QData", "QData", "Stat01V.pal", true)
    local palette = gfx:getPalette("Bank01V.pal")
    self.panel_sprites = gfx:loadSpriteTable("QData", "Bank02V", true, palette)
    self.font = gfx:loadFontAndSpriteTable("QData", "Font36V", false, palette, { apply_ui_scale = true })

    palette = gfx:getPalette("Stat01V.pal")
    self.stat_font = gfx:loadFontAndSpriteTable("QData", "Font37V", false, palette, { apply_ui_scale = true })
  end
  UIFullscreen.afterLoad(self, old, new)
end

--! Sum the values in the provided array.
--!param t Array to sum.
--!return (int) The sum of all values from the t array.
local function sum(t)
  local total = 0
  for _, entry in ipairs(t) do
    total = total + entry
  end
  return total
end

--! Animation function.
function UIBankManager:onTick()
  self.counter = self.counter + 1
  -- animate the eyes to blink
  local function animateEyes()
    self.eyesclk = self.eyesclk + 1
    if self.eyesclk > 2 then
      self.eyesclk = 0
      self.eyesblink.sprite_index = self.eyesblink.sprite_index + 1
      if self.eyesblink.sprite_index > 8 then
        self.eyesblink.sprite_index = 7
      end
    end
  end
  -- animate the eyebrows to raise and lower
  local function animateBrows()
    self.browsclk = self.browsclk + 1
    if self.browsclk > 3 then
      self.browsclk = 0
      self.browslift.sprite_index = self.browslift.sprite_index + 1
      if self.browslift.sprite_index > 11 then
        self.browslift.sprite_index = 9
      end
    end
  end
  -- animate the smile to frown and back again
  local function animateSmile()
    self.smilesclk = self.smilesclk + 1
    if self.smilesclk > 3 then
      self.smilesclk = 0
      self.smiles.sprite_index = self.smiles.sprite_index + 1
      if self.smiles.sprite_index > 15 then
        self.smiles.sprite_index = 12
      end
    end
  end
  -- counters to determine when to start and stop the animations
  -- two blinks
  if self.counter  >= 24 and self.counter < 36 then
    animateEyes()
  -- one blink
  elseif self.counter  >= 49 and self.counter < 55 then
    animateEyes()
  -- one blink
  elseif self.counter  >= 70 and self.counter < 76 then
    animateEyes()
  -- up and down once
  elseif self.counter  >= 88 and self.counter < 100 then
    animateBrows()
  -- smile
  elseif self.counter  >= 132 and  self.counter < 140 then
    animateSmile()
  -- two blinks
  elseif self.counter  >= 164 and self.counter < 176 then
    animateEyes()
  -- one blink
  elseif self.counter  >= 189 and self.counter < 195 then
    animateEyes()
  -- one blink
  elseif self.counter  >= 219 and self.counter < 225 then
    animateEyes()
  -- brows  up and down once
  elseif self.counter  >= 248 and self.counter < 260 then
    animateBrows()
  --smiles
  elseif self.counter  >= 272 and self.counter < 280 then
    animateSmile()
  -- brows up and down twice
  elseif self.counter  >= 298 and self.counter < 322 then
    animateBrows()
  -- two blinks
  elseif self.counter  >= 340 and self.counter < 352 then
    animateEyes()
  end
  -- reset the animation counter
  if self.counter > 420 then
    self.counter = 0
  end
end

function UIBankManager:draw(canvas, x, y)
  local hospital = self.ui.hospital
  local s = TheApp.gfx:getUIScale()

  -- Either draw the statistics page or the normal bank page
  if self.showingStatistics then
    local font = self.stat_font
    canvas:scale(s, "bitmap")
    self.stat_background:draw(canvas, self.x * s + x, self.y * s + y)
    canvas:scale(1, "bitmap")
    UIFullscreen.draw(self, canvas, x, y)
    x, y = self.x * s + x, self.y * s + y

    -- Titles
    font:draw(canvas, _S.bank_manager.statistics_page.date, x + 44 * s, y + 37 * s, 65 * s, 0)
    font:draw(canvas, _S.bank_manager.statistics_page.details, x + 125 * s, y + 40 * s, 230 * s, 0)
    font:draw(canvas, _S.bank_manager.statistics_page.money_out, x + 373 * s, y + 42 * s, 70 * s, 0)
    font:draw(canvas, _S.bank_manager.statistics_page.money_in, x + 449 * s, y + 41 * s, 70 * s, 0)
    font:draw(canvas, _S.bank_manager.statistics_page.balance, x + 525 * s, y + 40 * s, 70 * s, 0)

    --[[
      Lua < 5.3 stored integer money amount in floating point values.
      Lua 5.3 introduced an integer representation, and started printing
      integer floating point numbers with a trailing .0 .

      As a result, CorsixTH games converted from earlier Lua versions print a
      trailing .0 in the bank manager window. The "math.floor" around all
      numbers printed below avoids that problem by converting to integer
      representation for Lua 5.3, and doing nothing in Lua < 5.3.
      Note: hospital.balance is a special case and needs string conversion to
      persist as an integer
    --]]

    -- Each transaction
    -- A for loop going backwards
    for no = 1, #hospital.transactions do
      local values = hospital.transactions[#hospital.transactions - no + 1]
      local current_y = no * 15 * s + y + 60 * s
      font:draw(canvas, _S.date_format.daymonth:format(values.day, values.month), x + 48 * s, current_y)
      font:draw(canvas, values.desc, x + 129 * s, current_y)
      if values.spend then
        font:draw(canvas, "$ " .. math.floor(values.spend), x + 377 * s, current_y)
      else
        font:draw(canvas, "$ " .. math.floor(values.receive), x + 453 * s, current_y)
      end
      font:draw(canvas, "$ " .. math.floor(values.balance), x + 529 * s, current_y)
    end

    -- Summary
    font:draw(canvas, _S.bank_manager.statistics_page.current_balance, x + 373 * s, y + 420 * s, 140 * s, 0)
    font:draw(canvas, string.format("$%.0f", hospital.balance), x + 526 * s, y + 421 * s, 70 * s, 0)
  else
    local font = self.font
    canvas:scale(s, "bitmap")
    self.background:draw(canvas, self.x * s + x, self.y * s + y)
    canvas:scale(1, "bitmap")
    UIFullscreen.draw(self, canvas, x, y)
    x, y = self.x * s + x, self.y * s + y

    -- The left side
    font:draw(canvas, _S.bank_manager.hospital_value, x + 60 * s, y + 109 * s, 143 * s, 0)
    font:draw(canvas, "$ " .. math.floor(hospital.value), x + 60 * s, y + 139 * s, 143 * s, 0)
    font:draw(canvas, _S.bank_manager.balance, x + 60 * s, y + 174 * s, 143 * s, 0)
    font:draw(canvas, "$ " .. math.floor(hospital.balance), x + 60 * s, y + 204 * s, 143 * s, 0)
    font:draw(canvas, _S.bank_manager.current_loan, x + 60 * s, y + 239 * s, 143 * s, 0)
    font:draw(canvas, "$ " .. math.floor(hospital.loan), x + 60 * s, y + 269 * s, 143 * s, 0)
    font:draw(canvas, _S.bank_manager.interest_payment, x + 60 * s, y + 305 * s, 143 * s, 0)
    local interest = math.floor(hospital.loan * hospital.interest_rate / 12)
    font:draw(canvas, "$ " .. interest, x + 60 * s, y + 334 * s, 143 * s, 0)

    -- The right side
    font:draw(canvas, _S.bank_manager.insurance_owed, x + 430 * s, y + 102 * s, 158 * s, 0)
    if self.graph.visible then
      font:draw(canvas, hospital.insurance[self.chosen_insurance], x + 430 * s, y + 132 * s, 158 * s, 0)
      self:drawGraph(canvas, x, y)
    else
      font:draw(canvas, hospital.insurance[1], x + 430 * s, y + 132 * s, 158 * s, 0)
      font:draw(canvas, "$ ".. math.floor(sum(hospital.insurance_balance[1])), x + 430 * s, y + 162 * s, 100 * s, 0)
      font:draw(canvas, hospital.insurance[2], x + 430 * s, y + 192 * s, 158 * s, 0)
      font:draw(canvas, "$ ".. math.floor(sum(hospital.insurance_balance[2])), x + 430 * s, y + 222 * s, 100 * s, 0)
      font:draw(canvas, hospital.insurance[3], x + 430 * s, y + 252 * s, 158 * s, 0)
      font:draw(canvas, "$ ".. math.floor(sum(hospital.insurance_balance[3])), x + 430 * s, y + 282 * s, 100 * s, 0)
    end
    font:draw(canvas, _S.bank_manager.inflation_rate, x + 430 * s, y + 312 * s, 100 * s, 0)
    font:draw(canvas, hospital.inflation_rate * 100 .. " %", x + 550 * s, y + 313 * s, 38 * s, 0)
    font:draw(canvas, _S.bank_manager.interest_rate, x + 430 * s, y + 342 * s, 100 * s, 0)
    font:draw(canvas, hospital.interest_rate * 100 .. " %", x + 550 * s, y + 342 * s, 38 * s, 0)
  end
end

function UIBankManager:onMouseMove(x, y, dx, dy)
  local ui = self.ui
  local s = TheApp.gfx:getUIScale()

  if x > 0 and x < 640 * s and y > 0 and y < 480 * s then
    if self.showingStatistics then
      ui:setCursor(ui.app.gfx:loadMainCursor("banksummary")) -- Set pie chart cursor
    else
      ui:setCursor(ui.app.gfx:loadMainCursor("bank")) -- Set dollar cursor
    end
  else
    ui:setCursor(ui.default_cursor) -- Return to default cursor
  end
end

function UIBankManager:close()
  local ui = self.ui
  ui:setCursor(ui.default_cursor) -- Return to default cursor
  UIFullscreen.close(self)
  local UIBottomPanel = cth_require("dialogs.bottom_panel")
  self.ui:getWindow(UIBottomPanel):updateButtonStates()
end

function UIBankManager:showStatistics(keep_cursor)
  if self.closed then
    return
  end
  self.ui:playSound("selectx.wav")
  -- close any open graphs
  if self.graph.visible then
    self:returnFromGraph()
  end
  self.showingStatistics = true
  self.return_from_stat_button.enabled = true
  self.stat_button.enabled = false
  -- hides the animated parts of the bank manager when viewing the statement
  self.smiles.visible = false
  self.eyesblink.visible = false
  self.browslift.visible = false
  -- The close button has been slightly moved.
  local panel = self.close_panel
  panel.x = panel.x - 6
  panel.y = panel.y - 6
  local btn = self.close_button
  btn.x = btn.x - 6
  btn.y = btn.y - 6
  -- Change tooltip to say that the statement screen is closed.
  btn:setTooltip(_S.tooltip.statement.close)
  -- Set pie chart cursor, unless coming here from right click on the dollar sign.
  if not keep_cursor then
    self.ui:setCursor(self.ui.app.gfx:loadMainCursor("banksummary"))
  end
end

function UIBankManager:hideStatistics()
  self.ui:playSound("selectx.wav")
  self.showingStatistics = false
  self.return_from_stat_button.enabled = false
  self.stat_button.enabled = true
  -- shows the animated parts of the bank manager when viewing the main screen
  self.smiles.visible = true
  self.eyesblink.visible = true
  self.browslift.visible = true
  -- resets the animation counter if the screen is switched to the statement and back
  self.counter = -1
  -- return the close button again
  local panel = self.close_panel
  panel.x = panel.x + 6
  panel.y = panel.y + 6
  local btn = self.close_button
  btn.x = btn.x + 6
  btn.y = btn.y + 6
  -- Change the tooltip back
  btn:setTooltip(_S.tooltip.bank_manager.close)
  -- Set dollar cursor
  self.ui:setCursor(self.ui.app.gfx:loadMainCursor("bank"))
end

function UIBankManager:showGraph()
  self.ui:playSound("selectx.wav")
  self.graph:setTooltip(_S.tooltip.bank_manager.graph:format(self.ui.hospital.insurance[self.chosen_insurance]))
  self.graph.visible = true
  self.return_from_graph_button.visible = true
  self.return_from_graph_button.enabled = true

  for i = 1, 3 do
    self.graph_buttons[i].visible = false
    self.graph_buttons[i].enabled = false
    -- Hide their tooltips too, which would show over the graph and the back button
    self.graph_buttons[i]:setVisible(false)
  end
end

function UIBankManager:showGraph1()
  self.chosen_insurance = 1
  self:showGraph()
end

function UIBankManager:showGraph2()
  self.chosen_insurance = 2
  self:showGraph()
end

function UIBankManager:showGraph3()
  self.chosen_insurance = 3
  self:showGraph()
end

-- The graph of an insurance company, drawn over panel 1 of Bank02V at 417, 150.
-- Its axes meet at GRAPH_X, GRAPH_Y, with a month every GRAPH_STEP pixels to
-- the right (the twelve ticks on the panel) and GRAPH_ROWS lines GRAPH_STEP
-- pixels apart above. One point a month (see Hospital:insuranceGraph): what the
-- company paid in the nine months before this one in green, then what it owes,
-- to be paid at the end of this month and the two after, in blue like the
-- insurance banknotes over patients.
local GRAPH_X, GRAPH_Y, GRAPH_STEP, GRAPH_ROWS, GRAPH_MONTHS = 455, 260, 10, 10, 12
local GRAPH_PAID, GRAPH_OWED = {24, 128, 40}, {32, 72, 208}

-- The drawn lines per window, made again when the numbers change. They are
-- kept outside the window so that they are not part of a saved game.
local graph_lines = setmetatable({}, {__mode = "k"})

--- A round amount for one row of the graph (100, 200, 250, 500, 1000 ...),
--- so that `top` fits in its rows.
---@param top number The largest amount on the graph
---@return number step
function UIBankManager.graphStep(top)
  local base = 100
  while true do
    for _, f in ipairs({1, 2, 2.5, 5}) do
      if base * f * GRAPH_ROWS >= top then return base * f end
    end
    base = base * 10
  end
end

--- The graph's points for the chosen company.
---@return (number?)[] points Twelve months, the oldest first
---@return number step The amount of a row
---@return integer now The index of this month among the points
function UIBankManager:graphPoints()
  local points, now = self.ui.hospital:insuranceGraph(self.chosen_insurance)
  -- The months still owed are extra information, drawn in blue like the
  -- insurance banknotes, so the same option shows them. Without it only the
  -- months paid are drawn and the last ticks stay empty.
  if not self.ui.app.config.enable_insurance_blue_banknote then
    for i = now, GRAPH_MONTHS do points[i] = nil end
  end
  local top = 0
  for i = 1, GRAPH_MONTHS do top = math.max(top, points[i] or 0) end
  return points, UIBankManager.graphStep(top), now
end

--- Draw the chosen company's graph.
---@param canvas Surface
---@param x number Left of the window on the screen
---@param y number Top of the window on the screen
function UIBankManager:drawGraph(canvas, x, y)
  local s = TheApp.gfx:getUIScale()
  local points, step, now = self:graphPoints()
  local key = {self.chosen_insurance, s, step}
  for i = 1, GRAPH_MONTHS do key[#key + 1] = points[i] and math.floor(points[i]) or "-" end
  key = table.concat(key, ",")
  local lines = graph_lines[self]
  if not lines or lines.key ~= key then
    local function line(rgb)
      local l = TH.line()
      l:setWidth(2 * s)
      l:setColour(rgb[1], rgb[2], rgb[3], 255)
      return l
    end
    lines = {key = key, paid = line(GRAPH_PAID), owed = line(GRAPH_OWED)}
    local function at(i)
      return (GRAPH_X + GRAPH_STEP * i) * s, (GRAPH_Y - points[i] / step * GRAPH_STEP) * s
    end
    local last
    for i = 1, GRAPH_MONTHS do
      if points[i] then
        local l = i < now and lines.paid or lines.owed
        if i == now and last == now - 1 then
          -- The blue line starts at the last green point
          lines.owed:moveTo(at(last))
          l:lineTo(at(i))
        elseif last == i - 1 then
          l:lineTo(at(i))
        else
          l:moveTo(at(i))
        end
        last = i
      end
    end
    graph_lines[self] = lines
  end
  lines.paid:draw(canvas, x, y)
  lines.owed:draw(canvas, x, y)
  -- The amount of the top line, left of it, in the small black font of the
  -- graphs window
  if not self.small_font then
    self.small_font = TheApp.gfx:loadFontAndSpriteTable("QData", "Font00V", false,
        TheApp.gfx:getPalette("Graph01V.pal"), { apply_ui_scale = true })
  end
  self.small_font:draw(canvas, "$" .. math.floor(step * GRAPH_ROWS), x + 419 * s,
      y + (GRAPH_Y - GRAPH_STEP * GRAPH_ROWS - 3) * s, 33 * s, 0, "right")
end

--- The tooltip over the graph: the month under the mouse and what the
--- company paid then or will pay.
---@param x number Mouse position in the window, scaled
---@return string
function UIBankManager:graphTooltip(x)
  local s = TheApp.gfx:getUIScale()
  local i = math.floor((x / s - GRAPH_X) / GRAPH_STEP + 0.5)
  local name = self.ui.hospital.insurance[self.chosen_insurance]
  if i < 1 or i > GRAPH_MONTHS then
    return _S.tooltip.bank_manager.graph:format(name)
  end
  local points, _, now = self:graphPoints()
  if not points[i] then return _S.tooltip.bank_manager.graph:format(name) end
  local month = (self.ui.app.world:date():monthOfYear() - 1 + i - now) % 12 + 1
  return _S.months[month] .. ": $" .. math.floor(points[i])
end

function UIBankManager:returnFromGraph()
  self.ui:playSound("selectx.wav")
  self.graph.visible = false
  self.return_from_graph_button.visible = false
  self.return_from_graph_button.enabled = false
  for i = 1, 3 do
    self.graph_buttons[i].enabled = true
    self.graph_buttons[i].visible = true
    self.graph_buttons[i]:setVisible(true)
  end
end

function UIBankManager:increaseLoan()
  local hospital = self.ui.hospital
  local max_loan = not self.world.free_build_mode and (math.floor((hospital.value * 0.33) / 5000) * 5000) + 10000 or 0
  if hospital.loan + 5000 <= max_loan  then
    local amount = self.ui.app.key_modifiers.ctrl and max_loan - hospital.loan or 5000
    hospital.loan = hospital.loan + amount
    hospital:receiveMoney(amount, _S.transactions.bank_loan)
    self.ui:playSound("selectx.wav")
  else
    self.ui:playSound("Wrong2.wav")
  end
end

function UIBankManager:decreaseLoan()
  local hospital = self.ui.hospital
  local amount = 5000
  if self.ui.app.key_modifiers.ctrl then
    -- Repay as much as possible in increments of 5000
    if hospital.balance > 5000 then
      amount = math.min(hospital.loan, math.floor(hospital.balance / 5000) * 5000)
    end
  end
  if hospital.loan > 0 and hospital.balance >= amount then
    hospital.loan = hospital.loan - amount
    hospital:spendMoney(amount, _S.transactions.loan_repayment)
    self.ui:playSound("selectx.wav")
  else
    self.ui:playSound("Wrong2.wav")
  end
end

function UIBankManager:openTownMap()
  local UITownMap = cth_require("dialogs.fullscreen.town_map")
  local dlg = UITownMap(self.ui)
  self.ui:addWindow(dlg)
end

return UIBankManager
