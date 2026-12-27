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

local lfs = require("lfs")

---@class Utility
local u = {}

---Iterator factory for iterating over the deep children of a table.
---For example: for fn in values(_G, "*.remove") do fn() end
---Will call os.remove() and table.remove()
---There can be multiple wildcards (asterisks).
---@param root_table table
---@param wildcard string
---@return function # iterator function
function values(root_table, wildcard)
  local wildcard_parts = {}
  for part in wildcard:gmatch("[^.]+") do
    wildcard_parts[#wildcard_parts + 1] = part
  end
  local keys = {}
  local function f()
    local value = root_table
    local nkey = 1
    for _, part in ipairs(wildcard_parts) do
      if part == "*" then
        local key = keys[nkey]
        if nkey >= #keys then
          key = next(value, key)
          keys[nkey] = key
          if key == nil then
            if nkey == 1 then
              return nil
            else
              return f()
            end
          end
        end
        value = value[key]
        nkey = nkey + 1
      else
        if type(value) ~= "table" then
          local mt = getmetatable(value)
          if not mt or not mt.__index then
            return f()
          end
        end
        value = value[part]
        if value == nil then
          return f()
        end
      end
    end
    return value
  end
  return f
end
u.values = values

---Check whether the table is empty.
---@param table table Table to check
---@return (boolean) # Whether the table has no entries of any kind.
function isTableEmpty(table)
  return next(table) == nil
end
u.isTableEmpty = isTableEmpty

---Get a random item from an array.
---@generic T
---@param array T[] with 0 or more items.
---@return T?
function getRandomEntryFromArray(array)
  if #array == 0 then return nil end
  if #array == 1 then return array[1] end
  return array[math.random(1, #array)]
end
u.getRandomEntryFromArray = getRandomEntryFromArray

---Variation on loadfile() which allows for the loaded file to have global
---references resolved in supplied tables. On failure, returns nil and an
---error. On success, returns the file as a function just like loadfile() does
---with the difference that the first argument to this function should be a
---table in which globals are looked up and written to.
---Note: Unlike normal loadfile, this version also accepts files which start
---with the UTF-8 byte order marker
function loadfile_envcall(filename)
  -- Read file contents
  local f, err = io.open(filename)
  if not f then
    return nil, err
  end
  local result = f:read(4)
  if result == "\239\187\191#" then
    -- UTF-8 BOM plus Unix Shebang
    result = f:read("*a"):gsub("^[^\r\n]*", "", 1)
  elseif result:sub(1, 3) == "\239\187\191" then
    -- UTF-8 BOM
    result = result:sub(4,4) .. f:read("*a")
  elseif result:sub(1, 1) == "#" then
    -- Unix Shebang
    result = (result .. f:read("*a")):gsub("^[^\r\n]*", "", 1)
  else
    -- Normal
    result = result .. f:read("*a")
  end
  f:close()
  return loadstring_envcall(result, "@" .. filename)
end
u.loadfile_envcall = loadfile_envcall

if _G._VERSION == "Lua 5.1" then
  function loadstring_envcall(contents, chunkname)
    -- Lua 5.1 has setfenv(), which allows environments to be set at runtime
    local result, err = loadstring(contents, chunkname)
    if result then
      return function(env, ...)
        setfenv(result, env)
        return result(...)
      end
    else
      return result, err
    end
  end
else
  function loadstring_envcall(contents, chunkname)
    -- Lua 5.2+ lacks setfenv()
    -- load() still only allows a chunk to have an environment set once, so
    -- we give it an empty environment and use __[new]index metamethods on it
    -- to allow the same effect as changing the actual environment.
    local env_mt = {}
    local result, err = load(contents, chunkname, "bt", setmetatable({}, env_mt))
    if result then
      return function(env, ...)
        env_mt.__index = env
        env_mt.__newindex = env
        return result(...)
      end
    else
      return result, err
    end
  end
end
u.loadstring_envcall = loadstring_envcall

-- Make pairs() and ipairs() respect metamethods (they already do in Lua 5.2)
do
  local metamethod_called = false
  pairs(setmetatable({}, {__pairs = function() metamethod_called = true end}))
  if not metamethod_called then
    local next = next
    local getmetatable = getmetatable
    pairs = function(t) -- luacheck: ignore 121
      local mt = getmetatable(t)
      if mt then
        local __pairs = mt.__pairs
        if __pairs then
          return __pairs(t)
        end
      end
      return next, t
    end
  end
  metamethod_called = false
  ipairs(setmetatable({}, {__ipairs = function() metamethod_called = true end}))
  if not metamethod_called then
    local ipairs_orig = ipairs
    ipairs = function(t) -- luacheck: ignore 121
      local mt = getmetatable(t)
      if mt then
        local __ipairs = mt.__ipairs
        if __ipairs then
          return __ipairs(t)
        end
      end
      return ipairs_orig(t)
    end
  end
end

-- Helper functions for flags
-- NB: flag must be a SINGLE flag, i.e. a power of two: 1, 2, 4, 8, ...

---Check if flag is set in flags
---@param flags integer
---@param flag integer
function flag_isset(flags, flag)
  flags = flags % (2*flag)
  return flags >= flag
end
u.flag_isset = flag_isset

---Set flag in flags and return new flags (unchanged if flag was already set).
---@param flags integer
---@param flag integer
function flag_set(flags, flag)
  if not flag_isset(flags, flag) then
    flags = flags + flag
  end
  return flags
end
u.flag_set = flag_set

---Clear flag in flags and return new flags (unchanged if flag was already cleared).
---@param flags integer
---@param flag integer
function flag_clear(flags, flag)
  if flag_isset(flags, flag) then
    flags = flags - flag
  end
  return flags
end
u.flag_clear = flag_clear

---Toggle flag in flags, i.e. set if currently cleared, clear if currently set.
---@param flags integer
---@param flag integer
function flag_toggle(flags, flag)
  return flag_isset(flags, flag) and flag_clear(flags, flag) or flag_set(flags, flag)
end
u.flag_toggle = u.flag_toggle

-- Various constants
---@enum DrawFlags
DrawFlags = {
  FlipHorizontal  = 2^0,
  FlipVertical    = 2^1,
  Alpha50         = 2^2,
  Alpha75         = 2^3,
  AltPalette      = 2^4,
  EarlyList       = 2^10,
  BoundBoxHitTest = 2^12,
  Crop            = 2^13,
  Nearest         = 2^14,
}
u.DrawFlags = DrawFlags

---Order of animations within a tile. Animations with a smaller number are
---drawn first.
---@enum DrawingLayers
DrawingLayers = {
  Litter = 0,
  Door = 0,
  RatHole = 0,
  NorthSideObject = 1,
  WestSideObject = 2,
  AtomAnalyser = 3,
  ReceptionistFacingUser = 3, -- Facing east or south.
  Entity = 4, -- All 'normal' animations.
  ReceptionistFacingAway = 5, -- Facing west or north.
  MachineSmoke = 6, -- smoke animation should be in front of machine (entity)
  FloatingDollars = 7,
  EastSideObject = 8,
  SouthSideObject = 9,
}
u.DrawingLayers = DrawingLayers

-- Keep in sync with animation_effect in th_gfx_common.h
---@enum AnimationEffect
AnimationEffect = {
  None = 0,
  Glowing = 1,
  Jelly = 2,
}
u.AnimationEffect = AnimationEffect

---@class Colours Predefined colours
---@field PanelDefault THRgba
---@field Disabled THRgba
---@field Setting THRgba
---@field SettingHover THRgba
---@field SettingActive THRgba
---@field HotkeyBox THRgba
---@field HotkeyBoxActive THRgba
---@field Textbox THRgba
---@field Scrollbar THRgba
---@field Title THRgba
---@field Caption THRgba
---@field AdviserPanelBackground THRgba
---@field AdviserPanelHighlight THRgba
---@field AdviserPanelShadow THRgba
---@field AdviserPanelDeleteButton THRgba
---@field FatalError THRgba
---@field White THRgba
---@field Black THRgba
---@field Red THRgba
---@field Green THRgba
---@field Blue THRgba
---@field Magenta THRgba
---@field Cyan THRgba
---@field Yellow THRgba
Colours = {}
Colours.PanelDefault = { -- CorsixTH's default panel colour (pale purple)
  red = 154, green = 146, blue = 198
}
Colours.Disabled = { -- Specific grey with purplish aspect
  red = 127, green = 123, blue = 149
}
Colours.Setting = Colours.PanelDefault
Colours.SettingHover = { -- Slightly darkened from a pale purple
  red = 133, green = 128, blue = 183,
}
Colours.SettingActive = Colours.SettingHover
Colours.HotkeyBox = { -- Purple
  red = 081, green = 076, blue = 150,
}
Colours.HotkeyBoxActive = { -- Deep purple
  red = 041, green = 036, blue = 090,
}
Colours.Textbox = { -- Black
  red = 000, green = 000, blue = 000
}
Colours.Scrollbar = { -- Purple
  red = 081, green = 076, blue = 150,
}
Colours.Title = { -- Very pale purple
  red = 174, green = 166, blue = 218
}
Colours.Caption = { -- Murky purple
  red = 134, green = 126, blue = 178
}
Colours.AdviserPanelBackground = { -- Aqua Blue
  red = 060, green = 174, blue = 201
}
Colours.AdviserPanelHighlight = {
  red = 047, green = 154, blue = 190
}
Colours.AdviserPanelShadow = {
  red = 036, green = 138, blue = 158
}
Colours.AdviserPanelDeleteButton = {
  red = 219, green = 036, blue = 036
}
Colours.FatalError = {
  red = 054, green = 069, blue = 079
}

-- Include the standard colours also
Colours.White = {
  red = 255, green = 255, blue = 255
}
Colours.Black = {
  red = 000, green = 000, blue = 000
}
Colours.Red = {
  red = 255, green = 000, blue = 000
}
Colours.Green = {
  red = 000, green = 255, blue = 000
}
Colours.Blue = {
  red = 000, green = 000, blue = 255
}
Colours.Magenta = {
  red = 255, green = 000, blue = 255
}
Colours.Cyan = {
  red = 000, green = 255, blue = 255
}
Colours.Yellow = {
  red = 255, green = 255, blue = 000
}
u.Colours = Colours

--- Compare values of two simple (non-nested) tables
---@param t1 table
---@param t2 table
---@return boolean
function compare_tables(t1, t2)
  local count1 = 0
  for k, v in pairs(t1) do
    count1 = count1 + 1
    if t2[k] ~= v then return false end
  end
  local count2 = 0
  for _, _ in pairs(t2) do
    count2 = count2 + 1
  end
  if count1 ~= count2 then return false end
  return true
end
u.compare_tables = compare_tables

---Convert a list to a set
---@generic T
---@param list T[] list
---@return table<T, boolean> set
function list_to_set(list)
  local set = {}
  for _, v in ipairs(list) do
    set[v] = true
  end
  return set
end
u.list_to_set = list_to_set

---Find the smallest bucket with its upper value less or equal to a given number,
---and return the value of the bucket, or its index.
---
---The buckets must be provided with increasing upper values. The value of the
---first bucket in the list where number <= the upper of the bucket is
---returned. If alt_mode is true than < is used instead.
---
---If the bucket has no value, or the value is nil then the index of the bucket
---is returned.
---@generic T
---@param number (number) Value to accept by the bucket.
---@param buckets ({upper: number?, value: T}[]) Available buckets in increasing value, where nil is infinite
---@param alt_mode (boolean) If true, the comparison becomes number < x instead.
---@return (T|integer) value Value or index of the matching bucket.
function rangeMapLookup(number, buckets, alt_mode)
  local function boundaryCheck(upper)
    return alt_mode and upper > number or upper >= number
  end

  for index, bucket in ipairs(buckets) do
    if not bucket.upper or boundaryCheck(bucket.upper) then
      return bucket.value or index
    end
  end
  assert(false) -- Should never get here.
end
u.rangeMapLookup = rangeMapLookup

---Pseudo bitwise OR operation
---
---Assumes value2 is always a power of 2 (limits carry errors in the addition).
---Mimics the logic of hasBit with the addition if bit not set
---@param value1 (integer) value to check set bit of
---@param value2 (integer) power of 2 value - bit enumeration
---@return (integer) value1 and value2 'bitwise' or.
function bitOr(value1, value2)
  return value1 % (value2 + value2) >= value2 and value1 or value1 + value2
end
u.bitOr = bitOr

---Check bit is set
---@param value (integer) value to check set bit of
---@param bit (integer) 0-base index of bit to check
---@return (boolean) # true if bit is set.
function hasBit(value, bit)
  local p = 2 ^ bit
  return value % (p + p) >= p
end
u.hasBit = hasBit

---Convert an array table to a string.
---
---Joins each elements by the provided separator. As a convenience feature
---if the input is not an array it will be converted to a string and
---returned.
---@param array (any[]) array to join.
---@param separator? (string) separator between elements.
---@return (string) # The joined string.
function array_join(array, separator)
  separator = separator or ","

  if type(array) ~= "table" then
    return tostring(array)
  end

  if array[1] == nil then
    return ""
  end

  local result = tostring(array[1])
  local i = 2
  while array[i] ~= nil do
    result = result .. separator
    result = result .. tostring(array[i])
    i = i + 1
  end

  return result
end
u.array_join = array_join

---Merge content of tables in one table
---@param ... any[]
---@return any[]
function table_merge(...)
  local result = {}
   for _, t in ipairs({...}) do
      for _, v in ipairs(t) do
        table.insert(result, v)
      end
  end
  return result
end
u.table_merge = table_merge

--- Checks if the table contains item
---@param table any[]
---@param value any
---@return boolean # Wether the value is in the table.
function table_contains(table, value)
  for _, val in pairs(table) do
    if val == value then
      return true
    end
  end
  return false
end
u.table_contains = table_contains

local function serialize_string(val, options)
  local level = options and options.long_bracket_level_start or 0
  while string.find(val, ']' .. string.rep('=', level) .. ']') do
    level = level + 1
  end

  return '[' .. string.rep('=', level) .. '[' .. val .. ']' .. string.rep('=', level) .. ']'
end

-- Helper function to print the contents of a table. Child tables are printed recursively.
-- Call without specifying depth, only obj and (if wished) max_depth.
local function serialize_table(obj, options, depth, pt_reflist)
  -- Used to prevent infinite loops
  pt_reflist = pt_reflist or {}
  options = options or {detect_cycles = true} -- By default, don't crash on cycles.
  depth = depth or 1

  if options.max_depth and depth > options.max_depth then
    return "{...}"
  end

  for _, ref in ipairs(pt_reflist) do
    if ref == obj then
      if options.detect_cycles then
        return "<reference loop>"
      elseif not options.max_depth then
        assert("Infinite loop detected. Specify detect_cycles or max_depth when serializing tables that may contain cycles")
      end
    end
  end
  pt_reflist[#pt_reflist + 1] = obj

  local first = true
  local indent = string.rep(" ", depth * 2)
  local result = "{"
  local max_array_index = 0
  for i, v in ipairs(obj) do
    max_array_index = i
    if not first then
      result = result .. ","
    end
    first = false
    if options.pretty then
      result = result .. "\n" .. indent
    end
    result = result .. serialize(v, options, depth + 1, pt_reflist)
  end

  for k, v in pairs(obj) do
    if not(type(k) == "number" and k >= 1 and k <= max_array_index) then
      if not first then
        result = result .. ','
      end
      first = false
      if options.pretty then
        result = result .. '\n' .. indent
      end

      result = result .. "[ "
      result = result .. serialize(k, options, depth + 1, pt_reflist)
      result = result .. " ]="
      result = result .. serialize(v, options, depth + 1, pt_reflist)
    end
  end
  indent = string.rep(" ", (depth - 1) * 2)

  if options.pretty then
    result = result .. '\n' .. indent
  end
  result = result .. "}"

  return result
end

---@class SerializeOptions
---@field detect_cycles? boolean End recursive serialization when a cycle is detected (default: true)
---@field max_depth? integer End recursive serialization at the given depth, nil for unlimited (default: nil)
---@field long_bracket_level_start? integer When escaping strings use this number of long brackets (defualt: 0)
local SerializeOptions = {}

---Serialize a value
---
---Call it with the value to serialize and print the output.
---By default it will end recursion when a cycle is detected.
---@param val any Value to serialize.
---@param options SerializeOptions
---@param depth integer Recursion depth, should not be used by external callers
---@param pt_reflist any[] Seen nodes, should not be used by external callers
---@return string # The serialized output
function serialize(val, options, depth, pt_reflist)
  if type(val) == "string" then
    return serialize_string(val, options)
  elseif type(val) == "table" then
    return serialize_table(val, options, depth, pt_reflist)
  else
    return tostring(val)
  end
end
u.serialize = serialize

---Simplified interface for serializing a value with option for depth
---
---Output is dumped to the console
---@see serialize for further explanation
---@param value table A table or string to inspect
---@param depth? (integer) Optional, defaults at 1
function inspect(value, depth)
  print(serialize(value, {detect_cycles = true, max_depth = depth or 1, pretty = true}))
end
u.inspect = inspect

---Clones a table, but only the first level
---
---If tbl is not a table then it is returned to the caller
---@generic T
---@param tbl T Table to clone
---@return T
function shallow_clone(tbl)
  if type(tbl) ~= "table" then return tbl end
  local meta = getmetatable(tbl)
  local target = {}
  for k, v in pairs(tbl) do
    target[k] = v
  end
  setmetatable(target, meta)
  return target
end
u.shallow_clone = shallow_clone

---Complete key removal and pause collection for the duration of the function
---call.
---
---Note that the function is run as a pcall, so any error will be caught and
---returned.
---@param fn (function) Function to call while GC is paused.
---@param ... any Arguments to pass to fn.
function pause_gc_and_use_weak_keys(fn, ...)
  -- In Lua 5.2 and later tables with weak keys (__mode = "k") may hold keys
  -- that have already been finalized. According to the Lua reference manual
  -- the objects are marked and finalized in one cycle and collected and
  -- removed from the weak table keys in the next cycle. So to ensure that
  -- all finalized keys are removed from weak tables we need to run GC for 2
  -- complete cycles. We then stop the GC to prevent it from running during
  -- the function call to ensure that pairs on weak tables work as expected.
  -- Finally we restart the GC after the function call.
  collectgarbage()
  collectgarbage()
  collectgarbage("stop")
  local res = {pcall(fn, ...)}
  collectgarbage("restart")

  return unpack(res)
end
u.pause_gc_and_use_weak_keys = pause_gc_and_use_weak_keys

---Strip trailing slashes from a path.
---@param path (string) The path to strip.
---@return (string) # The path without trailing slashes.
function stripTrailingSlashes(path)
  -- Remove one or more trailing / or \ characters
  return path:gsub("[/\\]+$", "")
end
u.stripTrailingSlashes = stripTrailingSlashes

---Checks if a given path is a directory.
---@param path (string) The path to check.
---@return (boolean) # True if the path is a directory, false otherwise.
function isDirectory(path)
  return lfs.attributes(path, "mode") == "directory"
end
u.isDirectory = isDirectory

---Checks if a given path is a directory and can be opened.
---@param path (string) The path to check.
---@return (boolean) # True if the path is a directory and is accessible, false otherwise.
function canOpenDirectory(path)
  local ok, _ = pcall(lfs.dir, path)
  return ok

  -- "lfs.dir()" will throw an error if the directory isn't accessible/doesn't exist
  -- (it does the same job of the "isDirectory()" function, but also checks if the directory can be opened)
end
u.canOpenDirectory = canOpenDirectory

---Open a URL shown in game in the OS's web browser, tailored to each OS variant
---
---WARNING: Input is not escaped. Do NOT use with untrusted input.
---@param url (string) Web address to navigate to
function openURL(url)
  local platform = TheApp.os
  if platform == "windows" then
    os.execute(string.format('start "" "%s"', url))
  elseif platform == "macos" then
    os.execute(string.format('open "%s"', url))
  else -- Unix like
    os.execute(string.format('xdg-open "%s"', url))
  end
end
u.openURL = openURL

---A function to set the menu hotkey strings, whether a string or table.
---Usage: hotkey_value_label(hotkey name as string, hotkeys)
---Ex: hotkey_value_label("ingame_loadMenu", hotkeys) will produce (SHIFT+L) by default.
---@param hotkey_name (string) Name of hotkey to be converted to string.
---@param hotkeys (table) The user's hotkeys
---@return (string) The hotkey returned in this format: (KEY+KEY)
function hotkey_value_label(hotkey_name, hotkeys)
  local hotkey_value = hotkeys and hotkeys[hotkey_name]
  if hotkey_value == nil then
    return ""
  end
  return string.upper(array_join(hotkey_value, "+"))
end
u.hotkey_value_label = hotkey_value_label

-- Tracy Profiler stubs
if not tracy then
  local function noop() end
  tracy = {
    ZoneBegin = noop,
    ZoneBeginN = noop,
    ZoneBeginS = noop,
    ZoneBeginNS = noop,
    ZoneEnd = noop,
    Message = function(message) end
  }
end

return u
