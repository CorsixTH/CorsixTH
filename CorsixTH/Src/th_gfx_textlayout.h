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

#ifndef CORSIX_TH_TH_GFX_TEXTLAYOUT_H_
#define CORSIX_TH_TH_GFX_TEXTLAYOUT_H_

#include <climits>
#include <cstddef>
#include <cstdint>
#include <string_view>
#include <utility>
#include <vector>

class font;
class font_selector;

//! A positioned glyph.
/*!
    All metrics are in FreeType metrics (1 unit = 1/64 pixel).
*/
struct glyph_pos {
  //! The glyph's index
  uint32_t index;

  //! Horizontal pen position within its run
  int x;

  //! Vertical offset from the baseline
  int y;

  constexpr bool operator==(const glyph_pos& other) const {
    return index == other.index && x == other.x && y == other.y;
  }
};

//! A run of glyphs, sharing the same direction and font.
struct glyph_run {
  //! The glyphs, positioned relative to the run origin
  std::vector<glyph_pos> glyphs;

  //! The font which shaped this run.
  const font* ft;

  //! Horizontal advance of the run
  int x_advance;
};

using glyph_line = std::vector<glyph_run>;

using glyph_text = std::vector<glyph_line>;

//! Split the message into lines, and determine the position within the line
//! for each glyph.
/*!
    Paragraph breaks ("//" or "\n\n") split the message and yield a blank
    line; a single '\n' is treated as a space. Lines are broken when the
    next glyph does not fit into width, at the last break opportunity.
    Leading whitespace is skipped at the start of each line.

    @param selector The font selector to look up glyphs (and kerning) with.
    @param sv The message to lay out, encoded in UTF-8.
    @param width The maximum width of each line of text, in FreeType metrics
        (1/64 pixel).
    @return Lines of the message as positioned glyphs.
*/
glyph_text layout_text(const font_selector& selector, std::string_view sv,
                       int width = INT_MAX);

#endif  // CORSIX_TH_TH_GFX_TEXTLAYOUT_H_
