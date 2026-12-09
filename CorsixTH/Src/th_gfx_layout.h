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

#ifndef CORSIX_TH_TH_GFX_LAYOUT_H_
#define CORSIX_TH_TH_GFX_LAYOUT_H_

#include <cstddef>
#include <cstdint>
#include <utility>
#include <vector>

class freetype_font;

//! A shaped run of glyphs sharing one font, script and bidi embedding level.
/*!
    Glyphs are in visual order as produced by HarfBuzz. Positions and
    advances are integer pixels, relative to the origin of the run.
*/
class layout_glyph_run {
 public:
  //! Horizontal offset of the run origin within its line, in pixels.
  int x_offset;

  //! Glyph indices, to be rasterized by the font.
  std::vector<uint32_t> glyph_ids;

  //! Per-glyph pen offsets (x, y), in pixels, relative to the run origin.
  std::vector<std::pair<int, int>> glyph_positions;

  //! Sum of the glyph advances, in pixels.
  int total_advance;
};

//! A single broken line of text, consisting of glyph runs in visual order.
class layout_line {
 public:
  //! Total width of the line, in pixels.
  int get_width() const;

  //! Number of glyph runs in the line.
  size_t count_runs() const;

  //! Get a run of the line, in visual (left-to-right) order.
  const layout_glyph_run& get_run(size_t iIndex) const;

  //! Whether the line is a blank row produced by a paragraph break.
  bool is_blank() const;

  //! Glyph runs of the line, in visual (left-to-right) order.
  std::vector<layout_glyph_run> runs;
};

//! Break and shape a UTF-8 message into lines.
/*!
    The message is normalized before wrapping (paragraph breaks, i.e.
    "//" or "\n\n" along with adjacent whitespace, collapse into a single
    '\n'; a single '\n' becomes a space), then shaped with HarfBuzz and
    broken into lines no wider than iMaxWidth. With ICU (WITH_ICU_LAYOUTER),
    lines break at ICU line break opportunities, restricted to dictionary
    word boundaries for Chinese/Japanese when the ICU data ships the
    dictionary. Without ICU, lines break after whitespace runs only, and
    text without any fitting whitespace is cut at a whole character.
    Each '\n' paragraph break yields a blank line after the lines of its
    paragraph.

    @param oFont The font to shape with. Its language (if set) is applied
        to the HarfBuzz buffers, selecting locl glyph variants.
    @param sMessage A UTF-8 encoded string containing a single line of text
        (i.e. paragraph breaks have already been reduced to single '\n').
    @param iMessageLength The length, in bytes, of the string at sMessage.
    @param iMaxWidth The maximum width, in pixels, that a line may occupy.
    @return The lines of the message, in order.
*/
std::vector<layout_line> layout_text(const freetype_font& oFont,
                                     const char* sMessage,
                                     size_t iMessageLength, int iMaxWidth);

#endif  // CORSIX_TH_TH_GFX_LAYOUT_H_
