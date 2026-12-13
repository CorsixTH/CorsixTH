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

#include "th_gfx_textlayout.h"

#include <map>

#include "th_gfx_font.h"
#include "th_strings.h"

namespace {

enum class CJK_breakable { nonbreakable = 0, break_after, break_before };

// Determine if the character code is a suitable Chinese/Japanese/Korean
// character for a line break.
CJK_breakable is_cjk_break_character(unsigned int charcode) {
  if (charcode == ideographic_space_codepoint ||
      charcode == 0x3001 ||  // Ideographic comma
      charcode == 0x3002 ||  // Ideographic full stop
      charcode == 0x301e ||  // Double prime quotation mark
      charcode == 0xff09 ||  // Fullwidth right parenthesis
      charcode == 0xff0c ||  // Fullwidth comma
      charcode == 0xff0d ||  // Fullwidth hyphen-minus
      charcode == 0xff1a ||  // Fullwidth Colon
      charcode == 0xff1b ||  // Fullwidth semicolon
      charcode == 0xff1f)    // Fullwidth question mark
    return CJK_breakable::break_after;
  if (charcode == 0x301d ||  // Reversed double prime quotation mark
      charcode == 0xff08)    // Fullwidth left parenthesis
    return CJK_breakable::break_before;
  return CJK_breakable::nonbreakable;
}

}  // namespace

glyph_text layout_text(const font& font, const char* str, size_t len,
                       int width) {
  glyph_text text;
  if (str == nullptr || len == 0 || width <= 0) {
    return text;
  }

  glyph_line line;

  int x = 0;
  int y = 0;
  uint32_t glyph_index_prev = 0;

  const char* end = str + len;
  const char* line_start = str;
  const char* break_pos = line_start;
  size_t break_glyphs_cnt = 0;

  const char* cur = str;
  while (cur < end) {
    const char* prev = cur;
    unsigned int cp = next_utf8_codepoint(cur, end);
    unsigned int cp_next = *reinterpret_cast<const unsigned char*>(cur);
    bool is_newline =
        (cp == '\n' && cp_next == '\n') || (cp == '/' && cp_next == '/');
    // Just replace single line breaks with space.
    if (!is_newline && cp == '\n') {
      cp = ' ';
    }

    glyph_metrics glyph = font.get_glyph_metrics(cp);

    // Apply kerning
    if (glyph_index_prev != 0) {
      std::pair<int, int> kerning =
          font.get_glyph_kerning(glyph_index_prev, glyph.index);
      x += kerning.first;
      y += kerning.second;
    }

    // Make an automatic line break if one is needed.
    int line_width_next = x + glyph.horiBearingX + glyph.width;
    if (is_newline || line_width_next >= width) {
      if (is_newline) {
        break_pos = prev;
        break_glyphs_cnt = line.size();
      }
      x = y = 0;
      glyph_index_prev = 0;
      if (line_start != break_pos) {
        line.resize(break_glyphs_cnt);
        text.push_back(std::move(line));
        line = glyph_line();
        if (is_newline) {
          text.emplace_back();
          // skip // or \n\n
          next_utf8_codepoint(break_pos, end);
          next_utf8_codepoint(break_pos, end);
        }
        cur = line_start = break_pos;
        // Skip leading white space on a line
        skip_utf8_whitespace(cur, end);
      } else {
        text.push_back(std::move(line));
        line = glyph_line();
        if (is_newline) {
          // skip // or \n\n
          next_utf8_codepoint(cur, end);
          next_utf8_codepoint(cur, end);
          line_start = break_pos = cur;
        } else {
          cur = line_start = break_pos = prev;
        }
      }
      continue;
    }

    // Determine if a line can be broken at the current position.
    if (cp == ' ') {
      break_pos = prev;
      break_glyphs_cnt = line.size();
    } else {
      switch (is_cjk_break_character(cp)) {
        case CJK_breakable::break_after:
          // break after this codepoint (cjk codepoints are 3 bytes in utf-8)
          break_pos = prev + 3;
          break_glyphs_cnt = line.size() + 1;
          break;
        case CJK_breakable::break_before:
          // break before this codepoint
          break_pos = prev;
          break_glyphs_cnt = line.size();
          break;
        default:
          break;
      }
    }

    glyph_index_prev = glyph.index;
    line.push_back({glyph.index, x, y});
    x += glyph.horiAdvance;
  }
  if (line_start < end) {
    text.push_back(std::move(line));
  }

  return text;
}
