/*
Copyright (C) 2021 Luis "driverpt" Duarte and Robert "flackr" Flack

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
#ifndef CORSIX_TH_TH_GFX_COMMON_H_
#define CORSIX_TH_TH_GFX_COMMON_H_

#include "config.h"

// This header is meant to be shared with GFX and GFX_SDL

//! Animation Effect for drawing a sprite with a special effect applied.
enum class animation_effect {
  //! No special effect
  none,
  //! Serious Radiation effect
  glowing,
  //! Jellyitis animation effect
  jelly,
};

/*! How an animation is visually highlighted, for example while a tool points at
    it.

  This is deliberately separate from animation_effect. That is a single value
  applied only to patient sprites, and its modes are mutually exclusive by
  construction, so a highlight could neither reach a bench or a room blueprint
  nor sit alongside jellyitis or radiation. A highlight is applied to whatever
  sprite is being drawn and leaves the disease effects alone.
 */
enum class highlight_mode {
  //! Not highlighted.
  none,
  /*! Steps down through both alpha transparencies: fully drawn, then 75%, then
      50%. Never fully invisible. Three states per cycle, so it reads as a fade
      rather than a blink. */
  fade,
};

/*! How long one full highlight cycle lasts, in milliseconds.

  A preference rather than a measurement: the clip attached to the issue shows
  no blink to compare against, and the original timing has never been measured
  precisely. This is the one number most likely to want adjusting. */
constexpr uint64_t highlight_cycle_ms = 300;

//! How many distinct visual states one cycle steps through.
constexpr size_t highlight_level_count = 3;

#endif
