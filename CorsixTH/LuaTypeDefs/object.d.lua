--[[ Copyright (c) 2026 Stephen Baker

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
---@meta _

---@alias ObjectAnimDir "north"|"south"|"east"|"west"
---@alias ObjectUseState
---|"begin_use"
---|"begin_use_2"
---|"begin_use_3"
---|"begin_use_4"
---|"begin_use_5"
---|"in_use"
---|"finish_use"
---|"finish_use_2"
---|"finish_use_3"
---|"finish_use_4"
---|"finish_use_5"

---@alias ObjectUseAnimKey
---|"Doctor"
---|"Nurse"
---|"Handyman"
---|"Surgeon"
---|PatientType

---@alias ObjectPos {[1]: integer, [2]: integer}

---@class ObjectFootprintCell
---@field [1] integer
---@field [2] integer
---@field only_passable? boolean
---@field complete_cell? boolean
---@field invisible? boolean
---@field sharable? boolean
---@field optional? boolean
---@field only_side? boolean
---@field need_north_side? boolean
---@field need_south_side? boolean
---@field need_east_side? boolean
---@field need_west_side? boolean
local ObjectFootprintCell = {}

---@class ObjectOrientation
---@field footprint ObjectFootprintCell[]
---@field use_position? ObjectPos|"passable"
---@field use_position_secondary? ObjectPos
---@field finish_use_position? ObjectPos
---@field finish_use_position_secondary? ObjectPos
---@field early_list? boolean
---@field slave_position? ObjectPos
---@field render_attach_position? ObjectPos|ObjectPos[]
---@field use_animate_from_use_position? boolean
---@field smoke_position? ObjectPos -- for machines
---@field handyman_position? ObjectPos|ObjectPos[] -- for machines
---@field walk_in_tile? ObjectPos

local ObjectOrientation = {}

---@class ObjectUseActionField
---@field [integer] integer|"morph"
---@field object_visible? boolean
---@field length? integer
---@field layers? "cured_layers" -- only used for the pharmacy cabinet
---@field mirror? boolean -- only used for the dna fixer
---@field mirror_morph? boolean -- only used for the dna fixer
---@field dress? integer -- only for the screen
---@field undress? integer -- only for the screen
---@field gown_own? integer -- only for surgeon screen
---@field gown_off? integer -- only for surgeon screen
---@field scrubs_on_t1? integer -- only for surgeon screen
---@field scrubs_on_t2? integer -- only for surgeon screen
---@field scrubs_on_t3? integer -- only for surgeon screen
---@field scrubs_off_t1? integer -- only for surgeon screen
---@field scrubs_off_t2? integer -- only for surgeon screen
---@field scrubs_off_t3? integer -- only for surgeon screen
---@field scrubs_off_t4? integer -- only for surgeon screen
local ObjectUseActionField = {}

---@class ObjectUseAnim
---@field begin_use? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field begin_use_2? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field begin_use_3? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field begin_use_4? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field begin_use_5? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field in_use? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field finish_use? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field finish_use_2? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field finish_use_3? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field finish_use_4? table<ObjectUseAnimKey, integer|ObjectUseActionField>
---@field finish_use_5? table<ObjectUseAnimKey, integer|ObjectUseActionField>
local ObjectUseAnim = {}

---@class ObjectMultiUseAnimAction
---@field begin_use? integer|ObjectUseActionField
---@field begin_use_2? integer|ObjectUseActionField
---@field begin_use_3? integer|ObjectUseActionField
---@field begin_use_4? integer|ObjectUseActionField
---@field begin_use_5? integer|ObjectUseActionField
---@field in_use? integer|ObjectUseActionField
---@field finish_use? integer|ObjectUseActionField
---@field finish_use_2? integer|ObjectUseActionField
---@field finish_use_3? integer|ObjectUseActionField
---@field finish_use_4? integer|ObjectUseActionField
---@field finish_use_5? integer|ObjectUseActionField
local ObjectMultiUseAnimAction = {}

---@class ObjectMultiUseAnimActionPrimary: ObjectMultiUseAnimAction
---@field secondary? ObjectMultiUseAnimAction
local ObjectMultiUseAnimActionPrimary = {}

---@class ObjectProperties
---@field id string
---@field thob integer
---@field name THStringProxy|string
---@field slave_id? string
---@field research_category? "cure" | "diagnosis"
---@field research_fallback? integer
---@field tooltip? THStringProxy
---@field ticks? boolean
---@field class? string
---@field corridor_object? integer
---@field build_preview_animation? integer
---@field show_in_town_map? boolean
---@field walk_in_to_use? boolean
---@field multiple_users_allowed? boolean
---@field dynamic_info? boolean,
---@field supports_creation_for_map? boolean,
---@field locked_to_wall? table<ObjectAnimDir, ObjectAnimDir>
---@field idle_animations? table<ObjectAnimDir, integer>
---@field usage_animations? table<ObjectAnimDir, ObjectUseAnim>
---@field multi_usage_animations? {[string]: table<ObjectAnimDir, ObjectMultiUseAnimActionPrimary>}
---@field orientations? table<ObjectAnimDir, ObjectOrientation>
local ObjectProperties = {}

---@class MachineProperties: ObjectProperties
---@field default_strength? integer
---@field crashed_animation? integer
---@field smoke_animation? integer
local MachineProperties = {}
