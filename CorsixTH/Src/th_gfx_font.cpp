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

#include "th_gfx_font.h"

#include "config.h"

#include <ft2build.h>  // IWYU pragma: keep
// IWYU pragma: no_include "freetype/config/ftheader.h"

#include "th_strings.h"
#include FT_FREETYPE_H
#include FT_ERRORS_H
#include FT_GLYPH_H
#include FT_IMAGE_H
#include FT_TYPES_H
#include <algorithm>
#include <cmath>
#include <cstring>
#include <cwctype>
#include <map>
#include <utility>
#include <vector>

#include "th_gfx.h"

namespace {

constexpr unsigned int unicode_to_font_character(
    unsigned int codepoint, bitmap_font_character_set charset) {
  switch (charset) {
    case bitmap_font_character_set::cp437:
      return unicode_to_codepage_437(codepoint);
    case bitmap_font_character_set::mik:
      return unicode_to_codepage_mik(codepoint);
    default:
      return '?';
  }
}

}  // namespace

bitmap_font::bitmap_font() = default;

void bitmap_font::set_sprite_sheet(sprite_sheet* pSpriteSheet,
                                   bitmap_font_character_set character_set) {
  sheet = pSpriteSheet;
  this->character_set = character_set;
}

void bitmap_font::set_separation(int iCharSep, int iLineSep) {
  letter_spacing = iCharSep;
  line_spacing = iLineSep;
}

void bitmap_font::set_scale_factor(int factor) { scale_factor = factor; }

text_layout bitmap_font::get_text_dimensions(const char* sMessage,
                                             size_t iMessageLength,
                                             int iMaxWidth) const {
  return draw_text_wrapped(nullptr, sMessage, iMessageLength, 0, 0, iMaxWidth,
                           INT_MAX, 0);
}

void bitmap_font::draw_text(render_target* pCanvas, const char* sMessage,
                            size_t iMessageLength, float iX, float iY) const {
  // Keep text pixel aligned for readability
  iX = std::round(iX);
  iY = std::round(iY);

  pCanvas->start_nonoverlapping_draws();
  if (iMessageLength != 0 && sheet != nullptr) {
    const unsigned int iFirstASCII = 31;
    unsigned int iLastASCII =
        static_cast<unsigned int>(sheet->get_sprite_count()) + iFirstASCII;
    const char* sMessageEnd = sMessage + iMessageLength;
    int scaled_letter_spacing = letter_spacing * scale_factor;

    while (sMessage != sMessageEnd) {
      unsigned int iChar = unicode_to_font_character(
          next_utf8_codepoint(sMessage, sMessageEnd), character_set);
      if (iFirstASCII <= iChar && iChar <= iLastASCII) {
        iChar -= iFirstASCII;
        int iWidth;
        int iHeight;
        sheet->draw_sprite(pCanvas, iChar, iX, iY, thdf_nearest, 0,
                           animation_effect::none, scale_factor);
        sheet->get_sprite_size_unchecked(iChar, &iWidth, &iHeight);
        iWidth *= scale_factor;
        iHeight *= scale_factor;
        iX += static_cast<float>(iWidth + scaled_letter_spacing);
      }
    }
  }
  pCanvas->finish_nonoverlapping_draws();
}

text_layout bitmap_font::draw_text_wrapped(render_target* pCanvas,
                                           const char* sMessage,
                                           size_t iMessageLength, float iX,
                                           float iY, int iWidth, int iMaxRows,
                                           int iSkipRows,
                                           text_alignment eAlign) const {
  text_layout oDrawArea = {};
  int iSkippedRows = 0;
  if (iMessageLength != 0 && sheet != nullptr) {
    const unsigned int iFirstASCII = 31;
    unsigned int iLastASCII =
        static_cast<unsigned int>(sheet->get_sprite_count()) + iFirstASCII;
    const char* sMessageEnd = sMessage + iMessageLength;

    while (sMessage != sMessageEnd && oDrawArea.row_count < iMaxRows) {
      const char* sBreakPosition = sMessageEnd;
      const char* sLastGoodBreakPosition = sBreakPosition;
      int scaled_letter_spacing = letter_spacing * scale_factor;
      int scaled_line_spacing = line_spacing * scale_factor;
      int iMsgWidth = -scaled_letter_spacing;
      int iMsgBreakWidth = iMsgWidth;
      int iTallest = 0;
      const char* s;
      bool foundNewLine = false;
      unsigned int iNextChar = 0;

      for (s = sMessage; s != sMessageEnd;) {
        const char* sOld = s;
        unsigned int iChar = unicode_to_font_character(
            next_utf8_codepoint(s, sMessageEnd), character_set);
        iNextChar = unicode_to_font_character(static_cast<unsigned char>(*s),
                                              character_set);
        if ((iChar == '\n' && iNextChar == '\n') ||
            (iChar == '/' && iNextChar == '/')) {
          foundNewLine = true;
          iMsgBreakWidth = iMsgWidth;
          sBreakPosition = sOld;
          break;
        }
        int iCharWidth = 0;
        int iCharHeight = 0;
        if (iFirstASCII <= iChar && iChar <= iLastASCII) {
          sheet->get_sprite_size_unchecked(iChar - iFirstASCII, &iCharWidth,
                                           &iCharHeight);
          iCharWidth *= scale_factor;
          iCharHeight *= scale_factor;
        }
        iMsgWidth += scaled_letter_spacing + iCharWidth;
        if (iChar == ' ') {
          sLastGoodBreakPosition = sOld;
          iMsgBreakWidth = iMsgWidth - iCharWidth;
        }

        if (iMsgWidth > iWidth) {
          sBreakPosition = sLastGoodBreakPosition;
          break;
        }
        if (iCharHeight > iTallest) iTallest = iCharHeight;
      }

      if (s == sMessageEnd) iMsgBreakWidth = iMsgWidth;
      if (iMsgBreakWidth > oDrawArea.width) oDrawArea.width = iMsgBreakWidth;

      if (iSkippedRows >= iSkipRows) {
        if (pCanvas) {
          float iXOffset = 0;
          if (iMsgBreakWidth < iWidth)
            iXOffset = static_cast<float>((iWidth - iMsgBreakWidth) *
                                          static_cast<int>(eAlign)) /
                       2;
          draw_text(pCanvas, sMessage, sBreakPosition - sMessage, iX + iXOffset,
                    iY);
        }
        iY += static_cast<float>(iTallest + scaled_line_spacing);
        oDrawArea.end_x = iMsgWidth;
        oDrawArea.row_count++;
        if (foundNewLine) {
          iY += static_cast<float>(iTallest + scaled_line_spacing);
          oDrawArea.row_count++;
        }
      } else {
        iSkippedRows++;
        if (foundNewLine) {
          if (iSkippedRows == iSkipRows) {
            iY += static_cast<float>(iTallest + scaled_line_spacing);
            oDrawArea.row_count++;
          }
          iSkippedRows++;
        }
      }
      sMessage = sBreakPosition;
      if (sMessage != sMessageEnd) {
        next_utf8_codepoint(sMessage, sMessageEnd);
        if (foundNewLine) {
          next_utf8_codepoint(sMessage, sMessageEnd);
        }
      }
    }
  }
  oDrawArea.end_x = iX + oDrawArea.end_x;
  oDrawArea.end_y = iY;
  return oDrawArea;
}

FT_Library freetype_font::freetype_library = nullptr;
int freetype_font::freetype_init_count = 0;

freetype_font::freetype_font() {
  for (cached_text* pEntry = cache; pEntry != cache + (1 << cache_size_log2);
       ++pEntry) {
    pEntry->message = nullptr;
    pEntry->message_length = 0;
    pEntry->message_buffer_length = 0;
    pEntry->alignment = text_alignment::left;
    pEntry->width = 0;
    pEntry->height = 0;
    pEntry->widest_line_width = 0;
    pEntry->last_x = 0;
    pEntry->data = nullptr;
    pEntry->is_valid = false;
    pEntry->texture = nullptr;
  }
}

freetype_font::~freetype_font() {
  for (cached_text* pEntry = cache; pEntry != cache + (1 << cache_size_log2);
       ++pEntry) {
    delete[] pEntry->message;
    delete[] pEntry->data;
    free_texture(pEntry);
  }
  if (font_face != nullptr) FT_Done_Face(font_face);
  if (is_done_freetype_init) {
    if (--freetype_init_count == 0) {
      FT_Done_FreeType(freetype_library);
      freetype_library = nullptr;
    }
  }
}

const char* freetype_font::get_copyright_notice() {
  return "Portions of this software are copyright \xC2\xA9 2010 "
         "The FreeType Project (www.freetype.org).  All rights reserved.";
}

FT_Error freetype_font::initialise() {
  if (is_done_freetype_init) return FT_Err_Ok;
  if (freetype_init_count == 0) {
    int iError = FT_Init_FreeType(&freetype_library);
    if (iError != FT_Err_Ok) return iError;
  }
  ++freetype_init_count;
  is_done_freetype_init = true;
  return FT_Err_Ok;
}

void freetype_font::clear_cache() {
  for (cached_text* pEntry = cache; pEntry != cache + (1 << cache_size_log2);
       ++pEntry) {
    pEntry->is_valid = false;
    free_texture(pEntry);
  }
}

FT_Error freetype_font::set_face(const uint8_t* pData, size_t iLength) {
  int iError;
  if (freetype_library == nullptr) {
    iError = initialise();
    if (iError != FT_Err_Ok) return iError;
  }
  if (font_face) {
    iError = FT_Done_Face(font_face);
    if (iError != FT_Err_Ok) return iError;
    font_face = nullptr;
  }
  iError = FT_New_Memory_Face(freetype_library, pData,
                              static_cast<FT_Long>(iLength), 0, &font_face);
  return iError;
}

FT_Error freetype_font::match_bitmap_font(sprite_sheet* font_spritesheet,
                                          argb_colour* color, int* width,
                                          int* height) {
  if (font_spritesheet == nullptr) return FT_Err_Invalid_Argument;

  // Try to take the size and colour of a standard character (em is generally
  // the standard font character, but for fonts which only have numbers, zero
  // seems like the next best choice).
  for (const char* sCharToTry = "M0"; *sCharToTry; ++sCharToTry) {
    unsigned int iSprite = *sCharToTry - 31;
    if (font_spritesheet->get_sprite_size(iSprite, width, height) &&
        font_spritesheet->get_sprite_average_colour(iSprite, color) &&
        *width > 1 && *height > 1) {
      return FT_Err_Ok;
    }
  }

  // Take the average size of all characters, and the colour of one of them.
  int iWidthSum = 0;
  int iHeightSum = 0;
  int iAverageNum = 0;
  for (size_t i = 0; i < font_spritesheet->get_sprite_count(); ++i) {
    int iWidth;
    int iHeight;
    font_spritesheet->get_sprite_size_unchecked(i, &iWidth, &iHeight);
    if (iWidth <= 1 || iHeight <= 1) continue;
    if (!font_spritesheet->get_sprite_average_colour(i, color)) continue;
    iWidthSum += *width;
    iHeightSum += *height;
    ++iAverageNum;
  }
  if (iAverageNum == 0) return FT_Err_Divide_By_Zero;

  *width = (iWidthSum + iAverageNum / 2) / iAverageNum;
  *height = (iHeightSum + iAverageNum / 2) / iAverageNum;
  return FT_Err_Ok;
}

FT_Error freetype_font::set_ideal_character_size(int iWidth, int iHeight) {
  if (font_face == nullptr) return FT_Err_Invalid_Face_Handle;

  if (is_monochrome() || iHeight <= 14 || iWidth <= 9) {
    // Look for a bitmap strike of a similar size
    int iBestBitmapScore = 50;
    FT_Int iBestBitmapIndex = -1;
    for (FT_Int i = 0; i < font_face->num_fixed_sizes; ++i) {
      if (font_face->available_sizes[i].height > iHeight) continue;
      int iDeltaH = iHeight - font_face->available_sizes[i].height;
      int iDeltaW = font_face->available_sizes[i].width - iWidth;
      int iScore = iDeltaH * iDeltaH * 3 + iDeltaW * iDeltaW;
      if (iScore < iBestBitmapScore) {
        iBestBitmapScore = iScore;
        iBestBitmapIndex = i;
      }
    }

    // Select the bitmap strike, if there was one
    if (iBestBitmapIndex != -1)
      return FT_Select_Size(font_face, iBestBitmapIndex);
  }

  // Go with the original size request if there was no bitmap strike, unless
  // the size was very small, in which case scale things up, as vector fonts
  // look rather poor at small sizes.
  if (iHeight < 14) {
    iWidth = iWidth * 14 / iHeight;
    iHeight = 14;
  }
  if (iWidth < 9) {
    iHeight = iHeight * 9 / iWidth;
    iWidth = 9;
  }
  return FT_Set_Pixel_Sizes(font_face, iWidth, iHeight);
}

void freetype_font::set_font_color(argb_colour color) { font_color = color; }

void freetype_font::set_shadow_options(const font_shadow_options& options) {
  shadow_opts = options;
}

text_layout freetype_font::get_text_dimensions(const char* sMessage,
                                               size_t iMessageLength,
                                               int iMaxWidth) const {
  return draw_text_wrapped(nullptr, sMessage, iMessageLength, 0, 0, iMaxWidth,
                           INT_MAX, 0);
}

void freetype_font::draw_text(render_target* pCanvas, const char* sMessage,
                              size_t iMessageLength, float iX, float iY) const {
  draw_text_wrapped(pCanvas, sMessage, iMessageLength, iX, iY, INT_MAX);
}

namespace {

struct codepoint_glyph {
  FT_Glyph_Metrics metrics;
  FT_Glyph glyph;
  FT_UInt index;
};

struct codepoint_range {
  unsigned int first;
  unsigned int last;
};

// Unicode blocks (and subranges of Halfwidth and Fullwidth Forms) where line
// breaks are allowed around characters by default, unless prohibited by
// get_prh_brk. Hangul blocks are omitted since Korean separates words with
// spaces.
constexpr std::array<codepoint_range, 31> breakable_unicode_blocks = {{
    {0x2e80, 0x2eff},    // CJK Radicals Supplement
    {0x2f00, 0x2fdf},    // Kangxi Radicals
    {0x2ff0, 0x2fff},    // Ideographic Description Characters
    {0x3000, 0x303f},    // CJK Symbols and Punctuation
    {0x3040, 0x309f},    // Hiragana
    {0x30a0, 0x30ff},    // Katakana
    {0x3100, 0x312f},    // Bopomofo
    {0x3190, 0x319f},    // Kanbun
    {0x31a0, 0x31bf},    // Bopomofo Extended
    {0x31c0, 0x31ef},    // CJK Strokes
    {0x31f0, 0x31ff},    // Katakana Phonetic Extensions
    {0x3300, 0x33ff},    // CJK Compatibility
    {0x3400, 0x4dbf},    // CJK Unified Ideographs Extension A
    {0x4e00, 0x9fff},    // CJK Unified Ideographs
    {0xf900, 0xfaff},    // CJK Compatibility Ideographs
    {0xff01, 0xff60},    // Fullwidth ASCII variants and brackets
    {0xff61, 0xff9f},    // Halfwidth CJK punctuation and Katakana
    {0xffe0, 0xffe6},    // Fullwidth symbol variants
    {0x1b000, 0x1b0ff},  // Kana Supplement
    {0x1b100, 0x1b12f},  // Kana Extended-A
    {0x1b130, 0x1b16f},  // Small Kana Extension
    {0x20000, 0x2a6df},  // CJK Unified Ideographs Extension B
    {0x2a700, 0x2b73f},  // CJK Unified Ideographs Extension C
    {0x2b740, 0x2b81f},  // CJK Unified Ideographs Extension D
    {0x2b820, 0x2ceaf},  // CJK Unified Ideographs Extension E
    {0x2ceb0, 0x2ebef},  // CJK Unified Ideographs Extension F
    {0x2ebf0, 0x2ee5f},  // CJK Unified Ideographs Extension I
    {0x2f800, 0x2fa1f},  // CJK Compatibility Ideographs Supplement
    {0x30000, 0x3134f},  // CJK Unified Ideographs Extension G
    {0x31350, 0x323af},  // CJK Unified Ideographs Extension H
    {0x323b0, 0x3347f},  // CJK Unified Ideographs Extension J
}};

bool is_in_breakable_block(unsigned int charcode) {
  return std::any_of(breakable_unicode_blocks.begin(),
                     breakable_unicode_blocks.end(),
                     [charcode](const codepoint_range& range) {
                       return charcode >= range.first && charcode <= range.last;
                     });
}

// Overly simplified version of UAX #14: Unicode Line Breaking Algorithm:
// LD10. Prohibited Break
enum prh_brk : uint32_t {
  none = 0,        // No prohibition
  close = 1 << 0,  // Close Punctuation, Close Parenthesis, etc
  open = 1 << 1,   // Open Punctuation, etc
};

constexpr std::array<uint32_t, 74> closing_codepoints = {
    0x0021,  // Exclamation mark
    0x0029,  // Right parenthesis
    0x002c,  // Comma
    0x002e,  // Full stop
    0x003a,  // Colon
    0x003b,  // Semicolon
    0x003f,  // Question mark
    0x005d,  // Right square bracket
    0x007d,  // Right curly bracket
    0x2014,  // Em dash
    0x2015,  // Horizontal bar
    0x2019,  // Right single quotation mark
    0x201d,  // Right double quotation mark
    0x2025,  // Two dot leader
    0x2026,  // Horizontal ellipsis
    0x3000,  // Ideographic space
    0x3001,  // Ideographic comma
    0x3002,  // Ideographic full stop
    0x3005,  // Ideographic iteration mark
    0x3009,  // Right angle bracket
    0x300b,  // Right double angle bracket
    0x300d,  // Right corner bracket
    0x300f,  // Right white corner bracket
    0x3011,  // Right black lenticular bracket
    0x3015,  // Right tortoise shell bracket
    0x3017,  // Right white lenticular bracket
    0x3019,  // Right white tortoise shell
    0x301b,  // Right tortoise shell bracket
    0x301e,  // Double prime quotation mark
    0x301f,  // Low double prime quotation mark
    0x3063,  // Hiragana small tsu
    0x3083,  // Hiragana small ya
    0x3085,  // Hiragana small yu
    0x3087,  // Hiragana small yo
    0x3095,  // Hiragana small ka
    0x3096,  // Hiragana small ke
    0x30a1,  // Katakana small a
    0x30a3,  // Katakana small i
    0x30a5,  // Katakana small u
    0x30a7,  // Katakana small e
    0x30a9,  // Katakana small o
    0x30c3,  // Katakana small tsu
    0x30e3,  // Katakana small ya
    0x30e5,  // Katakana small yu
    0x30e7,  // Katakana small yo
    0x30f5,  // Katakana small ka
    0x30f6,  // Katakana small ke
    0x30fb,  // Katakana middle dot
    0x30fc,  // Prolonged sound mark
    0xff01,  // Fullwidth exclamation mark
    0xff09,  // Fullwidth right parenthesis
    0xff0c,  // Fullwidth comma
    0xff0e,  // Fullwidth full stop
    0xff1a,  // Fullwidth colon
    0xff1b,  // Fullwidth semicolon
    0xff1f,  // Fullwidth question mark
    0xff3d,  // Fullwidth right square bracket
    0xff5d,  // Fullwidth right curly bracket
    0xff5e,  // Fullwidth tilde
    0xff60,  // Halfwidth right parenthesis
    0xff63,  // Halfwidth right corner bracket
    0xff64,  // Halfwidth ideographic comma
    0xff65,  // Halfwidth katakana middle dot
    0xff67,  // Halfwidth small a
    0xff68,  // Halfwidth small i
    0xff69,  // Halfwidth small u
    0xff6a,  // Halfwidth small e
    0xff6b,  // Halfwidth small o
    0xff6c,  // Halfwidth small ya
    0xff6d,  // Halfwidth small yu
    0xff6e,  // Halfwidth small yo
    0xff70,  // Halfwidth prolonged sound mark
    0xff9e,  // Halfwidth voiced sound mark
    0xff9f,  // Halfwidth semi-voiced sound mark
};

constexpr std::array<uint32_t, 19> opening_codepoints = {
    0x0028,  // Left parenthesis
    0x005b,  // Left square bracket
    0x007b,  // Left curly bracket
    0x2018,  // Left single quotation mark
    0x201c,  // Left double quotation mark
    0x300a,  // Left double angle bracket
    0x300c,  // Left corner bracket
    0x300e,  // Left white corner bracket
    0x3010,  // Left black lenticular bracket
    0x3014,  // Left tortoise shell bracket
    0x3016,  // Left white lenticular bracket
    0x3018,  // Left white tortoise shell
    0x301a,  // Left tortoise shell bracket
    0x301d,  // Reversed double prime quotation mark
    0xff08,  // Fullwidth left parenthesis
    0xff3b,  // Fullwidth left square bracket
    0xff5b,  // Fullwidth left curly bracket
    0xff5f,  // Fullwidth parenthesis (double)
    0xff62,  // Halfwidth left corner bracket
};

// Determine the break prohibitions of the given character.
prh_brk get_prh_brk(unsigned int charcode) {
  // Katakana Phonetic Extensions and Small Kana Extension
  if ((charcode >= 0x31f0 && charcode <= 0x31ff) ||
      (charcode >= 0x1b130 && charcode <= 0x1b16f)) {
    return prh_brk::close;
  }
  if (std::find(closing_codepoints.begin(), closing_codepoints.end(),
                charcode) != closing_codepoints.end()) {
    return prh_brk::close;
  }
  if (std::find(opening_codepoints.begin(), opening_codepoints.end(),
                charcode) != opening_codepoints.end()) {
    return prh_brk::open;
  }
  return prh_brk::none;
}

// Normalize text before wrapping:
// - Paragraph breaks ("//" or "\n\n", along with adjacent whitespace and
//   consecutive paragraph breaks) are collapsed into a single '\n';
// - Single '\n' is dropped when surrounded by characters in breakable Unicode
//   blocks, and otherwise replaced with a space.
std::vector<unsigned int> normalize_text(const char* str, size_t len) {
  std::vector<unsigned int> result;
  result.reserve(len);
  const char* end = str + len;

  while (str < end) {
    unsigned int iCode = next_utf8_codepoint(str, end);

    if (!result.empty()) {
      if ((iCode == '\n' || iCode == '/') && result.back() == iCode) {
        result.pop_back();

        while (!result.empty() && is_utf8_whitespace(result.back())) {
          result.pop_back();
        }

        result.push_back('\n');

        while (str < end) {
          iCode = next_utf8_codepoint(str, end);
          if (!is_utf8_whitespace(iCode)) {
            result.push_back(iCode);
            break;
          }
        }

        continue;
      }

      if (result.back() == '\n') {
        if (result.size() >= 2 &&
            is_in_breakable_block(result[result.size() - 2]) &&
            is_in_breakable_block(iCode)) {
          result.pop_back();
        } else {
          result.back() = ' ';
        }
      }
    }

    result.push_back(iCode);
  }

  while (!result.empty() && is_utf8_whitespace(result.back())) {
    result.pop_back();
  }

  return result;
}

FT_Pos pixel_align(FT_Pos position) { return ((position + 63) >> 6) << 6; }

}  // namespace

text_layout freetype_font::draw_text_wrapped(render_target* pCanvas,
                                             const char* sMessage,
                                             size_t iMessageLength, float iX,
                                             float iY, int iWidth, int iMaxRows,
                                             int iSkipRows,
                                             text_alignment eAlign) const {
  text_layout oDrawArea = {};
  int iNumRows = 0;
  int iHandledRows = 0;

  if (!sMessage || sMessage[0] == '\0') {
    return oDrawArea;
  }

  // Keep text pixel aligned for readability
  iX = std::round(iX);
  iY = std::round(iY);

  // Calculate an index into the cache to use for this piece of text.
  size_t iHash = iMessageLength +
                 (static_cast<size_t>(iMaxRows) << (cache_size_log2 / 8)) +
                 (static_cast<size_t>(iSkipRows) << (cache_size_log2 / 4)) +
                 (static_cast<size_t>(iWidth) << (cache_size_log2 / 2)) +
                 (static_cast<size_t>(eAlign) << cache_size_log2);
  for (size_t i = 0; i < iMessageLength; ++i)
    iHash ^= (iHash << 5) + (iHash >> 2) + static_cast<size_t>(sMessage[i]);
  iHash &= (1 << cache_size_log2) - 1;

  cached_text* pEntry = cache + iHash;
  if (pEntry->message_length != iMessageLength || pEntry->width > iWidth ||
      (iWidth != INT_MAX && pEntry->width < iWidth) ||
      pEntry->alignment != eAlign || !pEntry->is_valid ||
      std::memcmp(pEntry->message, sMessage, iMessageLength) != 0) {
    // Cache entry does not match the message being drawn, so discard the
    // cache entry.
    free_texture(pEntry);
    delete[] pEntry->data;
    pEntry->data = nullptr;
    pEntry->is_valid = false;

    int width_before_shadow = iWidth;
    if (iWidth < INT_MAX && shadow_opts.enabled) {
      width_before_shadow -= abs(shadow_opts.offset_x);
    }

    // Set the entry metadata to that of the new message.
    if (iMessageLength > pEntry->message_buffer_length) {
      delete[] pEntry->message;
      pEntry->message = new char[iMessageLength];
      pEntry->message_buffer_length = iMessageLength;
    }
    std::memcpy(pEntry->message, sMessage, iMessageLength);
    pEntry->message_length = iMessageLength;
    pEntry->width = iWidth;
    pEntry->alignment = eAlign;

    // Split the message into lines, and determine the position within the
    // line for each character.
    std::vector<unsigned int> message =
        normalize_text(sMessage, iMessageLength);
    std::vector<std::pair<const unsigned int*, const unsigned int*>> vLines;
    std::vector<FT_Vector> vCharPositions(message.size());
    std::map<unsigned int, codepoint_glyph> mapGlyphs;
    vLines.reserve(2);

    FT_Vector ftvPen = {0, 0};
    FT_Bool bUseKerning = FT_HAS_KERNING(font_face);
    FT_UInt iPreviousGlyphIndex = 0;

    const unsigned int* sMessageCur = message.data();
    const unsigned int* sMessageEnd = sMessageCur + message.size();
    const unsigned int* sLineStart = sMessageCur;
    const unsigned int* sLineBreakPosition = sLineStart;

    unsigned int iPreviousCode = 0;
    bool bPreviousBreakable = false;
    prh_brk iPreviousPrhBrk = prh_brk::none;

    while (sMessageCur != sMessageEnd) {
      const unsigned int* sOldMessage = sMessageCur;
      unsigned int iCode = *sMessageCur;
      bool bIsNewLine = iCode == '\n';
      ++sMessageCur;

      codepoint_glyph& oGlyph = mapGlyphs[iCode];
      if (oGlyph.glyph == nullptr) {
        oGlyph.index = FT_Get_Char_Index(font_face, iCode);

        /* FT_Error iError = */
        FT_Load_Glyph(font_face, oGlyph.index, FT_LOAD_DEFAULT);
        // TODO: iError != FT_Err_Ok

        /* iError = */
        FT_Get_Glyph(font_face->glyph, &oGlyph.glyph);
        // TODO: iError != FT_Err_Ok

        oGlyph.metrics = font_face->glyph->metrics;
      }

      // Apply kerning
      if (bUseKerning && iPreviousGlyphIndex && oGlyph.index) {
        FT_Vector ftvKerning;
        FT_Get_Kerning(font_face, iPreviousGlyphIndex, oGlyph.index,
                       FT_KERNING_DEFAULT, &ftvKerning);
        ftvPen.x += ftvKerning.x;
        ftvPen.y += ftvKerning.y;
      }

      bool bCurrentBreakable = is_in_breakable_block(iCode);
      prh_brk iCurrentPrhBrk = get_prh_brk(iCode);
      // Breaks are allowed between the previous character and the current one
      // if:
      // 1. current is a space;
      // 2. previous or current belongs to a breakable Unicode block, unless:
      //    a) a prohibition is applied;
      //    b) previous is a space, so line won't break between space and the
      //       following character, causing a trailing space.
      if (iCode == ' ' ||
          ((bPreviousBreakable || bCurrentBreakable) &&
           !(iPreviousPrhBrk & prh_brk::open) &&
           !(iCurrentPrhBrk & prh_brk::close) && iPreviousCode != ' ')) {
        sLineBreakPosition = sOldMessage;
      }
      iPreviousCode = iCode;
      bPreviousBreakable = bCurrentBreakable;
      iPreviousPrhBrk = iCurrentPrhBrk;

      // Make an automatic line break if one is needed.
      long line_width_with_glyph =
          (ftvPen.x + oGlyph.metrics.horiBearingX + oGlyph.metrics.width + 63) /
          64;
      if (line_width_with_glyph >= width_before_shadow || bIsNewLine) {
        if (bIsNewLine) {
          sLineBreakPosition = sOldMessage;
        }
        ftvPen.x = ftvPen.y = 0;
        iPreviousGlyphIndex = 0;
        if (sLineStart != sLineBreakPosition) {
          // Only really save if we have skipped enough lines
          if (iHandledRows >= iSkipRows) {
            vLines.push_back(std::make_pair(sLineStart, sLineBreakPosition));
          }
          if (bIsNewLine) {
            if (iHandledRows + 1 >= iSkipRows) {
              vLines.push_back(
                  std::make_pair(sLineBreakPosition, sLineBreakPosition));
            }
            // skip \n
            ++sLineBreakPosition;
            iHandledRows++;
          }
          sMessageCur = sLineStart = sLineBreakPosition;
          // Skip leading white space on a line
          while (sMessageCur < sMessageEnd &&
                 (std::iswspace(*sMessageCur) ||
                  *sMessageCur == ideographic_space_codepoint)) {
            ++sMessageCur;
          }
        } else {
          if (iHandledRows >= iSkipRows) {
            vLines.push_back(std::make_pair(sLineStart, sOldMessage));
          }
          if (bIsNewLine) {
            sLineStart = sLineBreakPosition = sMessageCur;
          } else {
            sMessageCur = sLineStart = sLineBreakPosition = sOldMessage;
          }
        }
        iHandledRows++;
        continue;
      }

      // Save (unless we are skipping lines) and advance the pen.
      if (iHandledRows >= iSkipRows) {
        vCharPositions[sOldMessage - message.data()] = ftvPen;
      }

      iPreviousGlyphIndex = oGlyph.index;
      ftvPen.x += oGlyph.metrics.horiAdvance;
    }
    if (sLineStart != sMessageEnd)
      vLines.push_back(std::make_pair(sLineStart, sMessageEnd));

    // Finalise the position of each character (alignment might change X,
    // and baseline / lines will change Y), and calculate overall height
    // and widest line.
    FT_Pos iPriorLinesHeight = 0;
    FT_Pos iLineWidth = 0, iAlignDelta = 0, iWidestLine = 0;
    const FT_Pos iLineSpacing = 2 << 6;
    codepoint_glyph& oGlyph = mapGlyphs['l'];
    FT_Pos iBearingY = oGlyph.metrics.horiBearingY;
    FT_Pos iNormalLineHeight = oGlyph.metrics.height - iBearingY;

    iBearingY = pixel_align(iBearingY);
    iNormalLineHeight += iBearingY;
    iNormalLineHeight += iLineSpacing;

    iNormalLineHeight = pixel_align(iNormalLineHeight);

    for (auto itr = vLines.begin(); itr != vLines.end() && iNumRows < iMaxRows;
         ++itr) {
      // Calculate the X change resulting from alignment.
      if (itr->first != itr->second) {
        const unsigned int* sLastChar = itr->second - 1;
        codepoint_glyph& oLastGlyph = mapGlyphs[*sLastChar];
        iLineWidth = vCharPositions[sLastChar - message.data()].x +
                     oLastGlyph.metrics.horiBearingX + oLastGlyph.metrics.width;
      } else {
        iLineWidth = 0;
      }
      if ((iLineWidth >> 6) < iWidth && eAlign != text_alignment::left) {
        iAlignDelta =
            ((iWidth * 64 - iLineWidth) * static_cast<int>(eAlign)) / 2;
      }
      if (iLineWidth > iWidestLine) iWidestLine = iLineWidth;

      // Calculate the line height and baseline position.
      FT_Pos iLineHeight = 0;
      FT_Pos iBaselinePos = 0;
      for (const unsigned int* s = itr->first; s < itr->second; ++s) {
        codepoint_glyph& oGlyph = mapGlyphs[*s];
        FT_Pos iBearingY = oGlyph.metrics.horiBearingY;
        FT_Pos iCoBearingY = oGlyph.metrics.height - iBearingY;
        if (iBearingY > iBaselinePos) iBaselinePos = iBearingY;
        if (iCoBearingY > iLineHeight) iLineHeight = iCoBearingY;
      }

      iBaselinePos = pixel_align(iBaselinePos);
      iLineHeight += iBaselinePos;
      iLineHeight += iLineSpacing;
      iLineHeight = pixel_align(iLineHeight);

      iNormalLineHeight = std::max(iNormalLineHeight, iLineHeight);

      // Apply the character position changes.
      for (const unsigned int* s = itr->first; s < itr->second; ++s) {
        FT_Vector& ftvPos = vCharPositions[s - message.data()];
        ftvPos.x += iAlignDelta;
        ftvPos.y += iBaselinePos + iPriorLinesHeight;
      }
      // Empty lines is a special case
      if (itr->first == itr->second) {
        iPriorLinesHeight += iNormalLineHeight;
      } else {
        iPriorLinesHeight += iLineHeight;
      }
      iNumRows++;
    }
    if (iPriorLinesHeight > 0) iPriorLinesHeight -= iLineSpacing;
    pEntry->height = static_cast<int>(1 + (iPriorLinesHeight >> 6));
    pEntry->widest_line_width = static_cast<int>(1 + (iWidestLine >> 6));
    if (shadow_opts.enabled) {
      pEntry->widest_line_width += std::abs(shadow_opts.offset_x);
      pEntry->height += std::abs(shadow_opts.offset_y);
    }
    if (iWidth == INT_MAX) pEntry->width = pEntry->widest_line_width;
    pEntry->row_count = iNumRows;
    pEntry->last_x = 1 + (static_cast<int>(iLineWidth + iAlignDelta) >> 6);

    // Get a bitmap for each glyph.
    bool bIsMonochrome = is_monochrome();
    FT_Render_Mode eRenderMode =
        bIsMonochrome ? FT_RENDER_MODE_MONO : FT_RENDER_MODE_NORMAL;
    for (auto itr = mapGlyphs.begin(), itrEnd = mapGlyphs.end(); itr != itrEnd;
         ++itr) {
      FT_Glyph_To_Bitmap(&itr->second.glyph, eRenderMode, nullptr, 1);
    }

    // Prepare a canvas for rendering.
    pEntry->data = new uint8_t[pEntry->width * pEntry->height];
    std::memset(pEntry->data, 0, pEntry->width * pEntry->height);

    int iDrawnLines = 0;
    // Render each character to the canvas.
    for (auto itr = vLines.begin();
         itr != vLines.end() && iDrawnLines < iMaxRows + iSkipRows; ++itr) {
      iDrawnLines++;
      for (const unsigned int* s = itr->first; s < itr->second; ++s) {
        FT_Vector& ftvPos = vCharPositions[s - message.data()];
        unsigned int iCode = *s;
        FT_BitmapGlyph pGlyph =
            reinterpret_cast<FT_BitmapGlyph>(mapGlyphs[iCode].glyph);
        FT_Pos x = pGlyph->left + (ftvPos.x >> 6);
        FT_Pos y = (ftvPos.y >> 6) - pGlyph->top;
        // We may have asked for grayscale but been given monochrome,
        // hence use the bitmap's pixel_mode rather than bIsMonochrome.
        switch (pGlyph->bitmap.pixel_mode) {
          case FT_PIXEL_MODE_GRAY:
            render_gray(pEntry, &pGlyph->bitmap, x, y);
            break;
          case FT_PIXEL_MODE_MONO:
            render_mono(pEntry, &pGlyph->bitmap, x, y);
            break;
        }
      }
    }

    // Free all glyphs.
    for (auto itr = mapGlyphs.begin(); itr != mapGlyphs.end(); ++itr) {
      FT_Done_Glyph(itr->second.glyph);
    }

    pEntry->is_valid = true;
  }

  if (pCanvas != nullptr) {
    if (pEntry->texture == nullptr) {
      make_texture(pCanvas, pEntry);
    }
    draw_texture(pCanvas, pEntry, iX, iY);
  }
  oDrawArea.width = pEntry->widest_line_width;
  oDrawArea.end_x = static_cast<int>(iX) + pEntry->last_x;
  oDrawArea.end_y = static_cast<int>(iY) + pEntry->height;
  oDrawArea.row_count = pEntry->row_count;
  return oDrawArea;
}

// In theory, the renderers should only be invoked with coordinates which end
// up within the canvas being rendered to. In practice, this might not happen,
// at which point the following line can be removed.
// #define TRUST_RENDER_COORDS

void freetype_font::render_mono(cached_text* pCacheEntry, FT_Bitmap* pBitmap,
                                FT_Pos x, FT_Pos y) const {
  uint8_t* pOutRow = pCacheEntry->data + y * pCacheEntry->width + x;
  uint8_t* pInRow = pBitmap->buffer;
  int rows = static_cast<int>(pBitmap->rows);
  int width = static_cast<int>(pBitmap->width);
  for (int iY = 0; iY < rows;
       ++iY, pOutRow += pCacheEntry->width, pInRow += pBitmap->pitch) {
#ifndef TRUST_RENDER_COORDS
    if (y + iY < 0) continue;
    if (y + iY >= pCacheEntry->height) break;
#endif
    uint8_t *pIn = pInRow, *pOut = pOutRow;
    uint8_t iMask = 0x80;
    for (int iX = 0; iX < width; ++iX, ++pOut) {
#ifndef TRUST_RENDER_COORDS
      if (x + iX < 0) continue;
      if (x + iX >= pCacheEntry->width) break;
#endif
      if (*pIn & iMask) *pOut = 0xFF;
      iMask = static_cast<uint8_t>(iMask / 2);
      if (iMask == 0) {
        iMask = 0x80;
        ++pIn;
      }
    }
  }
}

void freetype_font::render_gray(cached_text* pCacheEntry, FT_Bitmap* pBitmap,
                                FT_Pos x, FT_Pos y) const {
  uint8_t* pOutRow = pCacheEntry->data + y * pCacheEntry->width + x;
  uint8_t* pInRow = pBitmap->buffer;
  int rows = static_cast<int>(pBitmap->rows);
  int width = static_cast<int>(pBitmap->width);
  for (int iY = 0; iY < rows;
       ++iY, pOutRow += pCacheEntry->width, pInRow += pBitmap->pitch) {
#ifndef TRUST_RENDER_COORDS
    if (y + iY < 0) continue;
    if (y + iY >= pCacheEntry->height) break;
#endif
    uint8_t *pIn = pInRow, *pOut = pOutRow;
    for (int iX = 0; iX < width; ++iX, ++pIn, ++pOut) {
#ifndef TRUST_RENDER_COORDS
      if (x + iX < 0) continue;
      if (x + iX >= pCacheEntry->width) break;
#endif
      unsigned int iIn = *pIn;
      unsigned int iOut = *pOut;
      uint8_t cMerged = static_cast<uint8_t>(iIn + iOut - (iIn * iOut) / 255);
      *pOut = cMerged;
    }
  }
}
