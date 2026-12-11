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

//! @file
//! Text layout: normalization, shaping (HarfBuzz) and line breaking (ICU).
//!
//! The structure follows the OpenTTD layouter: the message is itemized into
//! runs by bidi embedding level, each run is shaped with HarfBuzz, and lines
//! are cut at ICU line break opportunities when a run overflows the width.
//! Contrary to OpenTTD, a line's runs are re-shaped for their visible extent
//! instead of being carried over with partial-run bookkeeping, and the
//! whole-message line cache stays in the per-font cached_text entries of
//! freetype_font (which cache the rasterized result, not the runs).
//!
//! When built without ICU (WITH_ICU_LAYOUTER undefined), the message is a
//! single left-to-right run and lines break after whitespace runs only;
//! if no whitespace fits into the width, the line is cut at a whole
//! character. HarfBuzz shaping is always used.

#include "th_gfx_layout.h"

#include <ft2build.h>  // IWYU pragma: keep
// IWYU pragma: no_include "freetype/config/ftheader.h"

#include <hb-ft.h>
#include <hb.h>

#include FT_FREETYPE_H

#ifdef WITH_ICU_LAYOUTER
#include <unicode/brkiter.h>
#include <unicode/locid.h>
#include <unicode/ubidi.h>
#include <unicode/uchar.h>
#include <unicode/unistr.h>
#include <unicode/uscript.h>
#include <unicode/utf16.h>
#endif

#include <algorithm>
#include <memory>
#include <string>
#include <utility>

#include "th_gfx_font.h"
#include "th_strings.h"

namespace {

//! A UTF-16 code unit. The ICU calls reinterpret the buffers, HarfBuzz
//! takes them as uint16_t.
using utf16_unit = uint16_t;

//! A run of a paragraph: an extent of the UTF-16 buffer sharing one bidi
//! embedding level. Shaping fills the glyph data plus the per-glyph data
//! needed for line breaking, which does not survive into the output.
struct shaped_run {
  int32_t start;
  int32_t length;
  uint8_t level;  // bidi embedding level (UBiDiLevel)

  layout_glyph_run glyphs;

  //! Per-glyph horizontal advances, in pixels.
  std::vector<int> advances;

  //! Per-glyph cluster start, as offsets relative to the shaped buffer.
  std::vector<int32_t> clusters;
};

//! Normalize text before wrapping:
//! - Paragraph breaks ("//" or "\n\n", along with adjacent whitespace and
//!   consecutive paragraph breaks) are collapsed into a single '\n';
//! - Single '\n' is replaced with a space.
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
        result.back() = ' ';
      }
    }

    result.push_back(iCode);
  }

  while (!result.empty() && is_utf8_whitespace(result.back())) {
    result.pop_back();
  }

  return result;
}

//! Whitespace handled at line edges, in the UTF-16 buffer.
bool is_utf16_whitespace(utf16_unit c) {
  return c == ' ' || c == '\t' ||
         c == static_cast<utf16_unit>(ideographic_space_codepoint);
}

//! Encode codepoints into UTF-16 code units.
std::vector<utf16_unit> to_utf16(const unsigned int* pChars, size_t iCount) {
  std::vector<utf16_unit> oResult;
  oResult.reserve(iCount);
  for (size_t i = 0; i < iCount; ++i) {
    unsigned int c = pChars[i];
    if (c < 0x10000) {
      oResult.push_back(static_cast<utf16_unit>(c));
    } else {
      c -= 0x10000;
      oResult.push_back(static_cast<utf16_unit>(0xD800 + (c >> 10)));
      oResult.push_back(static_cast<utf16_unit>(0xDC00 + (c & 0x3FF)));
    }
  }
  return oResult;
}

#ifdef WITH_ICU_LAYOUTER

//! Split a UTF-16 buffer into runs by bidi embedding level.
std::vector<shaped_run> itemize_bidi(const UChar* pBuff, int32_t iLength) {
  std::vector<shaped_run> oRuns;
  UBiDi* pBidi = ubidi_open();
  if (pBidi == nullptr) return oRuns;

  UErrorCode err = U_ZERO_ERROR;
  // The base direction is auto-detected from the first strong character,
  // defaulting to left-to-right.
  ubidi_setPara(pBidi, pBuff, iLength, UBIDI_DEFAULT_LTR, nullptr, &err);
  if (U_SUCCESS(err)) {
    int32_t iPos = 0;
    while (iPos < iLength) {
      int32_t iStart = iPos;
      UBiDiLevel iLevel = 0;
      ubidi_getLogicalRun(pBidi, iStart, &iPos, &iLevel);
      oRuns.push_back(shaped_run{iStart, iPos - iStart, iLevel, {}, {}, {}});
    }
  }
  ubidi_close(pBidi);
  return oRuns;
}

#endif  // WITH_ICU_LAYOUTER

//! Shape one run with HarfBuzz, filling the glyph data of the run.
/*!
    @param pRunBuff The run extent of the buffer to shape; the run itself
        says which extent of the whole buffer this is.
*/
void shape_run(const freetype_font& oFont, const utf16_unit* pRunBuff,
               int32_t iRunLength, shaped_run& oRun) {
  hb_font_t* pHbFont = hb_ft_font_create_referenced(oFont.face());
  // Match the load flags to how the glyphs are going to be rendered.
  hb_ft_font_set_load_flags(pHbFont, oFont.is_monochrome()
                                         ? FT_LOAD_TARGET_MONO
                                         : FT_LOAD_TARGET_NORMAL);

  hb_buffer_t* pHbBuffer = hb_buffer_create();
  hb_buffer_add_utf16(pHbBuffer, reinterpret_cast<const uint16_t*>(pRunBuff),
                      iRunLength, 0, iRunLength);
  // The language selects locl glyph variants (previously done by a
  // hand-written GSUB parser).
  const std::string& sLanguage = oFont.get_language();
  if (!sLanguage.empty()) {
    hb_buffer_set_language(pHbBuffer,
                           hb_language_from_string(sLanguage.c_str(), -1));
  }
  hb_buffer_guess_segment_properties(pHbBuffer);
  hb_buffer_set_direction(
      pHbBuffer, (oRun.level & 1) != 0 ? HB_DIRECTION_RTL : HB_DIRECTION_LTR);
  hb_buffer_set_cluster_level(pHbBuffer,
                              HB_BUFFER_CLUSTER_LEVEL_MONOTONE_GRAPHEMES);
  hb_shape(pHbFont, pHbBuffer, nullptr, 0);

  unsigned int iGlyphCount = 0;
  const hb_glyph_info_t* pInfo =
      hb_buffer_get_glyph_infos(pHbBuffer, &iGlyphCount);
  const hb_glyph_position_t* pPos =
      hb_buffer_get_glyph_positions(pHbBuffer, &iGlyphCount);

  // The HarfBuzz FreeType integration works in 1/64ths of a pixel.
  constexpr int iPixelScale = 64;
  layout_glyph_run& oGlyphs = oRun.glyphs;
  oGlyphs.x_offset = 0;
  oGlyphs.total_advance = 0;
  oGlyphs.glyph_ids.reserve(iGlyphCount);
  oGlyphs.glyph_positions.reserve(iGlyphCount);
  oRun.advances.reserve(iGlyphCount);
  oRun.clusters.reserve(iGlyphCount);
  for (unsigned int i = 0; i < iGlyphCount; ++i) {
    oGlyphs.glyph_ids.push_back(static_cast<uint32_t>(pInfo[i].codepoint));
    oGlyphs.glyph_positions.emplace_back(
        pPos[i].x_offset / iPixelScale + oGlyphs.total_advance,
        pPos[i].y_offset / iPixelScale);
    oGlyphs.total_advance += pPos[i].x_advance / iPixelScale;
    oRun.advances.push_back(pPos[i].x_advance / iPixelScale);
    oRun.clusters.push_back(static_cast<int32_t>(pInfo[i].cluster));
  }

  hb_buffer_destroy(pHbBuffer);
  hb_font_destroy(pHbFont);
}

//! The ICU line break iterator is expensive to construct (it loads the CLDR
//! line breaking rules), so a single instance is created on first use. Text
//! layout happens on the UI thread only, so the instance is not cloned per
//! use.
#ifdef WITH_ICU_LAYOUTER
icu::BreakIterator* get_line_break_iterator() {
  static std::unique_ptr<icu::BreakIterator> pIterator = [] {
    UErrorCode err = U_ZERO_ERROR;
    std::unique_ptr<icu::BreakIterator> pResult(
        icu::BreakIterator::createLineInstance(icu::Locale::getRoot(), err));
    if (U_FAILURE(err)) {
      pResult.reset();
    }
    return pResult;
  }();
  return pIterator.get();
}

//! The ICU word break iterator shares its lifecycle with the line break
//! iterator above.
icu::BreakIterator* get_word_break_iterator() {
  static std::unique_ptr<icu::BreakIterator> pIterator = [] {
    UErrorCode err = U_ZERO_ERROR;
    std::unique_ptr<icu::BreakIterator> pResult(
        icu::BreakIterator::createWordInstance(icu::Locale::getRoot(), err));
    if (U_FAILURE(err)) {
      pResult.reset();
    }
    return pResult;
  }();
  return pIterator.get();
}

//! Whether the ICU data build ships the Chinese/Japanese word dictionary.
/*!
    Probed once by splitting a fixed Han sentence with the word break
    iterator: with the dictionary the sentence splits into a handful of
    words, while both degradations of a dictionary-less build fail the
    check (either everything merges into one word, or every character
    becomes its own word).
*/
bool word_dictionary_available() {
  static bool bAvailable = [] {
    icu::BreakIterator* pWords = get_word_break_iterator();
    if (pWords == nullptr) return false;
    const char sProbe[] = "病人需要诊断然后治疗";
    icu::UnicodeString oText = icu::UnicodeString::fromUTF8(sProbe);
    pWords->setText(oText);
    int iInteriorBreaks = 0;
    for (int32_t b = pWords->first(); b != icu::BreakIterator::DONE;
         b = pWords->next()) {
      if (b > 0 && b < oText.length()) ++iInteriorBreaks;
    }
    return iInteriorBreaks > 0 && iInteriorBreaks < oText.length() - 1;
  }();
  return bAvailable;
}

//! Whether the code point belongs to a script covered by the Chinese/
//! Japanese word dictionary.
bool is_cj_dictionary_script(UChar32 c) {
  switch (u_getIntPropertyValue(c, UCHAR_SCRIPT)) {
    case USCRIPT_HAN:
    case USCRIPT_HIRAGANA:
    case USCRIPT_KATAKANA:
    case USCRIPT_BOPOMOFO:
      return true;
    default:
      return false;
  }
}

//! Whether the break candidate at the given offset touches a Han/Kana
//! character, i.e. the character ending at or starting at the offset.
bool touches_cj_dictionary_character(const UChar* pBuff, int32_t iLength,
                                     int32_t iOffset) {
  if (iOffset > 0) {
    int32_t i = iOffset;
    UChar32 c;
    U16_BACK_1(pBuff, 0, i);
    U16_GET(pBuff, 0, i, iLength, c);
    if (is_cj_dictionary_script(c)) return true;
  }
  if (iOffset < iLength) {
    UChar32 c;
    U16_GET(pBuff, 0, iOffset, iLength, c);
    if (is_cj_dictionary_script(c)) return true;
  }
  return false;
}

#else  // WITH_ICU_LAYOUTER

//! Line break opportunities after runs of whitespace; the only breaking
//! rule when built without ICU. The final entry enables the greedy
//! whole-character cut for text without any fitting whitespace.
std::vector<int32_t> enumerate_whitespace_breaks(
    const std::vector<utf16_unit>& oBuff, int32_t iLength) {
  std::vector<int32_t> oBreaks;
  oBreaks.push_back(0);
  for (int32_t i = 0; i < iLength; ++i) {
    if (is_utf16_whitespace(oBuff[i])) {
      while (i + 1 < iLength && is_utf16_whitespace(oBuff[i + 1])) ++i;
      oBreaks.push_back(i + 1);
    }
  }
  oBreaks.push_back(iLength);
  return oBreaks;
}

#endif  // WITH_ICU_LAYOUTER

//! Build a table mapping cluster starts to the width of the text before
//! them, and return the total width of the paragraph.
int build_prefix_widths(const std::vector<shaped_run>& oRuns,
                        std::vector<std::pair<int32_t, int>>& oWidths) {
  std::vector<std::pair<int32_t, int>> oEntries;
  for (const shaped_run& oRun : oRuns) {
    for (size_t i = 0; i < oRun.clusters.size(); ++i) {
      oEntries.emplace_back(oRun.start + oRun.clusters[i], oRun.advances[i]);
    }
  }
  std::sort(oEntries.begin(), oEntries.end());

  int iTotal = 0;
  for (const auto& [iCluster, iAdvance] : oEntries) {
    if (oWidths.empty() || oWidths.back().first < iCluster) {
      oWidths.emplace_back(iCluster, iTotal);
    }
    iTotal += iAdvance;
  }
  return iTotal;
}

//! Width of the text before the given code unit offset, in pixels.
int prefix_width(const std::vector<std::pair<int32_t, int>>& oWidths,
                 int iTotalWidth, int32_t iOffset) {
  auto it =
      std::lower_bound(oWidths.begin(), oWidths.end(), iOffset,
                       [](const std::pair<int32_t, int>& oEntry,
                          int32_t iValue) { return oEntry.first < iValue; });
  return it != oWidths.end() ? it->second : iTotalWidth;
}

//! End of the cluster starting at the given cluster, as a code unit offset.
int32_t first_cluster_end(const std::vector<std::pair<int32_t, int>>& oWidths,
                          int32_t iStart, int32_t iLength) {
  bool bFoundStart = false;
  for (const auto& oEntry : oWidths) {
    if (!bFoundStart) {
      if (oEntry.first >= iStart) bFoundStart = true;
      continue;
    }
    return oEntry.first;
  }
  return iLength;
}

//! Find the end of the next line starting at iStart.
int32_t next_line_end(const std::vector<utf16_unit>& oBuff, int32_t iStart,
                      int32_t iLength, int iMaxWidth,
                      const std::vector<std::pair<int32_t, int>>& oWidths,
                      int iTotalWidth, const std::vector<int32_t>& oBreaks) {
  // Widths in the table are relative to the paragraph start, so the width
  // of the line start is subtracted everywhere.
  int iStartWidth = prefix_width(oWidths, iTotalWidth, iStart);
  int32_t iEnd = iStart;
  if (!oBreaks.empty()) {
    // Take the largest break opportunity that fits into the width.
    auto it = std::upper_bound(oBreaks.begin(), oBreaks.end(), iStart);
    for (; it != oBreaks.end(); ++it) {
      if (prefix_width(oWidths, iTotalWidth, *it) - iStartWidth > iMaxWidth) {
        break;
      }
      iEnd = *it;
    }
  }
  if (iEnd == iStart) {
    // No break opportunity fits into the width: fill the line with whole
    // clusters, cutting the last one off, as by the previous wrapping
    // implementation.
    for (const auto& oEntry : oWidths) {
      if (oEntry.first <= iStart) continue;
      if (oEntry.second - iStartWidth > iMaxWidth) break;
      iEnd = oEntry.first;
    }
    if (iEnd == iStart) {
      // Even a single cluster does not fit: place it alone on the line.
      iEnd = first_cluster_end(oWidths, iStart, iLength);
    }
  }
  // Do not carry trailing whitespace onto the line.
  while (iEnd > iStart && is_utf16_whitespace(oBuff[iEnd - 1])) --iEnd;
  return iEnd;
}

//! Shape the visible extent of a line and order its runs visually.
layout_line emit_line(const freetype_font& oFont, const utf16_unit* pBuff,
                      int32_t iStart, int32_t iEnd) {
  layout_line oLine;
  int32_t iLength = iEnd - iStart;
  if (iLength <= 0) return oLine;

#ifdef WITH_ICU_LAYOUTER
  std::vector<shaped_run> oRuns =
      itemize_bidi(reinterpret_cast<const UChar*>(pBuff + iStart), iLength);
  for (shaped_run& oRun : oRuns) {
    shape_run(oFont, pBuff + iStart + oRun.start, oRun.length, oRun);
  }

  std::vector<UBiDiLevel> oLevels;
  oLevels.reserve(oRuns.size());
  for (const shaped_run& oRun : oRuns) {
    oLevels.push_back(oRun.level);
  }
  std::vector<int32_t> oVisToLog(oRuns.size());
  ubidi_reorderVisual(oLevels.data(), oLevels.size(), oVisToLog.data());

  int iX = 0;
  for (int32_t i : oVisToLog) {
    layout_glyph_run& oGlyphs = oRuns[i].glyphs;
    oGlyphs.x_offset = iX;
    iX += oGlyphs.total_advance;
    oLine.runs.push_back(std::move(oGlyphs));
  }
#else
  // Without ICU there is a single left-to-right run per line.
  shaped_run oRun{0, iLength, 0, {}, {}, {}};
  shape_run(oFont, pBuff + iStart, iLength, oRun);
  oRun.glyphs.x_offset = 0;
  oLine.runs.push_back(std::move(oRun.glyphs));
#endif
  return oLine;
}

//! Lay out one paragraph (a normalized message segment without line breaks).
void layout_paragraph(const freetype_font& oFont, const unsigned int* pChars,
                      size_t iCount, int iMaxWidth,
                      std::vector<layout_line>& oLines) {
  if (iCount == 0) return;

  std::vector<utf16_unit> oBuff = to_utf16(pChars, iCount);
  int32_t iLength = static_cast<int32_t>(oBuff.size());
  if (iLength == 0) return;

#ifdef WITH_ICU_LAYOUTER
  // Shape the whole paragraph once to measure it for line breaking.
  std::vector<shaped_run> oRuns =
      itemize_bidi(reinterpret_cast<const UChar*>(oBuff.data()), iLength);
  for (shaped_run& oRun : oRuns) {
    shape_run(oFont, oBuff.data() + oRun.start, oRun.length, oRun);
  }

  std::vector<std::pair<int32_t, int>> oWidths;
  int iTotalWidth = build_prefix_widths(oRuns, oWidths);

  // Enumerate all line break opportunities once. The break iterators keep
  // internal state between calls, so their next() calls are not interleaved
  // with the per-line consumption below.
  std::vector<int32_t> oBreaks;
  icu::UnicodeString oText(reinterpret_cast<const UChar*>(oBuff.data()),
                           iLength);
  icu::BreakIterator* pBreaks = get_line_break_iterator();
  if (pBreaks != nullptr) {
    pBreaks->setText(oText);
    for (int32_t b = pBreaks->first(); b != icu::BreakIterator::DONE;
         b = pBreaks->next()) {
      oBreaks.push_back(b);
    }
  }

  // Word-level breaking for Chinese/Japanese: when the ICU data build
  // ships the dictionary, a break opportunity touching a Han/Kana
  // character is only kept if it coincides with a dictionary word
  // boundary. Text without dictionary coverage keeps plain line breaking.
  if (!oBreaks.empty() && word_dictionary_available()) {
    icu::BreakIterator* pWords = get_word_break_iterator();
    if (pWords != nullptr) {
      pWords->setText(oText);
      std::vector<int32_t> oWordBreaks;
      for (int32_t b = pWords->first(); b != icu::BreakIterator::DONE;
           b = pWords->next()) {
        oWordBreaks.push_back(b);
      }
      std::vector<int32_t> oCombined;
      oCombined.reserve(oBreaks.size());
      for (int32_t b : oBreaks) {
        if (b == 0 || b == iLength ||
            !touches_cj_dictionary_character(
                reinterpret_cast<const UChar*>(oBuff.data()), iLength, b) ||
            std::binary_search(oWordBreaks.begin(), oWordBreaks.end(), b)) {
          oCombined.push_back(b);
        }
      }
      oBreaks.swap(oCombined);
    }
  }
#else
  // Without ICU: measure a single left-to-right run, and break after
  // whitespace runs only. Text without a fitting whitespace is cut at a
  // whole character by the greedy fallback in next_line_end.
  shaped_run oRun{0, iLength, 0, {}, {}, {}};
  shape_run(oFont, oBuff.data(), iLength, oRun);
  std::vector<shaped_run> oRuns(1, std::move(oRun));
  std::vector<std::pair<int32_t, int>> oWidths;
  int iTotalWidth = build_prefix_widths(oRuns, oWidths);
  std::vector<int32_t> oBreaks = enumerate_whitespace_breaks(oBuff, iLength);
#endif

  int32_t iStart = 0;
  while (iStart < iLength) {
    int32_t iEnd = next_line_end(oBuff, iStart, iLength, iMaxWidth, oWidths,
                                 iTotalWidth, oBreaks);
    oLines.push_back(emit_line(oFont, oBuff.data(), iStart, iEnd));
    iStart = iEnd;
    // Skip the whitespace the next line starts after.
    while (iStart < iLength && is_utf16_whitespace(oBuff[iStart])) ++iStart;
  }
}

}  // namespace

std::vector<layout_line> layout_text(const freetype_font& oFont,
                                     const char* sMessage,
                                     size_t iMessageLength, int iMaxWidth) {
  std::vector<layout_line> oLines;
  if (sMessage == nullptr || iMessageLength == 0) return oLines;

  std::vector<unsigned int> oChars = normalize_text(sMessage, iMessageLength);
  if (oChars.empty()) return oLines;

  // Split the normalized message on paragraph breaks, which yield a blank
  // line after the lines of their paragraph.
  size_t iSegStart = 0;
  for (size_t i = 0; i <= oChars.size(); ++i) {
    if (i == oChars.size() || oChars[i] == '\n') {
      layout_paragraph(oFont, oChars.data() + iSegStart, i - iSegStart,
                       iMaxWidth, oLines);
      if (i < oChars.size()) oLines.emplace_back();
      iSegStart = i + 1;
    }
  }
  return oLines;
}

int layout_line::get_width() const {
  int iWidth = 0;
  for (const layout_glyph_run& oRun : runs) {
    iWidth += oRun.total_advance;
  }
  return iWidth;
}

size_t layout_line::count_runs() const { return runs.size(); }

const layout_glyph_run& layout_line::get_run(size_t iIndex) const {
  return runs[iIndex];
}

bool layout_line::is_blank() const { return runs.empty(); }
