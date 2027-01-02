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

local TH = require("TH")
local lfs = require("lfs")
local util = require("utility")

cth_require("entities.humanoids.patient")
cth_require("entities.humanoids.staff.doctor")
cth_require("entities.humanoids.staff.nurse")
cth_require("entities.humanoids.staff.handyman")
cth_require("entities.humanoids.staff.receptionist")
cth_require("entities.humanoids.vip")
cth_require("entities.humanoids.grim_reaper")
cth_require("entities.humanoids.inspector")
cth_require("entities.rat")
cth_require("staff_profile")
cth_require("hospital")
cth_require("hospitals.player_hospital")
cth_require("hospitals.ai_hospital")
cth_require("cheats")
cth_require("epidemic")
cth_require("calls_dispatcher")
cth_require("research_department")
cth_require("entity_map")
local Date = cth_require("date")
cth_require("announcer")
local EndConditions = cth_require("endconditions")
local Earthquake = cth_require("earthquake")

--- Manages entities, rooms, and the date.
class "World"

---@class World
---@field app App The application.
---@field free_build_mode boolean Whether the level is played without money.
---@overload fun(app: App, free_build_mode: boolean): World
local World = _G["World"] ---@type World

--- Owner token for passing to audio. Intended to be left empty.
local pause_game_token = {}

---@param app App
---@param free_build_mode boolean
function World:World(app, free_build_mode)
  local CallsDispatcher = _G["CallsDispatcher"] ---@type CallsDispatcher
  local EntityMap = _G["EntityMap"] ---@type EntityMap
  local PlayerHospital = _G["PlayerHospital"] ---@type PlayerHospital
  local AIHospital = _G["AIHospital"] ---@type AIHospital

  self.app = app
  self.free_build_mode = free_build_mode
  self.map = app.map
  self.wall_types = app.walls
  self.object_types = app.objects
  self.anims = app.anims
  self.pathfinder = TH.pathfinder()
  self.pathfinder:setMap(app.map.th)
  self.entities = {} -- List of entities in the world.
  self.entities_to_destroy = {} -- Entities queued for destruction while iterating self.entities.
  self.dispatcher = CallsDispatcher(self)
  self.objects = {}
  self.objects_notify_occupants = {}
  self.rooms = {} -- List that can have gaps when a room is deleted, so use pairs to iterate.
  self.entity_map = EntityMap(self.map)

  -- Time
  self.hours_per_tick = 1
  self.tick_rate = 3
  self.tick_timer = 0
  self.game_date = Date() -- Current date in the game.

  -- Player pause intent. Only user-facing speed controls should change this.
  self.user_paused = false

  self.room_information_dialogs = app.config.room_information_dialogs
  -- This is false when the game is paused.
  self.user_actions_allowed = true

  -- If set, do not create salary raise requests.
  self.debug_disable_salary_raise = self.free_build_mode
  self.idle_cache = {} -- Cached queue standing positions for all queues.
  self.delayed_map_objects = {} -- Initial objects in the map for parcels without owner.
  self.room_remove_callbacks = {--[[a set rather than a list]]}
  self.room_built = {} -- List of room types that have been built
  self.hospitals = {}
  self.floating_dollars = {}
  self.game_log = {} -- saves list of useful debugging information
  self.savegame_version = app.savegame_version -- Savegame version number
  self.release_version = app:getReleaseString() -- Savegame release version (e.g. 0.60), or Trunk
  -- Also preserve this throughout future updates.
  self.original_savegame_version = app.savegame_version

  -- Initialize available rooms.
  local avail_rooms = self:getAvailableRooms()
  self.available_rooms = {} -- Both a list and a set, use ipairs to iterate through the available rooms.
  for _, avail_room in ipairs(avail_rooms) do
    local room = avail_room.room
    self.available_rooms[#self.available_rooms + 1] = room
    self.available_rooms[room.id] = room
  end

  -- Initialize available diseases and winning conditions.
  self:initLevel(app, avail_rooms)

  -- Construct hospitals.
  self.hospitals[1] = PlayerHospital(self, avail_rooms, app.config.player_name)

  -- Add computer players
  -- TODO: Right now they're only names
  local level_config = self.map.level_config
  for key, value in pairs(level_config.computer) do
    if value.Playing == 1 then
      self.hospitals[#self.hospitals + 1] = AIHospital(tonumber(key) + 1,
          self, avail_rooms, value.Name)
    end
  end

  -- Setup research.
  for _, hospital in ipairs(self.hospitals) do
    hospital.research:setResearchConcentration()
  end

  self:updateInitialsCache()
  -- TODO: Add (working) AI and/or multiplayer hospitals
  -- TODO: Needs to be changed for multiplayer support
  self.hospitals[1]:initStaff()

  self:initWallTypes()

  self.object_id_by_thob = {}
  for _, object_type in ipairs(self.object_types) do
    self.object_id_by_thob[object_type.thob] = object_type.id
  end
  self:makeAvailableStaff(0)
  self.spawn_points = self:calculateSpawnTiles()

  -- Next Events dates
  -- emergencies
  -- The emergency control level data starts with an array of 0
  self.next_emergency_no = 0
  self:nextEmergency()

  -- Earthquakes
  self.earthquake = Earthquake(self)

  -- vip
  self.next_vip_date = self:_generateNextVipDate()

  -- Set initial spawn rate in people per month.
  -- Assumes that the first entry is always the first month.
  self.spawn_rate = self.map.level_config.popn[0].Change
  self.monthly_spawn_increase = self.spawn_rate

  self.spawn_hours = {} -- The number of patients that need to be spawned by hour for current day.
  self.spawn_dates = {} -- The number of patients that need to be spawned by day for current month.
  self:_prepareSpawnDates(true)

  self.cheat_announcements = {
    "cheat001.wav", "cheat002.wav", "cheat003.wav",
  }

  self:gameLog("Created game with savegame version " .. self.savegame_version .. ".")
end

--- Register key shortcuts for controlling the world (game speed, etc.)
function World:setUI(ui)
  self.ui = ui

  self.ui:addKeyHandler("ingame_pause", self, self.pauseOrUnpause, "Pause")
  self.ui:addKeyHandler("ingame_gamespeed_slowest", self, self.setUserSpeed, "Slowest")
  self.ui:addKeyHandler("ingame_gamespeed_slower", self, self.setUserSpeed, "Slower")
  self.ui:addKeyHandler("ingame_gamespeed_normal", self, self.setUserSpeed, "Normal")
  self.ui:addKeyHandler("ingame_gamespeed_max", self, self.setUserSpeed, "Max speed")
  self.ui:addKeyHandler("ingame_gamespeed_thensome", self, self.setUserSpeed, "And then some more")

  self.ui:addKeyHandler("ingame_zoom_in", self, self.adjustZoom,  1)
  self.ui:addKeyHandler("ingame_zoom_in_more", self, self.adjustZoom, 5)
  self.ui:addKeyHandler("ingame_zoom_out", self, self.adjustZoom, -1)
  self.ui:addKeyHandler("ingame_zoom_out_more", self, self.adjustZoom, -5)
  self.ui:addKeyHandler("ingame_reset_zoom", self, self.resetZoom)
end

--- Adjust the current zoom level by a delta
---
--- TODO: This should live in game_ui not world
function World:adjustZoom(delta)
  local scr_w = self.app.video:getRenderSize()
  local factor = self.ui.app.config.zoom_speed
  local virtual_width = scr_w / (self.ui.zoom_factor or 1)

  -- The modifier is a normal distribution to make it more difficult to zoom at the extremes
  local modifier = math.exp(-((self.ui.zoom_factor - 1) ^ 2) / 2) / math.sqrt(2 * math.pi)

  if modifier < 0.05 or modifier > 1 then
    modifier = 0.05
  end

  virtual_width = virtual_width - delta * factor * modifier
  if virtual_width < 200 * self.app.gfx:getWindowDisplayScale() then
    return false
  end

  return self.ui:setZoom(scr_w / virtual_width, true)
end

function World:resetZoom()
  return self.ui:setZoom(1, false)
end

--- Initialize the game level (available diseases, winning conditions).
--- @param app App Game application.
--- @param avail_rooms any Available rooms in the level.
function World:initLevel(app, avail_rooms)
  local existing_rooms = {}
  for _, avail_room in ipairs(avail_rooms) do
    existing_rooms[avail_room.room.id] = true
  end

  -- Determine available diseases
  self.available_diseases = {}
  local level_config = self.map.level_config
  local visual = level_config.visuals
  local non_visual = level_config.non_visuals
  for _, disease in ipairs(app.diseases) do
    if not disease.pseudo then
      local vis_id = disease.visuals_id
      local nonvis_id = disease.non_visuals_id

      local vis = 1
      if visual and (visual[vis_id] or non_visual[nonvis_id]) then
        vis = vis_id and visual[vis_id].Value or non_visual[nonvis_id].Value
      end
      if vis ~= 0 then
        for _, room_id in ipairs(disease.treatment_rooms) do
          if existing_rooms[room_id] == nil then
            print("Warning: Removing disease \"" .. disease.id ..
                  "\" due to missing treatment room \"" .. room_id .. "\".")
            vis = 0 -- Missing treatment room, disease cannot be treated. Remove it.
            break
          end
        end
      end
      -- TODO: Where the value is greater that 0 should determine the frequency of the patients
      if vis ~= 0 then
        self.available_diseases[#self.available_diseases + 1] = disease
        self.available_diseases[disease.id] = disease
      end
    end
  end
  -- Apply level-defined pricing to diseases on new game:
  self:applyLevelStartPrices()
  if #self.available_diseases == 0 and self.map.level_number ~= "MAP EDITOR" then
    -- No diseases are needed if we're actually in the map editor!
    print("Warning: This level does not contain any diseases")
  end

  self:determineWinningConditions()
end

--- Apply level-defined pricing to all available diseases.
function World:applyLevelStartPrices()
  local config = self.map and self.map.level_config
  if not (config and config.expertise and self.available_diseases) then return end

  for _, disease in ipairs(self.available_diseases) do
    local expertise = disease.expertise_id and config.expertise[disease.expertise_id]
    if expertise and expertise.StartPrice then
      disease.cure_price = expertise.StartPrice
    end
  end
end

function World:toggleInformation()
  self.room_information_dialogs = not self.room_information_dialogs
end

--- In EndConditions, collect and test the win and lose conditions of the level.
function World:determineWinningConditions()
  self.endconditions = EndConditions(self.map.level_config,
      self.map.level_number, self.free_build_mode)
end

--- Find the rooms available at the level.
--- @return (list) Available rooms, with discovery state at start, and build_cost.
function World:getAvailableRooms()
  local avail_rooms = {}

  local cfg_objects = self.map.level_config.objects
  local cfg_rooms = self.map.level_config.rooms
  for _, room in ipairs(self.app.rooms) do
    -- Add build cost based on level files for all rooms.
    -- For now, sum it up so that the result is the same as before.
    -- TODO: Change the whole build process so that this value is
    -- the room cost only? (without objects)
    local build_cost = cfg_rooms[room.level_config_id].Cost
    local available = true
    local is_discovered = true
    -- Make sure that all objects needed for this room are available
    for name, no in pairs(room.objects_needed) do
      local spec = cfg_objects[self.app.objects[name].thob]
      if spec.AvailableForLevel == 0 then
        -- It won't be possible to build this room at all on the level.
        available = false
      elseif spec.StartAvail == 0 then
        -- Ok, it will be available at some point just not from the beginning.
        is_discovered = false
      end
      -- Add cost for this object.
      build_cost = build_cost + cfg_objects[self.app.objects[name].thob].StartCost * no
    end

    if available then
      avail_rooms[#avail_rooms + 1] = {room = room, is_discovered = is_discovered, build_cost = build_cost}
    end
  end
  return avail_rooms
end

--- Get the hospital controlled by the (single) player.
--- @return (Hospital) # The hospital controlled by the (single) player.
function World:getLocalPlayerHospital()
  -- NB: UI code can get the hospital to use via ui.hospital
  -- TODO: Make this work in multiplayer?
  return self.hospitals[1]
end

--- Identify the tiles on the map suitable for spawning `Humanoid`s from.
--- @return ({x: integer, y: integer, direction: string}[]) 0-8 spawn points of the map.
function World:calculateSpawnTiles()
  local spawn_points = {}
  local w, h = self.map.width, self.map.height
  local directions = {
    {direction = "north", origin = {1, 1}, step = { 1,  0}},
    {direction = "east" , origin = {w, 1}, step = { 0,  1}},
    {direction = "south", origin = {w, h}, step = {-1,  0}},
    {direction = "west" , origin = {1, h}, step = { 0, -1}},
  }
  for _, edge in ipairs(directions) do
    -- Find all possible spawn points on the edge
    local xs = {}
    local ys = {}
    local x, y = edge.origin[1], edge.origin[2]
    while not (x < 1 or x > w or y < 1 or y > h) do
      if self.pathfinder:isReachableFromHospital(x, y) then
        xs[#xs + 1] = x
        ys[#ys + 1] = y
      end
      x = x + edge.step[1]
      y = y + edge.step[2]
    end

    -- Choose at most 8 points for the edge
    local num = math.min(8, #xs)
    for i = 1, num do
      local index = math.floor((i - 0.5) / num * #xs + 1)
      spawn_points[#spawn_points + 1] = {x = xs[index], y = ys[index], direction = edge.direction}
    end
  end
  return spawn_points
end

--- Function to determine whether a given disease is available for new patients.
--- @param self (World) World object.
--- @param disease (disease) Disease to test.
--- @param hospital (Hospital) Hospital that needs a new patient.
--- @return (boolean) Whether the disease is usable for new spawned patients.
local function isDiseaseUsableForNewPatient(self, disease, hospital)
  if disease.only_emergency then return false end
  local level_config = self.map.level_config
  if disease.visuals_id then
    -- level files can delay visuals to a given month
    -- and / or until a given number of patients have arrived
    local hold_visual_months = level_config.gbv.HoldVisualMonths
    local hold_visual_peep_count = level_config.gbv.HoldVisualPeepCount

    -- if the month is greater than either of these values then visuals will not appear in the game
    if (hold_visual_months and hold_visual_months > self.game_date:monthOfGame()) or
        (hold_visual_peep_count and hold_visual_peep_count > hospital.num_visitors) then
      return false
    end

    -- The value against #visuals_available determines from which month a disease can appear.
    -- 0 means it can show up anytime.
    return level_config.visuals_available[disease.visuals_id].Value < self.game_date:monthOfGame()
  elseif disease.non_visuals_id then
    -- Non-visual disease. Simply check the month it can appear from has passed
    -- 0 means it can show up anytime.
    return level_config.non_visuals_available[disease.non_visuals_id].Value < self.game_date:monthOfGame()
  end
  error("disease has neither visuals_id or non_visuals_id")
end

--- Private function to assess the shortest path between all spawn points and desks
--- @param staffed_desks (table) All staffed reception desks
--- @param spawns (table) All available spawn points
--- @return ({x: integer, y:integer, direction: string} | boolean) # Optimal spawn point to the nearest reception desk or false on failure
--- @private
function World:_findClosestSpawnToDesk(staffed_desks, spawns)
  local best_spawn_point, distance
  local function testNewSpawnPath(desk, spawn)
    local new_dist = self:getPathDistance(desk.tile_x, desk.tile_y, spawn.x, spawn.y)
    if not new_dist then return end
    if not distance or new_dist < distance then
      distance = new_dist
      best_spawn_point = spawn
    end
  end

  for _, spawn in ipairs(spawns) do
    for _, desk in ipairs(staffed_desks) do
      testNewSpawnPath(desk, spawn)
    end
  end

  if not best_spawn_point then
    local msg =
        "Warning: Path not found between any spawn point and staffed desk. " ..
        "Humanoid will still likely find its own way."
    self:gameLog(msg)
    return false
  end
  return best_spawn_point
end

--- Spawn a patient from a spawn point for the given hospital.
--- @param opt_hospital (Hospital?) Hospital that the new patient should visit.
--- @return (Patient | nil) entity The spawned patient, or 'nil' if no patient spawned.
function World:spawnPatient(opt_hospital)
  local disease = self:getNewPatientDisease()

  local hospital
  if not opt_hospital then
    hospital = self:chooseHospitalForPatient(disease)
  else
    hospital = opt_hospital
  end

  -- The level might not contain any diseases
  local UIInformation = _G["UIInformation"] ---@type UIInformation
  if #self.available_diseases < 1 then
    self.ui:addWindow(UIInformation(self.ui, {"There are no diseases on this level! Please add some to your level."}))
    return
  end
  if #self.spawn_points == 0 then
    self.ui:addWindow(UIInformation(self.ui, {"Could not spawn patient because no spawn points are available. Please place walkable tiles on the edge of your level."}))
    return
  end

  -- Still need to count them even though you haven't got a staffed desk
  -- and you also don't want to spawn them on the map
  hospital.spawn_attempts = hospital.spawn_attempts + 1
  if not hospital:hasReceptionDesk(true) then
    if not hospital:isPlayerHospital() then
      -- TODO: Count patients for AIHospital for now.
      -- But remove this count for AIHospital capable of building a reception desk.
      hospital:countNewPatient()
    end
    return
  end

  -- Construct patient.
  local spawns = self.spawn_points
  -- Let the first patient to the player use the shortest path to a reception desk
  local spawn_point = hospital:isPlayerHospital() and not hospital:hadPatients() and
      self:_findClosestSpawnToDesk(hospital:getReceptionDesks(true), spawns) or
      spawns[math.random(1, #spawns)]

  local patient = self:newEntity("Patient", 2, 1)
  local SpawnAction = _G["SpawnAction"] ---@type SpawnAction
  patient:setDisease(disease)
  patient:setNextAction(SpawnAction("spawn", spawn_point))
  patient:setHospital(hospital)
  return patient
end

--- A VIP is invited (or he invited himself) to the player hospital.
--- @param name (string) Name of the VIP
function World:spawnVIP(name)
  local hospital = self:getLocalPlayerHospital()

  local vip = self:newEntity("Vip", 2, 2)
  vip:setType("VIP")
  vip.name = name
  vip.enter_deaths = hospital.num_deaths
  vip.enter_visitors = hospital.num_visitors
  vip.enter_cures = hospital.num_cured
  vip.enter_patients = #hospital.patients
  -- VIP's room visit chance is 50% if total rooms in hospital is less than 80 (makes a math.random with 0 and 1 possibilities).
  -- Else decided by total rooms / 40 (0, 1, 2 [33%]; 0, 1, 2, 3 [25%] etc)
  local rooms_threshold = 79
  if #self.rooms > rooms_threshold then
    vip.room_visit_chance = math.floor(#self.rooms / 40)
  end

  local SpawnAction = _G["SpawnAction"] ---@type SpawnAction
  local SeekReceptionAction = _G["SeekReceptionAction"] ---@type SeekReceptionAction

  local spawn_point = self.spawn_points[math.random(1, #self.spawn_points)]
  vip:setNextAction(SpawnAction("spawn", spawn_point))
  vip:setHospital(hospital)
  vip:updateDynamicInfo()
  hospital:onSpawnVIP()
  vip:queueAction(SeekReceptionAction())
end

--- Enable or disable salary raise events.
--- @param mode (boolean) If true, do not create salary raise events.
function World:debugDisableSalaryRaise(mode)
  self.debug_disable_salary_raise = mode
end

local staff_to_make = {
  {class = "Doctor",       name = "doctor",       conf = "Doctors"      },
  {class = "Nurse",        name = "nurse",        conf = "Nurses"       },
  {class = "Handyman",     name = "handyman",     conf = "Handymen"     },
  {class = "Receptionist", name = "receptionist", conf = "Receptionists"},
}
function World:makeAvailableStaff(month)
  local conf_entry = 0
  local cfg_staff_levels = self.map.level_config.staff_levels
  while cfg_staff_levels[conf_entry + 1] and cfg_staff_levels[conf_entry + 1].Month <= month do
    conf_entry = conf_entry + 1
  end
  self.available_staff = {}
  for _, info in ipairs(staff_to_make) do
    local num
    local ind = conf_entry
    while not num do
      assert(ind >= 0, "Staff amount " .. info.conf .. " not existent (should at least be given by base_config).")
      num = cfg_staff_levels[ind][info.conf]
      ind = ind - 1
    end

    local StaffProfile = _G["StaffProfile"] ---@type StaffProfile
    local group = {}
    for i = 1, num do
      group[i] = StaffProfile(self, info.class, _S.staff_class[info.name])
      group[i]:randomise(month)
    end
    self.available_staff[info.class] = group
  end
end

--- Register a callback for when `Humanoid`s enter or leave a given tile.
--- Note that only one callback may be registered to each tile.
---
--- Callback assumes the object has an `onOccupantChange` method that will be
--- called with `+1` or `-1` whenever a `Humanoid` enters respectively leaves
--- the given tile.
--- @param x (integer) The 1-based X coordinate of the tile to monitor.
--- @param y (integer) The 1-based Y coordinate of the tile to monitor.
--- @param object (Object) Object that is called.
function World:notifyObjectOfOccupants(x, y, object)
  local idx = (y - 1) * self.map.width + x
  self.objects_notify_occupants[idx] =  object or nil
end

function World:getObjectToNotifyOfOccupants(x, y)
  local idx = (y - 1) * self.map.width + x
  return self.objects_notify_occupants[idx]
end

--- Place objects from a map file onto the map.
--- @param objects (Object[]) Objects to place.
function World:createMapObjects(objects)
  self.delayed_map_objects = {}

  for _, object in ipairs(objects) do
    self:_createMapObject(object)
  end
end

local flag_cache = {}
--- Internal function for placing an object from the map file.
--- @param object Object to place.
--- @private
function World:_createMapObject(object)
  local x, y, thob, flags = unpack(object)
  local object_id = self.object_id_by_thob[thob]
  if not object_id then
    print("Warning: Map contained object with unrecognised THOB (" .. thob
        .. ") at " .. x .. "," .. y)
    return
  end

  local object_type = self.object_types[object_id]
  if not object_type or not object_type.supports_creation_for_map then
    print("Warning: Unable to create map object " .. object_id .. " at "
        .. x .. "," .. y)
    return
  end

  local map = self.map.th
  local parcel = map:getCellFlags(x, y, flag_cache).parcelId
  if parcel ~= 0 and map:getPlotOwner(parcel) == 0 then
    -- Delay making objects which are on plots which haven't been purchased yet
    self.delayed_map_objects[{object_id, x, y, flags, "map object"}] = parcel

  else
    self:newObject(object_id, x, y, flags, "map object")
  end
end

--- Change owner of a plot.
--- @param parcel (integer) Plot to change.
--- @param owner (integer) New owner (may be 0).
function World:setPlotOwner(parcel, owner)
  self.map:setPlotOwner(parcel, owner)
  if owner ~= 0 and self.delayed_map_objects then
    for info, p in pairs(self.delayed_map_objects) do
      if p == parcel then
        self:newObject(unpack(info))
        self.delayed_map_objects[info] = nil
      end
    end
  end
  self.map.th:updateShadows()
end

--- Register a function to be called whenever a room has been deactivated (crashed or edited).
--- @param callback (function) A function taking one argument: a `Room`.
function World:registerRoomRemoveCallback(callback)
  self.room_remove_callbacks[callback] = true
end

--- Unregister a function from being called whenever a room has been deactivated (crashed or edited).
--- @param callback (function) A function previously passed to `registerRoomRemoveCallback`.
function World:unregisterRoomRemoveCallback(callback)
  self.room_remove_callbacks[callback] = nil
end

function World:newRoom(x, y, w, h, room_info, ...)
  local id = #self.rooms + 1
  -- Note: Room IDs will be unique, but they may not form continuous values
  -- from 1, as IDs of deleted rooms may not be re-issued for a while
  local class = room_info.class and _G[room_info.class] or _G["Room"] ---@type Room
  local hospital = self:getHospital(x, y)
  local room = class(x, y, w, h, id, room_info, self, hospital, ...)

  self.rooms[id] = room
  self:clearCaches()
  return room
end

--- Called when a room has been completely built and is ready to use.
--- @param room (Room) The new room.
function World:markRoomAsBuilt(room)
  room:roomFinished()
  local hosp = room.hospital
  local diag_disease = hosp.disease_casebook["diag_" .. room.room_info.id]
  if diag_disease and not diag_disease.discovered then
    hosp.disease_casebook["diag_" .. room.room_info.id].discovered = true
  end
  for _, entity in ipairs(self.entities) do
    if entity.notifyNewRoom then
      entity:notifyNewRoom(room)
    end
  end
end

--- Called when a room has been deactivated (crashed or edited)
function World:notifyRoomRemoved(room)
  self.dispatcher:dropFromQueue(room)
  for callback in pairs(self.room_remove_callbacks) do
    callback(room)
  end
end

--- Clear all internal caches which are dependent upon map state / object position
function World:clearCaches()
  self.idle_cache = {}
end

function World:initWallTypes()
  self.wall_id_by_block_id = {}
  for _, wall_type in pairs(self.wall_types) do
    for _, set in ipairs({"inside_tiles", "outside_tiles", "window_tiles"}) do
      for _, id in pairs(wall_type[set]) do
        self.wall_id_by_block_id[id] = wall_type.id
      end
    end
  end
  self.wall_set_by_block_id = {}
  for _, wall_type in pairs(self.wall_types) do
    for _, set in ipairs({"inside_tiles", "outside_tiles", "window_tiles"}) do
      for _, id in pairs(wall_type[set]) do
        self.wall_set_by_block_id[id] = set
      end
    end
  end
  self.wall_dir_by_block_id = {}
  for _, wall_type in pairs(self.wall_types) do
    for _, set in ipairs({"inside_tiles", "outside_tiles", "window_tiles"}) do
      for name, id in pairs(wall_type[set]) do
        self.wall_dir_by_block_id[id] = name
      end
    end
  end
end

function World:getWallIdFromBlockId(block_id)
  -- Remove the transparency flag if present.
  if self.ui.transparent_walls then
    block_id = block_id - 1024
  end
  return self.wall_id_by_block_id[block_id]
end

function World:getWallSetFromBlockId(block_id)
  -- Remove the transparency flag if present.
  if self.ui.transparent_walls then
    block_id = block_id - 1024
  end
  return self.wall_set_by_block_id[block_id]
end

function World:getWallDirFromBlockId(block_id)
  -- Remove the transparency flag if present.
  if self.ui.transparent_walls then
    block_id = block_id - 1024
  end
  return self.wall_dir_by_block_id[block_id]
end


-- Game speeds. The second value is the number of world clicks that pass for each
-- in-game tick and the first is the number of hours to progress when this
-- happens.
local tick_rates = {
  ["Pause"]              = {0, 1},
  ["Slowest"]            = {1, 56}, -- 1 hour per s
  ["Slower"]             = {1, 12}, -- 1 hour per 216ms
  ["Normal"]             = {1, 3}, -- 1 hour per 54 ms
  ["Max speed"]          = {1, 2}, -- 1 hour per 36 ms
  ["And then some more"] = {1, 1}, -- 1 hour per 18ms
  ["Speed Up"]           = {8, 1},
}

function World:speedUp()
  self:setSpeed("Speed Up")
end

function World:previousSpeed()
  if self:isCurrentSpeed("Speed Up") then
    self:setSpeed(self.prev_speed)
  end
end

--- Test the given speed.
--- @param speed (string) The speed to test.
--- Return (boolean) # True if the given speed the same as the current speed.
function World:isCurrentSpeed(speed)
  local hours_per_tick, tick_rate = unpack(tick_rates[speed])
  return self.hours_per_tick == hours_per_tick and self.tick_rate == tick_rate
end

--- Return the name of the current speed, relating to a key in tick_rates.
function World:getCurrentSpeed()
  for name, rate in pairs(tick_rates) do
    if rate[1] == self.hours_per_tick and rate[2] == self.tick_rate then
      return name
    end
  end
end

--- Set game speed from a user-facing control.
--- @param new_speed (string) New speed to set.
function World:setUserSpeed(new_speed)
  if self:isMustPauseActive() then return end
  -- If player paused, remember it
  self:setUserPaused(new_speed == "Pause")
  return self:setSpeed(new_speed)
end

--- Set the (approximate) number of seconds per tick.
---
--- Available speeds are "Pause", "Slowest", "Slower", "Normal",
--- "Max speed", or "And then some more".
--- @param new_speed (string) New speed to set.
function World:setSpeed(new_speed)
  if self:isCurrentSpeed(new_speed) then return end
  if self:isMustPauseActive() and new_speed ~= "Pause" then return end -- "Must pause" takes precedence
  if new_speed == "Speed Up" and self:isPaused() then return end
  tracy.Message("Changing speed to " .. new_speed)

  if new_speed == "Pause" then
    self.ui.hospital:tickEarthquake("pause")
    if self:shouldPauseMusicWithGame() then
      TheApp.audio:pauseMusic(pause_game_token)
    end
  end

  local old_speed = self:getCurrentSpeed()
  -- Remember the last normal gameplay speed. Pause and Speed Up are
  -- transient states and should not replace the speed we return to.
  if old_speed ~= "Pause" and old_speed ~= "Speed Up" then
    self.prev_speed = old_speed
  end

  local was_paused = old_speed == "Pause"
  local old_tick_rate = self.tick_rate or 1
  local new_hours_per_tick, new_tick_rate = unpack(tick_rates[new_speed])

  if was_paused then
    self.app.audio:unpauseMusicIfOwned(pause_game_token)
    self.app.audio:tellInterestedEntitiesTheyCanNowPlaySounds()
    self.tick_timer = new_tick_rate
  else
    self.tick_timer = math.ceil((self.tick_timer or 0) / old_tick_rate * new_tick_rate)
  end

  self.hours_per_tick = new_hours_per_tick
  self.tick_rate = new_tick_rate

  self:updateUserInteractionState()

  return false
end

--- Refresh whether the user can interact with the game and presence of the
--- blue filter
function World:updateUserInteractionState()
  self:updateUserActionsAllowed()
  self:updateScreenBlueFilter()
end

--- Called when a must pause window comes into existence and pauses the game
function World:mustPauseWindowAdd()
  self:setSpeed("Pause")
  self:updateUserInteractionState()
end

--- Called when a must pause window is closed and will attempt to unpause
--- the game
function World:mustPauseWindowRemoved()
  if self:isMustPauseActive() then
    return
  end

  if self:isCurrentSpeed("Pause") and not self:isGameUserPaused() then
    self:setSpeed(self.prev_speed)
  end

  self:updateUserInteractionState()
end

--- Check if "Must Pause" mode enabled
--- @return (bool) returns true if "Must Pause" mode enabled
function World:isMustPauseActive()
  return self.ui:anyMustPauseWindowOpen()
end

--- Check if game is currently paused
--- @return (boolean) True if paused
function World:isPaused()
  return self:isCurrentSpeed("Pause")
end

--- Update state of if game has been paused by user
--- @param state (boolean)
function World:setUserPaused(state)
  self.user_paused = state
end

--- Check whether user pause state applies
--- @return true is we are in a user pause
function World:isGameUserPaused()
  return self.user_paused
end

--- Set the "actions allowed" flag according to whether the user can do some actions with UI or not.
function World:updateUserActionsAllowed()
  -- Actions are not allowed when the game in "Must Pause" mode.
  self.user_actions_allowed = not self:isMustPauseActive() and
    (not self:isCurrentSpeed("Pause") or self.app.config.allow_user_actions_while_paused)
end

--- Set the blue filter according to whether the user can build or not.
function World:updateScreenBlueFilter()
  self.app.video:setBlueFilterActive(not self.user_actions_allowed and not self:isMustPauseActive())
end

--- Dedicated function to allow unpausing by pressing 'p' again
function World:pauseOrUnpause()
  if self:isMustPauseActive() then return end -- "Must Pause" takes precedence
  if not self:isCurrentSpeed("Pause") then
    self:setUserPaused(true)
    self:setSpeed("Pause")
  elseif self.prev_speed then
    self:setUserPaused(false)
    self:setSpeed(self.prev_speed)
  end
end

--- Function to check if player can perform actions when paused
--- @return (boolean) # Returns true if player hasn't allowed editing while paused
function World:isUserActionProhibited()
  if self:isMustPauseActive() then return true end
  return self:isCurrentSpeed("Pause") and not self.user_actions_allowed
end

--- Whether pausing the game should pause the background music too.
---@return boolean # True if the music should pause with the game
function World:shouldPauseMusicWithGame()
  if not self:isGameUserPaused() then return false end
  return not TheApp.config.allow_user_actions_while_paused
end

-- Outside (air) temperatures based on climate data for Oxford, taken from
-- Wikipedia. For scaling, 0 degrees C becomes 0 and 50 degrees C becomes 1
local outside_temperatures = {
   4.1  / 50, -- January
   4.4  / 50, -- February
   6.3  / 50, -- March
   8.65 / 50, -- April
  11.95 / 50, -- May
  15    / 50, -- June
  16.95 / 50, -- July
  16.55 / 50, -- August
  14.15 / 50, -- September
  10.5  / 50, -- October
   6.8  / 50, -- November
   4.75 / 50, -- December
}

local start_date = Date()

--- World ticks (every 18ms) are translated to game ticks (or hours) depending
--- on the current speed of the game. There are 50 hours in a TH day.
function World:onTick()
  if self.map.level_number == "MAP EDITOR" then return end

  if self.tick_timer == 0 then
    if self.autosave_next_tick then
      self:_executeAutosave()
      self.autosave_next_tick = false
    end
    if self.game_date == start_date then
      if not self.ui.start_tutorial then
        local UIWatch = _G["UIWatch"] ---@type UIWatch
        self.ui:addWindow(UIWatch(self.ui, "initial_opening"))
      end
      self.ui:showBriefing()
    end
    self.tick_timer = self.tick_rate

    -- Play the hours of the tick one at a time, each with its own date and
    -- the end of day after the last hour of the day, so a tick of several
    -- hours (Speed Up) plays the same as that many ticks of one hour.
    for hour = 1, self.hours_per_tick do
      -- An earthquake may be taking place. Its sound plays once per tick,
      -- not for every hour of a Speed Up tick.
      self.earthquake:tick(hour == 1)

      local new_game_date = self.game_date:plusHours(1)
      -- End of day/month/year, after the last hour of the day was played
      if self.game_date:dayOfMonth() ~= new_game_date:dayOfMonth() then
        for _, hospital in ipairs(self.hospitals) do
          hospital:onEndDay()
        end
        self:onEndDay()
        if self.game_date:isLastDayOfMonth() then
          for _, hospital in ipairs(self.hospitals) do
            hospital:onEndMonth()
          end
          -- Let the hospitals do what they need to do at end of month first.
          if self:onEndMonth() then
            -- Bail out as the game has already been ended.
            return
          end

          if self.game_date:isLastDayOfYear() then
            -- It is crucial that the annual report gets to initialize before onEndYear is called.
            -- Yearly statistics are reset there.
            local UIAnnualReport = _G["UIAnnualReport"] ---@type UIAnnualReport
            self.ui:addWindow(UIAnnualReport(self.ui, self))
            self:onEndYear()
          end
        end
      end
      self.game_date = new_game_date

      self.anims:tick()
      for _, hospital in ipairs(self.hospitals) do
        hospital:tick()
      end
      -- A patient might arrive to the player hospital.
      -- TODO: Multiplayer support.
      local spawn_count = self.spawn_hours[self.game_date:hourOfDay()]
      if spawn_count and self.hospitals[1].opened then
        -- TODO: Should check target hospital, not hospital 1
        for _ = 1, spawn_count do
          self:spawnPatient()
        end
      end
      for _, entity in ipairs(self.entities) do
        if entity.ticks and not entity.to_destroy then
          self.current_tick_entity = entity
          entity:tick()
        end
      end
      self.current_tick_entity = nil
      self:_flushDestroyedEntities()
      self.map:onTick()
      self.map.th:updateTemperatures(outside_temperatures[self.game_date:monthOfYear()],
          0.25 + self.hospitals[1].heating.radiator_heat * 0.3)
      if self.ui then
        self.ui:onWorldTick()
      end
      self.dispatcher:onTick()
      -- A window event during the current hour may have paused the game
      if self:isPaused() then break end
    end
  end
  if self.hours_per_tick > 0 and self.floating_dollars then
    for obj in pairs(self.floating_dollars) do
      obj:tick()
      if obj:isDead() then
        obj:setTile(nil)
        self.floating_dollars[obj] = nil
      end
    end
  end
  self.tick_timer = self.tick_timer - 1
end

--- Creates a save file in the "Autosaves" folder, using the "Autosave-mm-dd.sav" name template for filename.
--- If the "Autosaves" folder does not exist, folder will be created.
function World:_executeAutosave()
  local pathsep = package.config:sub(1, 1)
  local dir = self.app.savegame_dir
  if dir:sub(-1, -1) ~= pathsep then
    dir = dir .. pathsep
  end
  if not lfs.attributes(dir .. "Autosaves", "modification") then
    lfs.mkdir(dir .. "Autosaves")
  end
  local month = string.format("%02d", self.game_date:monthOfYear())
  local day = string.format("%02d", self.game_date:dayOfMonth())
  local filename = "Autosave" .. "-" .. month .. "-" .. day .. ".sav"
  local status, err = pcall(self.app.save, self.app, dir .. "Autosaves" .. pathsep .. filename)
  if not status then
    print("Error while autosaving game: " .. err)
  end
end

--- Change the date of the game to the last hour of this month.
function World:setEndMonth()
  local previous_date = self.game_date
  local first_day_of_next_month = Date(self.game_date:year(), self.game_date:monthOfYear() + 1)
  self.game_date = first_day_of_next_month:plusHours(-1)
  -- Has the date jump caused an emergency to be missed?
  if self:wasEmergencySkipped(previous_date, self.game_date) then
    self:nextEmergency()
  end
end

--- Change the date of the game to the last hour of this year.
function World:setEndYear()
  local previous_date = self.game_date
  local first_day_of_next_year = Date(self.game_date:year() + 1)
  self.game_date = first_day_of_next_year:plusHours(-1)
  -- Has the date jump caused an emergency to be missed?
  if self:wasEmergencySkipped(previous_date, self.game_date) then
    self:nextEmergency()
  end
end

--- Checks if a time jump caused an emergency to be missed
--- @param prev_date (Date) Original game date before jump
--- @param new_date (Date) Game date after time jump
--- @return (boolean) true if emergency has been skipped
function World:wasEmergencySkipped(prev_date, new_date)
  local emer_date = self.next_emergency_date
  return emer_date and emer_date < new_date and prev_date < emer_date
end


-- Called immediately prior to the ingame day changing.
function World:onEndDay()
  local local_hospital = self:getLocalPlayerHospital()
  local Humanoid = _G["Humanoid"] ---@type Humanoid
  for _, entity in ipairs(self.entities) do
    if entity.ticks and class.is(entity, Humanoid) and not entity.to_destroy then
      self.current_tick_entity = entity
      entity:tickDay()
    elseif class.is(entity, Plant) and not entity.to_destroy then
      self.current_tick_entity = entity
      entity:tickDay()
    end
  end
  self.current_tick_entity = nil
  self:_flushDestroyedEntities()

  --check if it's time for a VIP visit
  if self.game_date:isSameDay(self.next_vip_date) then
    if #self.rooms > 0 and local_hospital:hasReceptionDesk(true) then
      local_hospital:createVip()
    else
      self.next_vip_date = self:_generateNextVipDate()
    end
  end

  -- See if its time for an earthquake
  self.earthquake:onEndDay()

  -- Maybe it's time for an emergency?
  if self.game_date:monthOfGame() == self.next_emergency_month and
      self.game_date:dayOfMonth() == self.next_emergency_day then
    -- Postpone it if anything clock related is already underway.
    local UIWatch = _G["UIWatch"] ---@type UIWatch
    if self.ui:getWindow(UIWatch) then
      self.next_emergency_month = self.next_emergency_month + 1
      local month_of_year = 1 + ((self.next_emergency_month - 1) % 12)
      self.next_emergency_day = math.random(1, Date(1, month_of_year):lastDayOfMonth())
    else
      -- Do it only for the player hospital for now. TODO: Multiplayer
      local control = self.map.level_config.emergency_control
      if control[0].Mean or control[0].Random then
        -- The level uses random emergencies, so just create one.
        local_hospital:createEmergency()
      else
        local next_em = self.next_emergency
        -- Find out which disease the emergency patients have.
        local disease
        for _, dis in ipairs(self.available_diseases) do
          if dis.expertise_id == next_em.Illness then
            disease = dis
            break
          end
        end
        if not disease then
          -- Unknown disease! Create a random one instead.
          local_hospital:createEmergency()
        else
          local emergency = {
            disease = disease,
            victims = math.random(next_em.Min, next_em.Max),
            bonus = next_em.Bonus,
            percentage = next_em.PercWin/100,
            killed_emergency_patients = 0,
            cured_emergency_patients = 0,
          }
          local_hospital:createEmergency(emergency)
        end
      end
    end
  end

  self:_prepareSpawnHours()

  -- Autosave
  local day = self.game_date:dayOfMonth()
  if self.app.config.autosave_frequency == 3 then
    -- Daily autosave
    self.autosave_next_tick = true
  elseif self.app.config.autosave_frequency == 2 then
    if day == self.game_date:lastDayOfMonth() or day == 6 or day == 13 or day == 20 or day == 27 then
      -- Weekly autosave
      self.autosave_next_tick = true
    end
  elseif self.app.config.autosave_frequency == 1 then
    if day == self.game_date:lastDayOfMonth() then
      -- Monthly autosave
      self.autosave_next_tick = true
    end
  end
end

function World:checkIfGameWon()
  for i, hosp in ipairs(self.hospitals) do
    if self.endconditions:checkEndGame(hosp) == "win" then
      self:winGame(i)
    end
  end
end

--- Called immediately prior to the ingame month changing.
--- @return boolean # true if the game was killed due to the player losing
function World:onEndMonth()
  -- Also possibly change world spawn rate according to the level configuration.
  local index = 0
  local popn = self.map.level_config.popn
  while popn[index] do
    if popn[index].Month == self.game_date:monthOfGame() - 1 then
      self.monthly_spawn_increase = popn[index].Change
      break
    end
    index = index + 1
  end
  -- Now set the new spawn rate
  self.spawn_rate = self.spawn_rate + self.monthly_spawn_increase
  self:_prepareSpawnDates(false)

  self:makeAvailableStaff(self.game_date:monthOfGame())
  for _, entity in ipairs(self.entities) do
    if entity.checkForDeadlock and not entity.to_destroy then
      self.current_tick_entity = entity
      entity:checkForDeadlock()
    end
  end
  self.current_tick_entity = nil
  self:_flushDestroyedEntities()
end

--- Called when a month ends. Decides on which dates patients arrive during the coming month.
--- @param first_game_month (boolean) Is that the very first date distribution at the level
--- TODO: Requires adjustment for AIHospital spawns; see PR 1986 for progress.
function World:_prepareSpawnDates(first_game_month)
  local local_hospital = self:getLocalPlayerHospital()

  -- Decide on number of visitors
  local number_of_spawns = math.ceil(self.spawn_rate)
  -- If Roujin's Challenge is on, add a fixed bonus to the spawn pool for this player.
  if local_hospital.hosp_cheats:isCheatActive("spawn_rate_cheat") then
    local roujin_bonus = 40
    number_of_spawns = number_of_spawns + roujin_bonus
  end
  -- Compute expected number of patients that arrive while forcing an arrival
  -- if feasible.
  self.spawn_dates = {}

  if number_of_spawns > 0 then
    -- Prepare a schedule for spawning patients by day.
    local target_month = self.game_date:resetDayToFirst():plusMonths(first_game_month and 0 or 1)
    local first_day, last_day = 1, target_month:lastDayOfMonth()
    local force_arrival = true -- Ensure a patient arrives.
    local interval = last_day / number_of_spawns -- Lower interval = more visits.
    local target_day = first_day
    while target_day <= last_day do
      local x = math.p_random(interval)
      target_day = target_day + x
      if target_day <= last_day then
        local count = self.spawn_dates[target_day]
        self.spawn_dates[target_day] = count and count + 1 or 1
        force_arrival = false
      end
    end

    -- Give the poor hospital a patient this month anyway.
    if force_arrival then
      self.spawn_dates[math.floor(math.random(first_day, last_day))] = 1
    end

    self:_prepareSpawnHours()
  end
end

function World:_prepareSpawnHours()
  self.spawn_hours = {}
  -- Any patients tomorrow?
  local date = self.game_date
  local next_day = 1
  if not date:isLastDayOfMonth() then
    local day = date:dayOfMonth()
    next_day = day + 1
  end
  if self.spawn_dates[next_day] then
    -- Prepare a schedule for spawning patients by hour.
    for _ = 1, self.spawn_dates[next_day] do
      local hour = math.random(1, Date.hoursPerDay() - 1)
      local count = self.spawn_hours[hour]
      self.spawn_hours[hour] = count and count + 1 or 1
    end
  end
end

--- Called when it is time to determine when the next emergency should happen
function World:nextEmergency()
  local control = self.map.level_config.emergency_control
  -- Does this level use random emergencies?
  if control[0].Random or control[0].Mean then
    self:scheduleRandomEmergency(control)
    return
  end

  -- Find the next valid emergency entry
  local valid_emergency = false
  while not valid_emergency do
    local emer_num = self.next_emergency_no
    -- First, handle the missing Level 3 emergency[5]
    if not control[emer_num] and control[emer_num + 1] then
      emer_num = emer_num + 1
      self.next_emergency_no = emer_num
    end
    local emergency = control[emer_num]

    -- No more emergencies?
    if not emergency then
      self.next_emergency_month = 0
      self.next_emergency_date = nil
      self.next_emergency = nil
      return
    end

    -- Test the emergency's validity
    self.next_emergency = emergency
    self.next_emergency_no = self.next_emergency_no + 1
    valid_emergency = self:computeNextEmergencyDates(emergency)
  end
end

--- If a level file specifies random emergencies we make the next one as defined by the mean/variance given
--- @param control (table) Contains emergency information from level file
function World:scheduleRandomEmergency(control)
  -- Support standard values for mean and variance
  local mean = control[0].Mean or 180
  local variance = control[0].Variance or 30
  -- How many days until next emergency?
  local days = math.round(math.n_random(mean, variance))
  days = days > 1 and days or 1  -- Don't schedule in the past
  local emergency_date = self.game_date:plusDays(days)

  -- Make it the same format as for "controlled" emergencies
  self.next_emergency_month = emergency_date:monthOfGame()
  self.next_emergency_day = emergency_date:dayOfMonth()
  self.next_emergency_date = Date(1, self.next_emergency_month, self.next_emergency_day) -- TODO: Make more use of this
end

--- Generate the dates for the next emergency
--- @param emergency The next scheduled emergency to take place
--- @return (boolean) true if emergency successfully scheduled
function World:computeNextEmergencyDates(emergency)
  -- Generate the next month and day the emergency should occur at.
  -- Make sure it doesn't happen in the past.
  local start = math.max(emergency.StartMonth, self.game_date:monthOfGame())
  if (emergency.EndMonth < start) then
    return false
  end
  local next_month = math.random(start, emergency.EndMonth)
  self.next_emergency_month = next_month
  local day_start = 1
  if start == emergency.EndMonth then
    day_start = self.game_date:dayOfMonth()
  end
  local day_end = Date(1, next_month):lastDayOfMonth()
  self.next_emergency_day = math.random(day_start, day_end)
  self.next_emergency_date = Date(1, self.next_emergency_month, self.next_emergency_day) -- TODO: Make more use of this
  return self.game_date <= self.next_emergency_date
end

--- Called when it is time to have another VIP
function World:nextVip()
  self.next_vip_date = self:_generateNextVipDate()
end

--- PRIVATE method to generate the next VIP date
--- Note: it is important we ensure this date always is in the future
--- @private
function World:_generateNextVipDate()
  -- Support standard values for mean and bound
  local mean, bound = math.max(self.map.level_config.gbv.MayorLaunch, 1), 30
  -- How many days until next vip?
  local lower, upper = math.max(mean - bound, 1), mean + bound
  local days = math.round(math.t_random(lower, mean, upper))
  return self.game_date:plusDays(days)
end

--- Process that the given player number won the game.
--- @param player_no (integer) Number of the player who just won.
function World:winGame(player_no)
  if player_no == 1 then -- Player won. TODO: Needs to be changed for multiplayer
    local text = {}
    local choice_text, choice
    local bonus_rate = math.random(4,9)
    local with_bonus = self.ui.hospital.cheated and 0 or (self.ui.hospital.player_salary * bonus_rate) / 100
    self.ui.hospital.salary_offer = math.floor(self.ui.hospital.player_salary + with_bonus)
    if self:isCampaign() then
      text, choice_text, choice = self:getCampaignWinningText(player_no)
    else
      local level_info = self.app:readLevelFile(self.map.level_number)
      text[1] = _S.letter.dear_player:format(self.hospitals[player_no].name)
      text[2] = level_info and level_info.end_praise or _S.letter.custom_level_completed
      text[3] = _S.letter.return_to_main_menu
      choice_text = _S.fax.choices.return_to_main_menu
      choice = "return_to_main_menu"
    end
    local message = {
      {text = text[1]},
      {text = text[2]},
      {text = text[3]},
      choices = {
        {text = choice_text, choice = choice},
        {text = _S.fax.choices.decline_new_level, choice = "stay_on_level"},
      },
    }
    local --[[persistable:world_win_game_message_close_callback]] function callback ()
      local world = self.ui.app.world
      if world then
        world.hospitals[player_no].game_won = false
        if world:isCurrentSpeed("Pause") then
          world:setSpeed(world.prev_speed)
        end
      end
    end
    self.hospitals[player_no].game_won = true
    self:previousSpeed()
    local bottom_panel = self.ui.bottom_panel
    bottom_panel:queueMessage("information", message, nil, 0, 2, callback)
    local queued = bottom_panel.message_queue[#bottom_panel.message_queue]
    local icon = queued and queued.message == message and queued.drawer_icon
    -- As in the original game, the level won movie comes first, ending with
    -- the letter typed out on its paper and answered there: the tick for the
    -- first choice, the cross to stay on the level. If the movie is skipped,
    -- or cannot be played, the letter is the fax.
    local chosen
    local function after_movie()
      -- This fax (others may have come since), unless another game was
      -- loaded meanwhile.
      if not icon or self.ui.app.world ~= self or
          not bottom_panel:showMessageIcon(icon) then
        return
      end
      if chosen then
        icon:removeMessage(chosen)
      else
        icon:openMessage()
      end
    end
    self.ui.app.moviePlayer:playWinLevelMovie(after_movie,
        {text[1], text[2], text[3]}, function(answer) chosen = answer end)
  end
end

--- Finds what text the winning fax should contain, and which choices the player has.
---
--- The three returned strings are:
--- Text to show in the fax, text that accompanies the "continue"-choice the player
--- has, and whether it is the "return_to_main_menu" choice or the "accept_new_level" choice.
--- @param player_no (integer) Which player that will see the message.
--- @return string[] choices The strings of the three choices.
--- @return string next_text The string what to do next.
--- @return string next_name The name of what to do next.
function World:getCampaignWinningText(player_no)
  local text = {}
  local choice_text, choice
  local hosp = self:getLocalPlayerHospital()
  local repeated_offer = hosp.win_declined
  local has_next = false
  if type(self.map.level_number) == "number" then
    local no = tonumber(self.map.level_number)
    has_next = no < 12 and not self.app.using_demo_files
    -- Standard letters 1-4:  normal
    -- Standard letters 5-8:  repeated offer
    -- Standard letters 9-12: last level
    local letter_idx = math.random(1, 4) + (not has_next and 8 or repeated_offer and 4 or 0)
    for key, value in ipairs(_S.letter[letter_idx]) do
      text[key] = value
    end
    text[1] = text[1]:format(self.hospitals[player_no].name)
    text[2] = text[2]:format(self.hospitals[player_no].salary_offer)
    text[3] = text[3]:format(_S.level_names[self.map.level_number + 1])
  else
    local campaign_info = self.campaign_info
    local next_level_name, next_level_info
    if campaign_info then
      for i, level in ipairs(campaign_info.levels) do
        local filename = self.map.level_filename or self.map.level_number
        if filename == level then
          has_next = i < #campaign_info.levels
          if has_next then
            next_level_info = self.app:readLevelFile(campaign_info.levels[i + 1], campaign_info.folder)
            if not next_level_info then
              return {_S.letter.campaign_level_missing:format(campaign_info.levels[i + 1]), "", ""},
                     _S.fax.choices.return_to_main_menu,
                     "return_to_main_menu"
            end
            next_level_name = next_level_info.name
          end
          break
        end
      end
    end
    local level_info = self.app:readLevelFile(self.map.level_filename or self.map.level_number,
        campaign_info.folder)
    text[1] = _S.letter.dear_player:format(self.hospitals[player_no].name)
    if has_next then
      if level_info and level_info.end_praise then
        text[2] = level_info.end_praise:format(next_level_name)
      else
        text[2] = _S.letter.campaign_level_completed:format(next_level_name)
      end
    else
      text[2] = campaign_info.winning_text and campaign_info.winning_text or _S.letter.campaign_completed
    end
    text[3] = ""
  end
  if has_next then
    choice_text = _S.fax.choices.accept_new_level
    choice = "accept_new_level"
  else
    choice_text = _S.fax.choices.return_to_main_menu
    choice = "return_to_main_menu"
  end
  return text, choice_text, choice
end

--- Cause the player with the player number player_no to lose.
--- @param player_no (number) The number of the player which should lose.
--- @param reason (string) [optional] The name of the criterion the player lost to.
--- @param limit (number) [optional] The number the player went over/under which caused him to lose.
function World:loseGame(player_no, reason, limit)
  if player_no == 1 then -- TODO: Multiplayer
    self.ui.app.moviePlayer:playLoseMovie()
    local message = {_S.information.level_lost[1]}
    if reason then
      message[2] = _S.information.level_lost[2]
      message[3] = _S.information.level_lost[reason]:format(limit)
    else
      message[2] = _S.information.level_lost["cheat"]
     end
    self.ui.app:loadMainMenu(message)
  end
end

--- Called immediately prior to the ingame year changing.
function World:onEndYear()
  for _, hospital in ipairs(self.hospitals) do
    hospital:onEndYear()
  end

  -- This is done here instead of in onEndMonth so that the player gets
  -- the chance to receive money or reputation from trophies and awards first.
  for i, hosp in ipairs(self.hospitals) do
    local reason, limit = self.endconditions:checkEndGame(hosp)
    if limit then
      self:loseGame(i, reason, limit)
      if i == 1 then
        return true
      end
    end
  end
end

--- Calculate the distance of the shortest path (along passable tiles) between
--- the two given map tiles. This operation is commutative (swapping (x1, y1)
--- with (x2, y2) has no effect on the result) if both tiles are passable.
--- @param x1 (integer) X-cordinate of first tile's Lua tile coordinates.
--- @param y1 (integer) Y-cordinate of first tile's Lua tile coordinates.
--- @param x2 (integer) X-cordinate of second tile's Lua tile coordinates.
--- @param y2 (integer) Y-cordinate of second tile's Lua tile coordinates.
--- @return (integer | boolean) # The distance of the shortest path, or false if there is no path.
function World:getPathDistance(x1, y1, x2, y2)
  return self.pathfinder:findDistance(x1, y1, x2, y2)
end

function World:getPath(x, y, dest_x, dest_y)
  return self.pathfinder:findPath(x, y, dest_x, dest_y)
end

--- Find an tile for idling.
--- @param x X coordinate of the queue position.
--- @param y Y coordinate of the queue position.
--- @param idx (integer) Randomization factor for the idle tile, returns Nth candidate tile.
--- @param parcel_id (integer?) Optional parcel of the indoor returned idling tile.
--- @return {x: integer, y: integer} # Position of an idle tile if it exists.
function World:getIdleTile(x, y, idx, parcel_id)
  local cache_idx = (y - 1) * self.map.width + x
  local cache = self.idle_cache[cache_idx]
  if not cache then
    cache = {
      x = {},
      y = {},
    }
    self.idle_cache[cache_idx] = cache
  end
  if not cache.x[idx] then
    local ix, iy = self.pathfinder:findIdleTile(x, y, idx, parcel_id or 0)
    if not ix then
      return ix, iy
    end
    cache.x[idx] = ix
    cache.y[idx] = iy
  end
  return cache.x[idx], cache.y[idx]
end

--- Сhecks whether a tile is occupied by any humanoid.
--- @param x (integer) the queried tile's x coordinate.
--- @param y (integer) the queried tile's y coordinate.
--- @return (boolean) true if any humanoid is occupy the tile.
function World:anyHumanoidObscuringArea(x, y)
  -- Search for humanoids on the given tile and all neighboring tiles, but not diagonal ones
  local humanoids = self.entity_map:getHumanoidsInSquareAndInAdjacentSquares(x, y)
  for _, humanoid in ipairs(humanoids) do
    if humanoid:isObscuringArea(x - 1, x + 1, y - 1, y + 1) then
      return true
    end
  end
  return false
end

function World:getFreeBench(x, y, distance)
  local bench, rx, ry, bench_distance
  local object_type = self.object_types.bench
  x, y, distance = math.floor(x), math.floor(y), math.ceil(distance)
  self.pathfinder:findObject(x, y, object_type.thob, distance, function(xpos, ypos, d, dist)
    local b = self:getObject(xpos, ypos, "bench", true)
    if b and not b.user and not b.reserved_for and not b.picked_up then
      local orientation = object_type.orientations[b.direction]
      if orientation.pathfind_allowed_dirs[d] then
        rx = xpos + orientation.use_position[1]
        ry = ypos + orientation.use_position[2]
        bench = b
        bench_distance = dist
        return true
      end
    end
    return false
  end)
  return bench, rx, ry, bench_distance
end

--- Checks whether the given tile is part of a nearby object (walkable tiles
---  count as part of the object)
--- @param x (integer) X position of the given tile.
--- @param y (integer) Y position of the given tile.
--- @param distance (integer) The number of tiles away from the tile to search.
--- @return (boolean) # Whether the tile is part of a nearby object.
function World:isTilePartOfNearbyObject(x, y, distance)
  for o in pairs(self:findAllObjectsNear(x, y, distance)) do
    for _, xy in ipairs(o:getWalkableTiles()) do
      if xy[1] == x and xy[2] == y then
        return true
      end
    end
  end
  return false
end

--- Returns a set of all objects near the given position but if supplied only of the given object type.
--- @param x (integer) The x-coordinate at which to originate the search
--- @param y (integer) The y-coordinate
--- @param distance (integer) The number of tiles away from the origin to search
--- @param object_type_name (string) The name of the objects that are being searched for
--- @return Object[] # The found objects.
function World:findAllObjectsNear(x, y, distance, object_type_name)
  if not distance then
    -- Note that regardless of distance, only the room which the humanoid is in
    -- is searched (or the corridor if the humanoid is not in a room).
    distance = 2^30
  end
  local objects = {}
  local thob = 0
  if object_type_name then
    local obj_type = self.object_types[object_type_name]
    if not obj_type then
      error("Invalid object type name: " .. object_type_name)
    end
    thob = obj_type.thob
  end

  local callback = function(xpos, ypos)
    local obj = self:getObject(xpos, ypos, object_type_name)
    if obj then
      objects[obj] = true
    end
  end
  self.pathfinder:findObject(x, y, thob, distance, callback)
  return objects
end

--- Find all objects of the given type near the humanoid.
--- Note that regardless of distance, only the room which the humanoid is in
--- is searched (or the corridor if the humanoid is not in a room).
---
--- When no callback is specified then the first object found is returned,
--- along with its usage tile position. This may return an object already being
--- used - if you want to find an object not in use (in order to use it),
--- then call findFreeObjectNearToUse instead.
--- @param humanoid (Humanoid) The humanoid to search around
--- @param object_type_name (string) The objects to search for
--- @param distance? (integer) Maximum L1 distance to search from humanoid. If nil then everywhere in range will be searched.
--- @param only_usable? (boolean) If true the object must be permitted for use
--- @param callback? (function) Function to call for each result. If it returns true then the search will be ended.
function World:findObjectNear(humanoid, object_type_name, distance, only_usable, callback)
  if not distance then
    distance = 2^30
  end
  local obj, ox, oy
  if not callback then
    -- The default callback returns the first object found
    callback = function(x, y, d)
      obj = self:getObject(x, y, object_type_name, only_usable)
      if obj then
        local orientation = obj.object_type.orientations
        if orientation then
          orientation = orientation[obj.direction]
          if not orientation.pathfind_allowed_dirs[d] then
            return
          end
          x = x + orientation.use_position[1]
          y = y + orientation.use_position[2]
        end
        ox = x
        oy = y
        return true
      end
    end
  end
  local thob = 0
  if type(object_type_name) == "table" then
    local original_callback = callback
    callback = function(x, y, ...)
      local cb_obj = self:getObject(x, y, object_type_name, only_usable)
      if cb_obj then
        return original_callback(x, y, ...)
      end
    end
  elseif object_type_name ~= nil then
    local obj_type = self.object_types[object_type_name]
    if not obj_type then
      error("Invalid object type name: " .. object_type_name)
    end
    thob = obj_type.thob
  end
  self.pathfinder:findObject(humanoid.tile_x, humanoid.tile_y, thob, distance,
    callback)
  -- These return values are only relevant for the default callback - are nil
  -- for custom callbacks
  return obj, ox, oy
end

--- Find a free near object to use.
---
--- The `which` parameter can be
--- * `"near"`, then the nearest object is taken with 50% probability,
---   the second nearest with 25%, and so on.
--- * `"far"`, then the furthest object is taken.
--- * `nil` or `false`, which act the same as `"near"`.
--- @param humanoid (Humanoid) The humanoid to search around
--- @param object_type_name (string) The name of the objects to search for
--- @param which (string|nil|boolean) What to search for.
--- @param current_object (Object?) Object to ignore in the search.
function World:findFreeObjectNearToUse(humanoid, object_type_name, which, current_object)
  local object, ox, oy
  self:findObjectNear(humanoid, object_type_name, nil, true, function(x, y, d)
    local obj = self:getObject(x, y, object_type_name)
    if not obj or obj.user or obj.picked_up or
        (obj.reserved_for and obj.reserved_for ~= humanoid) or
        (current_object and obj == current_object) then
      return
    end
    local orientation = obj.object_type.orientations
    if orientation then
      orientation = orientation[obj.direction]
      if not orientation.pathfind_allowed_dirs[d] then
        return
      end
      x = x + orientation.use_position[1]
      y = y + orientation.use_position[2]
    end
    object = obj
    ox = x
    oy = y
    if which == "far" then -- luacheck: ignore 542
      -- just take the last found object, so don't ever abort
    elseif which == "near" then
      -- abort at each item with 50% probability
      local chance = math.random(1, 2)
      if chance == 1 then
        return true
      end
    else
      -- default: return at the first found item
      return true
    end
  end)
  return object, ox, oy
end

--- Finds the most desirable room of a given room type for the provided humanoid.
---
--- The `mode` parameter can be:
--- * `"nearest"` or `nil` to return the nearest room, or
--- * `"advanced"` that prefers a near room but also takes into account queue size/staffing
--- @param humanoid (Humanoid) The queried NPC (start point)
--- @param room_type_id (string) The room we are looking for
--- @param max_distance (number) The maximum distance away a room will be considered from the humanoid
--- @param mode (string) How to select a room.
--- @return (Room|nil) # The best room for the huamnoid or nil if no room exists within the maximum distance
function World:findRoomNear(humanoid, room_type_id, max_distance, mode)
  assert(type(room_type_id) == "string", "Room type id given is not a string!")
  local room
  local score
  if not mode then
    mode = "nearest" -- default mode
  end
  if not max_distance then
    max_distance = 2^30
  end

  for _, r in pairs(self.rooms) do
    if r.built and r.room_info.id == room_type_id and r.is_active then
      local x, y = r:getEntranceXY(false)
      local d = self:getPathDistance(humanoid.tile_x, humanoid.tile_y, x, y)

      if d and d <= max_distance then
        local this_score = d

        if mode == "advanced" then
          this_score = this_score + r:getUsageScore()
        end

        if not score or this_score < score then
          score = this_score
          room = r
        end
      end
    end
  end
  return room
end

--- Setup an animated floating money amount above a patient.
--- @param patient (Patient) Patient to float above.
--- @param amount (integer) Amount of money to display.
--- @param insurance (boolean) Whether the money was paid by an insurance company.
function World:newFloatingDollarSign(patient, amount, insurance)
  if self.free_build_mode or patient.hospital ~= self:getLocalPlayerHospital() then
    return
  end
  if not self.floating_dollars then
    self.floating_dollars = {}
  end
  local spritelist = TH.spriteList()
  spritelist:setPosition(-17, -60)
  spritelist:setSpeed(0, -1):setLifetime(100)
  spritelist:setSheet(self.app.gfx:getFloatingBanknoteSpriteTable(insurance))
  spritelist:setUseIntermediateBuffer()
  spritelist:append(1, 0, 0)
  local len = #("%i"):format(amount)
  local xbase = math.floor(10.5 + (20 - 5 * len) / 2)
  for i = 1, len do
    local digit = amount % 10
    amount = (amount - digit) / 10
    spritelist:append(2 + digit, xbase + 5 * (len - i), 5)
  end
  spritelist:setTile(self.map.th, patient.tile_x, patient.tile_y,
      util.DrawingLayers.FloatingDollars)

  self.floating_dollars[spritelist] = true
end

--- Create a new entity.
--- @param class (Entity) Class to use for the new entity.
--- @param animation (integer)Initial animation to use.
--- @param mood_marker (integer) Whether to use the first (default), or the second marker.
function World:newEntity(class, animation, mood_marker)
  mood_marker = mood_marker and mood_marker or 1
  assert(mood_marker == 1 or mood_marker == 2, "mood_marker is neither 1 nor 2.")

  local th = TH.animation()
  th:setAnimation(self.anims, animation)
  local entity = _G[class](th)
  if not util.tableContains(self.entities, entity) then
    self.entities[#self.entities + 1] = entity
  end
  entity.world = self
  entity.mood_marker = mood_marker
  return entity
end

function World:destroyEntity(entity)
  if entity.to_destroy then
    -- Already queued for destruction, so onDestroy has already run.
    return
  end
  if self.current_tick_entity then
    -- The caller is iterating over self.entities, so defer removing the
    -- entity from that table to avoid skipping entities in the loop.
    -- The entity is removed as soon as the iteration has finished.
    entity.to_destroy = true
    self.entities_to_destroy[#self.entities_to_destroy + 1] = entity
    entity:onDestroy()
  else
    for i, e in ipairs(self.entities) do
      if e == entity then
        table.remove(self.entities, i)
        break
      end
    end
    entity:onDestroy()
  end
end

--- Remove entities that were queued for destruction from self.entities.
--- Entities are queued by World:destroyEntity while iterating over
--- self.entities, so this must only be called once that iteration finished.
function World:_flushDestroyedEntities()
  local queue = self.entities_to_destroy
  if #queue == 0 then
    return
  end
  self.entities_to_destroy = {}
  for i = #self.entities, 1, -1 do
    if self.entities[i].to_destroy then
      table.remove(self.entities, i)
    end
  end
  for _, entity in ipairs(queue) do
    entity.to_destroy = nil
  end
end

function World:newObjectType(new_object)
  self.object_types[new_object.id] = new_object
end

--- Creates a new object by finding the object_type from the "id" variable and
--- calls its class constructor.
--- @param id (string) The unique id of the object to be created.
--- @param x (integer) X position of the new object.
--- @param y (integer) Y position of the new object.
--- @param flags Flags of the new object.
--- @param name (string) Name of the new object.
--- @return (Object) # The created object.
function World:newObject(id, x, y, flags, name)
  local object_type = self.object_types[id]
  local hospital = self:getLocalPlayerHospital()

  local entity
  if object_type.class then
    entity = _G[object_type.class](hospital, object_type, x, y, flags, name)
  elseif object_type.default_strength then
    local Machine = _G["Machine"] ---@type Machine
    entity = Machine(hospital, object_type, x, y, flags, name)
    -- Tell the player if there is no handyman to take care of the new machinery.
    if hospital:countStaffOfCategory("Handyman", 1) == 0 then
      hospital:giveAdvice({_A.staff_advice.need_handyman_machines})
    end
  else
    local Object = _G["Object"] ---@type Object
    entity = Object(hospital, object_type, x, y, flags, name)
  end
  self:objectPlaced(entity, id)
  return entity
end

--- Checks whether object can be spawned at some coordinates.
--- For example, when searching for a suitable placement for "gates_to_hell".
--- 'NonSideObject' is a object that do occupy the tile entirely, not only one side of it.
function World:canNonSideObjectBeSpawnedAt(x, y, objects_id, orientation, spawn_rooms_id, player_id)
  local object = self.object_types[objects_id]
  local objects_footprint = object.orientations[orientation].footprint
  for _, tile in ipairs(objects_footprint) do
    local tiles_world_x = x + tile[1]
    local tiles_world_y = y + tile[2]
    if not self:isOnMap(tiles_world_x, tiles_world_y) then
      return false
    end

    if not self:willObjectsFootprintTileBeWithinItsAllowedRoomIfLocatedAt(x, y, object, spawn_rooms_id).within_room then
      return false
    end

    if not self:isFootprintTileBuildableOrPassable(x, y, tile, objects_footprint, "buildable", player_id) then
      return false
    end
  end
  return not self:wouldNonSideObjectBreakPathfindingIfSpawnedAt(x, y, object, orientation, spawn_rooms_id)
end

--- Test whether the given coordinate is on the map.
--- @param x (integer) X position of the coordinate to test.
--- @param y (integer) Y position of the coordinate to test.
--- @return (boolean) # Whether the provided position is on the map.
function World:isOnMap(x, y)
  return x >= 1 and x <= self.map.width and y >= 1 and y <= self.map.height
end

---
--- @param allowed_room (string?) Should be nil when the object is allowed to be placed in any room.
--- @return {within_room: boolean, roomId: integer}
function World:willObjectsFootprintTileBeWithinItsAllowedRoomIfLocatedAt(x, y, object, allowed_room)
  local xy_rooms_id = self.map.th:getCellFlags(x, y, {}).roomId

  if allowed_room then
    return {within_room = allowed_room == xy_rooms_id, roomId = allowed_room}
  elseif xy_rooms_id == 0 then
    return {within_room = object.corridor_object ~= nil, roomId = xy_rooms_id}
  else
    for _, additional_objects_name in pairs(self.rooms[xy_rooms_id].room_info.objects_additional) do
      if self.app.objects[additional_objects_name].thob == object.thob then
        return {within_room = true, roomId = xy_rooms_id}
      end
    end
    for needed_objects_name, _ in pairs(self.rooms[xy_rooms_id].room_info.objects_needed) do
      if self.app.objects[needed_objects_name].thob == object.thob then
        return {within_room = true, roomId = xy_rooms_id}
      end
    end
    return {within_room = false, roomId = xy_rooms_id}
  end
end

--- A footprint tile will either need to be buildable or passable so this function
--- checks if its buildable/passable using the tile's appropriate flag and then returns this
--- flag's boolean value or false if the tile isn't valid.
function World:isFootprintTileBuildableOrPassable(x, y, tile, footprint, requirement_flag, player_id)
  local function isTileValid(xpos, ypos, complete_cell, flags, flag_name, need_side)
    if complete_cell or need_side then
      return flags[flag_name]
    end
    for _, fp_tile in ipairs(footprint) do
      if fp_tile[1] == xpos and fp_tile[2] == ypos then
        return flags[flag_name]
      end
    end
    return true
  end

  local direction_parameters = {
      north = { x = 0, y = -1, buildable_flag = "buildableNorth", passable_flag = "travelNorth", needed_side = "need_north_side"},
      east = { x = 1, y = 0, buildable_flag =  "buildableEast", passable_flag = "travelEast", needed_side = "need_east_side"},
      south = { x = 0, y = 1, buildable_flag = "buildableSouth", passable_flag = "travelSouth", needed_side = "need_south_side"},
      west = { x = -1, y = 0, buildable_flag = "buildableWest", passable_flag = "travelWest", needed_side = "need_west_side"}
    }
  local flags = {}
  local requirement_met = self.map.th:getCellFlags(x, y, flags)[requirement_flag] and
      (player_id == 0 or player_id == flags.owner)

  if requirement_met then
    -- For each direction check that the tile is valid:
    for _, direction in pairs(direction_parameters) do
      local x1, y1 = tile[1] + direction["x"], tile[2] + direction["y"]
      if not isTileValid(x1, y1, tile.complete_cell, flags, direction["buildable_flag"], tile[direction["needed_side"]]) then
        return false
      end
    end
    return true
  else
    return false
  end
end

--- Check that pathfinding still works, i.e. that placing the object
--- wouldn't disconnect one part of the hospital from another. To do
--- this, we provisionally mark the footprint as unpassable (as it will
--- become when the object is placed), and then check that the cells
--- surrounding the footprint have not had their connectedness changed.
--- @param x (integer) target tile x coordinate.
--- @param y (integer) target tile y coordinate.
--- @param object (Object) target object for placing.
--- @param objects_orientation (table) object orientations description with footprints.
--- @param room_id (integer) target room for placing the object.
--- @return (boolean) # Will this placement break path finding.
function World:wouldNonSideObjectBreakPathfindingIfSpawnedAt(x, y, object, objects_orientation, room_id)
  local objects_footprint = object.orientations[objects_orientation].footprint
  local map = self.map.th

  local function setFootprintTilesPassable(passable)
    for _, tile in ipairs(objects_footprint) do
      if not tile.only_passable then
        map:setCellFlags(x + tile[1], y + tile[2], {passable = passable})
      end
    end
  end

  local function isIsolated(xpos, ypos)
    setFootprintTilesPassable(false)
    local result = not self.pathfinder:isReachableFromHospital(xpos, ypos)
    setFootprintTilesPassable(true)
    return result
  end

  local pathfinding_success = true

  --1. Find out which footprint tiles are passable now before this function makes some unpassable
  --during its test:
  local tiles_passable_flags = {}
  for _, tile in ipairs(objects_footprint) do
    table.insert(tiles_passable_flags, map:getCellFlags(x + tile[1], y + tile[2], {}).passable)
  end

  --2. Find out which tiles adjacent to the footprint would become isolated:
  setFootprintTilesPassable(false)
  local prev_x, prev_y
  for _, tile in ipairs(object.orientations[objects_orientation].adjacent_to_solid_footprint) do
    local xpos = x + tile[1]
    local ypos = y + tile[2]
    local flags = {}
    if map:getCellFlags(xpos, ypos, flags).roomId == room_id and flags.passable then
      if prev_x then
        if not self.pathfinder:findDistance(xpos, ypos, prev_x, prev_y) then
          -- There is no route between the two map nodes. In most cases,
          -- this means that connectedness has changed, though there is
          -- one rare situation where the above test is insufficient. If
          -- (xpos, ypos) is a passable but isolated node outside the hospital
          -- and (prev_x, prev_y) is in the corridor, then the two will
          -- not be connected now, but critically, neither were they
          -- connected before.
          if not isIsolated(xpos, ypos) then
            if not isIsolated(prev_x, prev_y) then
              pathfinding_success = false
              break
            end
          else
            xpos = prev_x
            ypos = prev_y
          end
        end
      end
      prev_x = xpos
      prev_y = ypos
    end
  end

  -- 3. For each footprint tile passable flag set to false by step 2 undo this change:
  for tiles_index, tile in ipairs(objects_footprint) do
    map:setCellFlags(x + tile[1], y + tile[2], {passable = tiles_passable_flags[tiles_index]})
  end

  return not pathfinding_success
end

--- Check that pathfinding between object and room door still works,
--- i.e. that placing the object wouldn't disconnect it from the world.
--- For that it mark the footprint as unpassable (as it will
--- become when the object is placed), and then check that the
--- "use_position" cells have path to the room door.
--- @param object_x (integer) target tile x coordinate.
--- @param object_y (integer) target tile y coordinate.
--- @param room (Room) target room for placing the object.
--- @param object_layout (table) object orientation description with footprint.
--- @return (boolean) will this placement break path finding.
function World:wouldNonSideObjectsNotHaveAccessToRoomDoor(object_x, object_y, room, object_layout)
  if not room.door or not room.door.tile_x or not room.door.tile_y then return true end

  local door_x, door_y = room:getEntranceXY(true)
  local object_footprint = object_layout.footprint
  local map = self.map.th

  -- To switch the tiles passability
  local function setFootprintTilesPassable(passable)
    for _, tile in ipairs(object_footprint) do
      if not tile.only_passable then
        map:setCellFlags(object_x + tile[1], object_y + tile[2], {passable = passable})
      end
    end
  end

  local function _isIsolated(tile_x, tile_y, poi_x, poi_y)
    -- Make footprint tiles unpassable except only_passable ones
    setFootprintTilesPassable(false)
    -- And check is there is a valid path
    local getPathDistance = self:getPathDistance(tile_x, tile_y, poi_x, poi_y)
    setFootprintTilesPassable(true)

    -- Let's also check that there is a path even without the footprint apply.
    -- This will help to avoid cases where the path starts on an inaccessible tile.
    -- For some reason, "getPathDistance" successfully constructs a path from inaccessible tiles.
    -- So filtering such cases there.
    getPathDistance = getPathDistance and self:getPathDistance(tile_x, tile_y, poi_x, poi_y)
    return not getPathDistance
  end

  -- 1. Let's simulate it as if we've already placed the object and make some tiles unpassable.
  -- Find out which footprint tiles are passable now before this function makes some unpassable
  -- during its test:
  local tiles_passable_flags = {}
  for _, tile in ipairs(object_footprint) do
    table.insert(tiles_passable_flags, map:getCellFlags(object_x + tile[1], object_y + tile[2], {}).passable)
  end

  -- 2. Find out which use position tiles would become isolated:
  local pathfinding_success = true
  local usage_tiles = {}
  local object_use_positions_names = Object:usePositionNames()
  for _, usage_position_type in ipairs(object_use_positions_names) do
    local more_usage_tiles = Object:getXYforUsePosition(object_x, object_y, object_layout, usage_position_type)
    usage_tiles = util.tableMerge(usage_tiles, more_usage_tiles)
  end

  for _, usage_tile in ipairs(usage_tiles) do
    pathfinding_success = pathfinding_success and not _isIsolated(usage_tile[1], usage_tile[2], door_x, door_y)
    if not pathfinding_success then break end
  end

  -- 3. For each footprint tile passable flag set to false by step 2 undo this change:
  for tiles_index, tile in ipairs(object_footprint) do
    map:setCellFlags(object_x + tile[1], object_y + tile[2], {passable = tiles_passable_flags[tiles_index]})
  end

  return not pathfinding_success
end

--- Check that pathfinding between already placed in the room objects
--- and room door still works. i.e. that placing the target object
--- wouldn't disconnect the existing objects from the world.
--- For 'NonSideObject' it mark the footprint as unpassable
--- (as it will become when the object is placed).
--- For 'SideObject' this function expects that mark the footprint
--- as unpassable will be executed outside of this function.
--- And then this function check that the "use_position" cells
--- of existing objects have path to the room door.
--- @param object_x (integer) target tile x coordinate.
--- @param object_y (integer) target tile y coordinate.
--- @param room (Room) target room for placing the object.
--- @param object_layout (table) object orientation description with footprint.
--- @param is_side_object (boolean) is that object is side object.
--- @return (boolean) # will this placement break path finding.
function World:wouldObjectBreakRoomObjectsAccessToTheRoomDoor(object_x, object_y, room, object_layout, is_side_object)
  if not room.door or not room.door.tile_x or not room.door.tile_y then return true end

  local object_footprint
  local door_x, door_y = room:getEntranceXY(true)
  local map = self.map.th
  if not is_side_object then
    object_footprint = object_layout.footprint
  end

  -- To switch the tiles passability
  local function setFootprintTilesPassable(passable) -- not used for SideObjects
    for _, tile in ipairs(object_footprint) do
      if not tile.only_passable then
        map:setCellFlags(object_x + tile[1], object_y + tile[2], {passable = passable})
      end
    end
  end

  local function _isIsolated(tile_x, tile_y, poi_x, poi_y)
    local getPathDistance = self:getPathDistance(tile_x, tile_y, poi_x, poi_y)
    return not getPathDistance
  end

  --1. Find out which footprint tiles are passable now before this function makes some unpassable
  --during its test:
  local tiles_passable_flags = {}
  if not is_side_object then
    for _, tile in ipairs(object_footprint) do
      table.insert(tiles_passable_flags, map:getCellFlags(object_x + tile[1], object_y + tile[2], {}).passable)
    end
  end

  --2. Make footprint tiles unpassable except only_passable ones
  if not is_side_object then
    setFootprintTilesPassable(false)
  end

  --3. Find out which use position tiles would become isolated:
  local pathfinding_success = true
  for room_object, _ in pairs(room.objects) do
    -- check that for each already placed object there is a valid path to the door
    local object_usage_tiles = room_object:getAllUsageTiles()
    for _, usage_tile in pairs(object_usage_tiles) do
      local use_x, use_y = usage_tile[1], usage_tile[2]
      -- 'SideObject' somehow has 'use_position', even though they don't have it in the footprint.
      -- We don't need to check that 'use_position' for 'SideObjects',
      -- because these 'use_position' are not actually used in the game, so skip them.
      if (room_object.object_type.class ~= "SideObject") and use_x and use_y then
        -- check that the placing object itself does not occupy 'use_position'
        local tile_overlap = (object_x == use_x) and (object_y == use_y)
        pathfinding_success = pathfinding_success and not tile_overlap
        -- also check that the placing object does not break the path from 'use_position' to the room door.
        pathfinding_success = pathfinding_success and not _isIsolated(use_x, use_y, door_x, door_y)
      end
      if not pathfinding_success then break end
    end
    if not pathfinding_success then break end
  end

  -- 4. For each footprint tile passable flag set to false by step 2 undo this change:
  if not is_side_object then
    setFootprintTilesPassable(true)
    for tiles_index, tile in ipairs(object_footprint) do
      map:setCellFlags(object_x + tile[1], object_y + tile[2], {passable = tiles_passable_flags[tiles_index]})
    end
  end

  return not pathfinding_success
end

--- Notifies the world that an object has been placed, notifying
--- interested entities in the vicinity of the new arrival.
--- @param entity (Entity) The entity that was just placed.
--- @param id (string?) That entity's id.
function World:objectPlaced(entity, id)
  -- If id is not supplied, we can use the entities internal id if it exists
  -- This is so the bench check below works
  -- see place_object.lua:UIPlaceObjects:placeObject for call w/o id --cgj
  if not id and entity.object_type.id then
    id = entity.object_type.id
  end

  if not util.tableContains(self.entities, entity) then
    self.entities[#self.entities + 1] = entity
  end

  -- Warn a hospital if that is possible.
  if not entity.tile_x or not entity.tile_y then return end
  local hosp = self:getHospital(entity.tile_x, entity.tile_y)
  if hosp then hosp:objectPlaced(entity, id) end
end

--- Notify the world of an object being removed from a tile
--- See also `World:addObjectToTile`
--- @param object (Object) The object being removed.
--- @param x (integer) The X-coordinate of the tile which the object was on
--- @param y (integer) The Y-coordinate of the tile which the object was on
function World:removeObjectFromTile(object, x, y)
  local index = (y - 1) * self.map.width + x
  local objects = self.objects[index]
  local thob = object.object_type.thob
  if objects then
    for k, v in ipairs(objects) do
      if v == object then
        table.remove(objects, k)
        self.map.th:removeObjectType(x, y, thob)
        object.hospital:removeTileObject(object.object_type.count_category)
        return true
      end
    end
  end
  return false
end

--- Notify the world of a new object being placed somewhere in the world
--- See also `World:removeObjectFromTile`
--- @param object (Object) The object being placed
--- @param x (integer) The X-coordinate of the tile being placed upon
--- @param y (integer) The Y-coordinate of the tile being placed upon
function World:addObjectToTile(object, x, y)
  local index = (y - 1) * self.map.width + x
  local objects = self.objects[index]
  if objects then
    self.map.th:setCellFlags(x, y, {thob = object.object_type.thob})
    objects[#objects + 1] = object
  else
    objects = {object}
    self.objects[index] = objects
    self.map.th:setCellFlags(x, y, {thob = object.object_type.thob})
  end
  object.hospital:addTileObject(object.object_type.count_category)
  return true
end

--- Retrieve all objects from a given position.
--- @param x (integer) X position of the object to retrieve.
--- @param y (integer) Y position of the object to retrieve.
function World:getObjects(x, y)
  local index = (y - 1) * self.map.width + x
  return self.objects[index]
end

--- Retrieve one object from a given position.
--- @param x (integer) X position of the object to retrieve.
--- @param y (integer) Y position of the object to retrieve.
--- @param id (string?) Id to search, nil gets first object, string gets first object with
--- @param only_usable (boolean) If true the object must be permitted for use
--- that id, set of strings gets first object that matches an entry in the set.
--- @return (Object?) #The found object, or nil if the object is not found.
function World:getObject(x, y, id, only_usable)
  local objects = self:getObjects(x, y)
  if objects then
    if not id then
      if not only_usable or not objects[1].picked_up then
        return objects[1]
      end
    elseif type(id) == "table" then
      for _, obj in ipairs(objects) do
        if id[obj.object_type.id] and (not only_usable or not obj.picked_up) then
          return obj
        end
      end
    else
      for _, obj in ipairs(objects) do
        if obj.object_type.id == id  and (not only_usable or not obj.picked_up) then
          return obj
        end
      end
    end
  end
  return -- nil
end

--- Retrieve all litter from a hospital
---@param hospital Hospital The hospital to query litter for
---@return table hospital_litter Found litter entries
function World:getAllLitter(hospital)
  assert(hospital, "Function called without a hospital")
  local entities = self.entities
  local hospital_litter = {}
  for _, entity in pairs(entities) do
    if entity.hospital == hospital and entity.object_type and entity.object_type.id == "litter" then
      hospital_litter[#hospital_litter + 1] = entity
    end
  end
  return hospital_litter
end

--- Remove all cleanable litter from a given tile.
--- @param x (integer) X position of the tile to clean.
--- @param y (integer) Y position of the tile to clean.
function World:removeAllLitter(x, y)
  local litters = {}
  local objects = self:getObjects(x, y)
  if not objects then return end

  for _, obj in ipairs(objects) do
    if obj.object_type.id == "litter" and obj:isCleanable() then
      litters[#litters + 1] = obj
    end
  end
  for _, litter in ipairs(litters) do litter:remove() end
end

--- Create a piece of litter on a tile, respecting the rank of any litter
--- already on that tile.
--- @param litter_type (string | integer) Type passed on to Litter:setLitterType.
--- @param x (integer) X position of the tile.
--- @param y (integer) Y position of the tile.
--- @param mirror (integer) Mirror flag passed on to Litter:setLitterType.
--- @return (Litter?) # The new litter, or nil if it was outclassed.
function World:newLitter(litter_type, x, y, mirror)
  local Litter = _G["Litter"] ---@type Litter
  local displaced, outclassed = Litter.resolveTileRank(self:getObjects(x, y), litter_type)
  if outclassed then return end
  if displaced then displaced:remove() end

  local litter = self:newObject("litter", x, y)
  litter:setLitterType(litter_type, mirror)
  return litter
end

--- Prepare all tiles of the footprint for build of an object.
--- @param object_footprint (table) Footprint of the object being build.
--- @param x (integer) X position of the object
--- @param y (integer) Y position of the object
function World:prepareFootprintTilesForBuild(object_footprint, x, y)
  local hospital = self:getLocalPlayerHospital()

  for _, tile in ipairs(object_footprint) do
    if tile.complete_cell or not (tile.passable or tile.only_passable) then
      self:removeAllLitter(x + tile[1], y + tile[2])
      hospital:removeRatholeXY(x + tile[1], y + tile[2])
    end
  end
end

--- Prepare all tiles in the given rectangle for building a room.
--- @param x (integer) Start x position of the area.
--- @param y (integer) Start y position of the area.
--- @param w (integer) Number of tiles in x direction.
--- @param h (integer) Number of tiles in y direction.
function World:prepareRectangleTilesForBuild(x, y, w, h)
  local hospital = self:getLocalPlayerHospital()

  x = x - 1
  y = y - 1
  for dx = 1, w do
    for dy = 1, h do
      self:removeAllLitter(x + dx, y + dy)
      if dx == 1 or dx == w or dy == 1 or dy == h then hospital:removeRatholeXY(x + dx, y + dy) end
    end
  end
end

--- Get the room at a given tile location.
--- @param x (integer) X position of the queried tile.
--- @param y (integer) Y position of the queried tile.
--- @return (Room) Room of the tile, or 'nil'.
function World:getRoom(x, y)
  return self.rooms[self.map:getRoomId(x, y)]
end

--- Get the hospital at a given tile location.
--- @param x (integer) X position of the queried tile.
--- @param y (integer) Y position of the queried tile.
--- @return (Hospital) Hospital at the given location or 'nil'.
function World:getHospital(x, y)
  local th = self.map.th

  local flags = th:getCellFlags(x, y)
  if not flags.hospital then return nil end
  return self.hospitals[flags.owner]
end

--- Returns localized name of the room, internal required staff name
--- and localized name of staff required.
function World:getRoomNameAndRequiredStaffName(room_id)
  local room_name, required_staff
  for _, room in ipairs(self.app.rooms) do
    if room.id == room_id then
      room_name = room.long_name
      required_staff = room.required_staff
    end
  end

  local staff_name
  for key, _ in pairs(required_staff) do
    staff_name = key -- This is the "programmatic" name of the staff.
  end
  local StaffProfile = _G["StaffProfile"] ---@type StaffProfile
  return room_name, staff_name, StaffProfile.translateStaffClass(staff_name)
end

--- Gets a list of all the machines in the player's hospital.
function World:getPlayerMachines()
  local world = self
  local hosp = world:getLocalPlayerHospital()
  local playerMachines = {}

  local Machine = _G["Machine"] ---@type Machine
  for _, entity in ipairs(world.entities) do
    -- is entity a machine and not a slave (e.g. operating_table_b)
    if class.is(entity, Machine) and not entity.master then
      -- check if machine belongs to player hospital
      if entity.hospital == hosp then
        playerMachines[#playerMachines + 1] = entity
      end
    end
  end
  return playerMachines
end

--- Append a message to the game log.
--- @param message (string) The message to add.
function World:gameLog(message)
  self.game_log[#self.game_log + 1] = message
  -- If in debug mode also show it in the command prompt
  if self.app.config.debug then
    print(message)
  end
end

--- Dump the contents of the game log into a file.
--- This is automatically done on each error.
function World:dumpGameLog()
  local gamelog_path = self.app.gamelog_path
  local fi = self.app:writeToFileOrTmp(gamelog_path)
  -- Start the gamelog file with the system information
  local sysinfo = self.app:gamelogHeader()
  fi:write(sysinfo)
  for _, str in ipairs(self.game_log) do
    fi:write(str .. "\n")
  end
  fi:close()
end

--- Because the save file only saves one thob per tile if they are more that information
--- will be lost. To solve this after a load we need to set again all the thobs on each tile.
function World:resetAnimations()
  -- Erase entities from the map if they want.
  for _, entity in ipairs(self.entities) do
    entity:eraseObject()
  end
  -- Add them again.
  for _, entity in ipairs(self.entities) do
    entity:resetAnimation()
  end
end

strict_declare_global "staff_initials_cache"
staff_initials_cache = {}

local function our_concat(t)
  -- The standard table.concat function doesn't like our userdata strings :(
  local result = ""
  for _, s in ipairs(t) do
    result = result .. s
  end
  return result
end

--- Refresh cache of letters in current language to be used for staff member's initials
function World:updateInitialsCache()
  local parts = tostring(our_concat(_S.humanoid_name_starts)
      .. our_concat(_S.humanoid_name_ends)):sub(33)
  local initials = {}
  for uchar in parts:gmatch("([%z\1-\127\194-\244][\128-\191]*)") do
    initials[#initials + 1] = uchar
  end
  initials[0] = initials[#initials]
  staff_initials_cache.initials = initials
end

--- Change the staff name first letter to one from the current language
--- from the seed (generated here or in staff_profile.lua)
--- @param profile (StaffProfile) The profile of the staff member
function World:localiseInitial(profile)
  if not profile.name_seed then
    profile.name_seed = math.random(1, 1009)
  end
  if profile.initial and profile.name_lang == self.app.config.language then return end
  -- Staff member doesn't have an initial in the current language
  local num = profile.name_seed % #staff_initials_cache.initials
  profile.initial = staff_initials_cache.initials[num]
  profile.name_lang = self.app.config.language
end

--- Let the world react to and old save game. First it gets the chance to
--- do things for itself, and then it calls corresponding functions for
--- the hospitals, entities and rooms in that order.
--- @param old (integer) The old version of the save game.
--- @param new (integer) The current version of the save game format.
function World:afterLoad(old, new)
  self:setUI(self.ui)
  -- Re-apply level-defined pricing when loading saves:
  self:applyLevelStartPrices()
  -- insert global compatibility code here
  if old < 4 then
    self.room_built = {}
  end
  if old < 6 then
    -- Calculate hospital value

    -- Initial value
    local value = self.map.parcelTileCounts[self.hospitals[1]:getPlayerIndex()] * 25 + 20000

    -- Add room values
    for _, room in pairs(self.rooms) do
      local valueChange = room.room_info.build_cost

      -- Subtract values of objects in rooms to avoid calculating those object values twice
      for obj, num in pairs(room.room_info.objects_needed) do
        valueChange = valueChange - num * self.app.objects[obj].build_cost
      end
      value = value + valueChange
    end

    -- Add up all object values
    for _, object in ipairs(self.entities) do
      local Object = _G["Object"] ---@type Object
        if class.is(object, Object) and object.object_type.build_cost then
          value = value + object.object_type.build_cost
        end
    end

    self.hospitals[1].value = value
  end

  if old < 10 then
    self.object_counts = {
      extinguisher = 0,
      radiator = 0,
      plant = 0,
      general = 0,
    }
    for _, obj_list in pairs(self.objects) do
      for _, obj in ipairs(obj_list) do
        local count_cat = obj.object_type.count_category
        if count_cat then
          self.object_counts[count_cat] = self.object_counts[count_cat] + 1
        end
      end
    end
  end
  if old < 43 then
    self.object_counts.reception_desk = 0
    for _, obj_list in pairs(self.objects) do
      for _, obj in ipairs(obj_list) do
        local count_cat = obj.object_type.count_category
        if count_cat and count_cat == "reception_desk" then
          self.object_counts[count_cat] = self.object_counts[count_cat] + 1
        end
      end
    end
  end
  if old < 47 then
    self.object_counts.bench = 0
    for _, obj_list in pairs(self.objects) do
      for _, obj in ipairs(obj_list) do
        local count_cat = obj.object_type.count_category
        if count_cat and count_cat == "bench" then
          self.object_counts[count_cat] = self.object_counts[count_cat] + 1
        end
      end
    end
  end
  if old < 12 then
    self.animation_manager = self.app.animation_manager
    self.anim_length_cache = nil
  end
  if old < 17 then
    -- Added another object
    local pathsep = package.config:sub(1, 1)
    local _, shield = pcall(cth_require, "objects" .. pathsep .. "radiation_shield")
    local _, shield_b = pcall(cth_require, "objects" .. pathsep .. "radiation_shield_b")
    shield.slave_type = shield_b
    shield.slave_type.master_type = shield

    local Object = _G["Object"] ---@type Object
    Object.processTypeDefinition(shield)
    Object.processTypeDefinition(shield_b)

    self.object_id_by_thob[shield.thob] = shield.id
    self.object_id_by_thob[shield_b.thob] = shield_b.id
    self.object_types[shield.id] = shield
    self.object_types[shield_b.id] = shield_b
    self.ui.app.objects[shield.id] = shield
    self.ui.app.objects[shield_b.id] = shield_b
    self.ui.app.objects[#self.ui.app.objects + 1] = shield
    self.ui.app.objects[#self.ui.app.objects + 1] = shield_b
  end
  if old < 27 then
    -- Add callsDispatcher
    local CallsDispatcher = _G["CallsDispatcher"] ---@type CallsDispatcher
    self.dispatcher = CallsDispatcher(self)
  end
  if old < 30 then
    self:nextEmergency()
  end
  if old < 31 then
    self.hours_per_day = 50
    self:setSpeed("Normal")
  end
  if old < 37 then
    -- Spawn rate is taken from level files now.
    -- Make sure that all config values are present.
    if not self.map.level_config.popn then
      self.map.level_config.popn = {
        [0] = {Change = 3, Month = 0},
        [1] = {Change = 1, Month = 1},
      }
    end
    if not self.map.level_config.gbv.AllocDelay then
      self.map.level_config.gbv.AllocDelay = 3
    end
    local index = 0
    local popn = self.map.level_config.popn
    self.spawn_rate = popn[index].Change
    self.monthly_spawn_increase = self.spawn_rate

    -- Bring the spawn rate "up to speed".
    for month = 1, self.month + (self.year-1)*12 do
      -- Check if the next entry should be used.
      while popn[index + 1] and month >= popn[index + 1].Month do
        index = index + 1
      end
      self.monthly_spawn_increase = popn[index].Change
      self.spawn_rate = self.spawn_rate + self.monthly_spawn_increase
    end
    self.spawn_hours = {}
    self.spawn_dates = {}
    self:_prepareSpawnDates(false)
  end
  if old < 45 then
    self:nextVip()
  end
  if old < 52 then
    -- Litter was not properly removed from the world.
    local Litter = _G["Litter"] ---@type Litter
    for i = #self.entities, 1, -1 do
      if class.is(self.entities[i], Litter) then
        if not self.entities[i].tile_x then
          self:destroyEntity(self.entities[i])
        end
      end
    end
  end
  if old < 57 then
    self.user_actions_allowed = true
  end
  if old < 61 then
    -- room remove callbacks added
    self.room_remove_callbacks = {}
  end
  if old < 64 then
    -- added reference to world for staff profiles
    for _, group in pairs(self.available_staff) do
      for _, profile in ipairs(group) do
        profile.world = self
      end
    end
  end
  if old < 66 then
    -- Unreserve objects which are not actually reserved for real in the staff room.
    -- This is a special case where reserved_for could be set just as a staff member was leaving
    for _, room in pairs(self.rooms) do
      if room.room_info.id == "staff_room" then
        -- Find all objects in the room
        local fx, fy = room:getEntranceXY(true)
        for obj, _ in pairs(self:findAllObjectsNear(fx, fy)) do
          if obj.reserved_for then
            local found = false
            for _, action in ipairs(obj.reserved_for.action_queue) do
              if action.name == "use_object" then
                if action.object == obj then
                  found = true
                  break
                end
              end
            end
            if not found then
              self:gameLog("Unreserved an object: " .. obj.object_type.id .. " at " .. obj.tile_x .. ":" .. obj.tile_y)
              obj.reserved_for = nil
            end
          end
        end
      end
    end
  end

  if old < 103 then
    -- If a room has patients who no longer exist in its
    -- humanoids_enroute table because of #133 remove them:
    for _, room in pairs(self.rooms) do
      for patient, _ in pairs(room.humanoids_enroute) do
        if patient.tile_x == nil then
          room.humanoids_enroute[patient] = nil
        end
      end
    end
  end
  if old < 124 then
    self.game_date = Date(self.year, self.month, self.day, self.hour)
    -- self.next_vip_month is number of months since the game start
    self.next_vip_date = Date(1, self.next_vip_month, self.next_vip_day)
  end

  -- Now let things inside the world react.
  for _, cat in pairs({self.hospitals, self.entities, self.rooms}) do
    for _, obj in pairs(cat) do
      obj:afterLoad(old, new)
    end
  end
  -- Migrate the entity map (older saves gain the rats layer). Saves before
  -- version 88 have no entity map at this point; one is built complete below.
  if self.entity_map then
    self.entity_map:afterLoad(old, new)
  end

  if old >= 87 then
    self:playLoadedEntitySounds()
  end

  if old < 88 then
    --Populate the entity map
    local EntityMap = _G["EntityMap"] ---@type EntityMap
    self.entity_map = EntityMap(self.map)
    for _, e in ipairs(self.entities) do
      local x, y = e.tile_x, e.tile_y
      if x and y then
        self.entity_map:addEntity(x,y,e)
      end
    end
  end

  if old < 108 then
    self.room_build_callbacks = nil
  end
  if old < 113 then -- Make cleanable littered tiles buildable.
    for x = 1, self.map.width do
      for y = 1, self.map.height do
        local litter = self:getObject(x, y, "litter")
        if litter and litter:isCleanable() then self.map:setCellFlags(x, y, {buildable=true}) end
      end
    end
  end
  if old < 120 then
    -- Issue #1105 updates to fix any broken saves with travel<dir> flags for side objects
    self:resetSideObjects()
  end

  if old < 132 then
    self.app = self.ui.app
  end
  if old < 153 then
    -- Set the new variable next_emergency_date
    -- Also set the new variable next_emergency
    -- In previous code month == 0 meant emergencies were over
    if self.next_emergency_month ~= 0 then
      self.next_emergency_date = Date(1, self.next_emergency_month, self.next_emergency_day)
      local control = self.map.level_config.emergency_control
      self.next_emergency = control[self.next_emergency_no]
      -- Complementary afterLoad to see if emergencies got stuck in the level.
      -- There's no guarantee we can unstick the level, however.
      local next_emer_date = Date(1, self.next_emergency_month, self.next_emergency_day)
      --[[ UIWatch's emergency timer is 52 days but this is local.
      The emergency fax also is held for 16 days.
      Add one extra day to this for compensation = 69. (Unavoidable magic number)]]--
      if self.game_date > next_emer_date:plusDays(69) then
        -- The date the emergency should've finished by has passed.
        -- Next check if the emergency could still be happening.
        local UIWatch = _G["UIWatch"] ---@type UIWatch
        local watch = self.ui:getWindow(UIWatch)
        if not watch or watch.count_type ~= "emergency" then
          -- The emergency is likely stuck
          self:nextEmergency()
        end
      end
    end
  end

  if old < 165 and new >= 165 then -- Add 'KnockDoorAction.humanoid' field.
    local Humanoid = _G["Humanoid"] ---@type Humanoid
    local KnockDoorAction = _G["KnockDoorAction"] ---@type KnockDoorAction
    for _, entity in ipairs(self.entities) do
      if entity.action_queue and class.is(entity, Humanoid) then
        for _, action in ipairs(entity.action_queue) do
          if class.is(action, KnockDoorAction) then action.humanoid = entity end
        end
      end
    end
  end

  if old < 167 then
    self.object_counts = nil -- Moved to Hospital.tile_object_counts
  end
  if old < 171 then
    self.wall_types = nil
    self.wall_id_by_block_id = nil
    self.wall_set_by_block_id = nil
    self.wall_dir_by_block_id = nil
  end
  if old < 174 then
    -- Originally 172, bumping afterLoad to correct a typo
    self.wall_types = self.app.walls
    self:initWallTypes()
  end
  if old < 185 then
    -- Fix any missing initial in staff names
    self:updateInitialsCache()
    for _, staff_category in pairs(self.available_staff) do
      for _, staff in pairs(staff_category) do
        if not staff.initial then
          self:localiseInitial(staff)
        end
      end
    end
    for _, staff in ipairs(self:getLocalPlayerHospital().staff) do
      if not staff.profile.initial then
        self:localiseInitial(staff.profile)
      end
    end
  end
  if old < 188 then
    self.level_criteria = nil
    self.goals = nil
    self:determineWinningConditions()
  end
  if old < 189 then
    -- Move existing and future earthquakes to the Earthquake class
    self.earthquake = Earthquake(self, true)
  end
  if old < 208 then -- Adjust game speed and tick rates
    local old_tick_rates
    if old < 183 then
      -- Save is using tick rates before 0.68.0 (PR2494)
      old_tick_rates = {
        ["Pause"]              = {0, 1},
        ["Slowest"]            = {1, 9},
        ["Slower"]             = {1, 5},
        ["Normal"]             = {1, 3},
        ["Max speed"]          = {1, 1},
        ["And then some more"] = {3, 1},
        ["Speed Up"]           = {8, 1},
      }
    else
      -- Save is using tick rates introduced during development post 0.68.0 (PR2688)
      old_tick_rates = {
        ["Pause"]              = {0, 1},
        ["Slowest"]            = {1, 28},
        ["Slower"]             = {1, 6},
        ["Normal"]             = {2, 3},
        ["Max speed"]          = {1, 1},
        ["And then some more"] = {2, 1},
        ["Speed Up"]           = {4, 1},
      }
    end
    local found_speed = false
    for name, rate in pairs(old_tick_rates) do
      if rate[1] == self.hours_per_tick and rate[2] == self.tick_rate then
        found_speed = true
        -- Do not call setSpeed as the values below are mapped to old tick rates.
        -- Instead, update manually.
        self.hours_per_tick = tick_rates[name][1]
        self.tick_rate = tick_rates[name][2]
        -- There is also no need to run it afterward either
        break
      end
    end
    -- No conversion available; reset instead
    if not found_speed then
      self.hours_per_tick = tick_rates["Pause"][1]
      self.tick_rate = tick_rates["Pause"][2]
      self:setSpeed("Normal")
    end
  end
  if old < 214 then
    self.animation_manager = nil -- Use self.app.animation_manager instead.
  end
  if old < 239 then
    local Humanoid = _G["Humanoid"] ---@type Humanoid
    for _, entity in ipairs(self.entities) do
      if class.is(entity, Humanoid) then
        entity:setIfHoverMoodsVisible()
      end
    end
  end
  if old < 245 then
    self.system_pause = nil
  end

  if old < 267 then
    -- Multiple litter can no longer exist on a tile. Remove all but the highest order of litter.

    -- Group litter by tile, keeping the highest-ranked item per tile. The
    -- losers are collected and removed only afterwards otherwise it would lead to items being skipped.
    local litter_by_tile = {}
    local litter_to_remove = {}

    local Litter = _G["Litter"] ---@type Litter
    for _, entity in ipairs(self.entities) do
      if class.is(entity, Litter) and entity.tile_x then
        local key = entity.tile_x * self.map.height + entity.tile_y -- unique int key per tile
        local current_litter = litter_by_tile[key]
        if not current_litter then
          litter_by_tile[key] = entity -- no entry was there
        elseif (entity:getRank() or 0) > (current_litter:getRank() or 0) then
          -- keep the higher-ranked item, discard the one already stored
          litter_to_remove[#litter_to_remove + 1] = current_litter
          litter_by_tile[key] = entity
        else
          litter_to_remove[#litter_to_remove + 1] = entity
        end
      end
    end
    for _, entity in ipairs(litter_to_remove) do
      if entity:isCleanable() then entity:remove() end
    end
  end

  -- Fix the initial of staff names
  self:updateInitialsCache()
  for _, staff_category in pairs(self.available_staff) do
    for _, staff in pairs(staff_category) do
      self:localiseInitial(staff)
    end
  end
  for _, staff in ipairs(self:getLocalPlayerHospital().staff) do
    self:localiseInitial(staff.profile)
  end

  -- Fix if game was saved with Speed Up
  self:previousSpeed()

  self.earthquake:afterLoad(old, new)

  if old < 265 then
    -- Deferred entity destruction queue (added in #1467 fix)
    self.entities_to_destroy = {}
  end

  -- Savegame version housekeeping
  if not self.original_savegame_version then
    self.original_savegame_version = old
  end
  -- If the original save game version is considerably lower than the current, ask
  -- the player if they want to restart the level.
  if not self.app.config.debug and self.app:compareVersions(new, old, "release") > 2 then
    self.app:restart(_S.confirmation.very_old_save)
  end
  self.savegame_version = new
  self.release_version = self.app:getReleaseString(new)
end

function World:playLoadedEntitySounds()
  for _, entity in pairs(self.entities) do
    entity:playAfterLoadSound()
  end
end

--[[ There is a problem with room editing in that it resets all the partial passable flags
(travelNorth, travelSouth etc.) in the corridor, a workaround is calling this function
after the room was edited so that all edge only objects, that set partial passable flags set
those flags again]]
function World:resetSideObjects()
  for _, objects in pairs(self.objects) do
    for _, obj in ipairs(objects) do
      if obj.object_type.class == "SideObject" then
        obj:setTile(obj.tile_x, obj.tile_y)
      end
    end
  end
end

--[[ When placing doors and objects the passable tiles need to be checked for overlapping
passable tiles. This presents problems with objects like Bench where the passable tile
is not for exclusive use of the Bench (another object can share that same tile)
the footprint.shareable differentiates shareable passable tiles, and exclusive use
passable tiles (the norm for most objects)]]
--- @param x (integer) x map tile position
--- @param y (integer) y map tile position
--- @param distance (integer) searchable distance for nearby objects
--- @return (boolean) # indicating if exclusively passable or not
function World:isTileExclusivelyPassable(x, y, distance)
  for o in pairs(self:findAllObjectsNear(x, y, distance)) do
    if o and not o.picked_up and o.footprint then
      for _, footprint in pairs(o.footprint) do
        if footprint[1] + o.tile_x == x and footprint[2] + o.tile_y == y and footprint.only_passable and not footprint.shareable then
          return false
        end
      end
    else
      -- doors don't have a footprint but objects can't be built blocking them either
      for _, footprint in pairs(o:getWalkableTiles()) do
        -- 62 is a litter thob
        if not o.picked_up and o.object_type and o.object_type.thob ~= 62 and footprint[1] == x and footprint[2] == y then
          return false
        end
      end
    end
  end
  return true
end

--- Get todays date.
--- @return (Date) Current game date.
function World:date()
  return self.game_date:clone()
end

--- Collect the settings that should be reused in the next world
--- @return (table) world and hospital campaign data
function World:getCampaignData()
  local world = {
    room_built = self.room_built,
    campaign_info = self.campaign_info,
    debug_disable_salary_raise = self.debug_disable_salary_raise,
  }
  return { world = world, hospital = self:getLocalPlayerHospital():getCampaignData() }
end

--- Restore the settings from the previous world
--- @param campaign_data (table) world and hospital campaign data
function World:setCampaignData(campaign_data)
  for key, value in pairs(campaign_data.world) do
    self[key] = value
  end
  self:getLocalPlayerHospital():setCampaignData(campaign_data.hospital)
end

--- Perform validity tests on the map in world
--- @return (string) The message relating to the first failed check
function World:validateMap()
  self.map.th:updatePathfinding()
  local spawn_points = self:calculateSpawnTiles()
  -- Do any passable tiles on the edge of the map have a path of
  -- passable tiles to the hospital
  if not spawn_points[1] then
    return _S.map_editor_window.checks.spawn_points_and_path
  end
end

--- Find a valid disease that a patient can use
--- @return (table) disease
function World:getNewPatientDisease()
  -- Construct disease, take a random guess first, as a quick clear-sky attempt.
  local hospital = self:getLocalPlayerHospital()
  local disease = self.available_diseases[math.random(1, #self.available_diseases)]
  if not isDiseaseUsableForNewPatient(self, disease, hospital) then
    -- Lucky shot failed, do a proper calculation.
    local usable_diseases = {}
    for _, d in ipairs(self.available_diseases) do
      if isDiseaseUsableForNewPatient(self, d, hospital) then
        usable_diseases[#usable_diseases + 1] = d
      end
    end

    if #usable_diseases == 0 then return nil end

    disease = usable_diseases[math.random(1, #usable_diseases)]
  end
  return disease
end

--- Choose hospital for normal patient
--- @param disease (table) - the disease assigned to this patient
--- @return (Hospital) hospital
function World:chooseHospitalForPatient(disease)
  -- TODO: Until changes in competing hospitals' reputations are implemented,
  -- use only the round-robin method. Otherwise, uncomment the other methods.

  -- round robin if less than gbvAllocDelay
  --if self.map.level_config.gbv.AllocDelay and self.game_date:monthOfGame() <= self.map.level_config.gbv.AllocDelay then
  local total_spawn_attempts = 0
  for _, hospital in ipairs(self.hospitals) do
    total_spawn_attempts = total_spawn_attempts + hospital.spawn_attempts
  end
  local hospital_id = total_spawn_attempts % #self.hospitals + 1
  return self.hospitals[hospital_id]
  --end

  -- -- sometimes randomly choose a hospital
  -- if self.map.level_config.gbv.AllocRand and math.random(1, self.map.level_config.gbv.AllocRand) == 1 then
  --   return self.hospitals[math.random(1, 4)]
  -- end

  -- -- From all hospitals randomly select a hospital based on the reputation
  -- -- and cost of treatment of the patients disease
  -- local value_proposition = 0
  -- local hosp_patient_value = {}
  -- -- calculate the threshold values for each hospital
  -- for s, hosp in ipairs(self.hospitals) do
  --   local rep_multiplier = self.map.level_config.gbv.AllocIndRep and self.map.level_config.gbv.AllocIndRep or 2
  --   local reputation = hosp:getDiseaseReputation(disease.id)
  --   value_proposition = hosp:getDiseaseReputationPriceFactor(disease.id)
  --   value_proposition = value_proposition * rep_multiplier * reputation
  --   if s > 1 then
  --     value_proposition = value_proposition + hosp_patient_value[s - 1]
  --   end
  --   hosp_patient_value[s] = value_proposition
  -- end

  -- -- Check random value, against individual hospital thresholds
  -- local threshold = math.random(0, math.floor(value_proposition - 1))
  -- for i, hosp_value in ipairs(hosp_patient_value) do
  --   if threshold < hosp_value then
  --     return self.hospitals[i]
  --   end
  -- end
end

--- Returns whether the level being played is part of a campaign or not
function World:isCampaign()
  return type(self.map.level_number) == "number" or self.campaign_info
end

-- A rat is considered "near" the cursor for the crosshair when the cursor is
-- within this many pixels of where the rat is actually drawn.
local near_rat_pixel_radius = 24

--- Determine if any rat is near the given screen coordinates (relative to the
--- map origin). Compares against each nearby rat's drawn pixel position rather
--- than the tile it is anchored to, which can be up to a tile away while it
--- scurries.
--- @param x (number) x-coordinate on the screen
--- @param y (number) y-coordinate on the screen
--- @return (boolean) Whether a rat is near the cursor.
function World:isNearRat(x, y)
  local tile_x, tile_y = self.map:ScreenToWorld(x, y)
  tile_x, tile_y = math.floor(tile_x), math.floor(tile_y)
  local radius_sq = near_rat_pixel_radius * near_rat_pixel_radius
  for dx = -2, 2 do
    for dy = -2, 2 do
      local tx, ty = tile_x + dx, tile_y + dy
      local rats_at_coord = self:isOnMap(tx, ty) and self.entity_map:getRatsAtCoordinate(tx, ty)
      if rats_at_coord and #rats_at_coord > 0 then
        for _, rat in ipairs(rats_at_coord) do
          local rx, ry = self.map:WorldToScreen(rat.tile_x, rat.tile_y)
          local px, py = rat.th:getPosition()
          local ddx, ddy = x - (rx + px), y - (ry + py)
          if ddx * ddx + ddy * ddy <= radius_sq then
            return true
          end
        end
      end
    end
  end
  return false
end

--- Check validity of dropping litter
--- @param x (integer) the queried tile's x coordinate.
--- @param y (integer) the queried tile's y coordinate.
--- @return (boolean) true If this is a tile a Patient can drop litter at
function World:canLitterHere(x, y)
  return not self:getRoom(x, y) and not self:getObjects(x, y) and
      self.map.th:getCellFlags(x, y).buildable
end
