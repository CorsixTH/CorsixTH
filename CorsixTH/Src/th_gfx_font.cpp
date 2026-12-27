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
#include <utility>
#include <vector>

#include "th_gfx.h"
#include "th_gfx_textlayout.h"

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

glyph_metrics bitmap_font::get_glyph_metrics(unsigned int cp) const {
  if (sheet == nullptr) {
    return {};
  }

  constexpr unsigned int first_ascii = 31;
  unsigned int font_cp = unicode_to_font_character(cp, character_set);
  // Characters which the codepage has no glyph for are mapped to '?', which
  // is not a real glyph of the character: report it as not covered, so a
  // font chain falls through to the next font, which may cover it.
  if (font_cp == '?' && cp != '?') {
    return {};
  }
  if (font_cp < first_ascii ||
      font_cp >= first_ascii + sheet->get_sprite_count()) {
    return {};
  }

  int width;
  int height;
  sheet->get_sprite_size_unchecked(font_cp - first_ascii, &width, &height);

  return {font_cp - first_ascii + 1,
          (width * scale_factor) << 6,
          (height * scale_factor) << 6,
          0,
          (height * scale_factor) << 6,
          ((width + letter_spacing) * scale_factor) << 6};
}

std::pair<int, int> bitmap_font::get_glyph_kerning(uint32_t left,
                                                   uint32_t right) const {
  return {(letter_spacing * scale_factor) << 6, 0};
}

std::pair<int, int> bitmap_font::get_glyph_extent(uint32_t index) const {
  if (sheet == nullptr || index == 0) {
    return {};
  }

  int width;
  int height;
  sheet->get_sprite_size_unchecked(index - 1, &width, &height);
  height *= scale_factor;
  return {height << 6, 0};
}

int bitmap_font::get_line_spacing() const {
  return (line_spacing * scale_factor) << 6;
}

text_layout bitmap_font::get_text_dimensions(const char* sMessage,
                                             size_t iMessageLength,
                                             int iMaxWidth) const {
  return draw_text_wrapped(nullptr, sMessage, iMessageLength, 0, 0, iMaxWidth,
                           INT_MAX, 0);
}

void bitmap_font::draw_text(render_target* pCanvas, const char* sMessage,
                            size_t iMessageLength, float iX, float iY) const {
  draw_text_wrapped(pCanvas, sMessage, iMessageLength, iX, iY, INT_MAX);
}

text_layout bitmap_font::draw_text_wrapped(render_target* pCanvas,
                                           const char* sMessage,
                                           size_t iMessageLength, float iX,
                                           float iY, int iWidth, int iMaxRows,
                                           int iSkipRows,
                                           text_alignment eAlign) const {
  text_layout oDrawArea = {};
  if (iMessageLength != 0 && sheet != nullptr) {
    // Keep text pixel aligned for readability
    iX = std::round(iX);
    iY = std::round(iY);

    // Convert to FreeType metrics
    iWidth = iWidth > ft_max_width ? INT_MAX : iWidth << 6;

    int scaled_line_spacing = (line_spacing * scale_factor) << 6;

    // Split the message into lines, and determine the position within the
    // line for each character.
    glyph_text oLines =
        layout_text(*this, std::string_view(sMessage, iMessageLength), iWidth);

    int iLineWidth = 0, iAlignDelta = 0, iWidestLine = 0;
    int iLineTop = 0;
    int iNormalLineHeight = 0;

    for (int i = iSkipRows; i < oLines.size() && i < iSkipRows + iMaxRows;
         ++i) {
      const auto& oLine = oLines[i];

      int iLineHeight = 0;
      iLineWidth = 0;
      int iRunX = 0;
      for (const auto& oRun : oLine) {
        for (const auto& oGlyphPos : oRun.glyphs) {
          if (oGlyphPos.index == 0) {
            continue;
          }

          int iCharWidth = 0;
          int iCharHeight = 0;
          sheet->get_sprite_size_unchecked(oGlyphPos.index - 1, &iCharWidth,
                                           &iCharHeight);
          iCharHeight = (iCharHeight * scale_factor) << 6;
          if (iCharHeight > iLineHeight) iLineHeight = iCharHeight;
          iLineWidth = iRunX + oGlyphPos.x +
                       (((iCharWidth + letter_spacing) * scale_factor) << 6);
        }
        iRunX += oRun.x_advance;
      }

      iAlignDelta = 0;
      if (iLineWidth < iWidth && eAlign != text_alignment::left) {
        iAlignDelta = ((iWidth - iLineWidth) * static_cast<int>(eAlign)) / 2;
      }

      if (iLineWidth > iWidestLine) iWidestLine = iLineWidth;

      // Empty lines is a special case
      if (oLine.empty()) {
        iLineHeight = iNormalLineHeight;
      } else {
        iNormalLineHeight = std::max(iNormalLineHeight, iLineHeight);
      }

      if (pCanvas) {
        pCanvas->start_nonoverlapping_draws();
        int iRunX = 0;
        for (const auto& oRun : oLine) {
          for (const auto& oGlyphPos : oRun.glyphs) {
            if (oGlyphPos.index == 0) {
              continue;
            }

            sheet->draw_sprite(pCanvas, oGlyphPos.index - 1,
                               iX + ((iAlignDelta + iRunX + oGlyphPos.x) >> 6),
                               iY + ((iLineTop + oGlyphPos.y) >> 6),
                               thdf_nearest, 0, animation_effect::none,
                               scale_factor);
          }
          iRunX += oRun.x_advance;
        }
        pCanvas->finish_nonoverlapping_draws();
      }

      iLineTop += iLineHeight + scaled_line_spacing;
      oDrawArea.row_count++;
    }

    oDrawArea.width = iWidestLine >> 6;
    oDrawArea.end_x = (iLineWidth + iAlignDelta) >> 6;
    oDrawArea.end_y = iLineTop >> 6;
  }
  oDrawArea.end_x = iX + oDrawArea.end_x;
  oDrawArea.end_y = iY + oDrawArea.end_y;
  return oDrawArea;
}

void bitmap_font::draw_glyph_runs(render_target* pCanvas, const glyph_run& oRun,
                                  float iX, float iY) const {
  if (sheet == nullptr || oRun.glyphs.empty()) {
    return;
  }

  // Keep text pixel aligned for readability
  iX = std::round(iX);
  iY = std::round(iY);

  pCanvas->start_nonoverlapping_draws();
  for (const auto& oGlyphPos : oRun.glyphs) {
    sheet->draw_sprite(pCanvas, oGlyphPos.index - 1, iX + (oGlyphPos.x >> 6),
                       iY + (oGlyphPos.y >> 6), thdf_nearest, 0,
                       animation_effect::none, scale_factor);
  }
  pCanvas->finish_nonoverlapping_draws();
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
  // Must be destroyed before FT_Done_Face.
  glyph_cache.clear();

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
  ++cache_generation;
  glyph_cache.clear();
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

void freetype_font::set_language(const char* lang) {
  if (lang == nullptr) {
    lang = "";
  }
  if (language == lang) {
    return;
  }
  language = lang;
  clear_cache();
}

freetype_font::cached_glyph::cached_glyph(cached_glyph&& o) noexcept
    : glyph(o.glyph), metrics(o.metrics) {
  o.glyph = nullptr;
}

freetype_font::cached_glyph::~cached_glyph() {
  if (glyph != nullptr) {
    FT_Done_Glyph(glyph);
  }
}

freetype_font::cached_glyph& freetype_font::cached_glyph::operator=(
    cached_glyph&& o) noexcept {
  glyph = o.glyph;
  metrics = o.metrics;
  o.glyph = nullptr;
  return *this;
}

const freetype_font::cached_glyph& freetype_font::get_glyph(
    FT_UInt index) const {
  auto it = glyph_cache.find(index);
  if (it != glyph_cache.end()) {
    return it->second;
  }

  static const cached_glyph no_glyph{};
  FT_Error ft_err;
  ft_err = FT_Load_Glyph(font_face, index, FT_LOAD_DEFAULT);
  if (ft_err != FT_Err_Ok) {
    return no_glyph;
  }

  cached_glyph glyph;
  ft_err = FT_Get_Glyph(font_face->glyph, &glyph.glyph);
  if (ft_err != FT_Err_Ok) {
    return no_glyph;
  }
  glyph.metrics = font_face->glyph->metrics;

  // Get a bitmap for each glyph.
  FT_Render_Mode mode =
      is_monochrome() ? FT_RENDER_MODE_MONO : FT_RENDER_MODE_NORMAL;
  FT_Glyph_To_Bitmap(&glyph.glyph, mode, nullptr, 1);

  return glyph_cache.emplace(index, std::move(glyph)).first->second;
}

glyph_metrics freetype_font::get_glyph_metrics(unsigned int cp) const {
  FT_UInt index = FT_Get_Char_Index(font_face, cp);
  const cached_glyph& glyph = get_glyph(index);
  const FT_Glyph_Metrics& metrics = glyph.metrics;
  return {static_cast<uint32_t>(index),
          static_cast<int>(metrics.width),
          static_cast<int>(metrics.height),
          static_cast<int>(metrics.horiBearingX),
          static_cast<int>(metrics.horiBearingY),
          static_cast<int>(metrics.horiAdvance)};
}

std::pair<int, int> freetype_font::get_glyph_kerning(uint32_t left,
                                                     uint32_t right) const {
  if (!FT_HAS_KERNING(font_face)) {
    return {0, 0};
  }

  FT_Vector kerning;
  FT_Get_Kerning(font_face, left, right, FT_KERNING_DEFAULT, &kerning);
  return {static_cast<int>(kerning.x), static_cast<int>(kerning.y)};
}

std::pair<int, int> freetype_font::get_glyph_extent(uint32_t index) const {
  const cached_glyph& glyph = get_glyph(index);
  const FT_Glyph_Metrics& metrics = glyph.metrics;
  int ascent = static_cast<int>(metrics.horiBearingY);
  return {ascent, static_cast<int>(metrics.height) - ascent};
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

    // Convert to FreeType metrics
    iWidth = iWidth > ft_max_width ? INT_MAX : iWidth << 6;

    int width_before_shadow = iWidth;
    if (iWidth < INT_MAX && shadow_opts.enabled) {
      width_before_shadow -= abs(shadow_opts.offset_x) << 6;
    }

    // Set the entry metadata to that of the new message.
    if (iMessageLength > pEntry->message_buffer_length) {
      delete[] pEntry->message;
      pEntry->message = new char[iMessageLength];
      pEntry->message_buffer_length = iMessageLength;
    }
    std::memcpy(pEntry->message, sMessage, iMessageLength);
    pEntry->message_length = iMessageLength;
    pEntry->width = iWidth >> 6;
    pEntry->alignment = eAlign;

    // Split the message into lines, and determine the position within the
    // line for each character.
    glyph_text oLines = layout_text(
        *this, std::string_view(sMessage, iMessageLength), width_before_shadow);

    // Finalise the position of each character (alignment might change X,
    // and baseline / lines will change Y), and calculate overall height
    // and widest line.
    FT_Pos iPriorLinesHeight = 0;
    FT_Pos iLineWidth = 0, iAlignDelta = 0, iWidestLine = 0;
    const FT_Pos iLineSpacing = 2 << 6;
    const cached_glyph& oGlyph = get_glyph(FT_Get_Char_Index(font_face, 'l'));
    FT_Pos iBearingY = oGlyph.metrics.horiBearingY;
    FT_Pos iNormalLineHeight = oGlyph.metrics.height - iBearingY;

    iBearingY = pixel_align(iBearingY);
    iNormalLineHeight += iBearingY;
    iNormalLineHeight += iLineSpacing;

    iNormalLineHeight = pixel_align(iNormalLineHeight);

    std::vector<std::pair<int, int>> vOffsets;
    vOffsets.reserve(oLines.size());

    for (int i = iSkipRows; i < oLines.size() && i < iSkipRows + iMaxRows;
         ++i) {
      const auto& oLine = oLines[i];

      // Calculate the X change resulting from alignment.
      iLineWidth = 0;
      for (const auto& oRun : oLine) {
        iLineWidth += oRun.x_advance;
      }
      iAlignDelta = 0;
      if (iLineWidth < iWidth && eAlign != text_alignment::left) {
        iAlignDelta = ((iWidth - iLineWidth) * static_cast<int>(eAlign)) / 2;
      }
      if (iLineWidth > iWidestLine) iWidestLine = iLineWidth;

      // Calculate the line height and baseline position.
      FT_Pos iLineHeight = 0;
      FT_Pos iBaselinePos = 0;
      for (const auto& oRun : oLine) {
        for (const auto& oGlyphPos : oRun.glyphs) {
          const cached_glyph& oGlyph = get_glyph(oGlyphPos.index);
          FT_Pos iBearingY = oGlyph.metrics.horiBearingY;
          FT_Pos iCoBearingY = oGlyph.metrics.height - iBearingY;
          if (iBearingY > iBaselinePos) iBaselinePos = iBearingY;
          if (iCoBearingY > iLineHeight) iLineHeight = iCoBearingY;
        }
      }

      iBaselinePos = pixel_align(iBaselinePos);
      iLineHeight += iBaselinePos;
      iLineHeight += iLineSpacing;
      iLineHeight = pixel_align(iLineHeight);

      iNormalLineHeight = std::max(iNormalLineHeight, iLineHeight);

      // Save the character position changes.
      vOffsets.push_back({iAlignDelta, iPriorLinesHeight + iBaselinePos});
      // Empty lines is a special case
      if (oLine.empty()) {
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

    // Prepare a canvas for rendering.
    pEntry->data = new uint8_t[pEntry->width * pEntry->height];
    std::memset(pEntry->data, 0, pEntry->width * pEntry->height);

    // Render each character to the canvas.
    for (int i = 0; i < vOffsets.size(); ++i) {
      const auto& oOffset = vOffsets[i];
      FT_Pos iRunX = 0;
      for (const auto& oRun : oLines[iSkipRows + i]) {
        for (const auto& oGlyphPos : oRun.glyphs) {
          const auto& oGlyphData = get_glyph(oGlyphPos.index);
          FT_BitmapGlyph pGlyph =
              reinterpret_cast<FT_BitmapGlyph>(oGlyphData.glyph);
          FT_Pos x =
              pGlyph->left + ((oOffset.first + iRunX + oGlyphPos.x) >> 6);
          FT_Pos y = ((oOffset.second + oGlyphPos.y) >> 6) - pGlyph->top;
          // We may have asked for grayscale but been given monochrome,
          // hence use the bitmap's pixel_mode to pick a renderer.
          switch (pGlyph->bitmap.pixel_mode) {
            case FT_PIXEL_MODE_GRAY:
              render_gray(pEntry, &pGlyph->bitmap, x, y);
              break;
            case FT_PIXEL_MODE_MONO:
              render_mono(pEntry, &pGlyph->bitmap, x, y);
              break;
          }
        }
        iRunX += oRun.x_advance;
      }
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

void freetype_font::draw_glyph_runs(render_target* pCanvas,
                                    const glyph_run& oRun, float iX, float iY,
                                    run_texture_cache& oCache) const {
  cached_text* pEntry = &oCache.entry;
  if (!pEntry->is_valid || oCache.ft != this ||
      oCache.generation != cache_generation ||
      oCache.run.glyphs != oRun.glyphs) {
    // Cache entry does not match the glyphs being drawn, so discard the
    // cache entry.
    free_texture(pEntry);
    delete[] pEntry->data;
    pEntry->data = nullptr;
    pEntry->is_valid = false;
    oCache.ft = this;
    oCache.generation = cache_generation;
    oCache.run = oRun;

    // Determine the extents of the glyphs.
    FT_Pos iMinX = 0;
    FT_Pos iMinY = 0;
    FT_Pos iMaxX = 0;
    FT_Pos iMaxY = 0;
    for (const auto& oGlyphPos : oRun.glyphs) {
      const cached_glyph& oGlyph = get_glyph(oGlyphPos.index);
      FT_BitmapGlyph pGlyph = reinterpret_cast<FT_BitmapGlyph>(oGlyph.glyph);
      if (pGlyph->bitmap.pixel_mode != FT_PIXEL_MODE_GRAY &&
          pGlyph->bitmap.pixel_mode != FT_PIXEL_MODE_MONO) {
        continue;
      }
      FT_Pos iX0 = pGlyph->left + (oGlyphPos.x >> 6);
      FT_Pos iY0 = (oGlyphPos.y >> 6) - pGlyph->top;
      if (iX0 < iMinX) iMinX = iX0;
      if (iY0 < iMinY) iMinY = iY0;
      if (iX0 + static_cast<FT_Pos>(pGlyph->bitmap.width) > iMaxX) {
        iMaxX = iX0 + pGlyph->bitmap.width;
      }
      if (iY0 + static_cast<FT_Pos>(pGlyph->bitmap.rows) > iMaxY) {
        iMaxY = iY0 + pGlyph->bitmap.rows;
      }
    }

    pEntry->width = static_cast<int>(iMaxX - iMinX) + 1;
    pEntry->height = static_cast<int>(iMaxY - iMinY) + 1;
    if (shadow_opts.enabled) {
      pEntry->width += std::abs(shadow_opts.offset_x);
      pEntry->height += std::abs(shadow_opts.offset_y);
    }

    // Prepare a canvas for rendering.
    pEntry->data = new uint8_t[pEntry->width * pEntry->height];
    std::memset(pEntry->data, 0,
                static_cast<size_t>(pEntry->width) * pEntry->height);

    // Render each character to the canvas.
    for (const auto& oGlyphPos : oRun.glyphs) {
      const cached_glyph& oGlyph = get_glyph(oGlyphPos.index);
      FT_BitmapGlyph pGlyph = reinterpret_cast<FT_BitmapGlyph>(oGlyph.glyph);
      FT_Pos x = pGlyph->left + (oGlyphPos.x >> 6) - iMinX;
      FT_Pos y = (oGlyphPos.y >> 6) - pGlyph->top - iMinY;
      // We may have asked for grayscale but been given monochrome,
      // hence use the bitmap's pixel_mode to pick a renderer.
      switch (pGlyph->bitmap.pixel_mode) {
        case FT_PIXEL_MODE_GRAY:
          render_gray(pEntry, &pGlyph->bitmap, x, y);
          break;
        case FT_PIXEL_MODE_MONO:
          render_mono(pEntry, &pGlyph->bitmap, x, y);
          break;
      }
    }

    pEntry->is_valid = true;
  }

  if (pCanvas != nullptr) {
    if (pEntry->texture == nullptr) {
      make_texture(pCanvas, pEntry);
    }
    draw_texture(pCanvas, pEntry, iX, iY);
  }
}

void freetype_font::free_run_texture(run_texture_cache& oCache) const {
  free_texture(&oCache.entry);
  delete[] oCache.entry.data;
  oCache.entry.data = nullptr;
  oCache.entry.is_valid = false;
  oCache.ft = nullptr;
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

font_chain::~font_chain() {
  // The run cache holds a texture made by the font which drew it, which is
  // not owned by the chain but must outlive the cache.
  if (run_cache.ft != nullptr) {
    static_cast<const freetype_font*>(run_cache.ft)
        ->free_run_texture(run_cache);
  }
}

const font* font_chain::get_covering_font(unsigned int cp) const {
  for (const font* pMember : members) {
    if (pMember->get_glyph_metrics(cp).index != 0) {
      return pMember;
    }
  }
  return nullptr;
}

const font& font_chain::get_font(std::string_view sv) const {
  for (size_t i = 0; i < sv.size();) {
    auto [cp, seq_len] = next_utf8_codepoint(sv.substr(i));
    const font* pMember = get_covering_font(cp);
    if (pMember != nullptr) {
      return *pMember;
    }
    i += seq_len;
  }
  return *members.front();
}

void font_chain::add_font(font* pFont) {
  if (pFont == nullptr) {
    return;
  }
  if (language.empty()) {
    language = pFont->get_language();
  }
  members.push_back(pFont);
}

void font_chain::set_language(const char* lang) {
  font_selector::set_language(lang);
  for (font* pMember : members) {
    pMember->set_language(lang);
  }
}

int font_chain::get_line_spacing() const {
  if (members.empty()) {
    return font::get_line_spacing();
  }
  return members.front()->get_line_spacing();
}

glyph_metrics font_chain::get_glyph_metrics(unsigned int cp) const {
  const font* pMember = get_covering_font(cp);
  if (pMember == nullptr) {
    return {};
  }
  return pMember->get_glyph_metrics(cp);
}

text_layout font_chain::get_text_dimensions(const char* sMessage,
                                            size_t iMessageLength,
                                            int iMaxWidth) const {
  return draw_text_wrapped(nullptr, sMessage, iMessageLength, 0, 0, iMaxWidth,
                           INT_MAX, 0);
}

void font_chain::draw_text(render_target* pCanvas, const char* sMessage,
                           size_t iMessageLength, float iX, float iY) const {
  draw_text_wrapped(pCanvas, sMessage, iMessageLength, iX, iY, INT_MAX);
}

text_layout font_chain::draw_text_wrapped(render_target* pCanvas,
                                          const char* sMessage,
                                          size_t iMessageLength, float iX,
                                          float iY, int iWidth, int iMaxRows,
                                          int iSkipRows,
                                          text_alignment eAlign) const {
  text_layout oDrawArea{};
  if (members.empty() || !sMessage || sMessage[0] == '\0') {
    return oDrawArea;
  }

  // Keep text pixel aligned for readability
  iX = std::round(iX);
  iY = std::round(iY);

  // Convert to FreeType metrics
  iWidth = iWidth > ft_max_width ? INT_MAX : iWidth << 6;

  // Split the message into lines of positioned glyphs.
  glyph_text oLines =
      layout_text(*this, std::string_view(sMessage, iMessageLength), iWidth);

  const int iLineSpacing = get_line_spacing();

  // Calculate the height of a normal line from the primary font.
  FT_Pos iNormalLineHeight = 0;
  {
    glyph_metrics oMetrics = members.front()->get_glyph_metrics('l');
    if (oMetrics.index != 0) {
      auto [iAscent, iDescent] =
          members.front()->get_glyph_extent(oMetrics.index);
      iNormalLineHeight =
          pixel_align(iDescent + pixel_align(iAscent)) + iLineSpacing;
      iNormalLineHeight = pixel_align(iNormalLineHeight);
    }
  }

  // The glyphs to draw, grouped by the font which provides them, with
  // positions relative to the text origin.
  struct draw_runs {
    const font* pFont;
    glyph_run run;
  };
  std::vector<draw_runs> oDraws;

  FT_Pos iLineTop = 0;
  FT_Pos iLineWidth = 0, iAlignDelta = 0, iWidestLine = 0;
  int iNumRows = 0;

  for (int i = iSkipRows;
       i < static_cast<int>(oLines.size()) && i < iSkipRows + iMaxRows; ++i) {
    const auto& oLine = oLines[i];

    // Calculate the X change resulting from alignment.
    iLineWidth = 0;
    for (const auto& oRun : oLine) {
      iLineWidth += oRun.x_advance;
    }
    iAlignDelta = 0;
    if (iLineWidth < iWidth && eAlign != text_alignment::left) {
      iAlignDelta = ((iWidth - iLineWidth) * static_cast<int>(eAlign)) / 2;
    }
    if (iLineWidth > iWidestLine) iWidestLine = iLineWidth;

    // Calculate the line height and baseline position across the fonts of
    // the individual runs.
    FT_Pos iMaxAscent = 0;
    FT_Pos iMaxDescent = 0;
    for (const auto& oRun : oLine) {
      for (const auto& oGlyphPos : oRun.glyphs) {
        auto [iAscent, iDescent] = oRun.ft->get_glyph_extent(oGlyphPos.index);
        if (iAscent > iMaxAscent) iMaxAscent = iAscent;
        if (iDescent > iMaxDescent) iMaxDescent = iDescent;
      }
    }

    FT_Pos iBaselinePos = pixel_align(iMaxAscent);
    FT_Pos iLineHeight = pixel_align(iMaxDescent + iBaselinePos);
    iLineHeight += iLineSpacing;
    iLineHeight = pixel_align(iLineHeight);

    iNormalLineHeight = std::max(iNormalLineHeight, iLineHeight);

    // Empty lines are a special case
    if (oLine.empty()) {
      iLineTop += iNormalLineHeight;
    } else {
      // Fold the positioned glyphs of each run into the entry of its font.
      int iRunX = 0;
      for (const auto& oRun : oLine) {
        size_t uDraw = oDraws.size();
        for (size_t j = 0; j < oDraws.size(); ++j) {
          if (oDraws[j].pFont == oRun.ft) {
            uDraw = j;
            break;
          }
        }
        if (uDraw == oDraws.size()) {
          oDraws.push_back({oRun.ft, {}});
        }
        draw_runs& oDraw = oDraws[uDraw];

        const int iXBase = static_cast<int>(iAlignDelta) + iRunX;
        const int iYBase = static_cast<int>(iLineTop + iBaselinePos);
        // Sprites of a bitmap font are drawn by their top-left corner, so
        // shift them down from the baseline by their ascent.
        const bitmap_font* pBitmapOwner =
            dynamic_cast<const bitmap_font*>(oRun.ft);
        for (const auto& oGlyphPos : oRun.glyphs) {
          int iY = iYBase + oGlyphPos.y;
          if (pBitmapOwner != nullptr) {
            iY -= pBitmapOwner->get_glyph_extent(oGlyphPos.index).first;
          }
          oDraw.run.glyphs.push_back(
              {oGlyphPos.index, iXBase + oGlyphPos.x, iY});
        }
        iRunX += oRun.x_advance;
      }
      iLineTop += iLineHeight;
    }
    iNumRows++;
  }
  if (iLineTop > 0) iLineTop -= iLineSpacing;

  for (auto& oDraw : oDraws) {
    if (const freetype_font* pTtf =
            dynamic_cast<const freetype_font*>(oDraw.pFont)) {
      pTtf->draw_glyph_runs(pCanvas, oDraw.run, iX, iY, run_cache);
    } else if (const bitmap_font* pBitmap =
                   dynamic_cast<const bitmap_font*>(oDraw.pFont)) {
      pBitmap->draw_glyph_runs(pCanvas, oDraw.run, iX, iY);
    }
  }

  oDrawArea.width = static_cast<int>(1 + (iWidestLine >> 6));
  oDrawArea.end_x = static_cast<int>(iX) +
                    static_cast<int>(1 + ((iLineWidth + iAlignDelta) >> 6));
  oDrawArea.end_y =
      static_cast<int>(iY) + static_cast<int>(1 + (iLineTop >> 6));
  oDrawArea.row_count = iNumRows;
  return oDrawArea;
}
