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

local UIFullscreen = cth_require("dialogs.fullscreen")
local Window = cth_require("window")

--! Annual Report fullscreen window shown at the start of each year.
class "UIAnnualReport" (UIFullscreen)

---@class UIAnnualReport: UIFullscreen
---@overload fun(ui: UI, world: World): UIAnnualReport
local UIAnnualReport = _G["UIAnnualReport"] ---@type UIAnnualReport

--- Helper function that enables and makes visible button or table of buttons/panels.
---@param button (Button | {[integer]: Button, is_table: true }) The button or table of buttons that should be activated/deactivated. If a table is given it needs to have the `is_table` flag set to true.
---@param active (boolean) Defines if the new state is active (true) or inactive (false).
local function setActive(button, active)
  if button.is_table then
    for _, btn in ipairs(button) do
      btn.enabled = active
      btn.visible = active
    end
  else
    button.enabled = active
    button.visible = active
  end
end

---@param ui UI
---@param world World
function UIAnnualReport:UIAnnualReport(ui, world)
  self:UIFullscreen(ui)
  self.ui = ui
  local gfx   = ui.app.gfx
  self.won_amount = 0
  self.award_won_amount = 0
  self.rep_amount = 0

  if not pcall(function()
    local palette = gfx:getPalette("Award02V.pal")
    -- Right now the statistics are first
    --self.background = gfx:loadRaw("Fame01V", 640, 480)
    self.award_background = gfx:loadRaw("Award01V", 640, 480)
    self.stat_background = gfx:loadRaw("Award02V", 640, 480, "QData", "QData", "Award02V.pal", true)
    self.background = self.stat_background

    local stone_text_color = { red = 80, green = 60, blue = 35 }
    self.stat_font = gfx:loadFontAndSpriteTable("QData", "Font45V", false, palette, { apply_ui_scale = true })
    self.write_font = gfx:loadFontAndSpriteTable("QData", "Font47V", false, palette, { apply_ui_scale = true })
    self.stone_font = gfx:loadFontAndSpriteTable("QData", "Font46V", false, palette, {ttf_color = stone_text_color, apply_ui_scale = true })

    self.panel_sprites = gfx:loadSpriteTable("QData", "Award03V", true, palette)
  end) then
    local UIInformation = _G["UIInformation"] ---@type UIInformation
    ui:addWindow(UIInformation(ui, {_S.errors.dialog_missing_graphics}))
    self:close()
    return
  end

  ------------------------ The current state the dialog is in.  ---------------------------
  -- Possible values are 1, 2 and 3 = fame, statistics and awards pages respectively
  -- TODO: The dialog has some preparations for the fame screen, but as long as there are no
  -- competitor scores and the player's own score isn't increased anywhere there's no use in
  -- showing it. Only hall of fame is there right now too, and maybe it should be a
  -- stand alone dialog since it has (2) sprites in another sprite file?
  self.state = 2
  self.default_button_sound = "selectx.wav"

  -- Close button, in the future different behaviours for different screens though
  --self.first_close = self:addPanel(0, 609, 449):makeButton(0, 0, 26, 26, 1, self.changePage)
  self.second_close = self:addPanel(0, 608, 449):makeButton(0, 0, 26, 26, 1, self.close)
  setActive(self.second_close, true)

  -- Change page buttons for the second and third pages
  local --[[persistable:annual_report_change_page]] function change() self:changePage(3) end
  self.second_change = self:addPanel(0, 274, 435):makeButton(0, 0, 91, 42, 3, change)
  setActive(self.second_change, true)

  self.third_change = self:addPanel(0, 272, 367):makeButton(0, 0, 91, 42, 3, self.changePage)
  setActive(self.third_change, false)

  -- The plaque showed after the player has clicked on a trophy
  local plaque = {}
  plaque[1] = self:addPanel(19, 206, 87)
  plaque[2] = self:addPanel(20, 206, 161)
  plaque[3] = self:addPanel(21, 206, 233)
  plaque[4] = self:addPanel(22, 206, 321)
  plaque.is_table = true
  self.plaque = plaque
  setActive(self.plaque, false)

  -- Close button for the trophy motivations
  self.third_close = self:addPanel(0, 389, 378):makeButton(0, 0, 26, 26, 2, self.showTrophyMotivation)
  setActive(self.third_close, false)

  -- The scroll showed after the player has clicked on an award
  local scroll = {}
  scroll[1] = self:addPanel(16, 206, 87)
  scroll[2] = self:addPanel(17, 206, 200)
  scroll[3] = self:addPanel(18, 206, 304)
  scroll[4] = self:addPanel(15, 300, 341)
  scroll.is_table = true
  self.scroll = scroll
  setActive(self.scroll, false)

  -- Close button for the award motivations
  self.fourth_close = self:addPanel(0, 369, 358):makeButton(0, 0, 26, 26, 2, self.showAwardMotivation)
  setActive(self.fourth_close, false)

  -- How many awards the player got this year. Will increase after the checkup.
  self.no_awards = 0
  self.awards = {}

  -- Trophies. Currently the soda and the reputation award have been implemented
  self.no_trophies = 0
  self.trophies = {}

  -- Check which awards and trophies the player should get.
  -- Check CuresAward so that we know the new config settings are available
  local hosp = self.ui.hospital
  local level_config = world.map.level_config
  local prices = level_config and level_config.awards_trophies
  if prices and prices.TrophyMayorBonus then
    self:_checkTrophies(world, hosp, level_config, prices)
    self:_checkAwards(world, hosp, level_config, prices)
    if self.ui.app.config.enable_extra_awards then
      self:_checkExtraTrophies(world, hosp, level_config, prices)
      self:_checkExtraAwards(world, hosp, level_config, prices)
    end
  end

  -- Get and sort values used on the statistics screen.
  -- The six categories. The extra tables are used to be able to sort the values.
  self.money_sort = {}
  self.visitors_sort = {}
  self.salary_sort = {}
  self.deaths_sort = {}
  self.cures_sort = {}
  self.value_sort = {}

  -- TODO: Right now there are no real competitors, they all have initial values.
  for i, hospital in ipairs(world.hospitals) do
    self.money_sort[i] = {value = math.floor(hospital.balance - hospital.loan), hosp_index = i}
    self.visitors_sort[i] = {value = hospital.num_visitors, hosp_index = i}
    self.deaths_sort[i] = {value = hospital.num_deaths, hosp_index = i}
    self.cures_sort[i] = {value = hospital.num_cured, hosp_index = i}
    self.value_sort[i] = {value = math.floor(hospital.value), hosp_index = i}
    self.salary_sort[i] = {value = math.floor(hospital.player_salary), hosp_index = i}
  end

  -- sort putting local player hospital first when values the same
  local desc_order = function(a,b) return a.value > b.value or (a.value == b.value and a.hosp_index < b.hosp_index) end
  local asc_order = function(a,b) return a.value < b.value or (a.value == b.value and a.hosp_index < b.hosp_index) end
  table.sort(self.money_sort, desc_order)
  table.sort(self.visitors_sort, desc_order)
  table.sort(self.deaths_sort, asc_order)
  table.sort(self.cures_sort, desc_order)
  table.sort(self.value_sort, desc_order)
  table.sort(self.salary_sort, desc_order)

  TheApp.video:setBlueFilterActive(false)
end

-- Make sure this window pauses the game, we want to let the player browse their awards
function UIAnnualReport:mustPause()
  return true
end

--- Finds out which trophies the player has been awarded this year.
--- @param world World
--- @param hosp hospital
--- @param level_config table
--- @param prices table<string, integer>
--- @private
function UIAnnualReport:_checkTrophies(world, hosp, level_config, prices)
  local anybody_cured = hosp.num_cured_ty > 1
  -- Coke sales
  if hosp.sodas_sold > prices.CansofCoke then
    -- Bonus
    self:addTrophy(_S.trophy_room.sold_drinks.trophies[math.random(1, 3)], "money", prices.CansofCokeBonus)
    self.won_amount = self.won_amount + prices.CansofCokeBonus
  end
  -- Impressive VIP visits
  if anybody_cured and hosp.num_vips_ty > 0 and hosp.pleased_vips_ty == hosp.num_vips_ty then
    -- Bonus
    local win_value = (prices.TrophyMayorBonus * hosp.pleased_vips_ty) + math.random(1, 5)
    self:addTrophy(_S.trophy_room.happy_vips.trophies[math.random(1, 3)], "reputation", win_value)
    self.rep_amount = self.rep_amount + win_value
  end
  -- Impressive Reputation in the year (above a threshold throughout the year)
  if anybody_cured and hosp.has_impressive_reputation then
    -- Bonus
    self:addTrophy(_S.trophy_room.consistant_rep.trophies[math.random(1, 2)], "money", prices.TrophyReputationBonus)
    self.won_amount = self.won_amount + prices.TrophyReputationBonus
  end
  -- Everyone treated successfully, no deaths, or around a 100% Cure rate in the year
  if anybody_cured and hosp.num_deaths_this_year == 0 and hosp.not_cured_ty == 0 then
    -- Bonus
    self:addTrophy(_S.trophy_room.all_cured.trophies[math.random(1, 2)], "money", prices.TrophyAllCuredBonus)
    self.won_amount = self.won_amount + prices.TrophyAllCuredBonus
  elseif anybody_cured and hosp.num_deaths_this_year == 0 then
    -- Bonus
    self:addTrophy(_S.trophy_room.no_deaths.trophies[math.random(1, 3)], "money", prices.TrophyDeathBonus)
    self.won_amount = self.won_amount + prices.TrophyDeathBonus
  elseif anybody_cured and hosp.num_cured_ty > (hosp.not_cured_ty * 0.9) then
    -- Bonus
    self:addTrophy(_S.trophy_room.many_cured.trophies[math.random(1, 3)], "money", prices.TrophyCuresBonus)
    self.won_amount = self.won_amount + prices.TrophyCuresBonus
  end
end

--- Finds out which awards the player has been awarded this year.
--- @param world World
--- @param hosp hospital
--- @param level_config table
--- @param prices table<string, integer>
--- @private
function UIAnnualReport:_checkAwards(world, hosp, level_config, prices)
  local anybody_cured = hosp.num_cured_ty > 1
  -- Reputation
  if anybody_cured and hosp.reputation > prices.ReputationAward then
    -- Bonus
    self:addAward(_S.trophy_room.high_rep.awards[math.random(1, 2)], "money", prices.AwardReputationBonus)
    self.award_won_amount = self.award_won_amount + prices.AwardReputationBonus
  elseif hosp.reputation < prices.ReputationPoor then
    -- Penalty
    self:addAward(_S.trophy_room.high_rep.penalty[math.random(1, 2)], "money", prices.AwardReputationPenalty)
    self.award_won_amount = self.award_won_amount + prices.AwardReputationPenalty
  end

  -- Hospital Value
  if anybody_cured and hosp.value > prices.HospValueAward then
    -- Bonus
    local win_value = prices.HospValueBonus * math.random(1, 15)
    self:addAward(_S.trophy_room.hosp_value.awards[1], "reputation", win_value)
    self.rep_amount = self.rep_amount + win_value
  elseif hosp.value < prices.HospValuePoor then
    -- Penalty
    local lose_value = prices.HospValuePenalty * math.random(1, 15)
    self:addAward(_S.trophy_room.hosp_value.penalty[1], "reputation", lose_value)
    self.rep_amount = self.rep_amount + lose_value
  end

  -- Should these next few be linked so that you can only get one or should you get more than one if you met the targets?

  -- Cures
  if anybody_cured and hosp.num_cured_ty > prices.CuresAward then
    -- Bonus
    self:addAward(_S.trophy_room.many_cured.awards[math.random(1, 2)], "money", prices.CuresBonus)
    self.award_won_amount = self.award_won_amount + prices.CuresBonus
  elseif hosp.num_cured_ty < prices.CuresPoor then
    -- Penalty
    self:addAward(_S.trophy_room.many_cured.penalty[math.random(1, 2)], "money", prices.CuresPenalty)
    self.award_won_amount = self.award_won_amount + prices.CuresPenalty
  end

  -- Deaths
  if anybody_cured and hosp.num_deaths_this_year == 0 and hosp.not_cured_ty == 0 then
    -- Bonus
    self:addAward(_S.trophy_room.no_deaths.awards[1], "money", prices.AllCuresBonus)
    self.award_won_amount = self.award_won_amount + prices.AllCuresBonus
  elseif anybody_cured and hosp.num_deaths_this_year < prices.DeathsAward then
    -- Bonus
    self:addAward(_S.trophy_room.no_deaths.awards[math.random(1, 2)], "money", prices.DeathsBonus)
    self.award_won_amount = self.award_won_amount + prices.DeathsBonus
  elseif hosp.num_deaths_this_year > prices.DeathsPoor then
    -- Penalty
    self:addAward(_S.trophy_room.no_deaths.penalty[math.random(1, 2)], "money", prices.DeathsPenalty)
    self.award_won_amount = self.award_won_amount + prices.DeathsPenalty
  end

  -- Cures v Deaths
  -- This value is not really a ratio since the level files cannot contain decimal values.
  local cure_ratio = 100
  if hosp.num_deaths_this_year > 0 then
    cure_ratio = hosp.num_cured_ty / hosp.num_deaths_this_year
  end
  if anybody_cured and cure_ratio > prices.CuresVDeathsAward then
    -- Bonus
    self:addAward(_S.trophy_room.curesvdeaths.awards[1], "money", prices.CuresVDeathsBonus)
    self.award_won_amount = self.award_won_amount + prices.CuresVDeathsBonus
  elseif cure_ratio <= prices.CuresVDeathsPoor then
    -- Penalty
    self:addAward(_S.trophy_room.curesvdeaths.penalty[1], "money", prices.CuresVDeathsPenalty)
    self.award_won_amount = self.award_won_amount + prices.CuresVDeathsPenalty
  end
end

--- Finds out which extra trophies the player has been awarded this year.
--- @param world World
--- @param hosp hospital
--- @param level_config table
--- @param prices table<string, integer>
--- @private
function UIAnnualReport:_checkExtraTrophies(world, hosp, level_config, prices)
  -- Staff happiness
  local sh_score = 0
  local sh_count, sh_total = 0, 0
  for _, month in pairs(hosp.staff_happiness) do
    if month > 0 then
       sh_count = sh_count + 1
       sh_total = sh_total + month
    end
  end
  if sh_count > 0 then sh_score = sh_total / sh_count * 100
    if sh_score > prices.TrophyStaffHappiness then
      self:addTrophy(_S.trophy_room.happy_staff.trophies[math.random(1, 3)], "money", prices.TrophyStaffHappinessBonus)
      self.won_amount = self.won_amount + prices.TrophyStaffHappinessBonus
    end
  end
  self.sh_score = sh_score
end

--- Finds out which extra awards the player has been awarded this year.
--- @param world World
--- @param hosp hospital
--- @param level_config table
--- @param prices table<string, integer>
--- @private
function UIAnnualReport:_checkExtraAwards(world, hosp, level_config, prices)
  -- Happiness
  -- Staff happiness
  local sh_score = self.sh_score
  if sh_score > 0 then
    if sh_score > prices.StaffHappinessAward then
      self:addTrophy(_S.trophy_room.happy_staff.awards[math.random(1, 2)], "money", prices.AwardStaffHappinessBonus)
      self.won_amount = self.won_amount + prices.AwardStaffHappinessBonus
    elseif sh_score < prices.StaffHappinessPoor then
      self:addTrophy(_S.trophy_room.happy_staff.penalty[1], "money", prices.AwardStaffHappinessPenalty)
      self.won_amount = self.won_amount + prices.AwardStaffHappinessPenalty
    end
  end
  -- Patient happiness is measured on despawn, on death, and all current patients
  local ph_count, ph_total = 0, 0
  for _, measure in pairs(hosp.patient_happiness) do
    ph_count = ph_count + 1
    ph_total = ph_total + measure
  end
  for _, p in pairs(hosp.patients) do
    ph_count = ph_count + 1
    ph_total = ph_total + p:getAttribute("happiness")
  end
  if ph_count > 0 then
    local ph_score = ph_total / ph_count * 100
    if ph_score > prices.PeepHappinessAward then
      self:addTrophy(_S.trophy_room.happy_patients.awards[math.random(1, 2)], "money", prices.PeepHappinessBonus)
      self.won_amount = self.won_amount + prices.PeepHappinessBonus
    elseif ph_score < prices.PeepHappinessPoor then
      self:addTrophy(_S.trophy_room.happy_patients.penalty[math.random(1, 2)], "money", prices.PeepHappinessPenalty)
      self.won_amount = self.won_amount + prices.PeepHappinessPenalty
    end
  end
end

function UIAnnualReport:updateAwards()
  -- Now apply the won/lost values.
  local hosp = self.ui.hospital
  if self.won_amount ~= 0 then
    hosp:receiveMoney(self.won_amount, _S.transactions.eoy_trophy_bonus)
  end
  if self.award_won_amount ~= 0 then
    hosp:receiveMoney(self.award_won_amount, _S.transactions.eoy_bonus_penalty)
  end
  if self.rep_amount ~= 0 then
    hosp:changeReputationByPoints(math.floor(self.rep_amount))
  end
end

-- A table defining which type of shadow each award should have.
local award_shadows = {
  { shadow = 4 },
  { shadow = 4 },
  { shadow = 4 },
  { shadow = 7 },
  { shadow = 7 },
  { shadow = 9 },
}

-- Another table defining some properties of the three trophies.
local trophy_prop = {
  {
    sprite = 12,
    x = 142,
    y = 324,
    w = 61,
    h = 144,
  },
  {
    sprite = 14,
    x = 466,
    y = 331,
    w = 72,
    h = 145,
  },
  {
    sprite = 13,
    x = 407,
    y = 324,
    w = 60,
    h = 144,
  },
}

--- Adds a trophy figure with some text if the player clicks on it.
--- @param text (string) The text to show as motivation.
--- @param award_type ("reputation" | "money") Kind of award
--- @param amount (integer) How much the player got/lost.
function UIAnnualReport:addTrophy(text, award_type, amount)
  local no = self.no_trophies + 1
  -- Only show up to three trophies visually.
  if no <= 3 then
    local prop = trophy_prop[no]
    -- The actual figure and a button on it.
    local trophy_parts = {}
    trophy_parts.is_table = true
    -- Insert the info for later reference
    trophy_parts.info = {
      text = text,
      award_type = award_type,
      amount = math.floor(amount)
    }

    local --[[persistable:annual_report_show_trophy_motivation]] function change() self:showTrophyMotivation(no) end
    trophy_parts[1] = self:addPanel(prop.sprite, prop.x, prop.y)
    trophy_parts[2] = trophy_parts[1]:makeButton(0, 0, prop.w, prop.h, prop.sprite, change)

    setActive(trophy_parts, false)
    self.trophies[no] = trophy_parts
  end
  self.no_trophies = no
end

--! Adds an award frame with some text if the player clicks on it.
--!param text (string) The text to show as motivation.
--!param award_type (string) Should be one of "reputation" or "money"
--!param amount (integer) How much the player got/lost.
function UIAnnualReport:addAward(text, award_type, amount)
  -- How many awards the player has got up to this point.
  local no = self.no_awards + 1
  if no <= 6 then
    -- Only visually show the first six awards.
    -- Add them one column at a time from the left.
    local x = no <= 3 and 16 or 525
    local y = 74
    if no % 3 == 2 then
      y = 189
    elseif no % 3 == 0 then
      y = 304
    end
    local award_parts = {}
    award_parts.is_table = true
    -- Insert the info for later reference
    award_parts.info = {
      text = text,
      award_type = award_type,
      amount = math.floor(amount)
    }

    -- The plaque
    if amount > 0 then
      -- A positive award
      award_parts[1] = self:addPanel(10, x + 12, y + 11)
    else
      -- A bad award
      award_parts[1] = self:addPanel(11, x + 12, y + 11)
    end
    -- The frame
    award_parts[2] = self:addPanel(23, x, y)
    -- The shadow
    award_parts[3] = self:addPanel(award_shadows[no].shadow, x, y)
    -- Make a button so that the player can click and see the motivation
    local --[[persistable:annual_report_show_award_motivation]] function change() self:showAwardMotivation(no) end
    award_parts[4] = award_parts[3]:makeButton(0, 0, 105, 103, award_shadows[no].shadow, change)
    self.awards[no] = award_parts
    setActive(award_parts, false)
  end

  -- The economic part of the award.
  self.no_awards = no
end

--- Activates the motivation scroll with the given text on it.
--- @param text_index_to_show (integer) The index of the award to show info from.
function UIAnnualReport:showAwardMotivation(text_index_to_show)
  if text_index_to_show then
    -- Make sure no trophy motivation is shown
    self:showTrophyMotivation()
    setActive(self.scroll, true)
    -- Possibly hide the black award symbol
    if self.awards[text_index_to_show].info.amount > 0 then
      setActive(self.scroll[4], false)
    end
    setActive(self.fourth_close, true)
    setActive(self.third_change, false)
    self.award_motivation = text_index_to_show
  else
    setActive(self.scroll, false)
    setActive(self.fourth_close, false)
    setActive(self.third_change, true)
    self.award_motivation = nil
  end
end

--- Activates the motivation plaque with the given text on it.
--- @param text_index_to_show (integer) The index of the trophy to show info from.
function UIAnnualReport:showTrophyMotivation(text_index_to_show)
  if text_index_to_show then
    -- Make sure no award motivation is shown
    self:showAwardMotivation()
    setActive(self.plaque, true)
    setActive(self.third_close, true)
    setActive(self.third_change, false)
    self.trophy_motivation = text_index_to_show
  else
    setActive(self.plaque, false)
    setActive(self.third_close, false)
    setActive(self.third_change, true)
    self.trophy_motivation = nil
  end
end

--! Overridden close function. The game should be unpaused again when closing the dialog.
function UIAnnualReport:close()
  local TheApp = _G["TheApp"] ---@type App
  if TheApp.world:getLocalPlayerHospital().game_won then
    TheApp.video:setBlueFilterActive(false)
  end
  self:updateAwards()
  Window.close(self)
  self.ui.app.world:checkIfGameWon()
end

--! Changes the page of the annual report
--!param page_no The page to go to, either page 1, 2 or 3. Default is currently page 2.
function UIAnnualReport:changePage(page_no)
  -- Can only go to page 2 from page 1, and then only between page 2 and 3
  --setActive(self.first_close, false)
  setActive(self.second_close, true)
  self.second_close.visible = true
  if page_no == 2 or not page_no then -- Statistics page.
    self.background = self.stat_background
    setActive(self.third_change, false)
    setActive(self.second_change, true)
    for i, _ in ipairs(self.trophies) do
      setActive(self.trophies[i], false)
    end
    for i, _ in ipairs(self.awards) do
      setActive(self.awards[i], false)
    end
    self.state = 2
  else -- Awards and trophies
    self.background = self.award_background
    setActive(self.third_change, true)
    setActive(self.second_change, false)
    -- Show awards given.
    for i, _ in ipairs(self.awards) do
      setActive(self.awards[i], true)
    end
    -- And trophies given.
    for i, _ in ipairs(self.trophies) do
      setActive(self.trophies[i], true)
    end
    self.state = 3
  end
end

function UIAnnualReport:draw(canvas, x, y)
  local s = TheApp.gfx:getUIScale()
  canvas:scale(s, "bitmap")
  self.background:draw(canvas, self.x * s + x, self.y * s + y)
  canvas:scale(1, "bitmap")

  UIFullscreen.draw(self, canvas, x, y)

  x, y = self.x * s + x, self.y * s + y
  local font = self.stat_font
  local world = self.ui.app.world

  if self.state == 1 then -- Fame/Shame screen (High Scores)
    -- TODO: This screen should be displayed at the start of the annual report, but currently
    -- it is not shown, likely as the code for this being unfinished. When implemented
    -- we only show this screen at the very start, and once they go to the next screen
    -- it no longer becomes accessible.

    -- Title and column names
    font:draw(canvas, _S.high_score.best_scores, x + 220 * s, y + 104 * s, 200 * s, 0)
    font:draw(canvas, _S.high_score.pos, x + 218 * s, y + 132 * s)
    font:draw(canvas, _S.high_score.player, x + 260 * s, y + 132 * s)
    font:draw(canvas, _S.high_score.score, x + 360 * s, y + 132 * s)

    -- Players and their score
    local i = 1
    local dy = 0
    --for i = 1, 10 do
      font:draw(canvas, i .. ".", x + 220 * s, y + 160 * s + dy)
      font:draw(canvas, world:getLocalPlayerHospital().name:upper(), x + 260 * s, y + 160 * s + dy)
      font:draw(canvas, "NA", x + 360 * s, y + 160 * s + dy)
      -- dy = dy + 25
    --end
  elseif self.state == 2 then -- Statistics screen
    self:drawStatisticsScreen(canvas, x, y)
  else -- Award and trophy screen
    -- Note: Each 'amount' is wrapped by string.format("%.0f", x) to persist integer notation
    -- Write out motivation if appropriate
    if self.trophy_motivation then
      -- If it is a plaque showing we write in stone text.
      local info = self.trophies[self.trophy_motivation].info
      self.stone_font:drawWrapped(canvas, info.text, x + 225 * s, y + 105 * s, 185 * s, "center")
      -- Type of award
      local award_type = _S.trophy_room.cash
      if info.award_type == "reputation" then
        award_type = _S.trophy_room.reputation
      end
      self.stone_font:draw(canvas, award_type, x + 220 * s, y + 330 * s, 200 * s, 0)
      -- Amount won/lost
      self.stone_font:draw(canvas, string.format("+%.0f", info.amount), x + 220 * s, y + 355 * s, 200 * s, 0)
    elseif self.award_motivation then
      local info = self.awards[self.award_motivation].info
      self.write_font:drawWrapped(canvas, info.text, x + 235 * s, y + 125 * s, 165 * s, "center")
      -- Type of award
      local award_type = _S.trophy_room.cash
      if info.award_type == "reputation" then
        award_type = _S.trophy_room.reputation
      end
      self.write_font:draw(canvas, award_type, x + 220 * s, y + 290 * s, 200 * s, 0)
      -- The amount won/lost
      self.write_font:draw(canvas, string.format("%+.0f", info.amount), x + 220 * s, y + 315 * s, 200 * s, 0)
    end
  end
end

function UIAnnualReport:drawStatisticsScreen(canvas, x, y)

  local font = self.stat_font
  local world = self.ui.app.world
  local s = TheApp.gfx:getUIScale()

  -- Draw titles
  -- world date year is + 1, so adding it to 1998 realigns it
  font:draw(canvas, _S.menu.charts .. " " .. (world:date():year() + 1998), x + 210 * s, y + 30 * s, 200 * s, 0)
  font:draw(canvas, _S.high_score.categories.money, x + 140 * s, y + 98 * s, 170 * s, 0)
  font:draw(canvas, _S.high_score.categories.salary, x + 328 * s, y + 98 * s, 170 * s, 0)
  font:draw(canvas, _S.high_score.categories.cures, x + 140 * s, y + 205 * s, 170 * s, 0)
  font:draw(canvas, _S.high_score.categories.deaths, x + 328 * s, y + 205 * s, 170 * s, 0)
  font:draw(canvas, _S.high_score.categories.visitors, x + 140 * s, y + 310 * s, 170 * s, 0)
  font:draw(canvas, _S.high_score.categories.total_value, x + 328 * s, y + 310 * s, 170 * s, 0)

  -- TODO: Add possibility to right align text.

  -- Helper function to find where the person is in the array.
  -- TODO: This whole sorting thing, it should be possible to do it in a better way?
  local getindex = function(tablename, val)
    for ind, value in ipairs(tablename) do
      if value['hosp_index'] == val then
        return ind
      end
    end
  end

  local row_y = 128 * s
  local row_dy = 15 * s
  local col_x = 190 * s
  local row_no_y = 106 * s

  for i, hospital in ipairs(world.hospitals) do
    local name = hospital.name

    -- Note: Each 'value' is wrapped by string.format("%.0f", x) to persist integer notation
    -- Most Money
    local index_m = getindex(self.money_sort, i)
    -- index_* is the returned value of the sorted place for this player.
    -- However there might be many players with the same value, so each iteration a
    -- duplicate has been found, one additional row lower is the right place to be.
    font:draw(canvas, name:upper(), x + 140 * s,
        y + row_y + row_dy * (index_m - 1))
    font:draw(canvas, string.format("%.0f", self.money_sort[index_m].value), x + 240 * s,
        y + row_y + row_dy * (index_m - 1), 70 * s, 0, "right")

    -- Highest Salary
    local index_s = getindex(self.salary_sort, i)
    font:draw(canvas, name:upper(), x + 140 * s + col_x,
        y + row_y + row_dy * (index_s - 1))
    font:draw(canvas, string.format("%.0f", self.salary_sort[index_s].value), x + 240 * s + col_x,
        y + row_y + row_dy * (index_s - 1), 70 * s, 0, "right")

    -- Most Cures
    local index_c = getindex(self.cures_sort, i)
    font:draw(canvas, name:upper(), x + 140 * s,
        y + row_y + row_no_y + row_dy * (index_c - 1))
    font:draw(canvas, string.format("%.0f", self.cures_sort[index_c].value), x + 240 * s,
        y + row_y + row_no_y + row_dy * (index_c - 1), 70 * s, 0, "right")

    -- Most Deaths
    local index_d = getindex(self.deaths_sort, i)
    font:draw(canvas, name:upper(), x + 140 * s + col_x,
        y + row_y + row_no_y + row_dy * (index_d - 1))
    font:draw(canvas, string.format("%.0f", self.deaths_sort[index_d].value), x + 240 * s + col_x,
        y + row_y + row_no_y + row_dy * (index_d - 1), 70 * s, 0, "right")

    -- Most Visitors
    local index_v = getindex(self.visitors_sort, i)
    font:draw(canvas, name:upper(), x + 140 * s,
        y + row_y + row_no_y * 2 + row_dy * (index_v - 1))
    font:draw(canvas, string.format("%.0f", self.visitors_sort[index_v].value), x + 240 * s,
        y + row_y + row_no_y * 2 + row_dy * (index_v - 1), 70 * s, 0, "right")

    -- Highest Value
    local index_v2 = getindex(self.value_sort, i)
    font:draw(canvas, name:upper(), x + 140 * s + col_x,
        y + row_y + row_no_y * 2 + row_dy * (index_v2 - 1))
    font:draw(canvas, string.format("%.0f", self.value_sort[index_v2].value), x + 240 * s + col_x,
        y + row_y + row_no_y * 2 + row_dy * (index_v2 - 1), 70 * s, 0, "right")
  end
end

function UIAnnualReport:afterLoad(old, new)
  if old < 236 then
    local gfx = TheApp.gfx

    local palette = gfx:getPalette("Award02V.pal")
    self.award_background = gfx:loadRaw("Award01V", 640, 480)
    self.stat_background = gfx:loadRaw("Award02V", 640, 480, "QData", "QData", "Award02V.pal", true)
    self.background = self.stat_background
    local stone_text_color = { red = 80, green = 60, blue = 35 }
    self.stat_font = gfx:loadFontAndSpriteTable("QData", "Font45V", false, palette, { apply_ui_scale = true })
    self.write_font = gfx:loadFontAndSpriteTable("QData", "Font47V", false, palette, { apply_ui_scale = true })
    self.stone_font = gfx:loadFontAndSpriteTable("QData", "Font46V", false, palette, {ttf_color = stone_text_color, apply_ui_scale = true })
    self.panel_sprites = gfx:loadSpriteTable("QData", "Award03V", true, palette)
  end

  UIFullscreen.afterLoad(self, old, new)
end

return UIAnnualReport
