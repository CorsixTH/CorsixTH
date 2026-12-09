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

local pathsep = package.config:sub(1, 1)

--- Layer for loading (and subsequently caching) graphical resources.
--- The Graphics class handles loading and caching of graphics resources.
--- It can adapt as the API to C changes, and hide these changes from most of
--- the other Lua code.
class "Graphics"

---@class Graphics
---@operator call: Graphics
local Graphics = _G["Graphics"] ---@type Graphics

local cursor_data = {
  default = { id = 1, x = 0, y = 0 }, -- 18x20
  clicked = { id = 2, x = 0, y = 0 }, -- 16x18
  resize_room = { id = 3, x = 0, y = 0 }, -- 16x16
  edit_room = { id = 4, x = 8, y = 9 }, -- 16x18
  ns_arrow = { id = 5, x = 16, y = 7 }, -- 32x15
  we_arrow = { id = 6, x = 16, y = 7 }, -- 32x15
  nswe_arrow = { id = 7, x = 16, y = 7 }, -- 32x15
  move_room = { id = 8, x = 5, y = 3 }, -- 10x12
  sleep = { id = 9 , x = 0, y = 0 }, -- 17x11
  kill_rat = { id = 10, x = 8, y = 8 }, -- 17x17
  kill_rat_hover = { id = 11, x = 8, y = 8 }, -- 17x17
  epidemic_hover = { id = 12, x = 0, y = 0 }, -- 21x21
  epidemic = { id = 13, x = 0, y = 0 }, -- 21x21*
  grab = { id = 14, x = 8, y = 14 }, -- 16x15
  quit = { id = 15, x = 0, y = 0 }, -- 14x16
  staff = { id = 16, x = 0, y = 0 }, -- 20x20
  repair = { id = 17, x = 0, y = 0 }, -- 20x19
  patient = { id = 18, x = 0, y = 0 }, -- 20x23
  queue = { id = 19, x = 0, y = 0 }, -- 19x26
  queue_drag = { id = 20, x = 0, y = 0 }, -- 14x16
  bank = { id = 36, x = 5, y = 8 }, -- 10x16
  banksummary = { id = 44, x = 8, y = 7 }, -- 15x14
}
local cursors_palette = {
  [36] = "Bank01V.pal",
  [44] = "Stat01V.pal",
}

---@enum THFontCharset
local charsets = {
  ["cp437"] = 1,
  ["mik"] = 2
}

---@enum BitmapType
local BitmapType = {
  th_pal = 0,
  png = 1
}

function Graphics:Graphics(app, gfx_set, charset)
  self.app = app
  self.target = self.app.video
  self.actual_ui_scale = nil
  self.display_scale = self:_adjustWindowDisplayScale(self.target:getWindowDisplayScale())

  -- The cache is used to avoid reloading an object if it is already loaded
  self.cache = {
    raw = {},
    tabled = {},
    palette = {},
    palette_greyscale_ghost = {},
    money_insurance_palette = nil,
    ghosts = {},
    anims = {},
    language_fonts = {},
    cursors = setmetatable({}, {__mode = "k"}),
  }
  self.th_charset = charset and charsets[charset] or charsets["cp437"]

  self.custom_graphics = {}
  -- The load info table records how objects were loaded, and is used to
  -- persist objects as instructions on how to load them.
  self.load_info = setmetatable({}, {__mode = "k"})
  -- If the video target changes then resources will need to be reloaded
  -- (at least with some rendering engines). Note that reloading is different
  -- to loading (as in load_info), as reloading is done while the application
  -- is running, upon objects which are already loaded, whereas loading might
  -- be done with a different graphics engine, or might only need to grab an
  -- object from the cache.
  self.reload_functions = setmetatable({}, {__mode = "k"})
  -- Cursors and fonts need to be reloaded after sprite sheets, as they are
  -- created from sprite sheets.
  self.reload_functions_last = setmetatable({}, {__mode = "k"})

  self:loadFontFile()
  self:_loadPalettes(gfx_set)

  local graphics_folder = nil
  if self.app.config.use_new_graphics then
    -- Check if the config specifies a place to look for graphics in.
    -- Otherwise check in the default "Graphics" folder.
    graphics_folder = self.app.config.new_graphics_folder or self.app:getFullPath("Graphics", true)
    if graphics_folder:sub(-1) ~= pathsep then
      graphics_folder = graphics_folder .. pathsep
    end

    local graphics_config_file = graphics_folder .. "file_mapping.txt"
    local result, err = loadfile_envcall(graphics_config_file)

    if not result then
      print("Warning: Failed to read custom graphics configuration:\n" .. err)
    else
      result(self.custom_graphics)
      if not self.custom_graphics.file_mapping then
        print("Error: An invalid custom graphics mapping file was found")
      end
    end
  end
  self.custom_graphics_folder = graphics_folder
end

function Graphics:_loadPalettes(gfx_set)
  -- Load base palettes
  self:_loadPalette("Bitmap", "bootstrap_font.pal", true, false)
  self:_loadPalette("Bitmap", "lose.pl8", true, true)
  self:_loadPalette("Bitmap", "winlevel.pl8", true, true)
  self:_loadPalette("Bitmap", "tree_ctrl.pal", false, false)

  if gfx_set == "base" then
    return
  end

  -- Load demo palettes
  self:_loadPalette("Data", "MPalette.dat", true, false)
  self:_loadPalette("QData", "Area01V.pal", true, false)
  self:_loadPalette("QData", "Award01V.pal", true, false)
  self:_loadPalette("QData", "Award02V.pal", true, false)
  self:_loadPalette("QData", "Bid01V.pal", true, false)
  self:_loadPalette("QData", "Brief01V.pal", true, false)
  self:_loadPalette("QData", "Cred01V.pal", true, false)
  self:_loadPalette("QData", "Fame01V.pal", true, false)
  self:_loadPalette("QData", "Fax01V.pal", true, false)
  self:_loadPalette("QData", "Load01V.pal", true, false)
  self:_loadPalette("QData", "Main01M.pal", true, false)
  self:_loadPalette("QData", "Pref01V.pal", true, false)
  self:_loadPalette("QData", "Score01V.pal", true, false)

  if gfx_set == "demo" then
    return
  end

  -- Load full palettes
  self:_loadPalette("QData", "Bank01V.pal", true, false)
  self:_loadPalette("QData", "DrugN01V.pal", true, false)
  self:_loadPalette("QData", "Graph01V.pal", true, false)
  self:_loadPalette("QData", "Pol01V.pal", true, false)
  self:_loadPalette("QData", "Rep01V.pal", true, false)
  self:_loadPalette("QData", "Res01V.pal", true, false)
  self:_loadPalette("QData", "Staff01V.pal", true, false)
  self:_loadPalette("QData", "Stat01V.pal", true, false)
  self:_loadPalette("QData", "Title01V.pal", true, false)
  self:_loadPalette("QData", "Town01V.pal", true, false)
end

--- Tries to load the font file given in the config file as unicode_font.
--- If it is not found it tries to use the font file from the compile setting WITH_FONT,
--- or look for one in the CorsixTH folder, the grandparent of this file.
function Graphics:loadFontFile()
  if TH.freetype_font == nil then
    print("This build has no TTF font support; unicode fonts are unavailable.")
    return
  end
  local lfs = require("lfs")
  local function check(path) return lfs.attributes(path, "mode") == "file" end
  local config_path, compile_path = self.app.config.unicode_font, TH.GetCompileOptions().font

  local function getFontPath()
    local config_err, compile_err = "", ""
    -- Check for font specified in config file
    if config_path then
      if check(config_path) then return config_path
      else config_err = "Configured font set but not found. Check path " .. config_path
      end
    end
    -- Check for font specified in compile options
    if compile_path then
      if check(compile_path) then return compile_path
      else compile_err = " Compiled font path set but not found. Check path " .. compile_path
      end
    end
    -- Check the CorsixTH directory for our unicode font
    local path = self.app:getFullPath()
    local font_names = { "CorsixTHUnicode.ttf", "GoNotoKurrent-Regular.ttf" }
    for _, name in ipairs(font_names) do
      if check(path .. name) then
        return path .. name
      end
    end
    return nil, config_err .. compile_err
  end
  local font_file, err = getFontPath()

  if not font_file then
    print("Unicode font not found, no fallback available.", err)
    return
  end

  local font = io.open(font_file, "rb")
  if font then
    self.cache.language_fonts = {} -- Clear font cache for new font
    self.ttf_font_data = font:read("*a")
    font:close()
    if self.ttf_font_data and config_path ~= font_file then
      self.app.config.unicode_font = font_file
      self.app:saveConfig()
      print("Configured unicode font not found, using " .. font_file .. " instead.")
      print("This will be written to the config file.")
    end
  end
end

function Graphics:loadMainCursor(name)
  local cursor = cursor_data[name]
  local id = cursor.id
  if id > 20 then -- SPointer cursors
    local cursor_palette = self:getPalette(cursors_palette[id])
    return self:loadCursor(
        self:loadSpriteTable("QData", "SPointer", false, cursor_palette),
        id - 20,
        cursor.x,
        cursor.y)
  else
    return self:loadCursor(
        self:loadSpriteTable("Data", "MPointer"),
        id,
        cursor.x,
        cursor.y)
  end
end

function Graphics:loadCursor(sheet, index, hot_x, hot_y)
  local sheet_cache = self.cache.cursors[sheet]
  if not sheet_cache then
    sheet_cache = {}
    self.cache.cursors[sheet] = sheet_cache
  end
  local cursor = sheet_cache[index]
  if not cursor then
    hot_x = hot_x or 0
    hot_y = hot_y or 0
    cursor = TH.cursor()
    if not cursor:load(sheet, index, hot_x, hot_y) then
      cursor = {
        draw = function(canvas, x, y)
          local cs = TheApp.config.cursor_scale * self.display_scale
          if cs == 0 then
            cs = self:getUIScale()
          end
          sheet:draw(canvas, index, x - hot_x * cs, y - hot_y * cs, { scaleFactor = cs })
        end,
      }
    else
      local function cursor_reloader(res)
        assert(res:load(sheet, index, hot_x, hot_y))
      end
      self.reload_functions_last[cursor] = cursor_reloader
    end
    sheet_cache[index] = cursor
    self.load_info[cursor] = {self.loadCursor, self, sheet, index, hot_x, hot_y}
  end
  return cursor
end

local function makeGreyscaleGhost(pal)
  local remap = {}
  local stride = #pal / 256
  assert(stride == 3 or stride == 4, "Palette length is not valid")
  -- Convert pal from a string to an array of palette entries
  local entries = {}
  for i = 1, #pal, stride do
    local entry = {pal:byte(i, i + 2)} -- R, G, B at [1], [2], [3]
    entries[(i - 1) / stride] = entry
  end
  -- For each palette entry, convert it to grey and then find the nearest
  -- entry in the palette to that grey.
  for i = 0, #entries do
    local entry = entries[i]
    local grey = entry[1] * 0.299 + entry[2] * 0.587 + entry[3] * 0.114
    local grey_index = 0
    local grey_diff = 100000 -- greater than 3*63^2 (TH uses 6 bit colour channels)
    for j = 0, #entries do
      local replace_entry = entries[j]
      local diff_r = replace_entry[1] - grey
      local diff_g = replace_entry[2] - grey
      local diff_b = replace_entry[3] - grey
      local diff = diff_r * diff_r + diff_g * diff_g + diff_b * diff_b
      if diff < grey_diff then
        grey_diff = diff
        grey_index = j
      end
    end
    remap[i] = string.char(grey_index)
  end
  -- Convert remap from an array to a string
  return table.concat(remap, "", 0, 255)
end

--- Load a palette file
--- @param dir (string) The directory of the palette relative to the HOSPITAL directory
--- @param name (string) The name of the palette file
--- @param transparent_255 (boolean) Whether the 255th entry in the palette should be transparent
--- @return string, string # The palette and a string representing the palette converted to greyscale
function Graphics:_loadPalette(dir, name, transparent_255, pal8bit)
  name = name or "MPalette.dat"

  if self.cache.palette[name] then
    local li = self.load_info[self.cache.palette[name]]
    if li and li[5] ~= transparent_255 then
      print("Warning: palette " .. name .. " requested with different flags than stored")
    end

    return self.cache.palette[name],
      self.cache.palette_greyscale_ghost[name]
  end

  local data = self.app:readDataFile(dir or "Data", name)
  local palette = TH.palette(data, pal8bit)
  if transparent_255 then
    palette:setEntry(255, 0xFF, 0x00, 0xFF)
  end
  local ghost_palette = makeGreyscaleGhost(data)
  self.cache.palette[name] = palette
  self.cache.palette_greyscale_ghost[name] = ghost_palette

  permanent("palette_" .. name, palette)
  permanent("ghost_palette_" .. name, ghost_palette)

  return palette, self.cache.palette_greyscale_ghost[name]
end

function Graphics:getPalette(name)
  name = name or "MPalette.dat"
  if not self.cache.palette[name] then
    error("Palette " .. name .. " not found")
  end
  return self.cache.palette[name], self.cache.palette_greyscale_ghost[name]
end

function Graphics:allPalettes()
  return self.cache.palette
end

function Graphics:loadGhost(dir, name, index)
  local cached = self.cache.ghosts[name]
  if not cached then
    local data = self.app:readDataFile(dir, name)
    cached = data
    self.cache.ghosts[name] = cached
  end
  return cached:sub(index * 256 + 1, index * 256 + 256)
end

--- Load a bitmap from a png file
--- @param name (string) The file name of the png without the .png extension
--- @param width? (integer) The width of the bitmap. Defaults to 640
--- @param height? (integer) The height of the bitmap. Defaults to 480
--- @param dir? (string) The directory of the bitmap. Defaults to Bitmap
--- @param flags? (table) Additional flags for loading the bitmap
function Graphics:loadPNG(name, width, height, dir, flags)
  if self.cache.raw[name] then
    return self.cache.raw[name]
  end
  dir = dir or "Bitmap"
  width = width or 640
  height = height or 480

  flags = flags or {}
  flags.type = BitmapType.png

  local data = self.app:readDataFile(dir, name .. ".png")
  local bitmap = TH.bitmap()
  assert(bitmap:load(data, width, self.target, flags))

  local function bitmap_reloader(bm)
    local bitmap_data = self.app:readDataFile(dir, name .. ".png")
    assert(bm:load(bitmap_data, width, self.target, flags))
  end
  self.reload_functions[bitmap] = bitmap_reloader

  self.cache.raw[name] = bitmap
  self.load_info[bitmap] = {self.loadPNG, self, name, width, height, dir, flags}
  return bitmap
end

--- Load a bitmap from a dat file and palette
--- @param name (string) The file name of the bitmap without the .dat extension
--- @param width? (integer) The width of the bitmap. Defaults to 640
--- @param height? (integer) The height of the bitmap. Defaults to 480
--- @param dir? (string) The directory of the bitmap. Defaults to QData
--- @param _paldir? (string) ignored
--- @param pal? (string) The name of the palette
--- @param _transparent_255? (boolean) ignored
--- @param flags? (table) Additional flags for loading the bitmap
function Graphics:loadRaw(name, width, height, dir, _paldir, pal, _transparent_255, flags)
  if self.cache.raw[name] then
    return self.cache.raw[name]
  end

  width = width or 640
  height = height or 480
  dir = dir or "QData"
  pal = pal or (name .. ".pal")
  local data = self.app:readDataFile(dir, name .. ".dat")
  data = data:sub(1, width * height)

  local bitmap = TH.bitmap()
  local palette = self:getPalette(pal)
  bitmap:setPalette(palette)
  assert(bitmap:load(data, width, self.target, flags))

  local function bitmap_reloader(bm)
    bm:setPalette(palette)
    local bitmap_data = self.app:readDataFile(dir, name .. ".dat")
    bitmap_data = bitmap_data:sub(1, width * height)
    assert(bm:load(bitmap_data, width, self.target))
  end
  self.reload_functions[bitmap] = bitmap_reloader

  self.cache.raw[name] = bitmap
  -- 0 in place of nil so that unpack doesn't break
  self.load_info[bitmap] = {self.loadRaw, self, name, width, height, dir, 0, pal, 0, flags}
  return bitmap
end

function Graphics:loadBuiltinFont()
  local font = self.builtin_font
  if not font then
    local dat, tab, pal = TH.GetBuiltinFont()
    local function dernc(x)
      if x:sub(1, 3) == "RNC" then
        return rnc.decompress(x)
      else
        return x
      end
    end
    local palette = TH.palette(dernc(pal))
    local sheet = TH.sheet()
    sheet:setPalette(palette)
    sheet:load(dernc(tab), dernc(dat), true, self.target)
    font = TH.bitmap_font()
    font:setSheet(sheet, charsets["cp437"]) -- CorsixTH only ships with a cp437 font
    font:setSeparation(1, 0)
    font:setScaleFactor(self:getUIScale())
    self.load_info[font] = {self.loadBuiltinFont, self}
    self.builtin_font = font
  end
  return font
end

function Graphics:hasLanguageFont(font)
  if font == nil then
    -- Original game fonts are always present.
    return true
  elseif charsets[font] == self.th_charset then
    return true
  else
    -- TODO: Handle more than one font
    return not not self.ttf_font_data
  end
end

--- Font proxy meta table wrapping the C++ class.
local font_proxy_mt = {
  __index = {
    sizeOf = function(self, ...)
      return self._proxy:sizeOf(...)
    end,
    draw = function(self, ...)
      return self._proxy:draw(...)
    end,
    drawWrapped = function(self, ...)
      return self._proxy:drawWrapped(...)
    end,
    drawTooltip = function(self, ...)
      return self._proxy:drawTooltip(...)
    end,
    isBitmap = function(self)
      return self._proxy:isBitmap()
    end
  }
}

function Graphics:onChangeLanguage()
  pause_gc_and_use_weak_keys(function(g)
    -- Some fonts might need changing between bitmap and freetype
    local load_info = g.load_info
    g.load_info = {} -- Any newly made objects are temporary, and shouldn't
    -- remember reload information (also avoids insertions
    -- into a table being iterated over).
    for object, info in pairs(load_info) do
      if object._proxy then
        local fn = info[1]
        local new_object = fn(unpack(info, 2))
        object._proxy = new_object._proxy
      end
    end
    g.load_info = load_info
  end, self)
end

function Graphics:onChangeWindowDisplayScale(scale)
  scale = self:_adjustWindowDisplayScale(scale)
  if scale == self.display_scale then return end
  self.display_scale = scale

  self:onChangeUIScale()
end

function Graphics:_adjustWindowDisplayScale(scale)
  local config = self.app.config
  if not config.apply_window_display_scale then
    return 1
  end
  if not self.app.config.debug_fractional_scaling then
    return math.max(math.floor(scale), 1)
  end
  return scale
end

-- Call when the configured ui_scale is changed
function Graphics:onChangeUIScale()
  self:onChangeResolution()
end

-- Call when the render size changes
function Graphics:onChangeResolution()
  local old_ui_scale = self.actual_ui_scale
  self.actual_ui_scale = nil
  local new_ui_scale = self:getUIScale()
  if new_ui_scale ~= old_ui_scale then
    self:_onChangeUIScale()
  end
end

-- Reload any assets that depend on the actual ui scale
function Graphics:_onChangeUIScale()
  if self.builtin_font then
    self.builtin_font:setScaleFactor(self:getUIScale())
  end
  -- Update / replace fonts
  self:onChangeLanguage()
end

--- Font reload function.
--- @param font # The font to (force) reloading.
local function font_reloader(font)
  font:clearCache()
end

function Graphics:_isLanguageSupportedByTHAssets()
  return self.language_font == nil or charsets[self.language_font] == self.th_charset
end

--- Utility function to return preferred font for main menu ui
function Graphics:loadMenuFont()
  -- Use the defined unicode font if set
  local font
  local font_supported = self:hasLanguageFont("unicode")
  if font_supported then
    font = self:loadLanguageFont(font_supported, self:loadSpriteTable("QData", "Font01V"), { apply_ui_scale = true })
  -- Otherwise, fall back to the built in font
  else
    font = self:loadBuiltinFont()
  end
  return font
end

local ttf_col_to_cache_key = function(ttf_color)
  if type(ttf_color) == "number" then
    return string.format("argb:%d", ttf_color)
  elseif type(ttf_color) == "table" then
    return string.format("a%d,r%d,g%d,b%d",
      ttf_color.alpha or 255,
      ttf_color.red or 0,
      ttf_color.green or 0,
      ttf_color.blue or 0)
  else
    return "nil"
  end
end

local shadow_to_cache_key = function(ttf_shadow)
  if type(ttf_shadow) == "table" then
    return string.format("sx%d,sy%d,s%s",
      ttf_shadow.offset_x or 1,
      ttf_shadow.offset_y or 1,
      ttf_col_to_cache_key(ttf_shadow.color))
  elseif ttf_shadow == true then
    return "sx1,sy1,sa255,r0,g0,b0"
  end
  return "nil"
end

local language_font_cache_key = function(name, font_options)
  return string.format("%s,%d,%d,%s,%s,%s,%s,%s",
    name or "nil",
    font_options.x_sep or 0,
    font_options.y_sep or 0,
    ttf_col_to_cache_key(font_options.ttf_color),
    font_options.force_bitmap and "T" or "F",
    shadow_to_cache_key(font_options.ttf_shadow),
    font_options.apply_ui_scale and "s" or "f",
    font_options.ttf_language or "nil")
end

local sprite_table_cache_key = function(name, palette)
  if palette then
    return string.format("%s,%s", name, tostring(palette))
  end
  return name
end

--- Load a true type font
---
--- The `font_options` are:
--- * `x_sep` (integer) The horizontal separation of the font. Defaults to 0.
--- * `y_sep` (integer) The vertical separation of the font. Defaults to 0.
--- * `ttf_color` (table) The colour of the font in form .red, .green and .blue. If
---   nil, the colour will be detected from the sprite table.
--- * `force_bitmap` (boolean) Whether to force the font to be a bitmap font. If
---   nil, this will be set to true for Font05V if the language uses Arabic
---   numerals.
--- * `ttf_width` (integer) The nominal width of the font, in pixels. If nil, the
---   width will be detected from the sprite table.
--- * `ttf_height` (integer) The nominal height of the font, in pixels. If nil, the
---   height will be detected from the sprite table.
--- * `ttf_shadow` (table|boolean) table with fields offset_x, offset_y and color.
---   The color field has the same format as ttf_color. If this field is
---   present, the font will be drawn with a shadow of the specified colour and
---   offset. color is optional and defaults to opaque black. offset_x and
---   offset_y are optional and default to 1. If the field is omitted entirely,
---   no shadow is drawn. Alternately ttf_shadow can be set to true to draw a
---   shadow with default parameters, or false to disable any shadow.
--- * `apply_ui_scale` (boolean) Whether to apply the UI scale factor to the font
---   size.
--- @param name (string) The name of the font from the language file. Always `unicode`.
--- @param sprite_table (userdata) The sprite table of the font this font is replacing. Used for default colour and metrics.
--- @param font_options (table) A table with font options.
--- @param y_sep (integer) **Deprecated**: use `font_options.y_sep` instead.
--- @param ttf_color (table) **Deprecated**: use `font_options.ttf_color` instead.
--- @param force_bitmap (boolean) **Deprecated**: use `font_options.force_bitmap` instead.
function Graphics:loadLanguageFont(name, sprite_table, font_options, y_sep, ttf_color, force_bitmap)
  -- Afterload fix for saves before 232
  if font_options == nil or type(font_options) == "number" then
    local fo = {
      x_sep = font_options,
      y_sep = y_sep,
      ttf_color = ttf_color,
      force_bitmap = force_bitmap
    }
    font_options = fo
  end

  if name == nil or charsets[name] == self.th_charset then
    return self:loadFont(sprite_table, font_options)
  end

  local font = self:_loadTrueTypeFont("unicode", sprite_table, font_options)

  -- A change of language or scale might cause the font to change,
  -- so wrap it in a proxy object which allows the actual object to
  -- be changed easily.
  font = setmetatable({ _proxy = font }, font_proxy_mt)
  self.load_info[font] = {self.loadLanguageFont, self, name, sprite_table, font_options}
  return font
end

--- Load a true type font
---
--- The `font_options` are:
--- * `x_sep` (integer) The horizontal separation of the font. Defaults to 0.
--- * `y_sep` (integer) The vertical separation of the font. Defaults to 0.
--- * `ttf_color` (table) The colour of the font in form .red, .green and .blue. If
---   nil, the colour will be detected from the sprite table.
--- * `force_bitmap` (boolean) Whether to force the font to be a bitmap font. If
---   nil, this will be set to true for Font05V if the language uses Arabic
---   numerals.
--- * `ttf_width` (integer) The nominal width of the font, in pixels. If nil, the
---   width will be detected from the sprite table.
--- * `ttf_height` (integer) The nominal height of the font, in pixels. If nil, the
---   height will be detected from the sprite table.
--- * `ttf_shadow` (table|boolean) table with fields offset_x, offset_y and color.
---   The color field has the same format as ttf_color. If this field is
---   present, the font will be drawn with a shadow of the specified colour and
---   offset. color is optional and defaults to opaque black. offset_x and
---   offset_y are optional and default to 1. If the field is omitted entirely,
---   no shadow is drawn. Alternately ttf_shadow can be set to true to draw a
---   shadow with default parameters, or false to disable any shadow.
--- * `apply_ui_scale` (boolean) Whether to apply the UI scale factor to the font
---   size.
--- @param name (string) The name of the font from the language file. Always 'unicode'.
--- @param sprite_table (userdata) The sprite table of the font this font is replacing. Used for default colour and metrics.
--- @param font_options (table) A table with font options.
function Graphics:_loadTrueTypeFont(name, sprite_table, font_options)
  if TH.freetype_font == nil then
    -- Build without FreeType/HarfBuzz: fall back to the bitmap font, which
    -- is likely to be missing glyphs for this language.
    print("Warning: this build has no TTF font support; text may be " ..
      "missing glyphs.")
    return self:loadFont(sprite_table, font_options)
  end
  -- The language of the text influences shaping (locale glyph variants).
  -- Language codes look like "zh(s)" or "en", so drop any parenthetical.
  -- The strings table is not initialized while the loading screen font is
  -- made, so fonts made before it get no language.
  local strings = self.app.strings
  local lang_code = strings.getLangCode and strings:getLangCode() or nil
  if lang_code ~= nil then
    font_options.ttf_language = lang_code:gsub("%b()", "")
  end
  local cache_key = language_font_cache_key(name, font_options)
  local cache = self.cache.language_fonts[cache_key]
  local font = cache and cache[sprite_table]
  local s = self:getUIScale()

  if font and font_options.apply_ui_scale and font_options.scale_factor ~= s then
    font_options.scale_factor = s
    font:setFontOptions(sprite_table, font_options)
    font:clearCache()
  elseif not font then
    if font_options.apply_ui_scale then
      font_options.scale_factor = s
    end

    font = TH.freetype_font()
    -- TODO: Choose face based on "name" rather than always using same face.
    font:setFace(self.ttf_font_data)
    font:setFontOptions(sprite_table, font_options)
    self.reload_functions_last[font] = font_reloader

    if not cache then
      cache = {}
      self.cache.language_fonts[cache_key] = cache
    end
    cache[sprite_table] = font
  end
  return font
end

--- Load a font and the corresponding sprite sheet in one operation.
---
--- This is the same as calling loadFont(Graphics:loadSpriteTable(dir, name, complex, palette), font_options)
--- except that force_bitmap is set to true automatically for some sprite tables.
---
--- The `font_options` are:
--- * `x_sep` (integer) The horizontal separation of the font. Defaults to 0.
--- * `y_sep` (integer) The vertical separation of the font. Defaults to 0.
--- * `ttf_color` (table) The colour of the font in form .red, .green and .blue. If
---   nil, the colour will be detected from the sprite table.
--- * `force_bitmap` (boolean) Whether to force the font to be a bitmap font. If
---   nil, this will be set to true for Font05V if the language uses Arabic
---   numerals.
--- * `ttf_width` (integer) The nominal width of the font, in pixels. If nil, the
---   width will be detected from the sprite table.
--- * `ttf_height` (integer) The nominal height of the font, in pixels. If nil, the
---   height will be detected from the sprite table.
--- * `ttf_shadow` (table|boolean) table with fields offset_x, offset_y and color.
---   The color field has the same format as ttf_color. If this field is
---   present, the font will be drawn with a shadow of the specified colour and
---   offset. color is optional and defaults to opaque black. offset_x and
---   offset_y are optional and default to 1. If the field is omitted entirely,
---   no shadow is drawn. Alternately ttf_shadow can be set to true to draw a
---   shadow with default parameters, or false to disable any shadow.
--- * `apply_ui_scale` (boolean) Whether to apply the UI scale factor to the font
---   size.
--- @param dir (string) The directory of the sprite table relative to the HOSPITAL directory.
--- @param name (string) The name of the sprite table file without the .dat extension.
--- @param complex (boolean) Whether the sprite table is complex or not.
--- @param palette (string) The name of the palette file. If nil, the default palette will be used.
--- @param font_options (table) A table with font options:
function Graphics:loadFontAndSpriteTable(dir, name, complex, palette, font_options)
  local sprite_table = self:loadSpriteTable(dir, name, complex, palette)

  font_options = font_options or {}
  if font_options.force_bitmap == nil then
    font_options.force_bitmap = (name == "Font05V" and self:arabicNumerals())
  end

  return self:loadFont(sprite_table, font_options)
end

--- Load a font for the given sprite table.
---
--- The `font_options` are:
--- * `x_sep` (integer) The horizontal separation of the font. Defaults to 0.
--- * `y_sep` (integer) The vertical separation of the font. Defaults to 0.
--- * `ttf_color` (table) The colour of the font in form .red, .green and .blue. If
---   nil, the colour will be detected from the sprite table.
--- * `force_bitmap` (boolean) Whether to force the font to be a bitmap font. If
---   nil, this will be set to true for Font05V if the language uses Arabic
---   numerals.
--- * `ttf_width` (integer) The nominal width of the font, in pixels. If nil, the
---   width will be detected from the sprite table.
--- * `ttf_height` (integer) The nominal height of the font, in pixels. If nil, the
---   height will be detected from the sprite table.
--- * `ttf_shadow` (table|boolean) table with fields offset_x, offset_y and color.
---   The color field has the same format as ttf_color. If this field is
---   present, the font will be drawn with a shadow of the specified colour and
---   offset. color is optional and defaults to opaque black. offset_x and
---   offset_y are optional and default to 1. If the field is omitted entirely,
---   no shadow is drawn. Alternately ttf_shadow can be set to true to draw a
---   shadow with default parameters, or false to disable any shadow.
--- * `apply_ui_scale` (boolean) Whether to apply the UI scale factor to the font
---   size.
--- @param sprite_table (userdata) The sprite table of the font this font is replacing. Used for default colour and metrics.
--- @param font_options (table) A table with font options.
function Graphics:loadFont(sprite_table, font_options, y_sep, ttf_color, force_bitmap)

  -- afterLoad fix. Saves before 215 would double the y_sep argument, but did not have ttf_col
  if type(ttf_color) == "number" then
    ttf_color = nil
  end

  -- Afterload fix for saves before 232
  if font_options == nil or type(font_options) == "number" then
    local fo = {
      x_sep = font_options,
      y_sep = y_sep,
      ttf_color = ttf_color,
      force_bitmap = force_bitmap
    }
    font_options = fo
  end

  -- Use a bitmap font if forced, or the language uses bitmap, or the
  -- sprite_table has no M in it, indicating it's probably a symbol file.
  local use_bitmap_font = font_options.force_bitmap or
      self:_isLanguageSupportedByTHAssets() or not sprite_table:isVisible(46)
  local font
  if use_bitmap_font then
    font = TH.bitmap_font()
    font:setSeparation(font_options.x_sep or 0, font_options.y_sep or 0)
    font:setSheet(sprite_table, self.th_charset)
    if font_options.apply_ui_scale then
      font:setScaleFactor(self:getUIScale())
    end
  else
    font = self:_loadTrueTypeFont("unicode", sprite_table, font_options)
  end
  -- A change of language or scale might cause the font to change,
  -- so wrap it in a proxy object which allows the actual object to
  -- be changed easily.
  font = setmetatable({ _proxy = font }, font_proxy_mt)
  self.load_info[font] = { self.loadFont, self, sprite_table, font_options }
  return font
end

function Graphics:arabicNumerals()
  local strings = self.app.strings
  local language = self.app.config.language
  local arabic_numerals = strings:isArabicNumerals(language)
  return arabic_numerals
end

function Graphics:drawNumbersFromUnicode()
  return self.language_font and not self:arabicNumerals()
end

function Graphics:loadAnimations(dir, prefix)
  if self.cache.anims[prefix] then
    return self.cache.anims[prefix]
  end

  --- Load a custom animation file (if it can be found)
  --- @param path (string) Path to the file.
  local function loadCustomAnims(path)
    local file, err = io.open(path, "rb")
    if not file then
      return nil, err
    end
    local data = file:read("*a")
    file:close()
    return data
  end

  local sheet = self:loadSpriteTable(dir, prefix .. "Spr-0")
  local anims = TH.anims()
  anims:setSheet(sheet)
  if not anims:load(
  self.app:readDataFile(dir, prefix .. "Start-1.ani"),
  self.app:readDataFile(dir, prefix .. "Fra-1.ani"),
  self.app:readDataFile(dir, prefix .. "List-1.ani"),
  self.app:readDataFile(dir, prefix .. "Ele-1.ani"))
  then
    error("Cannot load original animations " .. prefix)
  end

  if self.custom_graphics_folder and self.custom_graphics.file_mapping then
    for _, fname in pairs(self.custom_graphics.file_mapping) do
      anims:setCanvas(self.target)
      local data, err = loadCustomAnims(self.custom_graphics_folder .. fname)
      if not data then
        print("Error when loading custom animations:\n" .. err)
      elseif not anims:loadCustom(data) then
        print("Warning: custom animations loading failed")
      end
    end
  end

  self.cache.anims[prefix] = anims
  self.load_info[anims] = {self.loadAnimations, self, dir, prefix}
  return anims
end

--- Build a copy of the main palette with green hues rotated to blue.
--- @return (string) # The shifted palette
function Graphics:_makeBluePaletteForFloatingBanknote()
  -- Only entries where green clearly leads the other channels are touched, so
  -- anything else - greys and the black background of the art in particular -
  -- is left exactly as it was. A plain "green is not less than red and blue"
  -- test would sweep up every neutral grey in the palette as well.
  --
  -- How far green has to lead the other channels, in six-bit units, before an
  -- entry counts as green rather than as a neutral.
  local green_lead = 4
  local data = self.app:readDataFile("Data", "MPalette.dat")
  if #data ~= 256 * 3 then
    error("Unexpected MPalette.dat length: " .. #data)
  end
  local shifted = {}
  for i = 0, 255 do
    local o = i * 3 + 1
    local r, g, b = data:byte(o, o + 2)
    if g >= r + green_lead and g >= b + green_lead then
      -- Carries the green channel's brightness onto blue, with enough red and
      -- green to keep the hue reading as blue rather than pure primary.
      shifted[#shifted + 1] = string.char(
        math.min(63, math.floor(g * 0.35)),
        math.min(63, math.floor(g * 0.55)),
        g)
    else
      shifted[#shifted + 1] = string.char(r, g, b)
    end
  end
  local palette = TH.palette(table.concat(shifted), false)
  -- MPalette.dat is loaded with a transparent 255th entry, so match that.
  palette:setEntry(255, 0xFF, 0x00, 0xFF)
  self.load_info[palette] = {self._makeBluePaletteForFloatingBanknote, self}
  return palette
end

--- The sprite sheet for floating banknote above a patient.
---
--- Payments made through an insurance company are drawn in blue so that
--- a player can tell at a glance that the money will not be directly
--- credited to the balance. Original banknote art; only its palette differs.
--- @param insurance (boolean) Whether the payment went through insurance
--- @return (string) # The sprite sheet to draw the amount with
function Graphics:getFloatingBanknoteSpriteTable(insurance)
  if not insurance or not self.app.config.enable_insurance_blue_banknote then
    return self:loadSpriteTable("Data", "Money01V")
  end
  local palette = self.cache.money_insurance_palette
  if not palette then
    palette = self:_makeBluePaletteForFloatingBanknote()
    self.cache.money_insurance_palette = palette
  end
  return self:loadSpriteTable("Data", "Money01V", nil, palette)
end

--- Load a sprite table, optionally with a palette of its own.
--- @param dir (string) The directory of the sheet relative to the HOSPITAL directory
--- @param name (string) The name of the sheet file
--- @param complex (boolean) Whether the sheet needs the complex loading path
--- @param palette (THPalette?) Palette to draw the sheet with, or nil for the default
--- @return (string) # The loaded sprite sheet
function Graphics:loadSpriteTable(dir, name, complex, palette)
  -- A sheet with a custom palette is a distinct sheet from the same-named sheet
  -- drawn with the default one, so the cache is keyed by palette as well as by
  -- name. Without that, asking for the same art in two colours would hand back
  -- whichever was loaded first and silently ignore the second palette.
  local cache_key = sprite_table_cache_key(name, palette)
  local cached = self.cache.tabled[cache_key]
  if cached then
    return cached
  end

  local function sheet_reloader(sheet)
    sheet:setPalette(palette or self.cache.palette["MPalette.dat"])
    local data_tab, data_dat
    data_tab = self.app:readDataFile(dir, name .. ".tab")
    data_dat = self.app:readDataFile(dir, name .. ".dat")
    if not sheet:load(data_tab, data_dat, complex, self.target) then
      error("Cannot load sprite sheet " .. dir .. ":" .. name)
    end
  end
  local sheet = TH.sheet()
  self.reload_functions[sheet] = sheet_reloader
  sheet_reloader(sheet)

  if name ~= "SPointer" then
    self.cache.tabled[cache_key] = sheet
  end
  self.load_info[sheet] = {self.loadSpriteTable, self, dir, name, complex, palette}
  return sheet
end

function Graphics:updateTarget(target)
  self.target = target
  pause_gc_and_use_weak_keys(function(g)
    for _, res_set in ipairs({"reload_functions", "reload_functions_last"}) do
      for resource, reloader in pairs(g[res_set]) do
        reloader(resource)
      end
    end
  end, self)
end

--- Utility class for setting animation markers and querying animation length.
class "AnimationManager"

---@class AnimationManager
---@operator call: AnimationManager
local AnimationManager = _G["AnimationManager"] ---@type AnimationManager

function AnimationManager:AnimationManager(anims)
  self.anim_length_cache = {}
  self.anims = anims
end

--- For overriding animations which have builtin repeats or excess frames
function AnimationManager:setAnimLength(anim, length)
  self.anim_length_cache[anim] = length
end

function AnimationManager:getAnimLength(anim)
  if not self.anim_length_cache[anim] then
    local length = 0
    local seen = {}
    local frame = self.anims:getFirstFrame(anim)
    while not seen[frame] do
      seen[frame] = true
      length = length + 1
      frame = self.anims:getNextFrame(frame)
    end
    self.anim_length_cache[anim] = length
  end
  return self.anim_length_cache[anim]
end

--[[ A marker position can be used to indicate the position of en entity in the
  frame of an animation relative to the position of drawing the animation.

  The marker position is used to display a humanoid in the circular area of its
  window. It is also used to position mood icons or smoke of a machine above
  the entity.

  There are two marker positions associated with each frame of an animation.
  The primary marker is reserved for patients and machines. The secondary
  marker is used for staff and other officials such as VIPs and inspectors.

  Markers are set as part of the animation definitions of entities with code like

  -- Sets the primary markers of all frames of an animation:
  local anim_mgr = TheApp.animation_manager
  anim_mgr:setPatientMarker(...)

  -- Sets the secondary markers of all frames of an animation:
  local anim_mgr = TheApp.animation_manager
  anim_mgr:setStaffMarker(...)

  Markers can be set using a variety of different arguments:
  * set{Patient/Staff}Marker(anim_number, position)
  * set{Patient/Staff}Marker(anim_number, {position1, position2, ..., positionN})
  * set{Patient/Staff}Marker(anim_number, start_position, end_position)
  * set{Patient/Staff}Marker(anim_number, keyframe_1, keyframe_1_position, keyframe_2, ...)

  The 'position' should be a table; An {x, y} pair for a tile position or
  {x, y, "px"} for a pixel position. In both cases the position should be the
  humanoid centre at floor level, with the centre of the (0, 0) tile being the
  origin in both cases.

  The first variant of set{Patient,Staff}Marker sets the same marker for each frame.
  The second variant of has a unique position for each frame. 'nil' can be used to
  repeat the previous position.
  The third variant does linear interpolation of the two positions between the first
  frame and the last frame.
  The fourth variant does linear interpolation between keyframes, and then the final
  position for frames after the last keyframe. The keyframe arguments should be
  0-based integers, as in the animation viewer.

  To set the markers for multiple animations at once, the anim_number argument
  can be a table, in which case the marker is set for all values in the table.
  Alternatively, the values function (defined in utility.lua) can be used in
  conjection with a for loop to set markers for multiple things.

  The AnimView program can be used to easily obtain position information in frames.
--]]

--- Define the centre of a patient at floor level in an animation.
function AnimationManager:setPatientMarker(anim, ...)
  self:_unfoldAnims(anim, "setFramePrimaryMarker", ...)
end

--- Define the centre of a staff member at floor level in an animation.
function AnimationManager:setStaffMarker(anim, ...)
  self:_unfoldAnims(anim, "setFrameSecondaryMarker", ...)
end

--- Convert a humanoid position to a pixel offset.
---
--- The position is either a tile position of the form `{x, y}` with floating
--- point numbers, or a pixel position of the form `{x, y, "px"}` with integer
--- numbers. In both cases, the origin is at the center of tile `(0, 0)`, at floor level.
--- @param pos ({x: number, y: number} | {x: integer, y: integer, px: integer}) Humanoid center position to convert.
--- @return integer # The computed `x` offset wrt to the origin in pixels.
--- @return integer # The computed `y` offset wrt to the origin in pixels.
local function positionToXy(pos)
  if pos[3] == "px" then
    return pos[1], pos[2]
  else
    local x, y = Map:WorldToScreen(pos[1] + 1, pos[2] + 1)
    return math.floor(x), math.floor(y)
  end
end

--- Unfold tables containing animation numbers.
function AnimationManager:_unfoldAnims(anim, fn, ...)
  if not anim then return end

  if type(anim) == "table" then
    for _, val in pairs(anim) do
      self:_unfoldAnims(val, fn, ...)
    end
  else
    self:setMarkerRaw(anim, fn, ...)
  end
end

function AnimationManager:setMarkerRaw(anim, fn, arg1, arg2, ...)
  local anim_length = self:getAnimLength(anim)
  local frame = self.anims:getFirstFrame(anim)

  --- Set marker position for frame
  --- param x1y1 (boolean) Use values given by `x1` and `y1` only if true, otherwise use linear interpolation between `x1/y1` and `x2/y2`.
  --- @param x1 (integer) Tile or pixel position.
  --- @param y1 (integer) Tile of pixels position.
  --- @param x2 (integer?) Optional pixel postion.
  --- @param y2 (integer?) Optional pixel postion.
  --- @param n (number) Fraction between start and end frame of linear interpolation
  local function setMarkerFramePosition(x1y1, x1, y1, x2, y2, n)
    assert(type(x1) == "number" and type(y1) == "number",
        "Anim " .. anim .. ", frame " .. frame .. " has missing marker position")
    local pos_x = x1y1 and x1 or math.floor((x2 - x1) * n + x1)
    local pos_y = x1y1 and y1 or math.floor((y2 - y1) * n + y1)
    self.anims[fn](self.anims, frame, pos_x, pos_y)
  end

  local tp_arg1 = type(arg1)
  if tp_arg1 == "table" then
    if arg2 then
      -- Linear-interpolation positions
      local x1, y1 = positionToXy(arg1)
      local x2, y2 = positionToXy(arg2)
      for i = 0, anim_length - 1 do
        local n = i / (anim_length - 1)
        setMarkerFramePosition(false, x1, y1, x2, y2, n)
        frame = self.anims:getNextFrame(frame)
      end
    elseif type(arg1[1]) == "table" then
      -- A position for each frame.
      local x, y
      for rel_frame = 1, anim_length do
        if arg1[rel_frame] then
          x, y = positionToXy(arg1[rel_frame])
        end
        setMarkerFramePosition(true, x, y)
        frame = self.anims:getNextFrame(frame)
      end
    else
      -- Static position
      local x, y = positionToXy(arg1)
      for _ = 1, anim_length do
        setMarkerFramePosition(true, x, y)
        frame = self.anims:getNextFrame(frame)
      end
    end
  elseif tp_arg1 == "number" then
    -- Keyframe positions, using liner-interpolation
    local f1, x1, y1 = 0, 0, 0
    local args
    if arg1 == 0 then
      x1, y1 = positionToXy(arg2)
      args = {...}
    else
      args = {arg1, arg2, ...}
    end
    local f2, x2, y2
    local args_i = 1
    for f = 0, anim_length - 1 do
      if f2 and f == f2 then
        f1, x1, y1 = f2, x2, y2
        f2, x2, y2 = nil, nil, nil
      end
      if not f2 then
        f2 = args[args_i]
        if f2 then
          x2, y2 = positionToXy(args[args_i + 1])
          args_i = args_i + 2
        end
      end
      if f2 then
        local n = (f - f1) / (f2 - f1)
        setMarkerFramePosition(false, x1, y1, x2, y2, n)
      else
        setMarkerFramePosition(true, x1, y1)
      end
      frame = self.anims:getNextFrame(frame)
    end
  else
    error("Invalid arguments to setMarker", 2)
  end
end

--- Kept for load compatibility
function Graphics:loadPalette(_, name)
  -- Was named PREF01V.PAL in ui.lua until version 240
  if name == "PREF01V.PAL" then
    name = "Pref01V.pal"
  end
  return self:getPalette(name)
end

function Graphics:getUIScale()
  if self.actual_ui_scale ~= nil then
    return self.actual_ui_scale
  end
  local scr_w, scr_h = self.target:getRenderSize()
  local max_scale = math.floor(math.min(scr_w / App.MIN_WINDOW_WIDTH, scr_h / App.MIN_WINDOW_HEIGHT));
  local cs = TheApp.config.ui_scale * self.display_scale
  if cs == 0 or cs > max_scale then
    self.actual_ui_scale = max_scale
  else
    self.actual_ui_scale = cs
  end
  return self.actual_ui_scale
end

function Graphics:getWindowDisplayScale()
  return self.display_scale
end

return Graphics
