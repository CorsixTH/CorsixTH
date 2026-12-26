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

#include "config.h"

#include <ft2build.h>  // IWYU pragma: keep
// IWYU pragma: no_include "freetype/config/ftheader.h"

#include <hb-ft.h>
#ifdef WITH_HARFBUZZ_ICU
#include <hb-icu.h>
#endif
#include <hb.h>

#include FT_FREETYPE_H

#ifdef WITH_ICU_LIB
#include <unicode/brkiter.h>
#include <unicode/locid.h>
#include <unicode/uchar.h>
#include <unicode/uscript.h>
#include <unicode/utext.h>
#endif

#include <algorithm>
#include <memory>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>

#include "th_gfx_font.h"
#include "th_strings.h"

namespace {

/******************** unescaping ********************/

// Whether the codepoint has an East Asian Width property (UAX #11) of
// Fullwidth, Wide, or Halfwidth, and is neither Hangul nor emoji (emoji are
// treated as Ambiguous).
bool is_east_asian_wide(unsigned int cp) {
#ifdef WITH_ICU_LIB
  // East Asian characters begin with 0x2E80.
  if (cp < 0x2E80) {
    return false;
  }

  UChar32 c = static_cast<UChar32>(cp);
  if (!U_IS_UNICODE_CHAR(c)) {
    return false;
  }
  if (u_hasBinaryProperty(c, UCHAR_EMOJI)) {
    return false;
  }
  switch (u_getIntPropertyValue(c, UCHAR_EAST_ASIAN_WIDTH)) {
    case U_EA_FULLWIDTH:
    case U_EA_WIDE:
    case U_EA_HALFWIDTH:
      return u_getIntPropertyValue(c, UCHAR_SCRIPT) != USCRIPT_HANGUL;
    default:
      return false;
  }
#else
  return false;
#endif
}

// sv.replace("//", "\n\n").split("\n\n").map(x => x.replace("\n", " ").strip())
template <typename F>
void unescape_th_text(std::string_view sv, F&& yield) {
  std::string str;
  bool leading_newline = false;

  // Keep 2 codepoints for css-text-3 4.1.3
  unsigned int cp_prev2 = 0;
#ifdef WITH_ICU_LIB
  // The codepoint being read, probably unfinished
  unsigned int cp_prev = 0;
  size_t cp_seq_len = 0;

  auto push = [&](char c) {
    str.push_back(c);

    unsigned char uc = static_cast<unsigned char>(c);
    if (cp_seq_len > 0 && (uc & 0xC0) == 0x80) {
      // Continuation characters
      cp_prev = (cp_prev << 6) | (uc & 0x3F);
      --cp_seq_len;
      return;
    }

    if (cp_seq_len > 0) {
      // Broken sequence, resetting
      cp_prev = 0;
      cp_seq_len = 0;
    }
    // Start a new codepoint
    cp_prev2 = cp_prev;

    if (uc < 0x80) {
      cp_prev = uc;
    } else if ((uc & 0xE0) == 0xC0) {
      cp_prev = uc & 0x1F;
      cp_seq_len = 1;
    } else if ((uc & 0xF0) == 0xE0) {
      cp_prev = uc & 0x0F;
      cp_seq_len = 2;
    } else if ((uc & 0xF8) == 0xF0) {
      cp_prev = uc & 0x07;
      cp_seq_len = 3;
    } else {
      // Stray continuation byte or invalid lead: complete as invalid.
      cp_prev = 0;
    }
  };
#else
  auto push = [&](char c) { str.push_back(c); };
#endif

  for (size_t i = 0; i < sv.size(); ++i) {
    const char c = sv[i];
    if (str.empty()) {
      if (!is_ascii_space(c)) {
        push(c);
      } else if (c != '\n') {
        leading_newline = false;
      } else if (!leading_newline) {
        leading_newline = true;
      } else {
        yield(str);

        str.clear();
        leading_newline = false;
      }
    } else if (str.back() == c && (c == '/' || c == '\n')) {
      str.pop_back();

      rstrip(str);
      yield(str);

      str.clear();
      leading_newline = false;
    } else {
      if (str.back() == '\n') {
        // css-text-3 4.1.3: remove the break at zero-width spaces, and between
        // wide characters.
        //
        // Slightly modified: we do not use zero-width spaces (0x200B).
        if (is_east_asian_wide(cp_prev2) &&
            is_east_asian_wide(next_utf8_codepoint(sv.substr(i)).first)) {
          str.pop_back();
        } else {
          str.back() = ' ';
        }
      }
      push(c);
    }
  }

  rstrip(str);
  yield(str);
}

/******************** line breaking ********************/

#ifdef WITH_ICU_LIB

// The ICU line break iterator is expensive to construct on first use (it loads
// the CLDR line breaking rules), so the instance is created according to locale
// and reused. Text layout happens on the UI thread only, so the cache is not
// locked.
icu::BreakIterator& get_line_break_iterator(std::string_view lang) {
  static std::string iterator_locale;
  static std::unique_ptr<icu::BreakIterator> iterator_ptr;

  UErrorCode err = U_ZERO_ERROR;
  icu::Locale locale = lang.empty() ? icu::Locale::getRoot()
                                    : icu::Locale::forLanguageTag(lang, err);
  if (U_FAILURE(err)) {
    locale = icu::Locale::getRoot();
  }
  if (iterator_locale != locale.getName()) {
    iterator_ptr.reset();
  }

  if (!iterator_ptr) {
    err = U_ZERO_ERROR;
    iterator_ptr.reset(icu::BreakIterator::createLineInstance(locale, err));
    if (U_FAILURE(err)) {
      iterator_ptr.reset();
      throw std::runtime_error("cannot create ICU line break iterator");
    }
    iterator_locale = locale.getName();
  }

  return *iterator_ptr;
}

struct UTextDeleter {
  void operator()(UText* p) const { utext_close(p); }
};

using UniqueUText = std::unique_ptr<UText, UTextDeleter>;

std::vector<size_t> get_break_opportunities_icu(std::string_view sv,
                                                std::string_view lang) {
  UErrorCode err = U_ZERO_ERROR;
  UniqueUText text{utext_openUTF8(nullptr, sv.data(),
                                  static_cast<int64_t>(sv.size()), &err)};
  if (U_FAILURE(err)) {
    throw std::runtime_error("cannot open ICU UTF-8 text");
  }

  icu::BreakIterator& it = get_line_break_iterator(lang);
  it.setText(text.get(), err);
  if (U_FAILURE(err)) {
    throw std::runtime_error("cannot set ICU line break iterator text");
  }

  std::vector<size_t> breaks;
  for (int32_t b = it.next(); b != icu::BreakIterator::DONE; b = it.next()) {
    breaks.push_back(b);
  }

  return breaks;
}

#endif  // WITH_ICU_LIB

// Without ICU: break opportunities provided before whitespace only.
std::vector<size_t> get_break_opportunities_fallback(std::string_view sv) {
  std::vector<size_t> breaks;
  for (size_t pos = 0; pos < sv.size();) {
    pos = sv.find_first_not_of(" \t\n\r\f\v", pos);
    pos = sv.find_first_of(" \t\n\r\f\v", pos);
    if (pos == std::string_view::npos) {
      break;
    }
    breaks.push_back(pos);
  }
  breaks.push_back(sv.size());
  return breaks;
}

// Line break opportunities as byte offsets, not including 0, but including
// sv.size().
std::vector<size_t> get_break_opportunities(std::string_view sv,
                                            std::string_view lang) {
#ifdef WITH_ICU_LIB
  try {
    return get_break_opportunities_icu(sv, lang);
  } catch (...) {  // NOLINT(bugprone-empty-catch)
  }
#endif
  return get_break_opportunities_fallback(sv);
}

/******************** shaping ********************/

glyph_run shape_run(const bitmap_font& font, std::string_view sv) {
  glyph_run run{};

  int x = 0;
  int y = 0;
  uint32_t glyph_index_prev = 0;

  for (size_t i = 0, next; i < sv.size(); i = next) {
    auto [cp, seq_len] = next_utf8_codepoint(sv.substr(i));
    next = i + seq_len;

    glyph_metrics glyph = font.get_glyph_metrics(cp);

    // Apply kerning
    if (glyph_index_prev != 0) {
      std::pair<int, int> kerning =
          font.get_glyph_kerning(glyph_index_prev, glyph.index);
      x += kerning.first;
      y += kerning.second;
    }

    run.glyphs.push_back({glyph.index, x, y});

    glyph_index_prev = glyph.index;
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
  for (size_t i = 0, next; i < sv.size(); i = next) {
    while (widths.size() < i + 1) {
      widths.push_back(x);
    }

    auto [cp, seq_len] = next_utf8_codepoint(sv.substr(i));
    next = i + seq_len;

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

#ifdef WITH_HARFBUZZ_ICU
  hb_buffer_set_unicode_funcs(hb_buf.get(), hb_icu_get_unicode_funcs());
#endif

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
  widths.reserve(sv.size() + 1);

  int x = 0;
  for (const auto& [cluster, x_advance] : runs) {
    while (widths.size() < cluster + 1) {
      widths.push_back(x);
    }
    x += x_advance;
  }
  while (widths.size() < sv.size() + 1) {
    widths.push_back(x);
  }

  return widths;
}

// Fill the glyph data of the run.
glyph_run shape_run(const font& font, std::string_view sv) {
  sv = rstrip(sv);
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

/******************** main loop ********************/

void layout_paragraph(const font& font, std::string_view sv, int width,
                      glyph_text& text) {
  if (sv.empty()) {
    text.push_back({});
    return;
  }

  std::vector<int> widths = build_prefix_widths(font, sv);
  std::vector<size_t> breaks = get_break_opportunities(sv, font.get_language());

  auto breaks_it = breaks.begin();
  for (size_t i = 0, next; i < sv.size(); i = next) {
    auto overflow_it = std::partition_point(
        breaks_it, breaks.end(), [&widths, i, width](const auto& b) {
          return widths[b] - widths[i] <= width;
        });
    if (overflow_it == breaks.end()) {
      next = sv.size();
    } else if (overflow_it != breaks.begin() && *(overflow_it - 1) > i) {
      breaks_it = overflow_it - 1;
      next = *breaks_it;
    } else {
      // Advance at least one char.
      next = i + next_utf8_codepoint(sv.substr(i)).second;
      for (size_t test = next; widths[test] - widths[i] <= width;
           test += next_utf8_codepoint(sv.substr(test)).second) {
        next = test;
      }
    }

    text.push_back({shape_run(font, sv.substr(i, next - i))});

    next = sv.find_first_not_of(" \t\n\r\f\v", next);
  }
}

}  // namespace

glyph_text layout_text(const font& font, std::string_view sv, int width) {
  glyph_text text{};
  if (!sv.empty() && width > 0) {
    unescape_th_text(sv, [&](const auto& paragraph) {
      layout_paragraph(font, paragraph, width, text);
    });
  }
  return text;
}
