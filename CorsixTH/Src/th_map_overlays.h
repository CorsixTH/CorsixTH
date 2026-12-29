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

#ifndef CORSIX_TH_TH_MAP_OVERLAYS_H_
#define CORSIX_TH_TH_MAP_OVERLAYS_H_

#include <cstddef>
#include <string>
#include <string_view>

#include "vec2.h"

class font;
class level_map;
class render_target;
class sprite_sheet;

class map_overlay {
 public:
  virtual ~map_overlay() = default;

  virtual void draw_cell(render_target* pCanvas, vec2<float> canvas_pos,
                         const level_map* pMap, vec2<int> node) = 0;
};

class map_overlay_pair : public map_overlay {
 public:
  void draw_cell(render_target* pCanvas, vec2<float> canvas_pos,
                 const level_map* pMap, vec2<int> node) override;

 private:
  map_overlay *first{nullptr}, *second{nullptr};
};

class map_typical_overlay : public map_overlay {
 protected:
  void draw_text(render_target* pCanvas, vec2<float> pos, std::string_view str);

  sprite_sheet* sprites{nullptr};
  ::font* font{nullptr};
};

class map_text_overlay : public map_typical_overlay {
 public:
  void draw_cell(render_target* pCanvas, vec2<float> canvas_pos,
                 const level_map* pMap, vec2<int> node) override;

  void set_background_sprite(size_t iSprite);
  virtual const std::string get_text(const level_map* pMap, vec2<int> node) = 0;

 private:
  size_t background_sprite{};
};

class map_positions_overlay final : public map_text_overlay {
 public:
  const std::string get_text(const level_map* pMap, vec2<int> node) override;
};

class map_flags_overlay final : public map_typical_overlay {
 public:
  void draw_cell(render_target* pCanvas, vec2<float> canvas_pos,
                 const level_map* pMap, vec2<int> node) override;
};

class map_parcels_overlay final : public map_typical_overlay {
 public:
  void draw_cell(render_target* pCanvas, vec2<float> canvas_pos,
                 const level_map* pMap, vec2<int> node) override;
};

#endif
