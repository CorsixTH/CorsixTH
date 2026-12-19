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

#include <ft2build.h>  // IWYU pragma: keep
// IWYU pragma: no_include "freetype/config/ftheader.h"

#include <hb-ft.h>
#include <hb.h>

#include FT_FREETYPE_H

#include <algorithm>
#include <string>
#include <string_view>
#include <utility>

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

glyph_run shape_run(const bitmap_font& font, std::string_view sv) {
  glyph_run run{};

  int x = 0;
  int y = 0;
  uint32_t glyph_index_prev = 0;

  const char* p = sv.data();
  const char* end = sv.data() + sv.size();
  while (p != end) {
    unsigned int cp = next_utf8_codepoint(p, end);

    glyph_metrics glyph = font.get_glyph_metrics(cp);

    // Apply kerning
    if (glyph_index_prev != 0) {
      std::pair<int, int> kerning =
          font.get_glyph_kerning(glyph_index_prev, glyph.index);
      x += kerning.first;
      y += kerning.second;
    }

    glyph_index_prev = glyph.index;
    run.glyphs.push_back({glyph.index, x, y});
    x += glyph.horiAdvance;
  }
  run.x_advance = x;

  return run;
}

std::vector<int> build_prefix_widths(const bitmap_font& font,
                                     std::string_view sv) {
  std::vector<int> widths;
  widths.reserve(sv.size() + 1);

  int x = 0;
  uint32_t glyph_index_prev = 0;

  const char* p = sv.data();
  const char* end = sv.data() + sv.size();
  while (p != end) {
    const char* start = p;
    unsigned int cp = next_utf8_codepoint(p, end);
    while (widths.size() < static_cast<size_t>(start - sv.data())) {
      widths.push_back(x);
    }

    glyph_metrics glyph = font.get_glyph_metrics(cp);

    // Apply kerning
    if (glyph_index_prev != 0) {
      x += font.get_glyph_kerning(glyph_index_prev, glyph.index).first;
    }
    glyph_index_prev = glyph.index;
    x += glyph.horiAdvance;
  }
  while (widths.size() < sv.size() + 1) {
    widths.push_back(x);
  }
  return widths;
}

struct HbBlobDeleter {
  void operator()(hb_blob_t* p) const { hb_blob_destroy(p); }
};
struct HbFaceDeleter {
  void operator()(hb_face_t* p) const { hb_face_destroy(p); }
};
struct HbFontDeleter {
  void operator()(hb_font_t* p) const { hb_font_destroy(p); }
};
struct HbBufferDeleter {
  void operator()(hb_buffer_t* p) const { hb_buffer_destroy(p); }
};

using UniqueHbBlob = std::unique_ptr<hb_blob_t, HbBlobDeleter>;
using UniqueHbFace = std::unique_ptr<hb_face_t, HbFaceDeleter>;
using UniqueHbFont = std::unique_ptr<hb_font_t, HbFontDeleter>;
using UniqueHbBuffer = std::unique_ptr<hb_buffer_t, HbBufferDeleter>;

std::pair<UniqueHbFont, UniqueHbBuffer> shape_text(const freetype_font& font,
                                                   std::string_view sv) {
  UniqueHbFont hb_font{hb_ft_font_create_referenced(font.get_face())};
  UniqueHbBuffer hb_buf{hb_buffer_create()};

  hb_ft_font_set_load_flags(hb_font.get(), font.is_monochrome()
                                               ? FT_LOAD_TARGET_MONO
                                               : FT_LOAD_TARGET_NORMAL);
  hb_buffer_add_utf8(hb_buf.get(), sv.data(), static_cast<int>(sv.size()), 0,
                     static_cast<int>(sv.size()));

  const std::string& lang = font.get_language();
  if (!lang.empty()) {
    hb_buffer_set_language(hb_buf.get(),
                           hb_language_from_string(lang.c_str(), -1));
  }
  hb_buffer_guess_segment_properties(hb_buf.get());
  hb_buffer_set_direction(hb_buf.get(), HB_DIRECTION_LTR);
  hb_buffer_set_cluster_level(hb_buf.get(),
                              HB_BUFFER_CLUSTER_LEVEL_MONOTONE_GRAPHEMES);
  hb_shape(hb_font.get(), hb_buf.get(), nullptr, 0);

  return std::make_pair(std::move(hb_font), std::move(hb_buf));
}

glyph_run shape_run(const freetype_font& font, std::string_view sv) {
  auto [hb_font, hb_buf] = shape_text(font, sv);

  unsigned int cnt = 0;
  const hb_glyph_info_t* info = hb_buffer_get_glyph_infos(hb_buf.get(), &cnt);
  const hb_glyph_position_t* pos =
      hb_buffer_get_glyph_positions(hb_buf.get(), &cnt);

  glyph_run run{};
  run.glyphs.reserve(cnt);
  for (unsigned int i = 0; i < cnt; ++i) {
    run.glyphs.push_back({static_cast<uint32_t>(info[i].codepoint),
                          run.x_advance + pos[i].x_offset, pos[i].y_offset});
    run.x_advance += pos[i].x_advance;
  }

  return run;
}

std::vector<int> build_prefix_widths(const freetype_font& font,
                                     std::string_view sv) {
  auto [hb_font, hb_buf] = shape_text(font, sv);

  unsigned int cnt = 0;
  const hb_glyph_info_t* info = hb_buffer_get_glyph_infos(hb_buf.get(), &cnt);
  const hb_glyph_position_t* pos =
      hb_buffer_get_glyph_positions(hb_buf.get(), &cnt);

  std::vector<std::pair<uint32_t, int>> runs;
  runs.reserve(cnt);
  for (unsigned int i = 0; i < cnt; ++i) {
    runs.emplace_back(info[i].cluster, pos[i].x_advance);
  }
  std::sort(runs.begin(), runs.end());

  std::vector<int> widths;
  widths.reserve(sv.size());
  int total = 0;
  for (const auto& [cluster, x_advance] : runs) {
    while (widths.size() < cluster) {
      widths.emplace_back(total);
    }
    total += x_advance;
  }
  while (widths.size() < sv.size() + 1) {
    widths.emplace_back(total);
  }
  return widths;
}

// Fill the glyph data of the run.
glyph_run shape_run(const font& font, std::string_view sv) {
  if (const freetype_font* ttf = dynamic_cast<const freetype_font*>(&font)) {
    return shape_run(*ttf, sv);
  }
  return shape_run(*dynamic_cast<const bitmap_font*>(&font), sv);
}

// Build an array with the width of the text before each byte offset.
std::vector<int> build_prefix_widths(const font& font, std::string_view sv) {
  if (const freetype_font* ttf = dynamic_cast<const freetype_font*>(&font)) {
    return build_prefix_widths(*ttf, sv);
  }
  return build_prefix_widths(*dynamic_cast<const bitmap_font*>(&font), sv);
}

void layout_paragraph(const font& font, std::string_view sv, int width,
                      glyph_text& text) {
  if (sv.empty()) {
    text.push_back({});
    return;
  }

  // Build the prefix width dict.
  std::vector<int> widths = build_prefix_widths(font, sv);

  size_t line_start = 0;
  size_t break_pos = line_start;
  size_t next;

  for (size_t cur = 0; cur < sv.size(); cur = next) {
    const char* p = sv.data() + cur;
    unsigned int cp = next_utf8_codepoint(p, sv.data() + sv.size());
    next = p - sv.data();

    // Determine if a line can be broken at the current position.
    CJK_breakable cjk_breakable = is_cjk_break_character(cp);
    if (cp == ' ' || cjk_breakable == CJK_breakable::break_before) {
      break_pos = cur;
    }

    // Make an automatic line break if one is needed.
    if (widths[next] - widths[line_start] >= width) {
      if (line_start == break_pos) {
        break_pos = next;
      }
      text.push_back(
          {shape_run(font, sv.substr(line_start, break_pos - line_start))});

      break_pos = sv.find_first_not_of(" \t\n\r\f\v", break_pos);
      next = line_start = break_pos;
      continue;
    }

    if (cjk_breakable == CJK_breakable::break_after) {
      break_pos = next;
    }
  }
  if (line_start < sv.size()) {
    text.push_back({shape_run(font, sv.substr(line_start))});
  }
}

}  // namespace

glyph_text layout_text(const font& font, std::string_view sv, int width) {
  glyph_text text{};
  if (sv.empty() || width <= 0) {
    return text;
  }

  for (const auto& str : unescape_th_text(sv)) {
    layout_paragraph(font, str, width, text);
  }

  return text;
}
