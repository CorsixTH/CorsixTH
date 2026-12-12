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
#include <string>
#include <string_view>

#include "th_gfx_font.h"
#include "th_strings.h"

namespace {

enum class CJK_breakable { nonbreakable = 0, break_after, break_before };

// Determine if the character code is a suitable Chinese/Japanese/Korean
// character for a line break.
CJK_breakable is_cjk_break_character(unsigned int charcode) {
  if (charcode == 0x3000 ||  // Ideographic space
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

// Paragraph breaks ("//" or "\n\n") split the message and yield a blank
// line. A single '\n' is treated as a space. Leading and trailing spaces are
// trimmed.
std::vector<std::string> unescape_th_text(std::string_view sv) {
  std::vector<std::string> text;
  text.push_back({});
  bool leading_newline = false;

  for (const char& c : sv) {
    std::string& str = text.back();
    if (str.empty()) {
      if (!is_ascii_space(c)) {
        str.push_back(c);
      } else if (c != '\n') {
        leading_newline = false;
      } else if (!leading_newline) {
        leading_newline = true;
      } else {
        text.push_back({});
        leading_newline = false;
      }
    } else if (str.back() == c && (c == '/' || c == '\n')) {
      str.pop_back();
      rstrip(str);
      text.push_back({});
      leading_newline = false;
    } else {
      if (str.back() == '\n') {
        str.back() = ' ';
      }
      str.push_back(c);
    }
  }

  rstrip(text.back());
  if (text.back().empty()) {
    text.pop_back();
  }
  return text;
}

}  // namespace

glyph_text layout_text(const font& font, std::string_view sv, int width) {
  glyph_text text;
  if (sv.empty() || width <= 0) {
    return text;
  }

  std::vector<std::string> paragraphs = unescape_th_text(sv);
  std::string str;
  for (const auto& s : paragraphs) {
    if (!str.empty()) {
      str.push_back('\n');
    }
    str.append(s);
  }
  glyph_line line;

  int x = 0;
  int y = 0;
  uint32_t glyph_index_prev = 0;

  const char* end = str.data() + str.size();
  const char* line_start = str.data();
  const char* break_pos = line_start;
  size_t break_glyphs_cnt = 0;

  const char* cur = str.data();
  while (cur < end) {
    const char* prev = cur;
    unsigned int cp = next_utf8_codepoint(cur, end);

    if (cp == '\n') {
      text.push_back(std::move(line));
      line = glyph_line();
      x = y = 0;
      glyph_index_prev = 0;
      line_start = break_pos = cur;
      continue;
    }

    glyph_metrics glyph = font.get_glyph_metrics(cp);

    // Apply kerning
    if (glyph_index_prev != 0) {
      std::pair<int, int> kerning =
          font.get_glyph_kerning(glyph_index_prev, glyph.index);
      x += kerning.first;
      y += kerning.second;
    }

    // Determine if a line can be broken at the current position.
    CJK_breakable cjk_breakable = is_cjk_break_character(cp);
    if (cp == ' ' || cjk_breakable == CJK_breakable::break_before) {
      break_pos = prev;
      break_glyphs_cnt = line.size();
    }

    // Make an automatic line break if one is needed.
    int line_width_next = x + glyph.horiBearingX + glyph.width;
    if (line_width_next >= width) {
      x = y = 0;
      glyph_index_prev = 0;
      if (line_start != break_pos) {
        line.resize(break_glyphs_cnt);
        text.push_back(std::move(line));
        line = glyph_line();
        cur = line_start = break_pos;
      } else {
        text.push_back(std::move(line));
        line = glyph_line();
        cur = line_start = break_pos = prev;
      }
      continue;
    }

    if (cjk_breakable == CJK_breakable::break_after) {
      // break after this codepoint (cjk codepoints are 3 bytes in utf-8)
      break_pos = prev + 3;
      break_glyphs_cnt = line.size() + 1;
    }

    glyph_index_prev = glyph.index;
    line.push_back({glyph.index, x, y});
    x += glyph.horiAdvance;
  }
  if (!line.empty()) {
    text.push_back(std::move(line));
  }

  return text;
}
