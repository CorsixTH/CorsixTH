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

cth_require("announcer")
local ReputationAccount = cth_require("reputation")

class "Hospital"

---@class Hospital
---@overload fun(world: World, avail_rooms: table, name: string): Hospital
local Hospital = _G["Hospital"] ---@type Hospital

---@param world World
---@param avail_rooms table
---@param name string
function Hospital:Hospital(world, avail_rooms, name)
  self.world = world
  local level_config = world.map.level_config
  local level = world.map.level_number
  local balance, interest_rate_numerator, overdraft_differential_numerator

  if level_config.towns and level_config.towns[level] then
    -- Original TH97 campaign
    balance = level_config.towns[level].StartCash
    interest_rate_numerator = level_config.towns[level].InterestRate
    overdraft_differential_numerator = level_config.towns[level].OverdraftDiff
  elseif level_config.town then
    -- Custom level/campaign
    balance = level_config.town.StartCash
    interest_rate_numerator = level_config.town.InterestRate
    overdraft_differential_numerator = level_config.town.OverdraftDiff
  end

  self.name = name or "PLAYER"
  -- When playing in free build mode you don't care about money.
  self.balance = not world.free_build_mode and balance or 0
  self.loan = 0
  self.acc_loan_interest = 0
  self.acc_research_cost = 0
  self.acc_overdraft = 0
  self.acc_heating = 0

  -- The sum of all material values (tiles, rooms, objects).
  -- Initial value: hospital tile count * tile value + 20000
  self.value = world.map:getParcelPrice(self:getPlayerIndex()) + 20000

  self.player_salary = 10000
  self.salary_offer = 0


  self.handymanTasks = {}
  -- Represents the "active" epidemic non-nil if
  -- an epidemic is happening currently in the hospital
  -- Only one epidemic is ever "active"
  self.epidemic = nil

  -- The pool of epidemics which may happen in the future.
  -- Epidemic in this table continue in the background its
  -- patients infecting each other. Epidemics are chosen from
  -- this pool to become the "active" epidemic
  self.future_epidemics_pool = {}
  -- How many epidemics can exist simultaneously counting current and future
  -- epidemics. If epidemic_limit = 1 then only one epidemic can exist at a
  -- time either in the futures pool or as a current epidemic.
  self.concurrent_epidemic_limit = level_config.gbv.EpidemicConcurrentLimit or 1
  -- For Cheat - flag determines possibility of epidemics
  self.epidemics_disabled = false

  -- Initial values
  self.interest_rate = interest_rate_numerator / 10000
  self.inflation_rate = 0.045
  self.current_inflation = 1 -- Sum of all inflation to date
  self.overdraft_interest_rate = self.interest_rate + overdraft_differential_numerator / 10000
  self.salary_incr = level_config.gbv.ScoreMaxInc or 300
  self.sal_min = level_config.gbv.ScoreMaxInc / 6 or 50

  -- The reputation rating is calculated rather than stored: it comes from the
  -- accumulated credit and weight, which start neutral and diverge as the
  -- hospital takes on work and earns outcomes back. `self.reputation` is kept
  -- as the derived figure so that consumers can still directly reading it.
  self.reputation_min = 0
  self.reputation_max = 1000
  self.reputation_account = ReputationAccount()
  self.reputation = ReputationAccount.calculate(
      ReputationAccount.start_credit, ReputationAccount.start_weight)

  local difficulty = self.world.map:getDifficulty()
  -- Price distortion level under which the patients might consider the
  -- treatment to be under-priced.
  local under_priced_thresholds = {-0.3, -0.4, -0.5}
  self.under_priced_threshold = under_priced_thresholds[difficulty]

  -- Price distortion level over which the patients might consider the
  -- treatment to be over-priced.
  local over_priced_thresholds = {0.4, 0.3, 0.2}
  self.over_priced_threshold = over_priced_thresholds[difficulty]

  -- (int) Number of days until the next heating or vomit wave disaster.
  -- TODO: Implement the vomit wave.
  self.disasterless_days = self:daysUntilNextDisaster()

  -- Heating system variables.
  self.heating = {
    radiator_heat = 0.5, -- (float) [0..1] fraction of heating by a radiator.
    saved_radiator_heat = nil, -- (float) Saved radiator heat when boiler has broken down.
    boiler_repair_count = nil, -- (int) Number of items to repair.
    heating_broke = false -- (bool) Whether the heating system is broken down currently.
  }

  -- Number of tile objects of each category in the hospital.
  self.tile_object_counts = {
    extinguisher = 0,
    radiator = 0,
    plant = 0,
    reception_desk = 0,
    bench = 0,
    general = 0,
  }
  self:buildReceptionDesksCache()

  self.spawn_attempts = 0 -- Count of total attempted spawned patients
  self.num_visitors_tm = 0 -- Current month visitors count
  self.num_visitors_pm = 0 -- Previous month visitors count
  self.num_visitors = 0 -- Count of actual spawned patients
  self.num_deaths = 0
  self.num_deaths_this_year = 0
  self.num_cured = 0
  self.not_cured = 0
  self.num_explosions = 0
  self.vip_declined = 0
  self.num_vips = 0 -- used to check if it's the user's first vip
  self.percentage_cured = 0
  self.percentage_killed = 0

  -- Statistics used in the graph dialog. Each entry is the month, inside it
  -- is "money in", "money out", wages, balance, visitors, cures, deaths, reputation
  -- statistic[i] shows what the values were when going from month i - 1 to i.
  self.statistics = {
    {
      money_in = 0,
      money_out = 0,
      wages = 0,
      balance = balance,
      visitors = 0,
      cures = 0,
      deaths = 0,
      reputation = self.reputation
    }
  }
  self.money_in = 0
  self.money_out = 0

  -- Other statistics, back to zero each year
  self.has_impressive_reputation = true
  self:updateReputation() -- Reset self.has_impressive_reputation

  self.sodas_sold = 0
  self.num_vips_ty = 0 -- used to count how many VIP visits in the year for an award
  self.pleased_vips_ty = 0
  self.num_cured_ty = 0
  self.not_cured_ty = 0
  self.num_visitors_ty = 0

  self.ownedPlots = {1} -- Plots owned by the hospital
  self.ratholes = {} -- List of table {x, y, wall, parcel, optional object} for ratholes in the hospital corridors.
  self.is_in_world = true -- Whether the hospital is in this world (AI hospitals are not)
  self.opened = false -- Whether the hospital is opened (timer was cleared or ended).
  self.transactions = {}
  self.staff = {}
  self.patients = {}
  self.debug_patients = {} -- right-click-commandable patients for testing
  self.disease_casebook = {}
  self.discovered_diseases = {} -- a list
  self.emergency_count = 0
  self.emergency_cured = 0
  self.emergency_visitors = 0

  -- Create a cheats instance for each hospital. AIHospitals don't know how to cheat (we hope!)
  self.hosp_cheats = Cheats(self)

  -- Make a table containing available rooms for the level, and its discovery status (room, discovery_status)
  -- Index is the room's id e.g. gp
  self.room_discoveries = {}
  for _, avail_room in ipairs(avail_rooms) do
    self.room_discoveries[avail_room.room.id] = {
      room = avail_room.room,
      is_discovered = avail_room.is_discovered or false
    }
  end

  local gbv = level_config.gbv
  self.policies = {
    staff_allowed_to_move = true,
    send_home = 0.1,
    guess_cure = 0.9,
    stop_procedure = 1, -- Note that this is between 1 and 2 ( = 100% - 200%)
    goto_staffroom = gbv.Tired / 1000, -- Defaults to 0.6 on normal difficulty
    grant_wage_increase = TheApp.config.grant_wage_increase,
  }

  -- Semi-randomly select three insurance companies to use, only different by name right now.
  -- The companies in the first quarter of the list are more likely to be selected
  self.insurance = {}
  -- Make a local writeable copy table of the translated company names.
  local companies = {}
  for no, local_name in ipairs(_S.insurance_companies) do
    companies[no] = local_name
  end
  while #self.insurance < 3 and #companies > 0 do
    local num = math.random(1, 2) == 1 and math.random(1, math.ceil(#companies / 4)) or
        math.random(1, #companies)
    self.insurance[#self.insurance + 1] = companies[num]
    table.remove(companies, num)
  end

  -- A list of how much each insurance company owes you. The first entry for
  -- each company is the current month's dept, the second the previous
  -- month and the third the month before that.
  -- All payment that goes through an insurance company a given month is paid two
  -- months later. For example diagnoses in April are paid the 1st of July
  self.insurance_balance = {{0, 0, 0}, {0, 0, 0}, {0, 0, 0}}
  -- What each insurance company paid at the end of the last months, the latest
  -- first (at most INSURANCE_HISTORY months), for the bank manager's graphs
  self.insurance_paid = {{}, {}, {}}

  -- Initialize diseases
  local diseases = TheApp.diseases
  local expertise = level_config.expertise
  for _, disease in ipairs(diseases) do
    local disease_available = true
    local drug_effectiveness = 95
    local drug = disease.treatment_rooms and disease.treatment_rooms[1] == "pharmacy" or nil
    local drug_cost = 100
    if expertise then
      disease_available = expertise[disease.expertise_id].Known == 1
      -- This means that the config is available
      drug_effectiveness = gbv.StartRating
      drug_cost = gbv.StartCost
    end
    if world.available_diseases[disease.id] or disease.pseudo then
      local info = {
        reputation_account = not disease.pseudo and ReputationAccount() or nil,
        price = 1.0, -- user-set multiplier between 0.5 and 2.0
        money_earned = 0,
        recoveries = 0,
        fatalities = 0,
        turned_away = 0,
        disease = disease,
        discovered = disease_available,
        concentrate_research = false,
        cure_effectiveness = drug and drug_effectiveness or 100,
        -- This will only work as long as there's only one treatment room.
        drug = drug,
        drug_cost = drug and drug_cost,
        psychiatrist = disease.treatment_rooms and disease.treatment_rooms[1] == "psych" or nil,
        machine = disease.requires_machine,
        -- This assumes we always have the ward then the operating_theatre as treatment rooms.
        surgeon = disease.treatment_rooms and disease.treatment_rooms[2] == "operating_theatre" or nil,
        researcher = disease.requires_researcher, -- TODO: Fix when aliens are in the game.
        pseudo = disease.pseudo, -- Diagnosis is pseudo
      }
      self.disease_casebook[disease.id] = info
      if disease_available and not disease.pseudo then
        self.discovered_diseases[#self.discovered_diseases + 1] = disease.id
      end
    end
  end
  self.research = ResearchDepartment(self)

  -- Initialize build cost for all available rooms.
  for _, avail_room in ipairs(avail_rooms) do
    self.research.research_progress[avail_room.room] = {
        -- In free build mode, everything is freely available.
        build_cost = not self.free_build_mode and avail_room.build_cost or 0,
      }
  end
  -- Measure staff and patient happiness for a trophy at the end of the year
  self.staff_happiness = {}
  self.patient_happiness = {}
end

--! Checks if a room has been discovered
--!param room_id (string) The name of the room
--!return (boolean) true if discovered, otherwise false
function Hospital:isRoomDiscovered(room_id)
  return self.room_discoveries[room_id].is_discovered
end

--! Update the loaded game with version 'old' to the version 'new'.
--!param old Version of the loaded game.
--!param new Version of the code being executed.
function Hospital:afterLoad(old, new)
  if old < 34 then
    -- New variable
    self.acc_overdraft = 0
  end
  if old < 35 then
    -- Define build costs for rooms once again.
    local cfg_objects = self.world.map.level_config.objects
    local cfg_rooms = self.world.map.level_config.rooms
    for _, room in ipairs(TheApp.rooms) do
      -- Sum up the build cost of the room
      local build_cost = cfg_rooms[room.level_config_id].Cost
      for name, no in pairs(room.objects_needed) do
        -- Add cost for this object.
        build_cost = build_cost + cfg_objects[TheApp.objects[name].thob].StartCost * no
      end
      -- Now define the total build cost for the room.
      self.research.research_progress[room] = {
        build_cost = build_cost,
      }
    end
  end
  if old < 39 then
    self.acc_heating = 0
  end
  if old < 40 then
    self.statistics = {}
    self.money_in = 0
    self.money_out = 0
  end
  if old < 41 then
    self.boiler_can_break = true
  end

  if old < 45 then
    self.num_explosions = 0
    self.num_vips = 0
  end

  if old < 50 then
    self.num_vips_ty = 0
    self.pleased_vips_ty = 0
    self.num_cured_ty = 0
    self.not_cured_ty = 0
    self.num_visitors_ty = 0
  end

  if old < 52 then
    self:initOwnedPlots()
    self.handymanTasks = {}
  end

  if old < 54 then
    local current = self.research.research_policy.specialisation.current
      if current and not current.dummy and not current.thob and not current.drug then
        for _, disease_entry in pairs(self.disease_casebook) do
        if disease_entry.concentrate_research then
          self.research:concentrateResearch(disease_entry.disease.id)
          self.research:concentrateResearch(disease_entry.disease.id)
        end
      end
    end
  end

  if old < 56 then
    self.research_dep_built = false
  end
  if old < 84 then
    self.vip_declined = 0
  end

  if old < 88 then
    self.future_epidemics_pool = {}
    self.concurrent_epidemic_limit = self.world.map.level_config.gbv.EpidemicConcurrentLimit or 1
  end

  if old < 107 then
    self.reception_desks = nil
  end

  if old < 109 then
    -- price distortion
    self.under_priced_threshold = -0.4
    self.over_priced_threshold = 0.3
  end

  if old < 111 then
    self.initial_grace = nil
  end

  if old < 114 then
    self.ratholes = {}
  end

  if old < 131 then
    self.autopsy_discovered = nil
    self.discover_autopsy_risk = nil
  end

  if old < 140 then
    self.has_impressive_reputation = self.reputation_above_threshold and true or false
    self.reputation_above_threshold = nil
    self:updateReputation() -- Setup 'has_impressive_reputation'
  end

  if old < 142 then
    self.disasterless_days = self:daysUntilNextDisaster()

    self.heating = {
      radiator_heat = self.radiator_heat or 0.5,
      saved_radiator_heat = self.curr_setting or 0.5,
      boiler_repair_count = self.boiler_countdown or 0,
      heating_broke = self.heating_broke or false
    }
    self.radiator_heat = nil
    self.curr_setting = nil
    self.boiler_countdown = nil
    self.boiler_can_break = nil -- Equivalent to self.opened.
    self.heating_broke = nil
  end

  if old < 143 and new >= 143 then
    if self:isPlayerHospital() then
      setmetatable(self, PlayerHospital._metatable)
    end

    -- To avoid recursion, apply the remaining changes asif the game was
    -- started from version 143.
    self:afterLoad(143, new)
    return
  end

  if old < 146 then
    self.staff_room_msg = nil
    self.toilet_msg = nil
    self.bench_msg = nil
    self.warmth_msg = nil
    self.thirst_msg = nil
    self.seating_warning = nil
    self.cash_msg = nil
  end

  if old < 147 then
    self.patientcount = nil
    self.receptionist_msg = nil
  end
  if old < 148 then
    self.msg_counter = nil
  end
  if old < 152 then
    -- If old save has an emergency fax, or emergency active, of an undiscovered disease
    -- make the disease discovered to prevent crashing (see #1754, #1799)
    local em = self.emergency
    if em and not self.disease_casebook[em.disease.id].discovered then
      self.research:discoverDisease(em.disease)
    end
  end

  if old < 154 then
    -- We now use one table for our room discovery
    self.room_discoveries = {}
    -- Get the level start available rooms
    local avail_rooms = self.world:getAvailableRooms()
    for _, avail_room in ipairs(avail_rooms) do
      self.room_discoveries[avail_room.room.id] = {
        room = avail_room.room,
        is_discovered = avail_room.is_discovered or false
      }
    end
    -- Has the player discovered rooms since?
    for _, room_new in pairs(self.room_discoveries) do
      if self.discovered_rooms[room_new.room] then -- old system used rooms as keys
        room_new.is_discovered = true
      end
    end
    -- Clear old variables
    self.discovered_rooms = nil
    self.undiscovered_rooms = nil
  end

  if old < 155 then
    self.overdraft_interest_rate = self.interest_rate + 0.02
  end
  if old < 159 then
    self.receptionist_msg = nil
  end

  if old < 167 then
    -- Count tile objects of this hospital from scratch.
    self.tile_object_counts = {
      extinguisher = 0,
      radiator = 0,
      plant = 0,
      reception_desk = 0,
      bench = 0,
      general = 0,
    }
    local width, height = self.world.map.th:size()
    for x = 1, width do
      for y = 1, height do
        local objects = self.world:getObjects(x, y)
        if objects then
          for _, object in ipairs(objects) do
            if object.hospital == self then
              self:addTileObject(object.object_type.count_category)
            end
          end
        end
      end
    end
  end

  if old < 169 then
    -- AIHospital previously did not have a cheats instance, now it should
    if not self.hosp_cheats then self.hosp_cheats = Cheats(self) end
    -- Move toggle cheat triggers to Cheats
    self.hosp_cheats.active_cheats = {}
    self.hosp_cheats.active_cheats["spawn_rate_cheat"] = self.spawn_rate_cheat
    self.spawn_rate_cheat = nil
  end
  if old < 243 then
    self:buildReceptionDesksCache()
  end
  if old < 268 then
    self.population = nil
    self.spawn_attempts = 0
    self.num_visitors_tm = 0
    self.num_visitors_pm = 0
  end
  if old < 269 then
    self.current_inflation = (1 + self.inflation_rate) ^ (self.world.game_date:year() - 1)
  end
  if old < 271 then
    -- Reputation became a rating calculated from accumulated credit and weight.
    -- Rebuild each accounting from the rating it was showing, at the scale its
    -- own history implies.
    local outcomes = (self.num_cured or 0) + (self.not_cured or 0)
      + (self.num_deaths or 0)
    local credit, weight = ReputationAccount.accountingForRating(self.reputation, outcomes)
    self.reputation_account = ReputationAccount(credit, weight)

    for _, casebook in pairs(self.disease_casebook) do
      -- A disease counts its own outcomes, and a pseudo disease has none.
      if casebook.reputation then
        local seen = (casebook.recoveries or 0) + (casebook.turned_away or 0)
        local disease_credit, disease_weight =
            ReputationAccount.accountingForRating(casebook.reputation, seen)
        casebook.reputation_account = ReputationAccount(disease_credit, disease_weight)
      else
        casebook.reputation_account = nil
      end
    end
    self.reputation = nil
    self:updateReputation()
  end
  if old < 274 then
    self.staff_happiness = {}
    self.patient_happiness = {}
  end
  if old < 275 then
    self.emergency_count = 0
    self.emergency_cured = 0
    self.emergency_visitors = 0
  end
  if old < 276 then
    self.insurance_paid = {{}, {}, {}}
  end

  -- Update other objects in the hospital (added in version 106).
  if self.epidemic then self.epidemic:afterLoad(old, new) end
  for _, future_epidemic in ipairs(self.future_epidemics_pool) do
    future_epidemic:afterLoad(old, new)
  end
  self.research:afterLoad(old, new)
end

--! Count the number of patients in the hospital.
--!param max_count (optional integer) If provided, non-negative maximum count to return.
--!return The number of patients in the hospital, at most max_count is returned if provided.
function Hospital:countPatients(max_count)
  local count = 0
  for _, patient in ipairs(self.patients) do
    -- Only count patients that are in the hospital.
    local tx, ty = patient.tile_x, patient.tile_y
    if tx and ty and self:isInHospital(tx, ty) then
      count = count + 1
      if max_count ~= nil and count >= max_count then break end
    end
  end
  return count
end

--! Count number of sitting and standing patients in the hospital.
--!return (integer, integer) Number of sitting and number of standing patient in the hospital.
function Hospital:countSittingStanding()
  local numberSitting = 0
  local numberStanding = 0
  for _, patient in ipairs(self.patients) do
    local pat_action = patient:getCurrentAction()
    if pat_action.name == "idle" and not patient:getRoom() then
      numberStanding = numberStanding + 1
    elseif pat_action.name == "use_object" and pat_action.object.object_type.id == "bench" then
      numberSitting = numberSitting + 1
    end
  end
  return numberSitting, numberStanding
end

--! Called each tick, also called 'hours'. Check hours_per_day in
--! date.lua to see how many times per day this is.
function Hospital:tick()
  -- Add some random background sounds, ringing phones, coughing, belching etc.
  --
  -- TODO: Background noises of other hospitals are heard in multi-player,
  -- TODO: decide where this should go.
  if math.random(1, 100) == 3 then
    -- Wait until there are some patients in the hospital and a room, otherwise you
    -- will wonder who is coughing or who is the receptionist telephoning!
    -- Opted for gp as you can't run the hospital without one.
    if self:countRoomOfType("gp", 1) > 0 and self:countPatients(3) > 2 then
      local sounds = {
        "ispot001.wav", "ispot002.wav", "ispot003.wav", "ispot004.wav",
        "ispot005.wav", "ispot006.wav", "ispot007.wav", "ispot008.wav",
        "ispot009.wav", "ispot010.wav", "ispot011.wav", "ispot012.wav",
        "ispot013.wav", "ispot014.wav", "ispot015.wav", "ispot016.wav",
        "ispot017.wav", "ispot018.wav", "ispot019.wav", "ispot020.wav",
        "ispot021.wav", "ispot022.wav", "ispot023.wav", "ispot024.wav",
        "ispot025.wav"
      } -- ispot026 and ispot027 are both toilet related sounds.

      local sound_to_play = sounds[math.random(1, #sounds)]
      if TheApp.audio:soundExists(sound_to_play) then
        self.world.ui:playSound(sound_to_play)
      end
    end
  end

  self:manageEpidemics()

  if self.next_month_start then
    self.num_visitors_pm = self.num_visitors_tm
    self.num_visitors_tm = 0
    self.next_month_start = false
  end
end

function Hospital:purchasePlot(plot_number)
  local map = self.world.map
  if map.th:isParcelPurchasable(plot_number, self:getPlayerIndex()) then
    local cost = not self.world.free_build_mode and map:getParcelPrice(plot_number) or 0
    if cost <= self.balance then
      self.world:setPlotOwner(plot_number, self:getPlayerIndex())
      table.insert(self.ownedPlots, plot_number)
      -- Also make sure to apply transparency to the new walls, if required.
      self.world.ui:applyTransparency()
      self:spendMoney(cost, _S.transactions.buy_land, cost)
      return true
    else
      -- Give visual warning that player doesn't have enough $ to build
      self:adviseCannotAffordPlot()
    end
  end
  return false
end

function Hospital:getPlayerIndex()
  -- TODO: In multiplayer, return 2 or 3 or 4
  return 1
end

--! Returns the heliport x and y coordinates or nil if none exist.
--!return (pair of integers, or nil) The x,y position of the tile with the heliport, if it exists.
function Hospital:getHeliportPosition()
  local x, y = self.world.map.th:getHeliportTile(self:getPlayerIndex())
  -- NB: Level 2 has a heliport tile set, but no heliport, so we ensure that
  -- the specified tile is suitable by checking the spawn tile for
  -- passability.
  if y > 0 and self.world.map:getCellFlag(x, y, "passable") then
    return x, y
  end
end

--! Returns the tile on which patients should spawn when getting out of the helicopter.
--!return (pair of integers, or nil) The x,y position to use for spawning emergency patients from the heliport, if available.
function Hospital:getHeliportSpawnPosition()
  local x, y = self:getHeliportPosition()
  if x and y then
    return x, y - 1
  end
end

--[[ Test if a given map tile is part of this hospital.
!param x (integer) The 1-based X coordinate of the tile to test.
!param y (integer) The 1-based Y coordinate of the tile to test.
]]
function Hospital:isInHospital(x, y)
  local flags = self.world.map.th:getCellFlags(x, y)
  return flags.hospital and flags.owner == self:getPlayerIndex()
end

--! Decide how many days the hospital functions within specification.
--!return (int) Number of disaster-free days in the hospital.
function Hospital:daysUntilNextDisaster()
  local disaster_free_days = {300, 200, 150}
  -- Original doesn't use random, see Github #490.
  return disaster_free_days[self.world.map:getDifficulty()] + math.random(1, 21) - 11
end

--! Boiler should break down.
--!param broken_heat (0 or 1) Amount of heat to output due to being broken.
function Hospital:boilerBreakdown(broken_heat)
  local heat_vars = self.heating

  if not self.opened then return end -- Boiler cannot break if hospital is closed.
  if heat_vars.heating_broke then return end -- Still broken, don't break it again.

  local num_radiators = self:countRadiators()
  if num_radiators == 0 then return end -- No radiators, don't bother to break the boiler.

  local num_handyman = self:countStaffOfCategory("Handyman")
  if num_radiators <= 8 * num_handyman then return end -- Enough handyman to maintain the heating system.

  heat_vars.saved_radiator_heat = heat_vars.radiator_heat
  heat_vars.radiator_heat = broken_heat
  heat_vars.boiler_repair_count = math.random(10, 30)
  heat_vars.heating_broke = true

  -- Warn the player of the boiler's breakdown
  self:adviseBoilerBreakdown(broken_heat)
end

--! Boiler broke down and work is done to get it fixed.
function Hospital:_fixBoiler()
  local heat_vars = self.heating

  if not heat_vars.heating_broke then return end -- Not broken, done!

  -- Repair the boiler or radiators, more handy men speeds up repair, see also github #490
  local num_radiators = self:countRadiators()
  local num_handyman = self:countStaffOfCategory("Handyman")
  if num_radiators < 5 * num_handyman then
    heat_vars.boiler_repair_count = heat_vars.boiler_repair_count - 3
  elseif num_radiators < 8 * num_handyman then
    heat_vars.boiler_repair_count = heat_vars.boiler_repair_count - 2
  else
    heat_vars.boiler_repair_count = heat_vars.boiler_repair_count - 1
  end

  if heat_vars.boiler_repair_count <= 0 then
    -- It's fixed, restore previous settings.
    heat_vars.radiator_heat = heat_vars.saved_radiator_heat
    heat_vars.heating_broke = false
    if num_radiators > 0 then
      -- Only tell the player about fix if there is at least one radiator.
      self:giveAdvice({_A.boiler_issue.resolved})
    end
  end
end

--! Spawn a rat emerging from a rathole. It runs to another rathole and vanishes.
--!param hole (table, optional) The hole to emerge from; a random existing
--!  rathole is used when omitted.
--!return (Rat or nil) The spawned rat, or nil if there is no hole to use.
function Hospital:spawnRat(hole)
  hole = hole or (#self.ratholes > 0 and self.ratholes[math.random(1, #self.ratholes)])
  if not hole then return nil end
  local rat = self.world:newEntity("Rat", 1928)
  rat:setTile(hole.x, hole.y)
  rat:setTilePositionSpeed(hole.x, hole.y, 0, 0, 0, 0)
  rat:init(hole.wall)
  return rat
end

--- Check if a rathole is in our current viewport
---@param map Map
---@param hole Rathole Rathole to look for
---@param left number Viewport left by tiles
---@param top number Viewport top by tiles
---@param right number Viewport right by tiles
---@param bottom number Viewport bottom by tiles
local function isRatholeInView(map, hole, left, top, right, bottom)
  if hole.wall ~= "north" and hole.wall ~= "west" then return false end
  local x, y = map:WorldToScreen(hole.x, hole.y)
  return x >= left and x <= right and y >= top and y <= bottom
end

--- Retrieve all wall tiles from a given starting point using Manhattan distance
--- or all wall tiles if no distance is specified
---@param visible_wall boolean If true, get visible walls faces only
---@param start_x number Starting x co-ordinate
---@param start_y number Starting y co-ordinate
---@param look_distance? number How many tiles to look from starting point
---@return table wall_tiles # Found wall tiles from search
function Hospital:getWallTiles(visible_wall, start_x, start_y, look_distance)
  local function findPreferredWall(walls)
    local west_wall

    for _, wall in ipairs(walls) do
      if wall.wall == "north" then
        return wall
      elseif wall.wall == "west" and not west_wall then
        west_wall = wall
      end
    end

    return west_wall
  end
  local map = self.world.map
  local th = map.th
  local wall_tiles = {}

  local min_x = 1
  local max_x = map.width
  local min_y = 1
  local max_y = map.height

  if look_distance then
    min_x = math.max(1, start_x - look_distance)
    max_x = math.min(map.width, start_x + look_distance)
    min_y = math.max(1, start_y - look_distance)
    max_y = math.min(map.height, start_y + look_distance)
  end

  for x = min_x, max_x do
    for y = min_y, max_y do
      local distance

      if look_distance then
        distance = math.abs(x - start_x) +
            math.abs(y - start_y)
      end

      if not look_distance or distance <= look_distance then
        local flags = th:getCellFlags(x, y)

        if self:isInHospital(x, y) and
              flags.roomId == 0 and flags.buildable then
            local walls = self:getWallsAround(x, y)
          local wall
          if #walls > 0 then
            wall = visible_wall and findPreferredWall(walls) or
                walls[math.random(1, #walls)]
          end

          if wall then
            wall_tiles[#wall_tiles + 1] = {
              x = x,
              y = y,
              wall = wall.wall,
              parcel = wall.parcel,
              distance = distance,
            }
          end
        end
      end
    end
  end

  return wall_tiles
end

--- Retrieve all wall tiles not containing a rathole from a given starting
--- point using Manhattan distance or all wall tiles if no distance is specified
---@param visible_only boolean If true, get visible walls faces only
---@param start_x number Starting x co-ordinate
---@param start_y number Starting y co-ordinate
---@param look_distance? number How many tiles to look from starting point
---@return table available_tiles # Found wall tiles from search
function Hospital:_getWallTilesWithoutRathole(visible_only, start_x, start_y, look_distance)
  local function hasRathole(ratholes, hole)
    for _, rathole in ipairs(ratholes) do
      if rathole.x == hole.x and
          rathole.y == hole.y and
          rathole.wall == hole.wall then
        return true
      end
    end

    return false
  end

  local wall_tiles =
      self:getWallTiles(visible_only, start_x, start_y, look_distance)
  local available_tiles = {}

  for _, wall_tile in ipairs(wall_tiles) do
    if not hasRathole(self.ratholes, wall_tile) then
      available_tiles[#available_tiles + 1] = wall_tile
    end
  end

  return available_tiles
end

--- Find visible corridor wall tiles inside the hospital that are suitable for
--- ratholes, nearest to the centre of the current view first.
---@param count integer Maximum number of tiles to return.
---@param left number Left edge of the current view in map screen coordinates.
---@param top number Top edge of the current view in map screen coordinates.
---@param right number Right edge of the current view in map screen coordinates.
---@param bottom number Bottom edge of the current view in map screen coordinates.
---@return table result # (list of {x, y, wall, parcel}) Up to 'count' suitable tiles.
function Hospital:_findTilesForRatholesNearestViewport(count, left, top, right, bottom)
  local map = self.world.map
  local candidates = {}
  local centre_x = (left + right) / 2
  local centre_y = (top + bottom) / 2

  for _, hole in ipairs(self:_getWallTilesWithoutRathole(true)) do
    if isRatholeInView(
        map, hole, left, top, right, bottom) then
      local screen_x, screen_y =
          map:WorldToScreen(hole.x, hole.y)

      hole.distance = (screen_x - centre_x) ^ 2 +
          (screen_y - centre_y) ^ 2

      candidates[#candidates + 1] = hole
    end
  end

  table.sort(candidates, function(a, b)
    return a.distance < b.distance
  end)

  local result = {}

  for i = 1, math.min(count, #candidates) do
    candidates[i].distance = nil
    result[i] = candidates[i]
  end

  return result
end

--- Debug helper: ensure two visible ratholes exist, then spawn a rat from one.
---@param left number Left edge of the current view in map screen coordinates.
---@param top number Top edge of the current view in map screen coordinates.
---@param right number Right edge of the current view in map screen coordinates.
---@param bottom number Bottom edge of the current view in map screen coordinates.
function Hospital:makeDebugRat(left, top, right, bottom)
  local visible_holes = {}
  for _, hole in ipairs(self.ratholes) do
    if isRatholeInView(self.world.map, hole, left, top, right, bottom) then
      visible_holes[#visible_holes + 1] = hole
    end
  end

  local emerge_hole
  local needed = math.max(0, 2 - #visible_holes)
  for _, tile in ipairs(self:_findTilesForRatholesNearestViewport(needed, left, top, right, bottom)) do
    self:addRathole(tile.x, tile.y, tile.wall, tile.parcel)
    local hole = self.ratholes[#self.ratholes]
    visible_holes[#visible_holes + 1] = hole
    emerge_hole = emerge_hole or hole
  end
  -- No visible hole was found or created: bail out rather than letting
  -- spawnRat() fall back to a random, possibly off-screen, rathole.
  if #visible_holes == 0 then return end
  emerge_hole = emerge_hole or visible_holes[math.random(1, #visible_holes)]
  self:spawnRat(emerge_hole)
end

--! Total number of tiles across the hospital's owned plots, used to scale rat
-- activity with hospital size.
--!return (integer) The owned tile count.
function Hospital:getOwnedTileCount()
  local map = self.world.map
  local tiles = 0
  for _, plot in ipairs(self.ownedPlots) do
    tiles = tiles + map:getParcelTileCount(plot)
  end
  return tiles
end

--- Retrieve how many rats are currently in the hospital
---@return number count # Number found
function Hospital:_countActiveRats()
  local count = 0
  for _, entity in ipairs(self.world.entities) do
    if class.is(entity, Rat) then count = count + 1 end
  end
  return count
end

--- Check a hospital has at least two ratholes to complete a route
function Hospital:_hasRatholeRoute()
  local first = self.ratholes[1]
  if not first then return false end
  for i = 2, #self.ratholes do
    local hole = self.ratholes[i]
    if hole.x ~= first.x or hole.y ~= first.y then return true end
  end
  return false
end

-- Rats appear even in a spotless hospital, and more often as it gets littered.
-- The daily spawn chance and the cap on simultaneous rats both scale with the
-- size of the hospital.
local base_rat_spawn_chance = 0.05 -- daily chance in a clean hospital
local litter_rat_spawn_chance = 0.5 -- extra chance at full litter
local tiles_per_rat = 200 -- hospital tiles allowed per simultaneous rat

--- Daily update of spawned rats (if any)
function Hospital:_dailyUpdateRats()
  local max_rats = math.max(1, math.floor(self:getOwnedTileCount() / tiles_per_rat))
  if self:_countActiveRats() >= max_rats then return end

  local litter = self.world.map.th:getLitterFraction(self:getPlayerIndex())
  if math.random() < base_rat_spawn_chance + litter * litter_rat_spawn_chance then
    -- Clean hospitals normally have no ratholes. Add only enough for a rat to
    -- run between real holes when a spawn attempt succeeds.
    for _ = 1, 2 do
      if self:_hasRatholeRoute() then break end
      self:_dailyUpdateRatholes(#self.ratholes + 1)
    end
    if self:_hasRatholeRoute() then
      self:spawnRat()
    end
  end
end

--- Daily update of the ratholes.
--- Each day, the maximum of one rathole will be spawned.
---@param minimum_holes number Number of holes requested to exist
function Hospital:_dailyUpdateRatholes(minimum_holes)
  local map = self.world.map
  local th = map.th

  local wanted_holes = math.max(minimum_holes or 0,
      math.round(th:getLitterFraction(self:getPlayerIndex()) * 200))
  local difference = wanted_holes - #self.ratholes
  if difference <= 0 then return false end
  -- Not enough holes.
  --[[
  Rathole chance calculations:
  The more ratholes wanted vs actual, the higher chance one is made.

  Using 3 ^ difference, with baseline at 3% once a hole is wanted:
  1 - 5 extra holes: 3%
  6     ''    ''   : 4.45%
  7     ''    ''   : 13.35%
  8     ''    ''   : 40.05%
  9     ''    ''   : 100% (capped)
  ]]--
  local map_size = map.width * map.height
  local chance_baseline = 500
  local rathole_chance = 3 ^ difference
  rathole_chance = math.max(chance_baseline, rathole_chance)
  local roll = math.random(1, map_size)

  if roll > rathole_chance then return false end
  -- Try to find a new spot of a wall in a corridor, near a randomly placed litter.
  local litters = self.world:getAllLitter(self)
  if #litters == 0 then return false end
  local random_litter = litters[math.random(1, #litters)]
  local possible_holes = self:_getWallTilesWithoutRathole(false, random_litter.tile_x, random_litter.tile_y, 5)
  -- There is a chance we did not hit any walls, so no hole will be made
  if #possible_holes == 0 then return false end
  local chosen_hole = possible_holes[math.random(1, #possible_holes)]
  self:addRathole(
      chosen_hole.x, chosen_hole.y,
      chosen_hole.wall, chosen_hole.parcel)
  return true
end

-- Called at the end of each day.
function Hospital:onEndDay()
  local pay_this = self.loan*self.interest_rate/365 -- No leap years
  self.acc_loan_interest = self.acc_loan_interest + pay_this
  self.research:researchCost()

  self.show_progress_screen_warnings = math.random(1, 3) -- used in progress report to limit warnings
  if self.balance < 0 then
    local overdraft_interest = self.overdraft_interest_rate
    local overdraft = math.abs(self.balance)
    local overdraft_payment = (overdraft*overdraft_interest)/365
    self.acc_overdraft = self.acc_overdraft + overdraft_payment
  end

  self:_fixBoiler() -- Boiler always needs work (especially if broken).

  -- Do we have a disaster?
  self.disasterless_days = self.disasterless_days - 1
  if self.disasterless_days <= 0 then
    self.disasterless_days = self:daysUntilNextDisaster()

    local disaster_type = math.random(1, 3) -- TODO: Set to 3 until the vomit wave is implemented.
    -- disaster_type == 1 is for skipping the disaster, nothing happens.
    if disaster_type == 2 then
      self:boilerBreakdown(1) -- max heat
    elseif disaster_type == 3 then
      self:boilerBreakdown(0) -- min heat
    end
    -- TODO: Implement vomit wave disaster for disaster_type == 4
  end

  -- Calculate heating cost daily.  Divide the monthly cost by the number of days in that month
  local num_radiators = self:countRadiators()
  local heating_costs = (self.heating.radiator_heat * 10 * num_radiators * 7.50) / self.world:date():lastDayOfMonth()
  self.acc_heating = self.acc_heating + heating_costs

  if self:isPlayerHospital() then
    self:_dailyUpdateRatholes()
    self:_dailyUpdateRats()
  end
end

-- Called at the end of each month.
function Hospital:onEndMonth()
  -- Spend wages
  local wages = 0
  for _, staff in ipairs(self.staff) do
    wages = wages + staff.profile.wage
  end
  if wages ~= 0 then
    self:spendMoney(wages, _S.transactions.wages)
  end
  -- Pay heating costs
  if math.round(self.acc_heating) > 0 then
    self:spendMoney(math.round(self.acc_heating), _S.transactions.heating)
    self.acc_heating = 0
  end
  -- Pay interest on loans
  if math.round(self.acc_loan_interest) > 0 then
    self:spendMoney(math.round(self.acc_loan_interest), _S.transactions.loan_interest)
    self.acc_loan_interest = 0
  end
  -- Pay overdraft charges
  if math.round(self.acc_overdraft) > 0 then
    self:spendMoney(math.round(self.acc_overdraft), _S.transactions.overdraft)
    self.acc_overdraft = 0
  end
  -- Pay research costs
  if math.round(self.acc_research_cost) > 0 then
    self:spendMoney(math.round(self.acc_research_cost), _S.transactions.research)
    self.acc_research_cost = 0
  end
  -- add to score each month
  -- rate varies on some performance factors i.e. reputation above 500 increases the score
  -- and the number of deaths will reduce the score.
  local sal_inc = self.salary_incr / 10
  local sal_mult = (self.reputation - 500) / (self.num_deaths + 1) -- added 1 so that you don't divide by 0
  local month_incr = sal_inc + sal_mult
  -- To ensure that you can't receive less than 50 or
  -- more than 300 per month
  if month_incr < self.sal_min then
    month_incr = self.sal_min
  elseif month_incr > self.salary_incr then
    month_incr = self.salary_incr
  end
  self.player_salary = self.player_salary + math.ceil(month_incr)

  self:payInsuranceCompanies()

  -- Check for equipment getting available
  self.research:checkAutomaticDiscovery(self.world:date():monthOfGame())

  -- Add some interesting statistics.
  local newMonth = self.world:date():monthOfGame() + 1
  self.statistics[newMonth] = {
    money_in = self.money_in,
    money_out = self.money_out,
    wages = wages,
    balance = self.balance,
    visitors = self.num_visitors,
    cures = self.num_cured,
    deaths = self.num_deaths,
    reputation = self.reputation,
  }
  self.money_in = 0
  self.money_out = 0
  self.next_month_start = true
  self.staff_happiness[self.world:date():monthOfGame()] = self:getAverageStaffAttribute("happiness", 0)
end

--! Returns whether this hospital is controlled by a real person or not.
function Hospital:isPlayerHospital()
  return self == self.world:getLocalPlayerHospital()
end

--! Does the hospital have a reception desk
--!param is_staffed (bool) Does the desk need to be staffed
--!return (bool) Whether there is a reception desk in the hospital.
function Hospital:hasReceptionDesk(is_staffed)
  return not not self:getReceptionDesks(is_staffed)[1]
end

--! Fetches a list of all reception desks
--!param is_staffed (bool) Do the desks need to be staffed
--!return (table) A list of relevant desks
function Hospital:getReceptionDesks(is_staffed)
  return is_staffed and self.staffed_reception_desks or self.reception_desks
end

--! Collect the reception desks in the hospital into a list for the above function
function Hospital:buildReceptionDesksCache()
  local reception_desks, staffed_desks = {}, {}
  for _, obj_list in pairs(self.world.objects) do
    for _, obj in ipairs(obj_list) do
      if obj.hospital == self and obj.object_type.id == "reception_desk" and
          not obj.picked_up then
        reception_desks[#reception_desks + 1] = obj
        if obj.receptionist or obj.reserved_for then
          staffed_desks[#staffed_desks + 1] = obj
        end
      end
    end
  end
  self.staffed_reception_desks = staffed_desks
  self.reception_desks = reception_desks
end

--- Called at the end of the year to collect annual trophies and awards.
--- These include strings that may be shown in the Annual Report
--- Reputation and money are given after the report is closed.
function Hospital:collectTrophies()
  if not self:isPlayerHospital() then return end -- Remove this for AI hospitals
  self.trophy_won_amount = 0 -- Money
  self.award_won_amount = 0 -- Money
  self.rep_amount = 0 -- Reputation

  -- How many trophies and awards the player got this year.
  self.trophies = {}
  self.awards = {}

  -- Check which awards and trophies the hospital gets.
  -- Most of them are always available to earn. Others may not have been in the
  -- original game, and are only enabled with the enable extra awards setting.
  local prices = self.world.map.level_config.awards_trophies
  if prices and prices.TrophyMayorBonus then
    self:_checkTrophies(prices)
    self:_checkAwards(prices)
    if self.world.app.config.enable_extra_awards then
      self:_checkExtraTrophies(prices)
      self:_checkExtraAwards(prices)
    end
  end
end

---@param text string The text to show as motivation.
---@param award_type "reputation" | "money"
---@param amount integer How much the player got/lost.
function Hospital:addTrophy(text, award_type, amount)
  self.trophies[#self.trophies + 1] = {text = text, award_type = award_type, amount = amount}
end

---@param text string The text to show as motivation.
---@param award_type "reputation" | "money"
---@param amount integer How much the player got/lost.
function Hospital:addAward(text, award_type, amount)
  self.awards[#self.awards + 1] = {text = text, award_type = award_type, amount = amount}
end

--- Finds out which trophies the player should be given this year.
--- @param prices table<string, integer>
--- @private
function Hospital:_checkTrophies(prices)
  local anybody_cured = self.num_cured_ty > 1
  -- Coke sales
  if self.sodas_sold > prices.CansofCoke then
    -- Bonus
    self:addTrophy(_S.trophy_room.sold_drinks.trophies[math.random(1, 3)], "money", prices.CansofCokeBonus)
    self.trophy_won_amount = self.trophy_won_amount + prices.CansofCokeBonus
  end
  -- Impressive VIP visits
  if anybody_cured and self.num_vips_ty > 0 and self.pleased_vips_ty == self.num_vips_ty then
    -- Bonus
    local win_value = (prices.TrophyMayorBonus * self.pleased_vips_ty) + math.random(1, 5)
    self:addTrophy(_S.trophy_room.happy_vips.trophies[math.random(1, 3)], "reputation", win_value)
    self.rep_amount = self.rep_amount + win_value
  end
  -- Impressive Reputation in the year (above a threshold throughout the year)
  if anybody_cured and self.has_impressive_reputation then
    -- Bonus
    self:addTrophy(_S.trophy_room.consistant_rep.trophies[math.random(1, 2)], "money", prices.TrophyReputationBonus)
    self.trophy_won_amount = self.trophy_won_amount + prices.TrophyReputationBonus
  end
  -- Everyone treated successfully, no deaths, or around a 100% Cure rate in the year
  if anybody_cured and self.num_deaths_this_year == 0 and self.not_cured_ty == 0 then
    -- Bonus
    self:addTrophy(_S.trophy_room.all_cured.trophies[math.random(1, 2)], "money", prices.TrophyAllCuredBonus)
    self.trophy_won_amount = self.trophy_won_amount + prices.TrophyAllCuredBonus
  elseif anybody_cured and self.num_deaths_this_year == 0 then
    -- Bonus
    self:addTrophy(_S.trophy_room.no_deaths.trophies[math.random(1, 3)], "money", prices.TrophyDeathBonus)
    self.trophy_won_amount = self.trophy_won_amount + prices.TrophyDeathBonus
  elseif anybody_cured and self.num_cured_ty > (self.not_cured_ty * 0.9) then
    -- Bonus
    self:addTrophy(_S.trophy_room.many_cured.trophies[math.random(1, 3)], "money", prices.TrophyCuresBonus)
    self.trophy_won_amount = self.trophy_won_amount + prices.TrophyCuresBonus
  end
end

--- Finds out which awards the player should be given this year.
--- @param prices table<string, integer>
--- @private
function Hospital:_checkAwards(prices)
  local anybody_cured = self.num_cured_ty > 1
  -- Reputation
  if anybody_cured and self.reputation > prices.ReputationAward then
    -- Bonus
    self:addAward(_S.trophy_room.high_rep.awards[math.random(1, 2)], "money", prices.AwardReputationBonus)
    self.award_won_amount = self.award_won_amount + prices.AwardReputationBonus
  elseif self.reputation < prices.ReputationPoor then
    -- Penalty
    self:addAward(_S.trophy_room.high_rep.penalty[math.random(1, 2)], "money", prices.AwardReputationPenalty)
    self.award_won_amount = self.award_won_amount + prices.AwardReputationPenalty
  end

  -- Hospital Value
  if anybody_cured and self.value > prices.HospValueAward then
    -- Bonus
    local win_value = prices.HospValueBonus * math.random(1, 15)
    self:addAward(_S.trophy_room.hosp_value.awards[1], "reputation", win_value)
    self.rep_amount = self.rep_amount + win_value
  elseif self.value < prices.HospValuePoor then
    -- Penalty
    local lose_value = prices.HospValuePenalty * math.random(1, 15)
    self:addAward(_S.trophy_room.hosp_value.penalty[1], "reputation", lose_value)
    self.rep_amount = self.rep_amount + lose_value
  end

  -- Should these next few be linked so that you can only get one or should you get more than one if you met the targets?

  -- Cures
  if anybody_cured and self.num_cured_ty > prices.CuresAward then
    -- Bonus
    self:addAward(_S.trophy_room.many_cured.awards[math.random(1, 2)], "money", prices.CuresBonus)
    self.award_won_amount = self.award_won_amount + prices.CuresBonus
  elseif self.num_cured_ty < prices.CuresPoor then
    -- Penalty
    self:addAward(_S.trophy_room.many_cured.penalty[math.random(1, 2)], "money", prices.CuresPenalty)
    self.award_won_amount = self.award_won_amount + prices.CuresPenalty
  end

  -- Deaths
  if anybody_cured and self.num_deaths_this_year == 0 and self.not_cured_ty == 0 then
    -- Bonus
    self:addAward(_S.trophy_room.no_deaths.awards[1], "money", prices.AllCuresBonus)
    self.award_won_amount = self.award_won_amount + prices.AllCuresBonus
  elseif anybody_cured and self.num_deaths_this_year < prices.DeathsAward then
    -- Bonus
    self:addAward(_S.trophy_room.no_deaths.awards[math.random(1, 2)], "money", prices.DeathsBonus)
    self.award_won_amount = self.award_won_amount + prices.DeathsBonus
  elseif self.num_deaths_this_year > prices.DeathsPoor then
    -- Penalty
    self:addAward(_S.trophy_room.no_deaths.penalty[math.random(1, 2)], "money", prices.DeathsPenalty)
    self.award_won_amount = self.award_won_amount + prices.DeathsPenalty
  end

  -- Cures v Deaths
  -- This value is not really a ratio since the level files cannot contain decimal values.
  local cure_ratio = 100
  if self.num_deaths_this_year > 0 then
    cure_ratio = self.num_cured_ty / self.num_deaths_this_year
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

--- Finds out which extra trophies the player should be given this year.
--- @param prices table<string, integer>
--- @private
function Hospital:_checkExtraTrophies(prices)
  -- Staff happiness
  local sh_score = 0
  local sh_count, sh_total = 0, 0
  for _, month in pairs(self.staff_happiness) do
    if month > 0 then
       sh_count = sh_count + 1
       sh_total = sh_total + month
    end
  end
  if sh_count > 0 then sh_score = sh_total / sh_count * 100
    if sh_score > prices.TrophyStaffHappiness then
      self:addTrophy(_S.trophy_room.happy_staff.trophies[math.random(1, 3)], "money", prices.TrophyStaffHappinessBonus)
      self.trophy_won_amount = self.trophy_won_amount + prices.TrophyStaffHappinessBonus
    end
  end
  self.sh_score = sh_score
end

--- Finds out which extra awards the player should be given this year.
--- @param prices table<string, integer>
--- @private
function Hospital:_checkExtraAwards(prices)
  -- Happiness
  -- Staff happiness
  local sh_score = self.sh_score
  if sh_score > 0 then
    if sh_score > prices.StaffHappinessAward then
      self:addTrophy(_S.trophy_room.happy_staff.awards[math.random(1, 2)], "money", prices.AwardStaffHappinessBonus)
      self.trophy_won_amount = self.trophy_won_amount + prices.AwardStaffHappinessBonus
    elseif sh_score < prices.StaffHappinessPoor then
      self:addTrophy(_S.trophy_room.happy_staff.penalty[1], "money", prices.AwardStaffHappinessPenalty)
      self.trophy_won_amount = self.trophy_won_amount + prices.AwardStaffHappinessPenalty
    end
  end
  -- Patient happiness is measured on despawn, on death, and all current patients
  local ph_count, ph_total = 0, 0
  for _, measure in pairs(self.patient_happiness) do
    ph_count = ph_count + 1
    ph_total = ph_total + measure
  end
  for _, p in pairs(self.patients) do
    ph_count = ph_count + 1
    ph_total = ph_total + p:getAttribute("happiness")
  end
  if ph_count > 0 then
    local ph_score = ph_total / ph_count * 100
    if ph_score > prices.PeepHappinessAward then
      self:addTrophy(_S.trophy_room.happy_patients.awards[math.random(1, 2)], "money", prices.PeepHappinessBonus)
      self.trophy_won_amount = self.trophy_won_amount + prices.PeepHappinessBonus
    elseif ph_score < prices.PeepHappinessPoor then
      self:addTrophy(_S.trophy_room.happy_patients.penalty[math.random(1, 2)], "money", prices.PeepHappinessPenalty)
      self.trophy_won_amount = self.trophy_won_amount + prices.PeepHappinessPenalty
    end
  end
end

--! Called at the end of each year, after annual report is closed
function Hospital:onEndYear()
  self.sodas_sold = 0
  self.num_vips_ty = 0
  self.pleased_vips_ty = 0
  self.num_cured_ty = 0
  self.not_cured_ty = 0
  self.num_visitors_ty = 0
  self.num_deaths_this_year = 0
  self.patient_happiness = {}

  self.has_impressive_reputation = true
  self:updateReputation() -- Reset self.has_impressive_reputation

  -- On third year of level 3 there is the large increase to salary
  -- this will replicate that. TODO: check other levels above 5 to
  -- see if there are other large increases.
  if self.world:date():year() == 3 and self.world.map.level_number == 3 then
    -- adds the extra to salary in level 3 year 3
    self.player_salary = self.player_salary + math.random(8000,20000)
  end
  self.current_inflation = self.current_inflation * (1 + self.inflation_rate)
end

--! After the Annual Report is closed, apply the won/lost values.
function Hospital:applyTrophies()
  if not self:isPlayerHospital() then return end -- Remove this for AI hospitals
  if self.trophy_won_amount ~= 0 then
    self:receiveMoney(self.trophy_won_amount, _S.transactions.eoy_trophy_bonus)
  end
  if self.award_won_amount ~= 0 then
    self:receiveMoney(self.award_won_amount, _S.transactions.eoy_bonus_penalty)
  end
  if self.rep_amount ~= 0 then
    self:changeReputationByPoints(math.floor(self.rep_amount))
  end
end

-- Creates complete emergency with patients, what disease they have, what's needed
-- to cure them and the fax.
--!return (optional string) Textual reason for failure, else nil
function Hospital:createEmergency(emergency)
  local random_disease = self.world.available_diseases[math.random(1, #self.world.available_diseases)]
  local disease = TheApp.diseases[random_disease.id]
  local number = math.random(2, disease.emergency_number)
  if self:getHeliportSpawnPosition() and self:hasReceptionDesk(true) then
    if not emergency then
      -- Create a random emergency if parameters are not specified already.
      emergency = {
        disease = disease,
        victims = number,
        bonus = 1000,
        percentage = 0.75,
        killed_emergency_patients = 0,
        cured_emergency_patients = 0,
      }
    end

    -- If disease chosen isn't discovered, cancel emergency
    if not self.disease_casebook[emergency.disease.id].discovered then
      return "undiscovered_disease"
    end

    self.emergency = emergency
    self:makeEmergencyStartFax()
    return -- successfully created
  end
  return "no_heliport"
end

-- Called when the timer runs out during an emergency or when all emergency patients are cured or dead.
function Hospital:resolveEmergency()
  local emer = self.emergency
  local rescued_patients = emer.cured_emergency_patients
  for _, patient in ipairs(self.emergency_patients) do
    if patient and not patient.cured and not patient.dead
        and not patient.going_home then
      patient:setToDying()
    end
  end
  local total = emer.victims
  local max_bonus = emer.bonus * total
  local emergency_success = rescued_patients/total >= emer.percentage
  local earned = 0
  if emergency_success then
    earned = emer.bonus * rescued_patients
  end
  self:makeEmergencyEndFax(rescued_patients, total, max_bonus, earned)
  if emergency_success then -- Reputation increased
    self:reputationEvent(ReputationAccount.event_emergency_won, emer.disease)
    self:receiveMoney(earned, _S.transactions.emergency_bonus)
  else -- Too few rescued, reputation hit
    -- The hit is a rate per casualty that was not rescued, rather than one
    -- figure for the emergency as a whole.
    self:reputationEvent(ReputationAccount.event_emergency_lost,
        emer.disease, total - rescued_patients)
  end
  -- Increment counts for EndConditions
  self.emergency_count = self.emergency_count + 1
  self.emergency_cured = self.emergency_cured + rescued_patients
  self.emergency_visitors = self.emergency_visitors + total

  self.world:nextEmergency()
end

--! Determine if all of the patients in the emergency have been cured or killed.
--! If they have end the emergency timer.
function Hospital:checkEmergencyOver()
  local killed = self.emergency.killed_emergency_patients
  local cured = self.emergency.cured_emergency_patients
  if killed + cured >= self.emergency.victims then
    local window = self.world.ui:getWindow(UIWatch)
    if window then
      window:onCountdownEnd()
    end
  end
end

--[[ Creates a new epidemic by creating a new contagious patient with
 a random disease - this is NOT typically how epidemics are started (mainly for cheat use)
 see @Hospital:determineIfContagious() to see how epidemics are typically started]]
function Hospital:spawnContagiousPatient()
  --[[ Gets the available non-visual disease in the current world
    @return non_visuals (table) table of available non-visual diseases or
      false if the patient cannot be spawned.
    @return message (optional string) The error message that may be caused by using cheats.]]
  if self.epidemics_disabled then return false, _S.misc.epidemics_off end

  local function get_available_contagious_diseases()
    local contagious = {}
    for _, disease in ipairs(self.world.available_diseases) do
      if disease.contagious then
          contagious[#contagious + 1] = disease
      end
    end
    return contagious
  end

  if self:hasReceptionDesk(true) then
    local patient = self.world:newEntity("Patient", 2, 1)
    local contagious_diseases = get_available_contagious_diseases()
    if #contagious_diseases > 0 then
      local disease = contagious_diseases[math.random(1,#contagious_diseases)]
      patient:setDisease(disease)
      --Move the first patient closer (FOR TESTING ONLY)
      local x,y = self:getHeliportSpawnPosition()
      if not x then
        local spawn_point = self.world.spawn_points[math.random(1, #self.world.spawn_points)]
        x, y = spawn_point.x, spawn_point.y
      end
      patient:setTile(x,y)
      patient:setHospital(self)
      self:addToEpidemic(patient)
    else
      return false, _S.misc.epidemic_no_diseases
    end
  else
    return false, _S.misc.epidemic_no_receptionist
  end
end

function Hospital:countEpidemics()
  -- Count the current epidemic if it exists
  local epidemic_count = self.epidemic and 1 or 0
  epidemic_count = epidemic_count + #self.future_epidemics_pool
  return epidemic_count
end

--[[ Make the active epidemic (if exists) and any future epidemics tick. If there
is no current epidemic determines if any epidemic in the pool of future
epidemics can become the active one. Also removes any epidemics from the
future pool which have no infected patients and thus, will have no effect on
the hospital. ]]
function Hospital:manageEpidemics()
  --[[ Can the future epidemic be revealed to the player
  @param future_epidemic (Epidemic) the epidemic to attempt to reveal
  @return true if can be revealed false otherwise (boolean) ]]
  local function can_be_revealed(epidemic)
    return not self.world.ui:getWindow(UIWatch) and
    not self.epidemic and epidemic.ready_to_reveal
  end

  local current_epidemic = self.epidemic
  if(current_epidemic) then
    current_epidemic:tick()
  end

  if self.future_epidemics_pool then
    for i, future_epidemic in ipairs(self.future_epidemics_pool) do
      if future_epidemic:hasNoInfectedPatients() then
        table.remove(self.future_epidemics_pool,i)
      elseif can_be_revealed(future_epidemic) then
        self.epidemic = future_epidemic
        self.epidemic:revealEpidemic()
        table.remove(self.future_epidemics_pool,i)
      else
        future_epidemic:tick()
      end
    end
  end
end

--! Cancel ongoing and future epidemics.
--!param disease (table) Optional, if specified only epidemics of a certain disease
-- will be cancelled.
function Hospital:cancelEpidemics(disease)
  local function cancelEpidemic(epidemic)
    if disease and disease ~= epidemic.disease then return false end
    epidemic:cancelEpidemic()
    return true
  end
  -- Cancel ongoing epidemic
  if self.epidemic ~= nil then
    if cancelEpidemic(self.epidemic) then self.epidemic = nil end
  end
  -- Cancel not revealed epidemics
  if self.future_epidemics_pool then
    local future_epidemics = self.future_epidemics_pool
    for i=#future_epidemics, 1, -1 do
      if cancelEpidemic(future_epidemics[i]) then
        table.remove(self.future_epidemics_pool, i)
      end
    end
  end
end

--[[ Determines if a patient is contagious and then attempts to add them the
 appropriate epidemic if so.
 @param patient (Patient) patient to determine if contagious]]
function Hospital:determineIfContagious(patient)
  if self.epidemics_disabled or patient.is_emergency or not patient.disease.contagious then
    return false
  end
  -- ContRate treated like a percentage with ContRate% of patients with
  -- a disease having the contagious strain
  local level_config = self.world.map.level_config
  local disease = patient.disease
  local contRate = level_config.expertise[disease.expertise_id].ContRate or 0

  -- The patient is potentially contagious as we do not yet know if there
  -- is a suitable epidemic which they can belong to
  local potentially_contagious = contRate > 0 and (math.random(1,contRate) == contRate)
  -- The patient isn't contagious if these conditions aren't passed
  local reduce_months = level_config.gbv.ReduceContMonths or 14
  local reduce_people = level_config.gbv.ReduceContPeepCount or 20
  local date_in_months = self.world:date():monthOfGame()

  if potentially_contagious and date_in_months > reduce_months and
      self.num_visitors > reduce_people then
    self:addToEpidemic(patient)
  end
end

--[[ Determines if there is a suitable epidemic the contagious patient can
 belong to and adds them to it if possible. N.B. a patient isn't actually
 contagious until they belong to an epidemic. So if it isn't possible to add a
 patient to an epidemic they are just treated as a normal patient.
 @param patient (Patient) patient to attempt to add to an epidemic  ]]
function Hospital:addToEpidemic(patient)
  local epidemic = self.epidemic
  -- Don't add a new contagious patient if the player is trying to cover up
  -- an existing epidemic - not really fair
  if epidemic and not epidemic.coverup_selected and
      (patient.disease == epidemic.disease) then
    epidemic:addContagiousPatient(patient)
  elseif self.future_epidemics_pool and
      not (epidemic and epidemic.coverup_selected) then
    local added = false
    for _, future_epidemic in ipairs(self.future_epidemics_pool) do
      if future_epidemic.disease == patient.disease then
        future_epidemic:addContagiousPatient(patient)
        added = true
        break
      end
    end

    if not added then
      -- Make a new epidemic as one doesn't exist with this disease, but only if
      -- we haven't reach the concurrent epidemic limit
      if self:countEpidemics() < self.concurrent_epidemic_limit then
        local new_epidemic = Epidemic(self, patient)
        self.future_epidemics_pool[#self.future_epidemics_pool + 1] = new_epidemic
      end
    end
  end
end


function Hospital:spawnPatient()
  self.world:spawnPatient(self)
end

local debug_n
function Hospital:getDebugPatient()
  if not debug_n or debug_n >= #self.debug_patients then
    debug_n = 1
  else
    debug_n = debug_n + 1
  end
  return self.debug_patients[debug_n]
end

--[[ Returns how much a given object currently costs to purchase. The cost
may be affected by research progress.

!param name (string) The name (id) of the object to investigate.
]]
function Hospital:getObjectBuildCost(name)
  -- Everything is free in free build mode.
  if self.world.free_build_mode then return 0 end

  local progress = self.research.research_progress
  local cfg_objects = self.world.map.level_config.objects
  local obj_def = TheApp.objects[name]
  -- Get how much this item costs at the start of the level.
  local obj_cost = cfg_objects[obj_def.thob].StartCost
  -- Some objects might have got their cost reduced by research.
  if progress[obj_def] then
    obj_cost = progress[obj_def].cost
  end
  return obj_cost
end

--[[ Lowers the player's money by the given amount and logs the transaction.

!param amount (integer) The (positive) amount to spend.
!param reason (string) A string that shows what happened. Should be one of the strings
in _S.transactions.
!param changeValue (integer) The (positive) amount the hospital value should be increased
]]
function Hospital:spendMoney(amount, reason, changeValue)
  if not self.world.free_build_mode then
    self.balance = self.balance - amount
    self:logTransaction({spend = amount, desc = reason})
    self.money_out = self.money_out + amount
    if changeValue then
      self.value = self.value + changeValue
    end
  end
end

--[[ Increases the player's money by the given amount and logs the transaction.

!param amount (integer) The (positive) amount to receive.
!param reason (string) A string that tells what happened. Should be one of the strings
in _S.transactions.
!param changeValue (integer) The (positive) amount the hospital value should be decreased
]]
function Hospital:receiveMoney(amount, reason, changeValue)
  if not self.world.free_build_mode then
    self.balance = self.balance + amount
    self:logTransaction({receive = amount, desc = reason})
    self.money_in = self.money_in + amount
    if changeValue then
      self.value = self.value - changeValue
    end
  end
end

--[[ Determines how much the player should receive after a patient is treated in a room.

!param patient (Patient) The patient that just got treated.
]]
function Hospital:receiveMoneyForTreatment(patient)
  if not self.world.free_build_mode then
    local disease_id = patient:getTreatmentDiseaseId()
    if disease_id == nil then return end
    local casebook = self.disease_casebook[disease_id]
    local reason
    if casebook.pseudo then
      reason = _S.transactions.treat_colon .. " " .. casebook.disease.name
    else
      reason = _S.transactions.cure_colon .. " " .. casebook.disease.name
    end
    local amount = patient.pay_amount or 0
    amount = amount > 0 and amount or self:getTreatmentPrice(disease_id)

    -- 25% of the payments now go through insurance
    if patient.insurance_company then
      self:addInsuranceMoney(patient.insurance_company, amount)
    else
      -- patient is paying normally (but still, he could feel like it's
      -- under- or over-priced and it could impact happiness and reputation)
      self:computePriceLevelImpact(patient, casebook)
      self:receiveMoney(amount, reason)
    end
    casebook.money_earned = casebook.money_earned + amount
    patient.world:newFloatingDollarSign(patient, amount, patient.insurance_company ~= nil)
    patient.pay_amount = 0
  end
end

--! Sell a soda to a patient for the price in the level config (default $20).
--!param patient (patient) The patient buying the soda.
function Hospital:sellSodaToPatient(patient)
  local soda_price = self.world.map.level_config.gbv.SodaPrice
  self:receiveMoneyForProduct(patient, soda_price, _S.transactions.drinks)
  self.sodas_sold = self.sodas_sold + 1
end

--! Function to determine the price for a treatment, modified by reputation and percentage
-- Treatment charge should never be less than the starting price if reputation falls below 500
function Hospital:getTreatmentPrice(disease)
  local reputation = self:getDiseaseReputation(disease)
  local percentage = self.disease_casebook[disease].price
  local raw_price  = self.disease_casebook[disease].disease.cure_price
  local price = raw_price * self.current_inflation
  if reputation >= 500 then
    return math.ceil(price * (reputation / 500) * percentage)
  else
    return math.ceil(price * percentage)
  end
end

-- How many months of payments each insurance company keeps for the bank
-- manager's graph (Hospital.insurance_paid). The graph shows them and the
-- three payments to come.
local INSURANCE_HISTORY = 9

--- At the end of a month every insurance company pays what it owes for the
--- month before last (Hospital.insurance_balance). The payment is kept for
--- the bank manager's graph (Hospital.insurance_paid).
function Hospital:payInsuranceCompanies()
  -- TODO: do you get interest on the balance owed?
  for i, company in ipairs(self.insurance_balance) do
    -- Get the amount that is about to be paid to the player
    local payout_amount = company[3]
    if payout_amount > 0 then
      local str = _S.transactions.insurance_colon .. " " .. self.insurance[i]
      self:receiveMoney(payout_amount, str)
    end
    -- Keep it for the bank manager's graph
    local paid = self.insurance_paid[i]
    table.insert(paid, 1, payout_amount)
    paid[INSURANCE_HISTORY + 1] = nil
    -- Shift the amounts to the left
    table.remove(company, 3)
    table.insert(company, 1, 0) -- The new month have no payments yet
  end
end

--- The bank manager's graph of an insurance company: twelve months, one a
--- point, the oldest first. The first nine are what it paid at the end of the
--- nine months before this one (nil where not known yet, such as early in a
--- game). The last three are what it owes, to be paid at the end of this
--- month, the next one and the one after.
---@param company integer The insurance company (1 to 3)
---@return (number?)[] points Twelve amounts, the oldest first
---@return integer now The index of this month among the points (10)
function Hospital:insuranceGraph(company)
  local points = {}
  local paid = self.insurance_paid[company]
  local history = INSURANCE_HISTORY
  for back = 1, history do
    points[history + 1 - back] = paid[back]
  end
  local owed = self.insurance_balance[company]
  points[history + 1], points[history + 2], points[history + 3] = owed[3], owed[2], owed[1]
  return points, history + 1
end

function Hospital:addInsuranceMoney(company, amount)
  local old_balance = self.insurance_balance[company][1]
  self.insurance_balance[company][1] = old_balance + amount
end

function Hospital:receiveMoneyForProduct(patient, amount, reason)
  patient.world:newFloatingDollarSign(patient, amount)
  self:receiveMoney(amount, reason)
end

--! Pay drug if drug has been purchased to treat a patient.
--!param disease_id Disease that was treated.
function Hospital:paySupplierForDrug(disease_id)
  local drug_amount = self.disease_casebook[disease_id].drug_cost or 0
  if drug_amount ~= 0 then
    local str = _S.drug_companies[math.random(1, 5)]
    self:spendMoney(drug_amount, _S.transactions.drug_cost .. ": " .. str)
  end
end

--[[ Add a transaction to the hospital's transaction log.
!param transaction (table) A table containing a string field called `desc`, and
at least one of the following integer fields: `spend`, `receive`.
]]
function Hospital:logTransaction(transaction)
  transaction.balance = self.balance
  transaction.day = self.world:date():dayOfMonth()
  transaction.month = self.world:date():monthOfYear()
  while #self.transactions > 20 do
    self.transactions[#self.transactions] = nil
  end
  table.insert(self.transactions, 1, transaction)
end

--! Initialize hospital staff from the level config.
function Hospital:initStaff()
  local level_config = self.world.map.level_config
  if level_config.start_staff then
    for _, conf in ipairs(level_config.start_staff) do
      local profile
      local skill = 0
      local added_staff = true
      if conf.Skill then
        skill = conf.Skill / 100
      end

      if conf.Nurse == 1 then
        profile = StaffProfile(self.world, "Nurse", _S.staff_class["nurse"])
        profile:init(skill)
      elseif conf.Receptionist == 1 then
        profile = StaffProfile(self.world, "Receptionist", _S.staff_class["receptionist"])
        profile:init(skill)
      elseif conf.Handyman == 1 then
        profile = StaffProfile(self.world, "Handyman", _S.staff_class["handyman"])
        profile:init(skill)
      elseif conf.Doctor == 1 then
        profile = StaffProfile(self.world, "Doctor", _S.staff_class["doctor"])

        local shrink = 0
        local rsch = 0
        local surg = 0
        local jr, cons

        if conf.Shrink == 1 then shrink = 1 end
        if conf.Surgeon == 1 then surg = 1 end
        if conf.Researcher == 1 then rsch = 1 end

        if conf.Junior == 1 then jr = 1
        elseif conf.Consultant == 1 then cons = 1
        end
        profile:initDoctor(shrink,surg,rsch,jr,cons,skill)
      else
        added_staff = false
      end
      if added_staff then
        local staff = self.world:newEntity(profile.humanoid_class, 2, 2)
        staff:setProfile(profile)

        -- Identify a safe starting place and
        -- try to place the staff member randomly near it or on it
        local map = self.world.map.th
        local map_x_length, map_y_length = map:size()
        local map_offset = 10
        local x, y = map:getCameraTile(self:getPlayerIndex())
        -- Make sure the random numbers (x_attempt, y_attempt) will be safely within the map
        local x_safe = math.max(map_offset + 1, math.min(x, map_x_length - map_offset))
        local y_safe = math.max(map_offset + 1, math.min(y, map_y_length - map_offset))
        local x_attempt, y_attempt
        local attempts = 0
        repeat
          x_attempt = x_safe + math.random(-map_offset, map_offset)
          y_attempt = y_safe + math.random(-map_offset, map_offset)
          attempts = attempts + 1
        until attempts > 100 or self:isInHospital(x_attempt, y_attempt)
        if attempts <= 100 then
          staff:setTile(x_attempt, y_attempt)
        elseif self:isInHospital(x, y) then
          staff:setTile(x, y)
        else
          staff:setTile(map_x_length / 2, map_y_length / 2)
        end
        staff:onPlaceInCorridor()
        self.staff[#self.staff + 1] = staff
        staff:setHospital(self)
      end
    end
  end
end


function Hospital:addStaff(staff)
  self.staff[#self.staff + 1] = staff
  -- Cost of hiring staff:
  self:spendMoney(staff.profile.wage, _S.transactions.hire_staff .. ": "
    .. staff.profile:getFullName())
  self:notifyOfStaffChange(staff)
end

--! Register a patient with the reputation system. Once per patient.
--! Registering raises the weight without allocating credit, so the rating
--! usually falls: the hospital has taken on an outcome it has not yet earned.
--!param patient (Patient) The patient to register
function Hospital:registerPatient(patient)
  if patient.is_debug or patient.reputation_registered then return end
  patient.reputation_registered = true
  self:reputationEvent(ReputationAccount.event_patient_registered, patient.disease)
end

--! Record that a patient has been diagnosed.
--! A diagnosis is two things at once: an outcome the hospital earned, worth a
--! credit, and the registration of a patient it has taken on, worth a weight.
--! Because it moves both by one it pulls the rating towards neutral rather than
--! far in either direction, so on its own a diagnosis barely moves the number.
--!param patient (Patient) The diagnosed patient
function Hospital:recordPatientDiagnosed(patient)
  if patient.is_debug then return end
  self:reputationEvent(ReputationAccount.event_patient_diagnosed, patient.disease)
  self:registerPatient(patient)
end

function Hospital:addPatient(patient)
  self.patients[#self.patients + 1] = patient
  self:countNewPatient()
  -- Decide if the patient belongs to an epidemic
  self:determineIfContagious(patient)
end

function Hospital:countNewPatient()
  -- Add to the hospital's visitor count
  self.num_visitors = self.num_visitors + 1
  self.num_visitors_ty = self.num_visitors_ty + 1
  self.num_visitors_tm = self.num_visitors_tm + 1
end

--! Humanoid has died, record the incident.
--!param patient The deceased.
function Hospital:humanoidDeath(patient)
  self:msgKilled()

  if not patient.is_debug then
    local case = self.disease_casebook[patient.disease.id]
    case.fatalities = case.fatalities + 1
  end
  self.num_deaths = self.num_deaths + 1
  self.num_deaths_this_year = self.num_deaths_this_year + 1

  self:reputationEvent(ReputationAccount.event_patient_death, patient.disease)
  -- Record the death and then, if the patient was not already registered,
  -- registers them. A patient who dies before ever being diagnosed still counts
  -- as one the hospital took on, and the death credit is applied before the weight.
  self:registerPatient(patient)
  self:updatePercentages()

  if patient.is_emergency then
    self.emergency.killed_emergency_patients = self.emergency.killed_emergency_patients + 1
  end
end

--! Remove all tasks assigned to Handyman
--!param handyman (object) target handyman
function Hospital:unassignHandymanTasks(handyman)
  local tasks = self:findAssignedTasksToHandyman(handyman)
  for _, task in ipairs(tasks) do
    task.assignedHandyman = nil
  end
end

--! Checks if the hospital employs staff of a given category.
--!param category (string) A humanoid_class or one of the specialists, i.e.
--! "Doctor", "Nurse", "Handyman", "Receptionist", "Psychiatrist",
--! "Surgeon", "Researcher", "Junior" or "Consultant"
--!param max_count (optional integer) If provided, non-negative maximum count to return.
--! returns Number of that type employed, at most max_count is returned if provided.
function Hospital:countStaffOfCategory(category, max_count)
  local result = 0
  for _, staff in ipairs(self.staff) do
    if staff:fulfillsCriterion(category) then
      result = result + 1
    end
    if max_count ~= nil and result >= max_count then break end
  end
  return result
end

--! Checks if the hospital has a room of a given type.
--!param type (string) A room_info.id, e.g. "ward".
--!param max_count (optional integer) If provided, non-negative maximum count to return.
--! Returns Number of that type found, at most max_count is returned if provided.
function Hospital:countRoomOfType(type, max_count)
  -- Check how many rooms there are.
  local result = 0
  for _, room in pairs(self.world.rooms) do
    if room.hospital == self and room.room_info.id == type and room.is_active then
      result = result + 1
      if max_count ~= nil and result >= max_count then break end
    end
  end
  return result
end

--! Update tile object counts for adding an object.
--! See also 'Hospital:removeTileObject'
--!param object_category Category of the tile object.
function Hospital:addTileObject(object_category)
  if object_category then
    local current_count = self.tile_object_counts[object_category]
    self.tile_object_counts[object_category] = current_count + 1
  end
end

--! Update tile object counts for removing an object.
--! See also 'Hospital:addTileObject'
--!param object_category Category of the tile object.
function Hospital:removeTileObject(object_category)
  if object_category then
    local current_count = self.tile_object_counts[object_category]
    self.tile_object_counts[object_category] = current_count - 1
  end
end

--! Get the number of reception desks in the hospital.
--!return (int) Number of reception desks in the hospital.
function Hospital:countReceptionDesks()
  return self.tile_object_counts["reception_desk"]
end

--! Get the number of radiators in the hospital.
--!return (int) Number of radiators in the hospital.
function Hospital:countRadiators()
  return self.tile_object_counts["radiator"]
end

--! Get the number of plants in the hospital.
--!return (int) Number of plants in the hospital.
function Hospital:countPlants()
  return self.tile_object_counts["plant"]
end

--! Get the number of fire extinguishers in the hospital.
--!return (int) Number of fire extinguishers in the hospital.
function Hospital:countFireExtinguishers()
  return self.tile_object_counts["extinguisher"]
end

--! Get the number of general objects in the hospital.
--!return (int) Number of general objects in the hospital.
function Hospital:countGeneralObjects()
  return self.tile_object_counts["general"]
end

--! A new object has been placed in the hospital.
--!param entity (Entity) The entity that was just placed.
--!param id (string) That entity's id.
function Hospital:objectPlaced(entity, id)
  -- If it is a bench we're placing, notify queueing patients in the vicinity
  if id == "bench" then
    local notify_distance = 6
    local w, h = self.world.map.th:size()
    for tx = math.max(1, entity.tile_x - notify_distance), math.min(w, entity.tile_x + notify_distance) do
      for ty = math.max(1, entity.tile_y - notify_distance), math.min(h, entity.tile_y + notify_distance) do
        if self:isInHospital(tx, ty) then -- Only patients of this hospital should be warned.
          for _, patient in ipairs(self.world.entity_map:getHumanoidsAtCoordinate(tx, ty)) do
            if class.is(patient, Patient) then
              patient:notifyNewObject(id)
            end
          end
        end
      end
    end
    return
  end

  if id == "reception_desk" then
    self:msgReceptionDesk()
    return
  end

  if id == "plant" then
    self:advisePlants(true)
    return
  end

  if id == "gates_to_hell" then
    self:showGatesToHell(entity)
    return
  end
end

--! Remove the first entry with a given value from a table.
--! Only works reliably for lists.
--!param t Table to search for the value, and update.
--!param value Value to search and remove.
--!return Whether the value was removed.
local function RemoveByValue(t, value)
  for i, v in ipairs(t) do
    if v == value then
      table.remove(t, i)
      return true
    end
  end
  return false
end

--! Remove a staff member from the hospital staff.
--!param staff (Staff) Staff member to remove.
function Hospital:removeStaff(staff)
  RemoveByValue(self.staff, staff)
  -- update all messages for waiting patients
  self:notifyOfStaffChange(staff)
end

--! Remove a patient from the hospital.
--  Also if a debug patient, they are also removed from the debug list.
--!param patient (Patient) Patient to remove.
function Hospital:removePatient(patient)
  self.patient_happiness[#self.patient_happiness + 1] = patient:getAttribute("happiness")
  if patient.is_debug then self:removeDebugPatient(patient) end
  RemoveByValue(self.patients, patient)
end

--! Remove a debug patient from the debug list.
--!param patient (Patient) Patient to remove
function Hospital:removeDebugPatient(patient)
  RemoveByValue(self.debug_patients, patient)
end

--! Record a reputation event against the hospital and against a disease.
--! Work out what an event is worth once and hands the same change
--! to the hospital and to the disease it names. Because the two carry different
--! histories they then move by different amounts, which is the whole reason for
--! keeping them apart.
--!param event (integer) One of the ReputationAccount.event_* values
--!param disease (Disease) The disease the event belongs to, if any
--!param amount (integer) The event's own signed figure, where it takes one
function Hospital:reputationEvent(event, disease, amount)
  local weight = self.reputation_account.weight
  -- A pseudo disease has no outcomes of its own to weigh, and so no accounting
  -- of its own: it shows the hospital's.
  local casebook = disease and self.disease_casebook[disease.id] or nil
  local disease_account = casebook and casebook.reputation_account or nil

  local delta_credit, delta_weight =
      ReputationAccount.eventDelta(event, weight, amount)
  self.reputation_account:applyDelta(delta_credit, delta_weight)

  if disease_account then
    disease_account:applyDelta(delta_credit, delta_weight)
  end

  self:updateReputation()
end

--! Move the reputation by a number of points.
--! Used for events for which the credit and weight values were never determined.
--!param points (integer) The signed number of rating points
function Hospital:changeReputationByPoints(points)
  local delta_credit = ReputationAccount.pointsToCredit(
      points, self.reputation_account.weight)
  self.reputation_account:applyDelta(delta_credit, 0)
  self:updateReputation()
end

--! Refresh the derived rating, and the trophy check that hangs off it.
--! The rating is calculated, never stored. `self.reputation` is a copy of it.
function Hospital:updateReputation()
  self.reputation = self.reputation_account:rating()

  -- Check if criteria for trophy is still met
  if self.has_impressive_reputation then
    local level_config = self.world.map.level_config
    if level_config.awards_trophies then
      local min_repuration = level_config.awards_trophies.Reputation
      self.has_impressive_reputation = min_repuration < self.reputation
      return
    end
    self.has_impressive_reputation = false
  end
end

--! Update the 'cured' counts of the hospital.
--!param patient Patient that was cured.
function Hospital:updateCuredCounts(patient)
  if not patient.is_debug then
    self:reputationEvent(ReputationAccount.event_patient_cured, patient.disease)
  end

  self.num_cured = self.num_cured + 1
  self.num_cured_ty = self.num_cured_ty + 1

  local casebook = self.disease_casebook[patient.disease.id]
  casebook.recoveries = casebook.recoveries + 1

  if patient.is_emergency then
    self.emergency.cured_emergency_patients = self.emergency.cured_emergency_patients + 1
  end

  self:msgCured()
end

--! Update the 'not cured' counts of the hospital.
--!param patient Patient that was not cured.
--!param reason (string) the reason why the patient is not cured.
--! -"kicked": Patient goes home early (manually sent, no treatment room, etc).
--! -"over_priced": Patient considers the price too high.
function Hospital:updateNotCuredCounts(patient, reason)
  if patient.is_debug then return end

  self.not_cured = self.not_cured + 1
  self.not_cured_ty = self.not_cured_ty + 1

  if reason == "kicked" then
    local casebook = self.disease_casebook[patient.disease.id]
    casebook.turned_away = casebook.turned_away + 1
  end

  -- though not killed allows timer to close early
  if patient.is_emergency then
    self.emergency.killed_emergency_patients = self.emergency.killed_emergency_patients + 1
  end
end

function Hospital:updatePercentages()
  local killed = self.num_deaths / (self.num_cured + self.num_deaths) * 100
  self.percentage_killed = math.round(killed)
  local cured = self.num_cured / (self.num_cured + self.not_cured + self.num_deaths) * 100
  self.percentage_cured = math.round(cured)
end

--! Compute average of an attribute for all patients in the hospital.
--!param attribute (str) Name of the attribute.
--!param default_value Value to return if there are not enough patients.
--!param min_count (number) Minimal number of sampled patients, 4 by default.
--!return Average value of the attribute for all hospital patients, compensated
--  towards the default if there are not enough patients in the hospital.
function Hospital:getAveragePatientAttribute(attribute, default_value, min_count)
  if type(min_count) ~= "number" or min_count < 1 then min_count = 4 end

  return self:_getAverageHumanoidsAttribute(self.patients, attribute, default_value,
      min_count)
end

--! Compute average of an attribute for all staff in the hospital.
--!param attribute (str) Name of the attribute.
--!param default_value Value to return if there is no staff.
--!return Average value of the attribute for all staff, or the default value.
function Hospital:getAverageStaffAttribute(attribute, default_value)
  return self:_getAverageHumanoidsAttribute(self.staff, attribute, default_value, 1)
end

--! Compute average of an attribute for all given humanoids.
--!param humanoids The collection of humanoids to query.
--!param attribute (str) Name of the attribute.
--!param default_value (any type) Value to return if there are not enough humanoids.
--!param min_count (number) Minimal number of sampled humanoids required, 4 by
--  default. If less humanoids are available than the minimal count, additional
--  fake humanoids are 'counted' with the default value of the attribute if
--  possible. Use 1 as min_count to avoid compensating.
--!return Average value of the attribute for all humanoids, possibly compensated
--  towards the default if there are not enough humanoids in the hospital.
function Hospital:_getAverageHumanoidsAttribute(humanoids, attribute,
    default_value, min_count)
  assert(type(min_count) == "number" and min_count >= 1)

  -- Sum the attribute for all humanoids.
  local sum = 0
  local count = 0
  for _, hum in ipairs(humanoids) do
    local tx, ty = hum.tile_x, hum.tile_y
    -- Skip counting the humanoid if they don't have the attribute (eg Alien).
    if tx and ty and self:isInHospital(tx, ty) and hum.attributes[attribute] then
      sum = sum + hum.attributes[attribute]
      count = count + 1
    end
  end

  -- Handle compensation for not enough humanoids.
  if count < min_count then
    -- Skip compensating if the default is not a number.
    if type(default_value) ~= "number" then return default_value end

    -- Add fake humanoids until the min_count is satisfied. This gives a more
    -- gradual change towards the real average as more humanoids become available.
    while count < min_count do
      sum = sum + default_value
      count = count + 1
    end
  end

  return sum / count
end

--! Checks if the requirements for the given disease are met in the hospital and returns the ones missing.
--!param disease (String) The disease to check the requirements for
--! returns false if all requirements are met, else a table in the form
--! { rooms = {[room1], [room2], ...}, staff = {[humanoid_class] = [amount_needed] or nil} }
--! i.e. a list of rooms (ordered the same as disease.treatment_rooms), and a set of humanoid_classes with
--! the needed amount of that class as the value
function Hospital:checkDiseaseRequirements(disease)
  -- Copy rooms list from disease but leave out the ones that are present in the hospital
  -- Get required staff from all rooms required by the disease, if not already present in hospital
  local rooms = {}
  local staff = {}
  local any = false
  for _, room_id in ipairs(self.world.available_diseases[disease].treatment_rooms) do
    local found = self:countRoomOfType(room_id, 1) > 0
    if not found then
      rooms[#rooms + 1] = room_id
      any = true
    end

    -- Get staff for room
    for staff_class, amount in pairs(TheApp.rooms[room_id].required_staff) do
      local available = self:countStaffOfCategory(staff_class)
      if available < amount then
        -- Don't add up the staff requirements of different rooms, but take the maximum
        staff[staff_class] = math.max(staff[staff_class] or 0, amount - available)
        any = true
      end
    end
  end
  -- False if no rooms and no staff were added
  return any and {rooms = rooms, staff = staff}
end

--! Get the set of walls around a tile position.
--!param x (int) X position of the queried tile.
--!param y (int) Y position of the queried tile.
--!return (table {wall, parcel}) The walls around the given position.
function Hospital:getWallsAround(x, y)
  local map = self.world.map
  local th = map.th

  local _, nw, ww
  local walls = {} -- List of {wall="north"/"west"/"south"/"east", parcel}
  local flags = th:getCellFlags(x, y)

  _, nw, ww = th:getCell(x, y) -- floor, north wall, west wall
  if (ww % 0x100) > 0 then
    walls[#walls + 1] = {wall = "west", parcel = flags.parcelId}
  end
  if (nw % 0x100) > 0 then
    walls[#walls + 1] = {wall = "north", parcel = flags.parcelId}
  end

  if x ~= map.width then
    _, _, ww = th:getCell(x + 1, y)
    if (ww % 0x100) > 0 then
      walls[#walls + 1] = {wall = "east", parcel = flags.parcelId}
    end
  end

  if y ~= map.height then
    _, nw, _ = th:getCell(x, y + 1)
    if (nw % 0x100) > 0 then
      walls[#walls + 1] = {wall = "south", parcel = flags.parcelId}
    end
  end

  return walls
end

--! Test for the given position to be inside the given rectangle.
--!param x (int) X position to test.
--!param y (int) Y position to test.
--!param rect (table x, y, width, height) Rectangle to check against.
--!return (bool) Whether the position is inside the rectangle.
local function isInside(x, y, rect)
  return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

--! Find all ratholes that match the `to_match` criteria.
--!param holes (list ratholes) Currently existing holes.
--!param to_match (table) For each direction a rectangle with matching tile positions.
--!return (list) Matching ratholes.
local function findMatchingRatholes(holes, to_match)
  local matched = {}
  for _, hole in ipairs(holes) do
    if isInside(hole.x, hole.y, to_match[hole.wall]) then table.insert(matched, hole) end
  end
  return matched
end

--! Remove the ratholes that use the walls of the provided room.
--!param room (Room) Room being de-activated.
function Hospital:removeRatholesAroundRoom(room)
  local above_rect = {x = room.x, width = room.width, y = room.y - 1,          height = 1}
  local below_rect = {x = room.x, width = room.width, y = room.y +room.height, height = 1}
  local left_rect  = {x = room.x - 1,          width = 1, y = room.y, height = room.height}
  local right_rect = {x = room.x + room.width, width = 1, y = room.y, height = room.height}

  local to_delete = {east = left_rect, west = right_rect, south = above_rect, north = below_rect}

  local remove_holes = findMatchingRatholes(self.ratholes, to_delete)
  for _, hole in ipairs(remove_holes) do self:removeRathole(hole) end
end

-- Add a rathole to the room.
--!param x (int) X position of the tile containing the rathole.
--!param y (int) Y position of the tile containing the rathole.
--!param wall (string) Wall containing the hole (north, west, south, east)
--!param parcel (int) Parcel number of the xy position.
function Hospital:addRathole(x, y, wall, parcel)
  for _, rathole in ipairs(self.ratholes) do
    if rathole.x == x and rathole.y == y and rathole.wall == wall then return end
  end

  local hole = {x = x, y = y, wall = wall, parcel = parcel}
  if wall == "north" or wall == "west" then
    -- Only add a rat-hole graphics object for the visible holes.
    hole["object"] = self.world:newObject("rathole", hole.x, hole.y, hole.wall)
  end
  table.insert(self.ratholes, hole)
end

--! Remove the provided rathole.
--!param hole (table{x, y, wall, optional object}) Hole to remove.
function Hospital:removeRathole(hole)
  for i, rathole in ipairs(self.ratholes) do
    if rathole.x == hole.x and rathole.y == hole.y and rathole.wall == hole.wall then
      table.remove(self.ratholes, i)
      if rathole.object then
        self.world:destroyEntity(rathole.object)
      end

      break
    end
  end
end

--! Remove any rathole from the given position.
--!param x X position of the tile that should not have ratholes.
--!param y Y position of the tile that should not have ratholes.
function Hospital:removeRatholeXY(x, y)
  for i = #self.ratholes, 1, -1 do
    local rathole = self.ratholes[i]
    if rathole.x == x and rathole.y == y then
      table.remove(self.ratholes, i)
      if rathole.object then self.world:destroyEntity(rathole.object) end
    end
  end
end

--! Adds a handyman task
--!param object The object needing attention
--!param taskType The handyman task type: repairing, watering, cleaning
--!param priority Task priority: 1 is low, 2 is high
--!param x coordinate
--!param y coordinate
--!param call The call added to the dispatcher
function Hospital:addHandymanTask(object, taskType, priority, x, y, call)
  local parcelId = self.world.map.th:getCellFlags(x, y).parcelId
  local subTable = self:findHandymanTaskSubtable(taskType)
  table.insert(subTable, {["object"] = object, ["priority"] = priority, ["tile_x"] = x, ["tile_y"] = y, ["parcelId"] = parcelId, ["call"] = call})
end

--! Queries the priority of an existing handyman task
--!param taskIndex (integer) Number of task
--!param taskType The handyman task type: repairing, watering, cleaning
--!return Priority of task
function Hospital:getHandymanTaskPriority(taskIndex, taskType)
  local subTable = self:findHandymanTaskSubtable(taskType)
  return subTable[taskIndex].priority
end

function Hospital:modifyHandymanTaskPriority(taskIndex, newPriority, taskType)
  if taskIndex ~= -1 then
    local subTable = self:findHandymanTaskSubtable(taskType)
    subTable[taskIndex].priority = newPriority
  end
end

function Hospital:removeHandymanTask(taskIndex, taskType)
  if taskIndex ~= -1 then
    local subTable = self:findHandymanTaskSubtable(taskType)
    local task = subTable[taskIndex]
    table.remove(subTable, taskIndex)
    if task.assignedHandyman then
      if task.object.ticks ~= true then
        task.assignedHandyman:releaseHandymanFromTask(true)
        task.assignedHandyman = nil
      end
    end
  end
end

function Hospital:findHandymanTaskSubtable(taskType)
  for i = 1, #self.handymanTasks do
    if self.handymanTasks[i].taskType == taskType then
      return self.handymanTasks[i].subTable
    end
  end
  table.insert(self.handymanTasks, {["taskType"] = taskType, ["subTable"] = {}})
  return self:findHandymanTaskSubtable(taskType)
end

--! Search all tasks assigned to a handyman, if any.
--!param handyman The handyman instance to check for assigned tasks.
--!return table of all assigned tasks.
function Hospital:findAssignedTasksToHandyman(handyman)
  local assigned_tasks = {}
  for i = 1, #self.handymanTasks do
    for j = 1, #self.handymanTasks[i].subTable do
      if self.handymanTasks[i].subTable[j].assignedHandyman == handyman then
        table.insert(assigned_tasks, self.handymanTasks[i].subTable[j])
      end
    end
  end
  return assigned_tasks
end

function Hospital:assignHandymanToTask(handyman, task_index, task_type)
  if task_index ~= -1 then
    local subtable = self:findHandymanTaskSubtable(task_type)
    local task_object = subtable[task_index]
    local former_handyman = task_object.assignedHandyman
    if former_handyman then
      former_handyman:releaseHandymanFromTask(true)
    end
    handyman.task = task_object
    task_object.assignedHandyman = handyman
    return task_object
  end
  return nil
end

--! Function for search a new task for a handyman.
--!param handyman (object) handyman instance for which we want to find a task.
--!param task_type (string) handyman task type: repairing, watering, cleaning.
--!return index (int) index of the found task.
function Hospital:searchForHandymanTask(handyman, task_type)
  local subTable = self:findHandymanTaskSubtable(task_type)

  -- if a distance is smaller than this value stop the search to
  -- save performance
  local thresholdForStopping = 3

  -- information about the best task found so far
  local dist = 0
  local index = -1
  local priority = 0
  local multiplier = 1
  local first_attempt = true

  if handyman.profile.is_consultant then
    multiplier = 0.5
  elseif handyman.profile.is_junior then
    multiplier = 2
  end
  if not handyman.parcelNr then
    handyman.parcelNr = 0
  end
  for task_index, task_candidate in ipairs(subTable) do
    local v = task_candidate
    local distance = self.world:getPathDistance(v.tile_x, v.tile_y, handyman.tile_x, handyman.tile_y)
    local found_suitable_task = true
    if not first_attempt and v.priority < priority then
      found_suitable_task = false
    end
    if not v.parcelId then
       v.parcelId = self.world.map.th:getCellFlags(v.tile_x, v.tile_y).parcelId
    end
    -- Check that the task is in the plot to which the handyman is assigned to. If he assigned to plot.
    if handyman.parcelNr ~= 0 and handyman.parcelNr ~= v.parcelId then
      found_suitable_task = false
    end
    -- Check that a route can be built to this task
    if distance == false then
      found_suitable_task = false
    end

    if found_suitable_task then
      -- Handymen can take over other handymen tasks. If there any handyman that goes to water
      -- a plant in the other side of the hospital and later a second handyman near that plant becomes
      -- available for a new task and also chooses task to water that plant, then that second handyman
      -- will take away this task from first handymen to himself. The first handymen will be released
      -- from this task.
      if v.assignedHandyman then
        -- Another handyman is already assigned to this task
        -- Let's check if we can take this task away from him.
        if v.assignedHandyman.fired then
          v.assignedHandyman:unassignTask()
        elseif not v.assignedHandyman.hospital then
          -- This should normally never be the case. If the handyman doesn't belong to a hsopital
          -- then they should not have any tasks assigned to them however it was previously possible
          -- We need to tidy up to make sure the task can be reassigned.
          print("Warning: Orphaned handyman is still assigned a task. Removing.")
          v.assignedHandyman:unassignTask()
        else
          -- Check if handyman are closer to the task than the assigned handyman.
          local assignedDistance = self.world:getPathDistance(v.tile_x, v.tile_y, v.assignedHandyman.tile_x, v.assignedHandyman.tile_y)
          if assignedDistance ~= false then
            if v.assignedHandyman.profile.is_consultant then
              assignedDistance = assignedDistance / 2
            elseif v.assignedHandyman.profile.is_junior then
              assignedDistance = assignedDistance * 2
            end
            distance = distance * multiplier
            if distance + 5 > assignedDistance then
              found_suitable_task = false
            else
              distance = distance / multiplier
            end
          elseif task_type == "repairing" and v.assignedHandyman:getRoom() == self.world:getRoom(v.tile_x, v.tile_y) then
            -- Don't take repair task from another handyman if that assigned handyman already in the target room.
            found_suitable_task = false
          end
        end
      end

      if found_suitable_task then
        if first_attempt then
          if distance <= thresholdForStopping then
            return task_index
          end
          first_attempt, dist, index, priority = false, distance, task_index, v.priority
        elseif  priority < v.priority or distance < dist then
          if distance < thresholdForStopping then
            return task_index
          end
          dist, index, priority = distance, task_index, v.priority
        end
      end
    end

  end
  return index
end

--! Find a handyman task by task type, position, and possibly the used object.
--!param x (int) The X coordinate of the position.
--!param y (int) The Y coordinate of the position.
--!param taskType Type of the task.
--!param obj (Object) If specified, the object used for doing the task.
--! Since multiple litter objects may exist at the same tile, the object must be given when cleaning.
function Hospital:getIndexOfTask(x, y, taskType, obj)
  local subTable = self:findHandymanTaskSubtable(taskType)
  for i, v in ipairs(subTable) do
    if v.tile_x == x and v.tile_y == y and (obj == nil or v.object == obj) then
      return i
    end
  end
  return -1
end

--! Afterload function to initialize the owned plots.
function Hospital:initOwnedPlots()
  self.ownedPlots = {}
  for _, v in ipairs(self.world.entities) do
    if v.tile_x and v.tile_y then
      local parcel = self.world.map.th:getCellFlags(v.tile_x, v.tile_y).parcelId
      local isAlreadyContained = false
      for _, v2 in ipairs(self.ownedPlots) do
        if parcel == v2 then
          isAlreadyContained = true
          break
        end
      end
      if isAlreadyContained == false and parcel ~= 0 and self.world.map.th:getPlotOwner(parcel) ~= 0  then
        table.insert(self.ownedPlots, parcel)
      end
    end
  end
end

--! Function that returns true if the room for the given disease
--! has not been researched yet.
--!param disease (string): the disease to be checked.
function Hospital:roomNotYetResearched(disease)
  local req = self:checkDiseaseRequirements(disease)
  if type(req) == "table" and #req.rooms > 0 then
    for _, room_id in ipairs(req.rooms) do
      if not self:isRoomDiscovered(room_id) then return true end
    end
  end
  return false
end

--- Function that returns true if concentrating research on the disease is possible.
---@param disease (string) the disease to be checked.
function Hospital:canConcentrateResearch(disease)
  local book = self.disease_casebook
  if not book[disease].pseudo and self:roomNotYetResearched(disease) then
    return true
  end
  if book[disease].drug then
    return book[disease].cure_effectiveness < 100
  end
  local room
  if book[disease].pseudo then
    room = book[disease].disease.id:sub(6)
  else
    room = book[disease].disease.treatment_rooms[#book[disease].disease.treatment_rooms]
  end
  local research_progress = self.research.research_progress
  local object_type
  for obj, _ in pairs(self.world.available_rooms[room].objects_needed) do
    if self.world.object_types[obj].default_strength then
      object_type = obj
      break
    end
  end

  if object_type then
    local progress = research_progress[self.world.object_types[object_type]]
    return progress.start_strength < self.world.map.level_config.gbv.MaxObjectStrength
  end
  return false
end

--! Change patient happiness, and advise on the price distortion.
--! The distortion does not move the hospital's reputation in either direction.
--! What it does move is the weight, via registering the patient, so a run of
--! patients who cannot afford treatment still costs the hospital its rating.
--!param patient (patient) The patient paying the bill. His/her happiness level
--! is adjusted.
--!param casebook (object) Disease casebook entry. It's used to display the
--! localised disease name when Adviser tells the warning message.
function Hospital:computePriceLevelImpact(patient, casebook)
  local price_distortion = patient:getPriceDistortion(casebook)
  patient:changeAttribute("happiness", -(price_distortion / 2))
  if price_distortion < self.under_priced_threshold then
    if math.random(1, 100) == 1 then
      if casebook.price < 1 then
        self:advisePriceLevelImpact("under", casebook.disease.name)
      end
    end
  elseif price_distortion > self.over_priced_threshold then
    if math.random(1, 100) == 1 then
      self:advisePriceLevelImpact("over", casebook.disease.name)
    end
  elseif math.abs(price_distortion) <= 0.15 and math.random(1, 200) == 1 then
    -- When prices are well adjusted (i.e. abs(price distortion) <= 0.15)
    self:advisePriceLevelImpact("fair", casebook.disease.name)
  end
end

--! Notify patients of a change to hospital staff members
--!param staff (Staff) Changed staff member subject of notification
function Hospital:notifyOfStaffChange(staff)
  for _, patient in pairs(self.patients) do
    patient:notifyOfStaffChange(staff)
  end
end

--! Change the hospital value by an amount independent of a cost being incurred
--!param changeValue (int) The amount the hospital value should change by
function Hospital:changeValue(changeValue)
  self.value = self.value + changeValue
end

--! Collect the hospital level settings relevant for the next hospital
--!return campaign_data (table) Hospital campaign data
function Hospital:getCampaignData()
  local campaign_data = {
    player_salary = self.player_salary,
    message_popup = self.message_popup,
    handyman_popup = self.handyman_popup,
    hospital_littered = self.hospital_littered,
    has_seen_pay_rise = self.has_seen_pay_rise,
    policies = self.policies,
  }
  return campaign_data
end

--! Restore the hospital settings from the previous hospital
--!param campaign_data (table) Hospital campaign data
function Hospital:setCampaignData(campaign_data)
  for key, value in pairs(campaign_data) do
    self[key] = value
  end
end

--! Finds a random room with significantly long queues
--!return room or nil The chosen room in the hospital or nil for no room busy enough
function Hospital:getRandomBusyRoom()
  local long_queue_rooms, active_rooms, total_queue = {}, 0, 0
  for _, room in pairs(self.world.rooms) do
    if room.is_active and room.door.queue then
      total_queue = total_queue + #room.door.queue
      active_rooms = active_rooms + 1
      if #room.door.queue > 7 then
        long_queue_rooms[#long_queue_rooms + 1] = room
      end
    end
  end
  if #long_queue_rooms == 0 then return end

  local busy_threshold = 1.5 * total_queue / active_rooms
  local chosen_room = long_queue_rooms[math.random(1, #long_queue_rooms)]
  if #chosen_room.door.queue >= busy_threshold then return chosen_room end
end

--! Open the hospital
function Hospital:open()
  self.opened = true
end

--! Check if the hospital is ready to accept patients
function Hospital:canAcceptPatients()
  return self.opened and self:hasReceptionDesk(true)
end

--! Has this hospital received any patients yet?
function Hospital:hadPatients()
  return self.num_visitors > 0
end

--! Reset the death counts. This is used by a cheat to reset key lose conditions.
function Hospital:resetDeathCount()
  self.num_deaths = 0
  self.num_deaths_this_year = 0
  self.statistics.deaths = 0
end

---- Stubs section - these functions have nothing to do here, are overridden in a derived class.

--! Give advice to the user about the need to buy the first reception desk.
function Hospital:msgNeedFirstReceptionDesk()
end

--! Give advice to the user about having bought a reception desk.
function Hospital:msgReceptionDesk()
end

--! Give advice about having more desks.
function Hospital:msgMultiReceptionDesks()
end

--! Give advice to the user about maintenance of plants.
function Hospital:advisePlants(placed)
end

--! Show the 'Gates to hell' animation.
function Hospital:showGatesToHell(entity)
end

--! Advises the player.
function Hospital:giveAdvice(msgs, rnd_frac, stay_up)
end

--! Give the user possibly a message about a cured patient.
function Hospital:msgCured()
end

--! Give the user possibly a message about a dead patient.
function Hospital:msgKilled()
end

function Hospital:adviseDiscoverDisease(disease)
end

--! Select a relevant message to be displayed to the user
function Hospital:adviseBoilerBreakdown(broken_heat)
end

--! Announces a machine needing repair
function Hospital:announceRepair(room)
end

function Hospital:onSpawnVIP()
end

--! Give visual warning that player doesn't have enough $ to build
function Hospital:adviseCannotAffordPlot()
end

--! Tell the player, through the advisor, about the impact of casebook prices
function Hospital:advisePriceLevelImpact(judgment, name)
end

--! Makes the raise request for a staff member
function Hospital:makeRaiseRequest(amount, staff)
end

--! Announce to the player that a staff member is leaving the hospital
function Hospital:announceStaffLeave(staff)
end

--! Makes the fax requesting player action for the patient who needs a diagnosis room
function Hospital:makeNoTreatmentRoomFax(patient)
end

--! Makes the fax requesting player action for the patient who needs a diagnosis room
function Hospital:makeNoDiagnosisRoomFax(patient)
end

--! Makes the fax at the start of an emergency
function Hospital:makeEmergencyStartFax()
end

--! Makes the fax at the end of an emergency
function Hospital:makeEmergencyEndFax(rescued_patients, total, max_bonus, earned)
end

--! Makes the fax which may spawn a VIP
function Hospital:createVip()
end

--! Remove any message (fax) relating to this humanoid
function Hospital:removeMessage(humanoid)
end

--! Called when the vip is out of the hospital grounds
function Hospital:makeVipEndFax(vip_rating, name, cash_reward, vip_message)
end

--! Play a sound file
function Hospital:playSound(sound)
end

--! Return reputation value for disease or hospital
--! A disease keeps its own accounting, and holds a rating of its own alongside
--! it. A pseudo disease has none of its own to keep, so it shows the hospital's.
--!param disease id (string) - name of the disease
--!return reputation (int)
function Hospital:getDiseaseReputation(disease)
  local casebook = self.disease_casebook[disease]
  if casebook.reputation_account then
    return casebook.reputation_account:rating()
  end
  return self.reputation
end

--! Calculate value to influence spawn chance based on the price relative to reputation
--!param disease (string) name of the disease
--!return (number) multiplier to apply for spawn chance
function Hospital:getDiseaseReputationPriceFactor(disease)
  local reputation = self:getDiseaseReputation(disease)
  local percentage = self.disease_casebook[disease].price
  return math.min(1.5, math.max(0.5, reputation / 500 / percentage))
end

--! The UI parts of earthquake ticks
function Hospital:tickEarthquake(stage)
end

--! Give advice that a patient is waiting for the player to build a GP's office
function Hospital:adviseNoGPOffice()
end

--! Give advice on an incoming helicopter
function Hospital:adviseHelicopter()
end

--! Give advice at the start of an epidemic
function Hospital:adviseStartOfEpidemic()
end

--! Give advice if the player ignores the initial epidemic fax and the coverup
-- automatically starts when the fax times out.
function Hospital:adviceEpidemicCoverUp()
end
