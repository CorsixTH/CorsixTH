/*
Copyright (c) 2010 Peter "Corsix" Cawley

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
SOFTWARE.
*/

#include "config.h"

#ifdef WITH_TRACY
#include <tracy/Tracy.hpp>
#endif

#include <cstring>
#include <list>
#include <map>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "lua.hpp"
#include "th_gfx.h"
#include "th_lua.h"
#include "th_lua_internal.h"
#include "th_map.h"
#include "th_pathfind.h"

class lua_persist_reader;
class lua_persist_writer;
class render_target;
class sprite_sheet;

namespace {

constexpr int player_max = 4;

int l_map_new(lua_State* L) {
  luaT_stdnew<level_map>(L, luaT_environindex, true);
  return 1;
}

int l_map_set_sheet(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  sprite_sheet* pSheet = luaT_testuserdata<sprite_sheet>(L, 2);
  lua_settop(L, 2);

  pMap->set_block_sheet(pSheet);
  luaT_setenvfield(L, 1, "sprites");
  return 1;
}

int l_map_persist(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  luaT_rotate(L, 1, -1);
  pMap->persist((lua_persist_writer*)lua_touserdata(L, 1));
  return 0;
}

int l_map_depersist(lua_State* L) {
  ZoneScoped;

  void* map_ud = luaT_testuserdata<level_map>(L);
  lua_settop(L, 2);
  lua_insert(L, 1);
  lua_persist_reader* pReader = (lua_persist_reader*)lua_touserdata(L, 1);

  level_map* map = new (map_ud) level_map();
  map->depersist(pReader);
  luaT_getenvfield(L, 2, "sprites");
  map->set_block_sheet((sprite_sheet*)lua_touserdata(L, -1));
  lua_pop(L, 1);
  return 0;
}

void l_map_load_obj_cb(void* pL, vec2<int> pos, object_type eTHOB,
                       uint8_t iFlags) {
  lua_State* L = static_cast<lua_State*>(pL);
  lua_createtable(L, 4, 0);

  lua_pushinteger(L, 1 + (lua_Integer)pos.x);
  lua_rawseti(L, -2, 1);
  lua_pushinteger(L, 1 + (lua_Integer)pos.y);
  lua_rawseti(L, -2, 2);
  lua_pushinteger(L, (lua_Integer)eTHOB);
  lua_rawseti(L, -2, 3);
  lua_pushinteger(L, (lua_Integer)iFlags);
  lua_rawseti(L, -2, 4);

  lua_rawseti(L, 3, static_cast<int>(lua_objlen(L, 3)) + 1);
}

int l_map_load(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  size_t iDataLen;
  const uint8_t* pData = luaT_checkfile(L, 2, &iDataLen);
  lua_settop(L, 2);
  lua_newtable(L);
  if (pMap->load_from_th_file(pData, iDataLen, l_map_load_obj_cb, (void*)L)) {
    lua_pushboolean(L, 1);
  } else {
    lua_pushboolean(L, 0);
  }
  lua_insert(L, -2);
  return 2;
}

int l_map_loadblank(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  if (pMap->load_blank()) {
    lua_pushboolean(L, 1);
  } else {
    lua_pushboolean(L, 0);
  }
  lua_newtable(L);
  return 2;
}

int l_map_save(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  std::string filename(luaL_checkstring(L, 2));
  pMap->save(filename);
  return 0;
}

animation* l_map_updateblueprint_getnextanim(lua_State* L, int& iIndex) {
  animation* pAnim;
  lua_rawgeti(L, 11, iIndex);
  const int animation_upvalue = luaT_upvalueindex(2);
  if (lua_type(L, -1) == LUA_TNIL) {
    lua_pop(L, 1);
    pAnim = luaT_new<animation>(L);
    lua_pushvalue(L, animation_upvalue);
    lua_setmetatable(L, -2);
    lua_createtable(L, 0, 2);
    lua_pushvalue(L, 1);
    lua_setfield(L, -2, "map");
    lua_pushvalue(L, 12);
    lua_setfield(L, -2, "animator");
    lua_setfenv(L, -2);

    // Blueprint wall animations are created directly, so add them to the weak
    // animation lookup used by level_map::persist(); otherwise they save as nil
    // and disappear after reload.
    int anim_index = lua_gettop(L);
    lua_rawgeti(L, animation_upvalue, 2);
    lua_pushlightuserdata(L, pAnim);
    lua_pushvalue(L, anim_index);
    lua_rawset(L, -3);
    lua_pop(L, 1);

    lua_rawseti(L, 11, iIndex);
  } else {
    pAnim = luaT_testuserdata<animation>(L, -1, luaT_upvalueindex(2));
    lua_pop(L, 1);
  }
  ++iIndex;
  return pAnim;
}

uint16_t l_check_temp(lua_State* L, int iArg) {
  lua_Number n = luaL_checknumber(L, iArg);
  if (n < static_cast<lua_Number>(0) || static_cast<lua_Number>(1) < n) {
    luaL_argerror(L, iArg, "temperature (number in [0,1])");
  }
  return static_cast<uint16_t>(n * static_cast<lua_Number>(65535));
}

int l_map_settemperaturedisplay(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  lua_Integer iTD = luaL_checkinteger(L, 2);

  temperature_theme temperatureDisplay;
  switch (iTD) {
    case 1:
      temperatureDisplay = temperature_theme::red;
      break;
    case 2:
      temperatureDisplay = temperature_theme::multi_colour;
      break;
    case 3:
      temperatureDisplay = temperature_theme::yellow_red;
      break;
    default:
      return luaL_argerror(L, 2, "TemperatureDisplay index out of bounds");
  }

  pMap->set_temperature_display(temperatureDisplay);

  return 1;
}

int l_map_updatetemperature(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  uint16_t iAir = l_check_temp(L, 2);
  uint16_t iRadiator = l_check_temp(L, 3);
  pMap->update_temperatures(iAir, iRadiator);
  lua_settop(L, 1);
  return 1;
}

int l_map_gettemperature(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2)) - 1;
  int iY = static_cast<int>(luaL_checkinteger(L, 3)) - 1;
  const map_tile* pNode = pMap->get_tile({iX, iY});
  uint16_t iTemp = pMap->get_tile_temperature(pNode);
  lua_pushnumber(
      L, static_cast<lua_Number>(iTemp) / static_cast<lua_Number>(65535));
  return 1;
}

/**
 * Is the tile position valid for a new room?
 * @param entire_invalid Entire blueprint is invalid (eg wrong position or too
 * small).
 * @param pNode Tile to examine.
 * @param pMap The world map.
 * @param player_id The player to check for.
 * @return Whether the tile position is valid for a new room.
 */
inline bool is_valid(bool entire_invalid, const map_tile* pNode,
                     const level_map* pMap, int player_id) {
  return !entire_invalid && !pNode->flags.room && pNode->flags.buildable &&
         (player_id == 0 || pMap->get_tile_owner(pNode) == player_id);
}

int l_map_updateblueprint(lua_State* L) {
  ZoneScoped;

  // NB: This function can be implemented in Lua, but is implemented in C for
  // efficiency.
  const unsigned short iFloorTileGood = 24 + (thdf_alpha_50 << 8);
  const unsigned short iFloorTileGoodCenter = 37 + (thdf_alpha_50 << 8);
  const unsigned short iFloorTileBad = 67 + (thdf_alpha_50 << 8);
  const unsigned int iWallAnimTopCorner = 124;
  const unsigned int iWallAnim = 120;
  // The palette an invalid blueprint is drawn in. A valid one uses the default.
  const uint16_t iWallInvalidFlags = thdf_alt_palette;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iOldX = static_cast<int>(luaL_checkinteger(L, 2)) - 1;
  int iOldY = static_cast<int>(luaL_checkinteger(L, 3)) - 1;
  int iOldW = static_cast<int>(luaL_checkinteger(L, 4));
  int iOldH = static_cast<int>(luaL_checkinteger(L, 5));
  int iNewX = static_cast<int>(luaL_checkinteger(L, 6)) - 1;
  int iNewY = static_cast<int>(luaL_checkinteger(L, 7)) - 1;
  int iNewW = static_cast<int>(luaL_checkinteger(L, 8));
  int iNewH = static_cast<int>(luaL_checkinteger(L, 9));
  int player_id = static_cast<int>(luaL_checkinteger(L, 10));

  luaL_checktype(L, 11, LUA_TTABLE);  // Animation list
  animation_manager* pAnims =
      luaT_testuserdata<animation_manager>(L, 12, luaT_upvalueindex(1));
  bool entire_invalid = lua_toboolean(L, 13) != 0;
  bool valid = !entire_invalid;
  // Walls only: draw the wall animations of a room that already exists and
  // touch nothing else. Used to preview a room under the edit-mode cursor,
  // where the floor must keep its own appearance.
  // Called from Lua with walls_only=true to outline an existing room without
  // affecting its floor tiles.
  bool walls_only = lua_toboolean(L, 14) != 0;

  vec2<int> map_size = pMap->get_size();
  if (iOldX < 0 || iOldY < 0 || (iOldX + iOldW) > map_size.x ||
      (iOldY + iOldH) > map_size.y)
    luaL_argerror(L, 2, "Old rectangle is out of bounds");
  if (iNewX < 0 || iNewY < 0 || (iNewX + iNewW) >= map_size.x ||
      (iNewY + iNewH) >= map_size.y)
    luaL_argerror(L, 6, "New rectangle is out of bounds");

  // The floor is skipped entirely for a walls-only preview: clearing the
  // previous rectangle would erase whatever was on the floor of the room
  // previewed before this one.
  if (!walls_only) {
    // Clear blueprint flag from previous selected floor tiles (copying it to
    // the passable flag).
    for (int iY = iOldY; iY < iOldY + iOldH; ++iY) {
      for (int iX = iOldX; iX < iOldX + iOldW; ++iX) {
        map_tile* pNode = pMap->get_tile_unchecked({iX, iY});
        pNode->tile_layers[tile_layer::ui] = 0;
        pNode->flags.passable |= pNode->flags.passable_if_not_for_blueprint;
        pNode->flags.passable_if_not_for_blueprint = false;
      }
    }

    // Add blueprint flag to new floor tiles.
    for (int iY = iNewY; iY < iNewY + iNewH; ++iY) {
      for (int iX = iNewX; iX < iNewX + iNewW; ++iX) {
        map_tile* pNode = pMap->get_tile_unchecked({iX, iY});
        if (is_valid(entire_invalid, pNode, pMap, player_id)) {
          pNode->tile_layers[tile_layer::ui] = iFloorTileGood;
        } else {
          pNode->tile_layers[tile_layer::ui] = iFloorTileBad;
          valid = false;
        }
        pNode->flags.passable_if_not_for_blueprint = pNode->flags.passable;
      }
    }

    // Set center floor tiles
    if (iNewW >= 2 && iNewH >= 2) {
      int iCenterX = iNewX + (iNewW - 2) / 2;
      int iCenterY = iNewY + (iNewH - 2) / 2;

      map_tile* pNode = pMap->get_tile_unchecked({iCenterX, iCenterY});
      if (pNode->tile_layers[tile_layer::ui] == iFloorTileGood)
        pNode->tile_layers[tile_layer::ui] = iFloorTileGoodCenter + 2;

      pNode = pMap->get_tile_unchecked({iCenterX + 1, iCenterY});
      if (pNode->tile_layers[tile_layer::ui] == iFloorTileGood)
        pNode->tile_layers[tile_layer::ui] = iFloorTileGoodCenter + 1;

      pNode = pMap->get_tile_unchecked({iCenterX, iCenterY + 1});
      if (pNode->tile_layers[tile_layer::ui] == iFloorTileGood)
        pNode->tile_layers[tile_layer::ui] = iFloorTileGoodCenter + 0;

      pNode = pMap->get_tile_unchecked({iCenterX + 1, iCenterY + 1});
      if (pNode->tile_layers[tile_layer::ui] == iFloorTileGood)
        pNode->tile_layers[tile_layer::ui] = iFloorTileGoodCenter + 3;
    }
  }

  // Set wall animations. A walls-only preview draws the outline of a room that
  // already exists, so it must not be treated as obstructed: is_valid rejects
  // any tile with flags.room set, which every tile of an existing room has,
  // so without this the preview would use the invalid palette.
  auto wall_flags = [&](const map_tile* pNode) -> uint16_t {
    if (walls_only || is_valid(entire_invalid, pNode, pMap, player_id)) {
      return 0;
    }
    return iWallInvalidFlags;
  };

  int iNextAnim = 1;
  animation* pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
  map_tile* pNode = pMap->get_tile_unchecked({iNewX, iNewY});
  pAnim->set_animation(pAnims, iWallAnimTopCorner);
  pAnim->set_flags(wall_flags(pNode));
  pAnim->attach_to_tile({iNewX, iNewY}, pNode, 0);

  for (int iX = iNewX; iX < iNewX + iNewW; ++iX) {
    if (iX != iNewX) {
      pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
      pNode = pMap->get_tile_unchecked({iX, iNewY});
      pAnim->set_animation(pAnims, iWallAnim);
      pAnim->set_flags(wall_flags(pNode));
      pAnim->attach_to_tile({iX, iNewY}, pNode, 0);
      pAnim->set_pixel_offset({});
    }
    pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
    pNode = pMap->get_tile_unchecked({iX, iNewY + iNewH - 1});
    pAnim->set_animation(pAnims, iWallAnim);
    pAnim->set_flags(wall_flags(pNode));
    pNode = pMap->get_tile_unchecked({iX, iNewY + iNewH});
    pAnim->attach_to_tile({iX, iNewY + iNewH}, pNode, 0);
    pAnim->set_pixel_offset({0, -1});
  }
  for (int iY = iNewY; iY < iNewY + iNewH; ++iY) {
    if (iY != iNewY) {
      pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
      pNode = pMap->get_tile_unchecked({iNewX, iY});
      pAnim->set_animation(pAnims, iWallAnim);
      pAnim->set_flags(thdf_flip_horizontal | wall_flags(pNode));
      pAnim->attach_to_tile({iNewX, iY}, pNode, 0);
      pAnim->set_pixel_offset({2, 0});
    }
    pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
    pNode = pMap->get_tile_unchecked({iNewX + iNewW - 1, iY});
    pAnim->set_animation(pAnims, iWallAnim);
    pAnim->set_flags(thdf_flip_horizontal | wall_flags(pNode));
    pNode = pMap->get_tile_unchecked({iNewX + iNewW, iY});
    pAnim->attach_to_tile({iNewX + iNewW, iY}, pNode, 0);
    pAnim->set_pixel_offset({2, -1});
  }

  // Clear away extra animations
  int iAnimCount = (int)lua_objlen(L, 11);
  if (iAnimCount >= iNextAnim) {
    for (int i = iNextAnim; i <= iAnimCount; ++i) {
      pAnim = l_map_updateblueprint_getnextanim(L, iNextAnim);
      pAnim->remove_from_tile();
      lua_pushnil(L);
      lua_rawseti(L, 11, i);
    }
  }

  lua_pushboolean(L, valid ? 1 : 0);
  return 1;
}

int l_map_getsize(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  vec2<int> map_size = pMap->get_size();
  lua_pushinteger(L, map_size.x);
  lua_pushinteger(L, map_size.y);
  return 2;
}

int l_map_get_player_count(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  lua_pushinteger(L, pMap->get_player_count());
  return 1;
}

int l_map_set_player_count(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int count = static_cast<int>(luaL_checkinteger(L, 2));

  try {
    pMap->set_player_count(count);
  } catch (std::out_of_range&) {
    return luaL_error(L, "Player count out of range %d", count);
  }
  return 0;
}

int l_map_get_player_camera(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  vec2<int> pos{};
  int iPlayer = static_cast<int>(luaL_optinteger(L, 2, 1));
  bool bGood = pMap->get_player_camera_tile(iPlayer - 1, &pos);
  if (!bGood) {
    return luaL_error(L, "Player index out of range: %d", iPlayer);
  }
  lua_pushinteger(L, pos.x + 1);
  lua_pushinteger(L, pos.y + 1);
  return 2;
}

int l_map_set_player_camera(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int iPlayer = static_cast<int>(luaL_optinteger(L, 4, 1));

  if (iPlayer < 1 || iPlayer > player_max) {
    return luaL_error(L, "Player index out of range: %i", iPlayer);
  }

  pMap->set_player_camera_tile(iPlayer - 1, {iX, iY});
  return 0;
}

int l_map_get_player_heliport(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  vec2<int> pos{};
  int iPlayer = static_cast<int>(luaL_optinteger(L, 2, 1));
  bool bGood = pMap->get_player_heliport_tile(iPlayer - 1, &pos);
  if (!bGood) {
    return luaL_error(L, "Player index out of range: %d", iPlayer);
  }
  lua_pushinteger(L, pos.x + 1);
  lua_pushinteger(L, pos.y + 1);
  return 2;
}

int l_map_set_player_heliport(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int iPlayer = static_cast<int>(luaL_optinteger(L, 4, 1));

  if (iPlayer < 1 || iPlayer > player_max) {
    return luaL_error(L, "Player index out of range: %i", iPlayer);
  }

  pMap->set_player_heliport_tile(iPlayer - 1, {iX, iY});
  return 0;
}

int l_map_getcell(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2,
                         lua_pushfstring(L,
                                         "Map coordinates out "
                                         "of bounds (%d, %d)",
                                         iX + 1, iY + 1));
  }
  if (lua_isnoneornil(L, 4)) {
    lua_pushinteger(L, pNode->tile_layers[tile_layer::ground]);
    lua_pushinteger(L, pNode->tile_layers[tile_layer::north_wall]);
    lua_pushinteger(L, pNode->tile_layers[tile_layer::west_wall]);
    lua_pushinteger(L, pNode->tile_layers[tile_layer::ui]);
    return 4;
  } else {
    lua_Integer iLayer = luaL_checkinteger(L, 4) - 1;
    if (iLayer < tile_layer::ground || iLayer >= tile_layer::num_tile_layers)
      return luaL_argerror(L, 4, "Tile layer index is out of bounds (1-4)");
    lua_pushinteger(L, pNode->tile_layers[iLayer]);
    return 1;
  }
}

/** Recognized tile flags by Lua. */
const std::map<std::string, map_tile_flags::key> lua_tile_flag_map{
    {"passable", map_tile_flags::key::passable_mask},
    {"hospital", map_tile_flags::key::hospital_mask},
    {"buildable", map_tile_flags::key::buildable_mask},
    {"room", map_tile_flags::key::room_mask},
    {"doorWest", map_tile_flags::key::door_west_mask},
    {"doorNorth", map_tile_flags::key::door_north_mask},
    {"tallWest", map_tile_flags::key::tall_west_mask},
    {"tallNorth", map_tile_flags::key::tall_north_mask},
    {"travelNorth", map_tile_flags::key::can_travel_n_mask},
    {"travelEast", map_tile_flags::key::can_travel_e_mask},
    {"travelSouth", map_tile_flags::key::can_travel_s_mask},
    {"travelWest", map_tile_flags::key::can_travel_w_mask},
    {"doNotIdle", map_tile_flags::key::do_not_idle_mask},
    {"buildableNorth", map_tile_flags::key::buildable_n_mask},
    {"buildableEast", map_tile_flags::key::buildable_e_mask},
    {"buildableSouth", map_tile_flags::key::buildable_s_mask},
    {"buildableWest", map_tile_flags::key::buildable_w_mask},
    {"avoidTile", map_tile_flags::key::avoid_tile_mask},
};

/**
 * Add the current value of the \a flag in the \a tile to the output.
 * @param L Lua context.
 * @param tile Tile to inspect.
 * @param flag Flag of the tile to check (and report).
 * @param name Name of the flag in Lua code.
 */
void add_cellflag(lua_State* L, const map_tile* tile,
                  const map_tile_flags::key flag, const std::string_view name) {
  lua_pushlstring(L, name.data(), name.size());
  lua_pushboolean(L, tile->flags[flag] ? 1 : 0);
  lua_settable(L, 4);
}

/**
 * Add the current value of a tile field to the output.
 * @param L Lua context.
 * @param value Value of the tile field to add.
 * @param name Name of the field in Lua code.
 */
void add_cellint(lua_State* L, const int value, const std::string_view name) {
  lua_pushlstring(L, name.data(), name.size());
  lua_pushinteger(L, value);
  lua_settable(L, 4);
}

/**
 * Get the room id at the given position
 * @param L Lua context.
 *   [1] - The world map object
 *   [2] - The X coordinate
 *   [3] - The Y coordinate
 * @return Number of results of the call. The roomId is pushed onto L.
 */
int l_map_get_room_id(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.

  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }

  lua_pushinteger(L, pNode->iRoomId);
  return 1;
}

/**
 * Get the value of all cell flags at a position.
 * @param L Lua context.
 * @return Number of results of the call.
 */
int l_map_getcellflags(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }
  if (lua_type(L, 4) != LUA_TTABLE) {
    lua_settop(L, 3);
    lua_createtable(L, 0, 1);
  } else {
    lua_settop(L, 4);
  }

  // Fill Lua table with the flags and numbers of the tile.
  for (const auto& val : lua_tile_flag_map) {
    add_cellflag(L, pNode, val.second, val.first);
  }
  add_cellint(L, pNode->iRoomId, "roomId");
  add_cellint(L, pNode->iParcelId, "parcelId");
  add_cellint(L, pMap->get_tile_owner(pNode), "owner");
  add_cellint(L,
              static_cast<int>(pNode->objects.empty() ? object_type::no_object
                                                      : pNode->objects.front()),
              "thob");
  return 1;
}

int l_map_getcellraw(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }
  lua_pushlstring(L, reinterpret_cast<const char*>(pNode->raw),
                  map_tile::raw_length);
  return 1;
}

/* because all the thobs are not retrieved when the map is loaded in c
  lua objects use the afterLoad function to be registered after a load,
  if the object list would not be cleared it would result in duplication
  of thobs in the object list. */
int l_map_erase_thobs(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }
  pNode->objects.clear();
  return 1;
}

int l_map_remove_cell_thob(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }
  auto thob = static_cast<object_type>(luaL_checkinteger(L, 4));
  for (auto iter = pNode->objects.begin(); iter != pNode->objects.end();
       iter++) {
    if (*iter == thob) {
      pNode->objects.erase(iter);
      break;
    }
  }
  return 1;
}

int l_map_setcellflags(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX = static_cast<int>(luaL_checkinteger(L, 2) -
                            1);  // Lua arrays start at 1 - pretend
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);  // the map does too.
  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }
  luaL_checktype(L, 4, LUA_TTABLE);
  lua_settop(L, 4);

  lua_pushnil(L);

  while (lua_next(L, 4)) {
    if (lua_type(L, 5) == LUA_TSTRING) {
      const char* field = lua_tostring(L, 5);

      auto iter = lua_tile_flag_map.find(field);
      if (iter != lua_tile_flag_map.end()) {
        if (lua_toboolean(L, 6) == 0) {
          pNode->flags[(*iter).second] = false;
        } else {
          pNode->flags[(*iter).second] = true;
        }
      } else if (std::strcmp(field, "thob") == 0) {
        auto thob = static_cast<object_type>(lua_tointeger(L, 6));
        pNode->objects.push_back(thob);
      } else if (std::strcmp(field, "parcelId") == 0) {
        pNode->iParcelId = static_cast<uint16_t>(lua_tointeger(L, 6));
      } else if (std::strcmp(field, "roomId") == 0) {
        pNode->iRoomId = static_cast<uint16_t>(lua_tointeger(L, 6));
      } else {
        luaL_error(L, "Invalid flag \'%s\'", field);
      }
    }
    lua_settop(L, 5);
  }
  return 0;
}

int l_map_setwallflags(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  pMap->set_all_wall_draw_flags((uint8_t)luaL_checkinteger(L, 2));
  lua_settop(L, 1);
  return 1;
}

int l_map_setcell(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);

  // Extract the position. Subtract 1 to arrive at 0-based C++ indexing.
  int iX = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int iY = static_cast<int>(luaL_checkinteger(L, 3) - 1);

  map_tile* pNode = pMap->get_tile({iX, iY});
  if (pNode == nullptr) {
    return luaL_argerror(L, 2, "Map coordinates out of bounds");
  }

  if (lua_gettop(L) >= 7) {
    uint16_t value = static_cast<uint16_t>(luaL_checkinteger(L, 4));
    pNode->tile_layers[tile_layer::ground] = value;

    value = static_cast<uint16_t>(luaL_checkinteger(L, 5));
    pNode->tile_layers[tile_layer::north_wall] = value;

    value = static_cast<uint16_t>(luaL_checkinteger(L, 6));
    pNode->tile_layers[tile_layer::west_wall] = value;

    value = static_cast<uint16_t>(luaL_checkinteger(L, 7));
    pNode->tile_layers[tile_layer::ui] = value;
  } else {
    lua_Integer layer = luaL_checkinteger(L, 4) - 1;
    if (layer < tile_layer::ground || layer >= tile_layer::num_tile_layers)
      return luaL_argerror(L, 4, "Tile layer index is out of bounds (1-4)");
    uint16_t blk = static_cast<uint16_t>(luaL_checkinteger(L, 5));
    pNode->tile_layers[layer] = blk;
  }

  lua_settop(L, 1);
  return 1;
}

int l_map_updateshadows(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  pMap->update_shadows();
  lua_settop(L, 1);
  return 1;
}

int l_map_updatepathfinding(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  pMap->update_pathfinding();
  lua_settop(L, 1);
  return 1;
}

int l_map_mark_room(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX_ = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int iY_ = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int iW = static_cast<int>(luaL_checkinteger(L, 4));
  int iH = static_cast<int>(luaL_checkinteger(L, 5));
  uint16_t iTile = static_cast<uint16_t>(luaL_checkinteger(L, 6));
  uint16_t iRoomId = static_cast<uint16_t>(luaL_optinteger(L, 7, 0));

  vec2<int> map_size = pMap->get_size();
  if (iX_ < 0 || iY_ < 0 || (iX_ + iW) > map_size.x ||
      (iY_ + iH) > map_size.y) {
    luaL_argerror(L, 2, "Rectangle is out of bounds");
  }

  for (int iY = iY_; iY < iY_ + iH; ++iY) {
    for (int iX = iX_; iX < iX_ + iW; ++iX) {
      map_tile* pNode = pMap->get_tile_unchecked({iX, iY});
      pNode->tile_layers[tile_layer::ground] = iTile;
      pNode->tile_layers[tile_layer::ui] = 0;
      pNode->flags.room = true;
      pNode->flags.passable |= pNode->flags.passable_if_not_for_blueprint;
      pNode->flags.passable_if_not_for_blueprint = false;
      pNode->iRoomId = iRoomId;
    }
  }

  pMap->update_pathfinding();
  pMap->update_shadows();
  lua_settop(L, 1);
  return 1;
}

int l_map_unmark_room(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iX_ = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int iY_ = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int iW = static_cast<int>(luaL_checkinteger(L, 4));
  int iH = static_cast<int>(luaL_checkinteger(L, 5));

  vec2<int> map_size = pMap->get_size();
  if (iX_ < 0 || iY_ < 0 || (iX_ + iW) > map_size.x ||
      (iY_ + iH) > map_size.y) {
    luaL_argerror(L, 2, "Rectangle is out of bounds");
  }

  for (int iY = iY_; iY < iY_ + iH; ++iY) {
    for (int iX = iX_; iX < iX_ + iW; ++iX) {
      const map_tile* orig_tile = pMap->get_original_tile_unchecked({iX, iY});
      map_tile* pNode = pMap->get_tile_unchecked({iX, iY});

      pNode->tile_layers[tile_layer::ground] =
          orig_tile->tile_layers[tile_layer::ground];
      pNode->flags.room = false;
      pNode->iRoomId = 0;
    }
  }

  pMap->update_pathfinding();
  pMap->update_shadows();

  lua_settop(L, 1);
  return 1;
}

int l_map_draw(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  render_target* pCanvas = luaT_testuserdata<render_target>(L, 2);

  pMap->draw(pCanvas,
             {static_cast<int>(luaL_checkinteger(L, 3)),
              static_cast<int>(luaL_checkinteger(L, 4))},
             {static_cast<int>(luaL_checkinteger(L, 5)),
              static_cast<int>(luaL_checkinteger(L, 6))},
             {static_cast<int>(luaL_optinteger(L, 7, 0)),
              static_cast<int>(luaL_optinteger(L, 8, 0))});

  lua_settop(L, 1);
  return 1;
}

int l_map_hittest(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  drawable* pObject =
      pMap->hit_test({static_cast<int>(luaL_checkinteger(L, 2)),
                      static_cast<int>(luaL_checkinteger(L, 3))});
  if (pObject == nullptr) {
    return 0;
  }
  lua_rawgeti(L, luaT_upvalueindex(1), 1);
  lua_pushlightuserdata(L, pObject);
  lua_gettable(L, -2);
  return 1;
}

int l_map_get_parcel_tilecount(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int iParcel = static_cast<int>(luaL_checkinteger(L, 2));
  lua_Integer iCount = pMap->get_parcel_tile_count(iParcel);
  lua_pushinteger(L, iCount);
  return 1;
}

int l_map_get_parcel_count(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  lua_pushinteger(L, pMap->get_parcel_count());
  return 1;
}

int l_map_set_parcel_owner(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int parcelId = static_cast<int>(luaL_checkinteger(L, 2));
  int player = static_cast<int>(luaL_checkinteger(L, 3));
  if (lua_type(L, 4) != LUA_TTABLE) {
    lua_settop(L, 3);
    lua_newtable(L);
  } else {
    lua_settop(L, 4);
  }
  std::vector<vec2<int>> vSplitTiles = pMap->set_parcel_owner(parcelId, player);
  for (std::vector<vec2<int>>::size_type i = 0; i != vSplitTiles.size(); i++) {
    lua_pushinteger(L, i + 1);
    lua_createtable(L, 0, 2);
    lua_pushinteger(L, 1);
    lua_pushinteger(L, vSplitTiles[i].x + 1);
    lua_settable(L, 6);
    lua_pushinteger(L, 2);
    lua_pushinteger(L, vSplitTiles[i].y + 1);
    lua_settable(L, 6);
    lua_settable(L, 4);
  }
  return 1;
}

int l_map_get_parcel_owner(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  lua_pushinteger(
      L, pMap->get_parcel_owner(static_cast<int>(luaL_checkinteger(L, 2))));
  return 1;
}

int l_map_is_parcel_purchasable(lua_State* L) {
  level_map* pMap = luaT_testuserdata<level_map>(L);
  int parcel = static_cast<int>(luaL_checkinteger(L, 2));
  int player = static_cast<int>(luaL_checkinteger(L, 3));

  bool purchasable = pMap->is_parcel_purchasable(parcel, player);
  lua_pushboolean(L, purchasable ? 1 : 0);
  return 1;
}

/* Compute the fraction of corridor tiles with litter, of the parcels owned by
 * the given player. */
int l_map_get_litter_fraction(lua_State* L) {
  ZoneScoped;

  level_map* pMap = luaT_testuserdata<level_map>(L);
  int owner = static_cast<int>(luaL_checkinteger(L, 2));
  if (owner == 0) {
    lua_pushnumber(L, 0.0);  // Outside has no litter.
    return 1;
  }

  vec2<int> map_size = pMap->get_size();
  double tile_count = 0;
  double litter_count = 0;
  for (int x = 0; x < map_size.x; x++) {
    for (int y = 0; y < map_size.y; y++) {
      const map_tile* pNode = pMap->get_tile_unchecked({x, y});
      if (pNode->iParcelId == 0 ||
          owner != pMap->get_parcel_owner(pNode->iParcelId) ||
          pNode->iRoomId != 0) {
        continue;
      }

      tile_count++;
      for (auto iter = pNode->objects.begin(); iter != pNode->objects.end();
           iter++) {
        if (*iter == object_type::litter) {
          litter_count++;
          break;
        }
      }
    }
  }

  double fraction = (tile_count == 0) ? 0.0 : litter_count / tile_count;
  lua_pushnumber(L, fraction);
  return 1;
}

int l_path_new(lua_State* L) {
  luaT_stdnew<pathfinder>(L, luaT_environindex, true);
  return 1;
}

int l_path_set_map(lua_State* L) {
  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);
  level_map* pMap = luaT_testuserdata<level_map>(L, 2);
  lua_settop(L, 2);

  pPathfinder->set_default_map(pMap);
  luaT_setenvfield(L, 1, "map");
  return 1;
}

int l_path_persist(lua_State* L) {
  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);
  pPathfinder->persist((lua_persist_writer*)lua_touserdata(L, 2));
  return 0;
}

int l_path_depersist(lua_State* L) {
  void* pathfinder_ud = luaT_testuserdata<pathfinder>(L);
  lua_settop(L, 2);
  lua_insert(L, 1);
  lua_persist_reader* pReader = (lua_persist_reader*)lua_touserdata(L, 1);

  pathfinder* pf = new (pathfinder_ud) pathfinder();
  pf->depersist(pReader);
  luaT_getenvfield(L, 2, "map");
  pf->set_default_map(static_cast<level_map*>(lua_touserdata(L, -1)));
  return 0;
}

int l_path_is_reachable_from_hospital(lua_State* L) {
  ZoneScoped;

  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);

  int start_x = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int start_y = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  bool found = pPathfinder->find_path_to_hospital(nullptr, {start_x, start_y});

  if (found) {
    lua_pushboolean(L, 1);
    vec2<int> pos{};
    pPathfinder->get_path_end(&pos);
    lua_pushinteger(L, pos.x + 1);
    lua_pushinteger(L, pos.y + 1);
    return 3;
  } else {
    lua_pushboolean(L, 0);
    return 1;
  }
}

int l_path_distance(lua_State* L) {
  ZoneScoped;

  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);

  int start_x = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int start_y = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int end_x = static_cast<int>(luaL_checkinteger(L, 4) - 1);
  int end_y = static_cast<int>(luaL_checkinteger(L, 5) - 1);
  bool found =
      pPathfinder->find_path(nullptr, {start_x, start_y}, {end_x, end_y});

  if (found) {
    lua_pushinteger(L, pPathfinder->get_path_length());
  } else {
    lua_pushboolean(L, 0);
  }
  return 1;
}

int l_path_path(lua_State* L) {
  ZoneScoped;

  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);

  int start_x = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int start_y = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int end_x = static_cast<int>(luaL_checkinteger(L, 4) - 1);
  int end_y = static_cast<int>(luaL_checkinteger(L, 5) - 1);
  pPathfinder->find_path(nullptr, {start_x, start_y}, {end_x, end_y});
  pPathfinder->push_result(L);
  return 2;
}

// findIdleTile(path_finder, queue_x, queue_y, tile_number, opt_parcel)
// -> Either nothing is returned or the coordinates of the found tile.
//
// The tile_number should be a random number, to get the (random) Nth tile.
// That gives more variation in returned positions.
int l_path_idle(lua_State* L) {
  ZoneScoped;

  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);

  int queue_x = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int queue_y = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  int n = static_cast<int>(luaL_optinteger(L, 4, 0));
  int opt_parcel = static_cast<int>(luaL_optinteger(L, 5, 0));

  bool found =
      pPathfinder->find_idle_tile(nullptr, {queue_x, queue_y}, n, opt_parcel);
  if (!found) {
    return 0;
  }
  vec2<int> pos{};
  pPathfinder->get_path_end(&pos);
  lua_pushinteger(L, pos.x + 1);
  lua_pushinteger(L, pos.y + 1);
  return 2;
}

int l_path_visit(lua_State* L) {
  ZoneScoped;

  pathfinder* pPathfinder = luaT_testuserdata<pathfinder>(L);
  luaL_checktype(L, 6, LUA_TFUNCTION);

  int start_x = static_cast<int>(luaL_checkinteger(L, 2) - 1);
  int start_y = static_cast<int>(luaL_checkinteger(L, 3) - 1);
  lua_Integer obj_number = luaL_checkinteger(L, 4);
  object_type obj_type = static_cast<object_type>(obj_number);
  int max_distance = static_cast<int>(luaL_checkinteger(L, 5));
  bool found = pPathfinder->visit_objects(nullptr, {start_x, start_y}, obj_type,
                                          max_distance, L, 6,
                                          obj_number == 0 ? true : false);

  lua_pushboolean(L, found);
  return 1;
}

}  // namespace

void lua_register_map(const lua_register_state* pState) {
  // Map
  {
    lua_class_binding<level_map> lcb(pState, "map", l_map_new,
                                     lua_metatable::map);
    lcb.add_metamethod(l_map_persist, "persist", lua_metatable::anim);
    lcb.add_metamethod(l_map_depersist, "depersist", lua_metatable::anim);
    lcb.add_function(l_map_load, "load");
    lcb.add_function(l_map_loadblank, "loadBlank");
    lcb.add_function(l_map_save, "save");
    lcb.add_function(l_map_getsize, "size");
    lcb.add_function(l_map_get_player_count, "getPlayerCount");
    lcb.add_function(l_map_set_player_count, "setPlayerCount");
    lcb.add_function(l_map_get_player_camera, "getCameraTile");
    lcb.add_function(l_map_set_player_camera, "setCameraTile");
    lcb.add_function(l_map_get_player_heliport, "getHeliportTile");
    lcb.add_function(l_map_set_player_heliport, "setHeliportTile");
    lcb.add_function(l_map_getcell, "getCell");
    lcb.add_function(l_map_gettemperature, "getCellTemperature");
    lcb.add_function(l_map_get_room_id, "getRoomId");
    lcb.add_function(l_map_getcellflags, "getCellFlags");
    lcb.add_function(l_map_setcellflags, "setCellFlags");
    lcb.add_function(l_map_getcellraw, "getCellRaw");
    lcb.add_function(l_map_setcell, "setCell");
    lcb.add_function(l_map_setwallflags, "setWallDrawFlags");
    lcb.add_function(l_map_settemperaturedisplay, "setTemperatureDisplay");
    lcb.add_function(l_map_updatetemperature, "updateTemperatures");
    lcb.add_function(l_map_updateblueprint, "updateRoomBlueprint",
                     lua_metatable::anims, lua_metatable::anim);
    lcb.add_function(l_map_updateshadows, "updateShadows");
    lcb.add_function(l_map_updatepathfinding, "updatePathfinding");
    lcb.add_function(l_map_mark_room, "markRoom");
    lcb.add_function(l_map_unmark_room, "unmarkRoom");
    lcb.add_function(l_map_set_sheet, "setSheet", lua_metatable::sheet);
    lcb.add_function(l_map_draw, "draw", lua_metatable::surface);
    lcb.add_function(l_map_hittest, "hitTestObjects", lua_metatable::anim);
    lcb.add_function(l_map_get_parcel_tilecount, "getParcelTileCount");
    lcb.add_function(l_map_get_parcel_count, "getPlotCount");
    lcb.add_function(l_map_set_parcel_owner, "setPlotOwner");
    lcb.add_function(l_map_get_parcel_owner, "getPlotOwner");
    lcb.add_function(l_map_is_parcel_purchasable, "isParcelPurchasable");
    lcb.add_function(l_map_erase_thobs, "eraseObjectTypes");
    lcb.add_function(l_map_remove_cell_thob, "removeObjectType");
    lcb.add_function(l_map_get_litter_fraction, "getLitterFraction");
  }

  // Pathfinder
  {
    lua_class_binding<pathfinder> lcb(pState, "pathfinder", l_path_new,
                                      lua_metatable::pathfinder);
    lcb.add_metamethod(l_path_persist, "persist");
    lcb.add_metamethod(l_path_depersist, "depersist");
    lcb.add_function(l_path_distance, "findDistance");
    lcb.add_function(l_path_is_reachable_from_hospital,
                     "isReachableFromHospital");
    lcb.add_function(l_path_path, "findPath");
    lcb.add_function(l_path_idle, "findIdleTile");
    lcb.add_function(l_path_visit, "findObject");
    lcb.add_function(l_path_set_map, "setMap", lua_metatable::map);
  }
}
