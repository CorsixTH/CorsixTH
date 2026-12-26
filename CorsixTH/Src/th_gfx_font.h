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

#ifndef CORSIX_TH_TH_GFX_FONT_H_
#define CORSIX_TH_TH_GFX_FONT_H_
#include "config.h"

#include <SDL3/SDL.h>
#include <ft2build.h>  // IWYU pragma: keep
// IWYU pragma: no_include "freetype/config/ftheader.h"

#include <climits>
#include <cstdint>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

#include "th_gfx_sdl.h"
#include "th_gfx_textlayout.h"
#include FT_FREETYPE_H
#include FT_GLYPH_H
#include FT_IMAGE_H
#include FT_TYPES_H

constexpr int ft_max_width = INT_MAX >> 6;

enum class text_alignment {
  left = 0,
  center = 1,
  right = 2,
};

enum class bitmap_font_character_set { cp437, mik };

/** Structure for the bounds of a text string that is rendered to the screen. */
struct text_layout {
  //! Number of rows the rendered text spans
  int row_count;

  //! Left X-coordinate for the start of the text
  int start_x;

  //! Right X-coordinate for the right part of the last letter rendered
  int end_x;

  //! Top Y-coordinate for the start of the text
  int start_y;

  //! Bottom Y-coordinate for the end of the text
  int end_y;

  //! Width of the widest line in the text
  int width;
};

struct font_shadow_options {
  //! Whether to draw a shadow
  bool enabled{false};

  //! Horizontal offset of the shadow, in pixels
  int offset_x{1};

  //! Vertical offset of the shadow, in pixels
  int offset_y{1};

  //! Colour of the shadow
  argb_colour color{0xFF000000u};
};

//! See FT_Glyph_Metrics.
/*!
    All metrics are in FreeType metrics (1 unit = 1/64 pixel).
*/
struct glyph_metrics {
  //! The glyph's index
  uint32_t index;

  //! The glyph's width
  int width;

  //! The glyph's height
  int height;

  //! Left side bearing for horizontal layout
  int horiBearingX;

  //! Distance from the baseline to the top of the glyph
  int horiBearingY;

  //! Advance width for horizontal layout
  int horiAdvance;
};

class font;

//! The font selector interface used by the layouter.
class font_selector {
 public:
  virtual ~font_selector() = default;

  //! Get the language of the text.
  const std::string& get_language() const { return language; }

  //! Set the language of the text.
  /*!
      The language is a BCP-47 language tag, used for selecting locale glyph
      variants when shaping, and for tailored line breaking. Changing it clears
      the text cache.
      @param lang The language tag, or an empty string (or nullptr)
          for no specific language.
  */
  virtual void set_language(const char* lang) { language = lang ? lang : ""; };

  //! Get the font to shape a stretch of text with.
  /*!
      @param sv The text to look up, encoded in UTF-8.
      @return The first font in the chain which provides a glyph for a
          codepoint of the text, or the first font in the chain if none
          covers any of it.
  */
  virtual const font& get_font(std::string_view sv) const = 0;

 protected:
  std::string language{};
};

class font : public font_selector {
 public:
  virtual ~font() = default;

  const font& get_font(std::string_view sv) const override { return *this; }

  //! Get the data of the glyph of a codepoint.
  /*!
      @param cp The Unicode codepoint to look up.
      @return The data of the glyph of the codepoint.
  */
  virtual glyph_metrics get_glyph_metrics(unsigned int cp) const = 0;

  //! Get the kerning between two glyphs. See FT_Get_Kerning.
  /*!
      @param left The index of the left glyph.
      @param right The index of the right glyph.
      @return The kerning as (horizontal, vertical) offsets, in 1/64 pixel.
  */
  virtual std::pair<int, int> get_glyph_kerning(uint32_t left,
                                                uint32_t right) const {
    return {};
  }

  //! Get the ascent and descent of a glyph, by glyph index.
  /*!
      @param index The index of the glyph, as returned by get_glyph_metrics.
      @return The distance from the baseline to the top of the glyph, and
          from the baseline to the bottom of the glyph, in 1/64 pixel.
  */
  virtual std::pair<int, int> get_glyph_extent(uint32_t index) const {
    return {};
  }

  //! Get the spacing which is added below each line of drawn text.
  /*!
      @return The line spacing, in 1/64 pixel.
  */
  virtual int get_line_spacing() const { return 2 << 6; }

  //! Get the size of drawn text.
  /*!
      If iMaxWidth is specified the text will wrap, so that the height can
      span multiple rows. Otherwise gets the size of a single line of text.
      @param sMessage A UTF-8 encoded string containing a single line of text
          to measure the width and height of.
      @param iMessageLength The length, in bytes (not characters), of the
          string at sMessage.
      @param iMaxWidth The maximum length, in pixels, that the text may
          occupy. Default is INT_MAX.
  */
  virtual text_layout get_text_dimensions(const char* sMessage,
                                          size_t iMessageLength,
                                          int iMaxWidth = INT_MAX) const = 0;

  //! Draw a single line of text
  /*!
      @param pCanvas The render target to draw onto.
      @param sMessage A UTF-8 encoded string containing a single line of text
          to draw.
      @param iMessageLength The length, in bytes (not characters), of the
          string at sMessage.
      @param iX The X coordinate of the top-left corner of the bounding
          rectangle for the drawn text.
      @param iY The Y coordinate of the top-left corner of the bounding
          rectangle for the drawn text.
  */
  virtual void draw_text(render_target* pCanvas, const char* sMessage,
                         size_t iMessageLength, float iX, float iY) const = 0;

  //! Draw a single line of text, splitting it at word boundaries
  /*!
      This function still only draws a single line of text (i.e. any line
      breaks like `\r` and `\n` in sMessage are ignored), but inserts line
     breaks between words so that no single line is wider than iWidth pixels.
      If iMaxRows is specified it will simply cut after that many rows.
      @param pCanvas The canvas on which to draw. Can be nullptr, in which
     case nothing is drawn, but other calculations are still made.
      @param sMessage The line of text to draw, encoded in CP437.
      @param iMessageLength The length (in bytes) of sMessage.
      @param iX The X position to start drawing on the canvas.
      @param iY The Y position to start drawing on the canvas.
      @param iWidth The maximum width of each line of text.
      @param iMaxRows The maximum number of rows to draw. Default is INT_MAX.
      @param iSkipRows Start rendering text after skipping this many rows.
      @param eAlign How to align each line of text if the width of the line
        of text is smaller than iWidth.
  */
  virtual text_layout draw_text_wrapped(
      render_target* pCanvas, const char* sMessage, size_t iMessageLength,
      float iX, float iY, int iWidth, int iMaxRows = INT_MAX, int iSkipRows = 0,
      text_alignment eAlign = text_alignment::left) const = 0;
};

class bitmap_font final : public font {
 public:
  bitmap_font();

  //! Set the character glyph sprite sheet
  /*!
      The sprite sheet should have the space character (ASCII 0x20) at sprite
      index 1, and other ASCII characters following on in simple order (i.e.
      '!' (ASCII 0x21) at index 2, 'A' (ASCII 0x41) at index 34, etc.)
      \param pSpriteSheet The sprite sheet to use for the font.
      \param character_set The character set to use when mapping unicode to
         sprite indexes.
  */
  void set_sprite_sheet(sprite_sheet* pSpriteSheet,
                        bitmap_font_character_set character_set);

  void set_scale_factor(int factor);

  sprite_sheet* get_sprite_sheet() { return sheet; }

  //! Set the separation between characters and between lines
  /*!
      Generally, the sprite sheet glyphs will already include separation, and
      thus no extra separation is required (set iCharSep and iLineSep to 0).
  */
  void set_separation(int iCharSep, int iLineSep);

  glyph_metrics get_glyph_metrics(unsigned int cp) const override;

  std::pair<int, int> get_glyph_kerning(uint32_t left,
                                        uint32_t right) const override;

  std::pair<int, int> get_glyph_extent(uint32_t index) const override;

  int get_line_spacing() const override;

  text_layout get_text_dimensions(const char* sMessage, size_t iMessageLength,
                                  int iMaxWidth = INT_MAX) const override;

  void draw_text(render_target* pCanvas, const char* sMessage,
                 size_t iMessageLength, float iX, float iY) const override;

  text_layout draw_text_wrapped(
      render_target* pCanvas, const char* sMessage, size_t iMessageLength,
      float iX, float iY, int iWidth, int iMaxRows = INT_MAX, int iSkipRows = 0,
      text_alignment eAlign = text_alignment::left) const override;

  //! Draw a run of glyphs which a font_chain has already positioned.
  /*!
      @param pCanvas The canvas on which to draw.
      @param oRun The run to draw, with glyph positions relative to (iX, iY).
      @param iX The X position of the run origin on the canvas.
      @param iY The Y position of the run origin on the canvas.
  */
  void draw_glyph_runs(render_target* pCanvas, const glyph_run& oRun, float iX,
                       float iY) const;

 private:
  sprite_sheet* sheet{nullptr};
  int letter_spacing{};
  int line_spacing{};
  int scale_factor{1};
  bitmap_font_character_set character_set{bitmap_font_character_set::cp437};
};

//! An entry of a cache of rendered text or glyphs.
struct cached_text {
  //! The text being converted to pixels
  char* message;

  //! Raw pixel data in row major 8-bit greyscale
  uint8_t* data;

  //! Generated texture ready to be rendered
  SDL_Texture* texture;

  //! The length of sMessage
  size_t message_length;

  //! The size of the buffer allocated to store sMessage
  size_t message_buffer_length;

  //! Width of the image to draw
  int width;

  //! Height of the image to draw
  int height;

  //! The width of the longest line of text in in the textbox in pixels
  int widest_line_width;

  //! X Coordinate trailing the last character in canvas coordinates
  int last_x;

  //! Number of rows required
  int row_count;

  //! Alignment of the message in the box
  text_alignment alignment;

  //! True when the data reflects the message given the size constraints
  bool is_valid;
};

//! Cache of the rendered texture of a positioned run of glyphs.
/*!
    Owned by a font_chain and filled by freetype_font::draw_glyph_runs, keyed
    by the font which shaped the run and the glyph positions of the run. The
    font of a filled cache must outlive the cache.
*/
struct run_texture_cache {
  //! The rendered texture of the run
  cached_text entry{};

  //! The font which shaped and rendered the run
  const font* ft{nullptr};

  //! Value of the shaping font's cache generation at render time
  unsigned int generation{0};

  //! The glyphs which were rendered
  glyph_run run{};
};

//! Adaptor around the FreeType2 library to a THFont.
/*!
    Due to the relatively high cost of rendering a message with FreeType, this
    class implements internal caching of messages, so rendering a message once
    will be quite expensive, but subsequently rendering the same message again
    will be quite cheap (provided that it hasn't fallen out of the cache).

    Unlike THBitmapFont which sits entirely on top of existing interfaces, some
    of the internal methods of this class are implemented by each individual
    rendering engine (said methods are roughly for the equivalent of the
    THRawBitmap class, but with an alpha channel, and a single colour rather
    than a palette).
*/
class freetype_font final : public font {
 public:
  freetype_font();
  ~freetype_font() override;

  //! Get the copyright notice which should be displayed for FreeType2.
  /*!
      To comply with the FreeType2 license, the string returned by this
      function needs to be displayed at some point.
      @return A null-terminated UTF-8 encoded string.
  */
  static const char* get_copyright_notice();

  //! Initialise the FreeType2 library.
  /*!
      This will be called automatically by setFace() as required.
  */
  FT_Error initialise();

  //! Remove all cached strings, as our graphics context has changed
  void clear_cache();

  //! Set the font face to be used.
  /*!
      @param pData Pointer to the start of a font file loaded into memory.
          This block of memory must remain valid for at least the lifetime
          of the THFreeTypeFont objcect.
      @param iLength The size, in bytes, of the font file at pData.
  */
  FT_Error set_face(const uint8_t* pData, size_t iLength);

  //! Find colour and size to best match a bitmap font.
  /*!
      Note that the matching is done on a best-effort basis, and will likely
      not be perfect. This must be called after setFace().

      @param font_spritesheet The sprite sheet of the bitmap font.
      @param color [out] Colour to use for the font. Colour 0 falls back to
          deriving the colour from the sprite sheet.
      @param width [out] Width of each character in pixels.
      @param height [out] Height of each character in pixels.
  */
  FT_Error match_bitmap_font(sprite_sheet* font_spritesheet, argb_colour* color,
                             int* width, int* height);

  //! Set the ideal character size using pixel values.
  /*!
      Note that the given size might be changed a small amount if doing so
      would result in a much nicer rendered font. This must be called after
      setFace().
  */
  FT_Error set_ideal_character_size(int iWidth, int iHeight);

  void set_font_color(argb_colour color);

  void set_shadow_options(const font_shadow_options& options);

  void set_language(const char* lang) override;

  glyph_metrics get_glyph_metrics(unsigned int cp) const override;

  std::pair<int, int> get_glyph_kerning(uint32_t left,
                                        uint32_t right) const override;

  std::pair<int, int> get_glyph_extent(uint32_t index) const override;

  //! Get the FreeType face of the font.
  FT_Face get_face() const { return font_face; }

  //! Query if 1-bit monochrome or 8-bit grayscale rendering should be used.
  /*!
      @return true if 1-bit monochrome rendering should be used, false if
          8-bit grayscale rendering should be used (though in the latter
          case, 1-bit rendering might still get used).
  */
  bool is_monochrome() const;

  text_layout get_text_dimensions(const char* sMessage, size_t iMessageLength,
                                  int iMaxWidth = INT_MAX) const override;

  void draw_text(render_target* pCanvas, const char* sMessage,
                 size_t iMessageLength, float iX, float iY) const override;

  text_layout draw_text_wrapped(
      render_target* pCanvas, const char* sMessage, size_t iMessageLength,
      float iX, float iY, int iWidth, int iMaxRows = INT_MAX, int iSkipRows = 0,
      text_alignment eAlign = text_alignment::left) const override;

  //! Draw a run of glyphs which a font_chain has already positioned.
  /*!
      The glyphs are rendered into a cached texture, keyed by the glyph
      positions of the run and the font's cache generation.
      @param pCanvas The canvas on which to draw.
      @param oRun The run to draw, with glyph positions relative to (iX, iY).
      @param iX The X position of the run origin on the canvas.
      @param iY The Y position of the run origin on the canvas.
      @param oCache The cache to render the run into. Must be provided by
          the font_chain which positioned the run, and must outlive any
          texture created into it.
  */
  void draw_glyph_runs(render_target* pCanvas, const glyph_run& oRun, float iX,
                       float iY, run_texture_cache& oCache) const;

  //! Free the rendered texture of a run cache.
  /*!
      Called when the font_chain owning the cache is destroyed.
      @param oCache The cache whose texture to free.
  */
  void free_run_texture(run_texture_cache& oCache) const;

 private:
  class cached_glyph {
   public:
    FT_Glyph glyph{nullptr};
    FT_Glyph_Metrics metrics;

    cached_glyph() = default;
    cached_glyph(const cached_glyph&) = delete;
    cached_glyph(cached_glyph&& o) noexcept;

    ~cached_glyph();

    cached_glyph& operator=(const cached_glyph&) = delete;
    cached_glyph& operator=(cached_glyph&& o) noexcept;
  };

  //! Render a FreeType2 monochrome bitmap to a cache canvas.
  void render_mono(cached_text* pCacheEntry, FT_Bitmap* pBitmap, FT_Pos x,
                   FT_Pos y) const;

  //! Render a FreeType2 grayscale bitmap to a cache canvas.
  void render_gray(cached_text* pCacheEntry, FT_Bitmap* pBitmap, FT_Pos x,
                   FT_Pos y) const;

  static FT_Library freetype_library;
  static int freetype_init_count;
  static constexpr int cache_size_log2{10};
  FT_Face font_face{nullptr};
  argb_colour font_color{0};
  font_shadow_options shadow_opts{};
  bool is_done_freetype_init{false};
  mutable std::unordered_map<FT_UInt, cached_glyph> glyph_cache;
  mutable cached_text cache[1 << cache_size_log2]{};

  //! Incremented whenever cached data becomes invalid, so caches elsewhere
  //! which depend on this font can detect that their content is stale.
  mutable unsigned int cache_generation{0};

  const cached_glyph& get_glyph(FT_UInt index) const;

  // The following four methods are implemented by the rendering engine.

  //! Convert a cache canvas containing rendered text into a texture.
  /*!
      @param pEventualCanvas A pointer to the rendertarget we'll be using to
          draw this.
      @param pCacheEntry A cache entry whose pData field points to a pixmap
          of size iWidth by iHeight. This method will convert said pixmap to
          an object which can be used by the rendering engine, and store the
          result in the pTexture or iTexture field.
  */
  void make_texture(const render_target* pEventualCanvas,
                    cached_text* pCacheEntry) const;

  static void copy_pixel_data(const cached_text* cacheEntry, argb_colour color,
                              int offsetX, int offsetY,
                              std::vector<argb_colour>::iterator outIter);

  //! Free a previously-made texture of a cache entry.
  /*!
      This call should free all the resources previously allocated by a call
      to _makeTexture() and set the texture field to indicate no texture.

      @param pCacheEntry A cache entry previously passed to _makeTexture().
  */
  void free_texture(cached_text* pCacheEntry) const;

  //! Render a previously-made texture of a cache entry.
  /*!
      @param pCanvas The canvas on which to draw.
      @param pCacheEntry A cache entry containing the texture to draw, which
          will have been stored in the pTexture or iTexture field by a prior
          call to _makeTexture().
      @param iX The X position at which to draw the texture on the canvas.
      @param iY The Y position at which to draw the texture on the canvas.
  */
  void draw_texture(render_target* pCanvas, cached_text* pCacheEntry, float iX,
                    float iY) const;
};

//! A font which combines several fonts, using the first covering font.
/*!
    The fonts are used in the order in which they are added: for each
    codepoint, the first font which provides a glyph for it is used, so
    glyphs of different fonts can be mixed freely within a single line of
    text.

    The chain does not own its fonts; each font must be kept alive by its
    creator for the lifetime of the chain.
*/
class font_chain : public font {
 public:
  font_chain() = default;
  ~font_chain() override;

  //! Append a font to the chain.
  /*!
      The language of the chain is taken from the first font appended which
      has one.
      @param pFont The font to append. The chain does not take ownership;
          the font must outlive the chain.
  */
  void add_font(font* pFont);

  //! Get the fonts in the chain, in lookup order.
  const std::vector<font*>& get_fonts() const { return members; }

  const font& get_font(std::string_view sv) const override;

  void set_language(const char* lang) override;

  int get_line_spacing() const override;

  glyph_metrics get_glyph_metrics(unsigned int cp) const override;

  text_layout get_text_dimensions(const char* sMessage, size_t iMessageLength,
                                  int iMaxWidth = INT_MAX) const override;

  void draw_text(render_target* pCanvas, const char* sMessage,
                 size_t iMessageLength, float iX, float iY) const override;

  text_layout draw_text_wrapped(
      render_target* pCanvas, const char* sMessage, size_t iMessageLength,
      float iX, float iY, int iWidth, int iMaxRows = INT_MAX, int iSkipRows = 0,
      text_alignment eAlign = text_alignment::left) const override;

 private:
  //! Get the first font in the chain which provides a glyph for a codepoint.
  /*!
      @param cp The Unicode codepoint to look up.
      @return The covering font, or nullptr if no font covers the codepoint.
  */
  const font* get_covering_font(unsigned int cp) const;

  //! The fonts in the chain, in lookup order. Not owned.
  std::vector<font*> members;

  //! Cache of the run drawn last, passed to draw_glyph_runs.
  mutable run_texture_cache run_cache{};
};

#endif  // CORSIX_TH_TH_GFX_FONT_H_
