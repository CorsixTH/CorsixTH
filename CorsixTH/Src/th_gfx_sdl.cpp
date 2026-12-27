/*
Copyright (c) 2009-2013 Peter "Corsix" Cawley and Edvin "Lego3" Linge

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

#include "th_gfx_sdl.h"

#include "config.h"

#include <SDL3/SDL.h>
#ifdef WITH_TRACY
#include <tracy/Tracy.hpp>
#endif

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <limits>
#include <memory>
#include <new>
#include <stack>
#include <stdexcept>
#include <utility>
#include <vector>

#include "persist_lua.h"
#include "th_gfx.h"
#include "th_gfx_common.h"
#include "th_gfx_font.h"

const float frect_overdraw = 0.01f;

full_colour_renderer::full_colour_renderer(int iWidth, int iHeight)
    : width(iWidth), height(iHeight) {}

namespace {

constexpr double pi = 3.14159265358979323846;

//! Blend mode which accumulates straight-alpha sources into a premultiplied
//! backing: colour is multiplied by the source alpha, alpha accumulates with
//! a factor of one. Used for draws going into a premultiplied intermediate
//! buffer (see render_target::create_intermediate_buffer()).
SDL_BlendMode premultiplied_accumulate_blend() {
  static SDL_BlendMode blend = SDL_ComposeCustomBlendMode(
      SDL_BLENDFACTOR_SRC_ALPHA, SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
      SDL_BLENDOPERATION_ADD, SDL_BLENDFACTOR_ONE,
      SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, SDL_BLENDOPERATION_ADD);
  return blend;
}

//! The number of game ticks between jelly the jelly effect activating.
constexpr int jelly_effect_period = 540;

//! The number of game ticks the jelly effect is active for when it runs.
constexpr int jelly_effect_duration = 90;

// Cap pooled target textures to bound VRAM/driver memory while retaining
// zoom buffers and concurrent intermediate UI targets across frames:
// - 32 entries accommodates active intermediate targets plus recent window
//   and zoom sizes.
// - 128 MiB fits up to three bucketed 4K ABGR8888 targets (3840x2304 ~=
//   33.75 MiB each) or eight 1440p targets (2560x1536 = 15 MiB each) with
//   headroom for smaller intermediate UI buffers.
// - 600 frames (~10s at 60 FPS) retains textures across brief UI or zoom
//   transitions before reclaiming idle sizes.
constexpr size_t max_target_pool_entries = 32;
constexpr size_t max_target_pool_bytes = 128u * 1024u * 1024u;
constexpr uint64_t target_pool_idle_ttl_frames = 600;
// Limit best-fit reuse to at most 2x the bucketed pixel area so small
// begin_intermediate_drawing() targets do not pin full-screen zoom buffers.
constexpr size_t max_target_pool_oversize_factor = 2;

std::pair<int, int> bucket_target_size(int width, int height,
                                       int max_texture_size) {
  auto align_up = [](int val, int align) {
    return ((val + align - 1) / align) * align;
  };
  int cap_w = 0;
  int cap_h = 0;
  if (width <= 256 && height <= 256) {
    cap_w = align_up(width, 64);
    cap_h = align_up(height, 32);
  } else {
    cap_w = align_up(width, 512);
    cap_h = align_up(height, 256);
  }
  if (max_texture_size > 0) {
    cap_w = std::min(cap_w, max_texture_size);
    cap_h = std::min(cap_h, max_texture_size);
  }
  return {cap_w, cap_h};
}

size_t texture_byte_size(int width, int height,
                         const SDL_PixelFormatDetails* format) {
  const size_t bpp = format ? static_cast<size_t>(format->bytes_per_pixel) : 4u;
  return static_cast<size_t>(width) * static_cast<size_t>(height) * bpp;
}

//! Convert a colour to an equivalent grey scale level.
/*!
    @param iOpacity Opacity of the pixel.
    @param iR Red colour intensity.
    @param iG Green colour intensity.
    @param iB Blue colour intensity.
    @return 32bpp colour pixel in grey scale.
 */
inline uint32_t makeGreyScale(uint8_t iOpacity, uint8_t iR, uint8_t iG,
                              uint8_t iB) {
  // http://en.wikipedia.org/wiki/Grayscale#Converting_color_to_grayscale
  // 0.2126*R + 0.7152*G + 0.0722*B
  // 0.2126 * 65536 = 13932.9536 -> 1393
  // 0.7152 * 65536 = 46871.3472
  // 0.0722 * 65536 =  4731.6992 -> 4732
  // 13933 + 46871 + 4732 = 65536 = 2**16
  uint8_t iGrey =
      static_cast<uint8_t>((13933 * iR + 46871 * iG + 4732 * iB) >> 16);
  return palette::pack_argb(iOpacity, iGrey, iGrey, iGrey);
}

//! Convert a colour by swapping red and blue channel.
/*!
    @param iOpacity Opacity of the pixel.
    @param iR Red colour intensity.
    @param iG Green colour intensity.
    @param iB Blue colour intensity.
    @return 32bpp colour pixel with red and blue swapped.
 */
inline uint32_t makeSwapRedBlue(uint8_t iOpacity, uint8_t iR, uint8_t iG,
                                uint8_t iB) {
  // http://en.wikipedia.org/wiki/Grayscale#Converting_color_to_grayscale
  // The Y factor for red is 0.2126, and for blue 0.0722. This means red is
  // about 3 times stronger than blue. Simple swapping channels will thus
  // distort the balance. This code compensates for that by computing red  =
  // blue * 0.0722 / 0.2126 = blue * 1083 / 3189 blue = red  * 0.2126 / 0.0722
  // = red  * 1063 / 361 (clipped at max blue, 255)
  uint8_t iNewRed = static_cast<uint8_t>(iB * 1083 / 3189);
  int iNewBlue = iR * 1063 / 361;
  if (iNewBlue > 255) iNewBlue = 255;
  return palette::pack_argb(iOpacity, iNewRed, iG,
                            static_cast<uint8_t>(iNewBlue));
}

uint8_t convert_6bit_to_8bit_colour_component(uint8_t colour_component) {
  constexpr uint8_t mask_6bit = 0x3F;
  return static_cast<uint8_t>(std::lround(
      (colour_component & mask_6bit) * static_cast<double>(0xFF) / mask_6bit));
}

//! Get the intersection of two SDL_Rects. The output rect can be a
//  pointer to either of the two input rects.
/*!
    @param a Pointer to first SDL_Rect to be intersected
    @param b Pointer to second SDL_Rect to be intersected
    @param[out] out The intersection of SDL_Rect |a| and |b|.
 */
void intersectRect(const SDL_Rect& a, const SDL_Rect& b, SDL_Rect* out) {
  // The intersection of the rectangles is the higher of the lower bounds and
  // the lower of the higher bounds, clamped to a zero size.
  clip_rect::x_y_type maxX = std::min(a.x + a.w, b.x + b.w);
  clip_rect::x_y_type maxY = std::min(a.y + a.h, b.y + b.h);
  out->x = std::max(a.x, b.x);
  out->y = std::max(a.y, b.y);
  out->w = maxX - out->x;
  out->h = maxY - out->y;

  // Make sure that we clamp the values to 0.
  if (out->w <= 0 || out->h <= 0) {
    out->w = 0;
    out->h = 0;
  }
}

//! Get the enclosing rect of an SDL_Rect scaled by the given scale factor.
//  Scaling the rect is location dependent, as non-integer scale factors
//  require that same size rects be +/-1 pixel different in size depending
//  on location.
/*!
    @param rect Pointer to the SDL_Rect to be scaled.
    @param scale_factor Scale to be applied to the rectangle.
    @param[out] dst_rect Enclosing SDL_Rect of rect scaled by scale_factor.
 */
void getEnclosingScaleRect(const SDL_Rect* rect, double scale_factor,
                           SDL_Rect* dst_rect) {
  // When scaling a rect, we use the scaled position of the bottom-right corner
  // to determine the size depending on where on the screen the rect is. Compute
  // width and height first so that we can support when rect == dst_rect.
  int dst_x = static_cast<int>(scale_factor * rect->x);
  int dst_y = static_cast<int>(scale_factor * rect->y);
  dst_rect->w =
      static_cast<int>(ceil(scale_factor * (rect->x + rect->w))) - dst_x;
  dst_rect->h =
      static_cast<int>(ceil(scale_factor * (rect->y + rect->h))) - dst_y;
  dst_rect->x = dst_x;
  dst_rect->y = dst_y;
}

//! Get the scaled rect of an SDL_Rect scaled by the given scale factor.
/*!
    @param rect Pointer to the SDL_Rect to be scaled.
    @param scale_factor Scale to be applied to the rectangle.
    @param[out] dst_rect Enclosing SDL_FRect of rect scaled by scale_factor.
 */
void get_scale_rect(const SDL_FRect* rect, double scale_factor,
                    SDL_FRect* dst_rect) {
  dst_rect->x = static_cast<float>(rect->x * scale_factor) - frect_overdraw;
  dst_rect->y = static_cast<float>(rect->y * scale_factor) - frect_overdraw;
  dst_rect->w = static_cast<float>(rect->w * scale_factor) + 2 * frect_overdraw;
  dst_rect->h = static_cast<float>(rect->h * scale_factor) + 2 * frect_overdraw;
}

class scoped_color_mod {
 public:
  scoped_color_mod(SDL_Texture* pTexture, int r, int g, int b)
      : texture(pTexture) {
    if (!SDL_SetTextureColorMod(texture, r, g, b)) {
      throw std::runtime_error(SDL_GetError());
    }
  }

  ~scoped_color_mod() { SDL_SetTextureColorMod(texture, 0xFF, 0xFF, 0xFF); }

 private:
  SDL_Texture* texture;
};

/**
 * Applies or removes letterboxing while preserving 1:1 pixel output
 * with the renderer for crisp output.
 *
 * \param renderer - The SDL_Renderer to apply to
 * \param fullscreen - Whether the window is fullscreen. In window mode it is
 *                     assumed that the aspect ratio matches the window and no
 *                     letterbox is needed.
 * \param ar_w - The aspect ratio width, e.g. 16 in 16:9, or 4 in 4:3. Can use
 *               the target resolution width.
 * \param ar_h - The aspect ratio height, e.g. 9 in 16:9, or 3 in 4:3. Can use
 *               the target resolution height.
 */
void apply_letterbox(SDL_Renderer* renderer, bool apply_aspect_4_3) {
  // If not fullscreen we can assume a match and exit early
  SDL_SetRenderViewport(renderer, nullptr);
  if (!apply_aspect_4_3) {
    return;
  }

  int w;
  int h;
  // Get the true render size (without any letterbox/logical voodoo)
  SDL_GetRenderOutputSize(renderer, &w, &h);

  float wf = static_cast<float>(w);
  float hf = static_cast<float>(h);
  float real_ar = wf / hf;
  constexpr float target_ar = 4.0 / 3.0;

  // If we are closer than 0.01 to the target aspect ratio, assume we
  // meant to match.
  if (std::abs(real_ar - target_ar) < 0.01) {
    return;
  }

  int target_w;
  int target_h;

  // Otherwise determine if we are letterboxing vertically or horizontally to
  // preserve the target aspect ratio.

  // If the real aspect ratio is greater than the target aspect ratio it means
  // the screen is wider than the target - we want vertical bars.
  // Otherwise, we want horizontal bars.
  if (real_ar > target_ar) {
    target_w = static_cast<int>(hf * target_ar);
    target_h = h;
  } else {
    target_w = w;
    target_h = static_cast<int>(wf / target_ar);
  }

  SDL_Rect viewport = {(w - target_w) / 2, (h - target_h) / 2, target_w,
                       target_h};
  SDL_SetRenderViewport(renderer, &viewport);
}

/**
 * Applies or removes letterboxing while preserving 1:1 pixel output
 * with the renderer for crisp output.
 *
 * It is assumed that no existing viewport is applied when this function is
 * called.
 *
 * \param renderer - The SDL_Renderer to apply to
 * \param size - The target area to letterbox
 */
void apply_letterbox_for_target_size(SDL_Renderer* renderer, render_size size) {
  int w;
  int h;
  // Get the true render size (without any letterbox/logical voodoo)
  SDL_GetRenderOutputSize(renderer, &w, &h);

  SDL_Rect viewport = {(w - size.width) / 2, (h - size.height) / 2, size.width,
                       size.height};
  SDL_SetRenderViewport(renderer, &viewport);
}

void apply_resolution_override(SDL_Renderer* renderer, render_size size,
                               scale_mode scale_mode) {
  switch (scale_mode) {
    case scale_mode::none:
      SDL_SetRenderLogicalPresentation(renderer, size.width, size.height,
                                       SDL_LOGICAL_PRESENTATION_DISABLED);
      apply_letterbox_for_target_size(renderer, size);
      break;
    case scale_mode::integer:
      SDL_SetRenderLogicalPresentation(renderer, size.width, size.height,
                                       SDL_LOGICAL_PRESENTATION_INTEGER_SCALE);
      break;
    case scale_mode::nearest:
    case scale_mode::linear:
      SDL_SetRenderLogicalPresentation(renderer, size.width, size.height,
                                       SDL_LOGICAL_PRESENTATION_LETTERBOX);
      break;
  }
}

}  // namespace

void trigger_mouse_motion() {
  float x, y;
  SDL_MouseButtonFlags flags = SDL_GetMouseState(&x, &y);
  SDL_Window* win = SDL_GetMouseFocus();
  SDL_WindowID win_id = win ? SDL_GetWindowID(win) : 0;

  SDL_Event evt;
  SDL_zero(evt);
  evt.type = SDL_EVENT_MOUSE_MOTION;
  evt.motion.state = flags;
  evt.motion.windowID = win_id;
  evt.motion.timestamp = SDL_GetTicks();
  evt.motion.x = x;
  evt.motion.y = y;
  evt.motion.xrel = 0.0f;
  evt.motion.yrel = 0.0f;
  SDL_PushEvent(&evt);
}

palette::palette(const uint8_t* pData, size_t iDataLength, bool is8bit) {
  int stride;
  if (iDataLength == 256 * 3) {
    stride = 3;  // RGB
  } else if (iDataLength == 256 * 4) {
    stride = 4;  // RGBA
  } else {
    throw std::runtime_error(
        "Invalid palette data length. Must be 768 or 1024 bytes.");
  }

  for (int i = 0; i < color_count; ++i, pData += stride) {
    uint8_t iR =
        is8bit ? pData[0] : convert_6bit_to_8bit_colour_component(pData[0]);
    uint8_t iG =
        is8bit ? pData[1] : convert_6bit_to_8bit_colour_component(pData[1]);
    uint8_t iB =
        is8bit ? pData[2] : convert_6bit_to_8bit_colour_component(pData[2]);
    uint8_t iA = stride == 4 ? pData[3] : 0xFF;
    uint32_t iColour = pack_argb(iA, iR, iG, iB);
    // Remap magenta to transparent
    if (iColour == pack_argb(0xFF, 0xFF, 0x00, 0xFF))
      iColour = pack_argb(0x00, 0x00, 0x00, 0x00);
    colour_index_to_argb_map[i] = iColour;
  }
}

bool palette::set_entry(int iEntry, uint8_t iR, uint8_t iG, uint8_t iB) {
  if (iEntry < 0 || iEntry >= color_count) return false;
  uint32_t iColour = pack_argb(0xFF, iR, iG, iB);
  // Remap magenta to transparent
  if (iColour == pack_argb(0xFF, 0xFF, 0x00, 0xFF))
    iColour = pack_argb(0x00, 0x00, 0x00, 0x00);
  colour_index_to_argb_map[iEntry] = iColour;
  return true;
}

const std::array<argb_colour, palette::color_count>& palette::get_argb_data()
    const {
  return colour_index_to_argb_map;
}

void full_colour_renderer::decode_image(const uint8_t* pImg,
                                        const palette* pPalette,
                                        uint32_t iSpriteFlags) {
  if (width <= 0) {
    throw std::logic_error("width cannot be <= 0 when decoding an image");
  }
  if (height <= 0) {
    throw std::logic_error("height cannot be <= 0 when decoding an image");
  }

  iSpriteFlags &= thdf_alt32_mask;

  const auto& pColours = pPalette->get_argb_data();
  for (;;) {
    uint8_t iType = *pImg++;
    size_t iLength = iType & 63;
    switch (iType >> 6) {
      case 0:  // Fixed fully opaque 32bpp pixels
        while (iLength > 0) {
          uint32_t iColour;
          if (iSpriteFlags == thdf_alt32_blue_red_swap)
            iColour = makeSwapRedBlue(0xFF, pImg[0], pImg[1], pImg[2]);
          else if (iSpriteFlags == thdf_alt32_grey_scale)
            iColour = makeGreyScale(0xFF, pImg[0], pImg[1], pImg[2]);
          else
            iColour = palette::pack_argb(0xFF, pImg[0], pImg[1], pImg[2]);
          push_pixel(iColour);
          pImg += 3;
          iLength--;
        }
        break;

      case 1:  // Fixed partially transparent 32bpp pixels
      {
        uint8_t iOpacity = *pImg++;
        while (iLength > 0) {
          uint32_t iColour;
          if (iSpriteFlags == thdf_alt32_blue_red_swap)
            iColour = makeSwapRedBlue(0xFF, pImg[0], pImg[1], pImg[2]);
          else if (iSpriteFlags == thdf_alt32_grey_scale)
            iColour = makeGreyScale(iOpacity, pImg[0], pImg[1], pImg[2]);
          else
            iColour = palette::pack_argb(iOpacity, pImg[0], pImg[1], pImg[2]);

          push_pixel(iColour);
          pImg += 3;
          iLength--;
        }
        break;
      }

      case 2:  // Fixed fully transparent pixels
      {
        static const uint32_t iTransparent = palette::pack_argb(0, 0, 0, 0);

        while (iLength > 0) {
          push_pixel(iTransparent);
          iLength--;
        }
        break;
      }

      case 3:  // Recolour layer
      {
        uint8_t iTable = *pImg++;
        pImg++;  // Skip reading the opacity for now.
        if (iTable == 0xFF) {
          // Legacy sprite data. Use the palette to recolour the
          // layer. Note that the iOpacity is ignored here.
          while (iLength > 0) {
            push_pixel(pColours[*pImg++]);
            iLength--;
          }
        } else {
          // TODO: Add proper recolour layers, where RGB comes from
          // table 'iTable' at index *pImg (iLength times), and
          // opacity comes from the byte after the iTable byte.
          //
          // For now just draw black pixels, so it won't go unnoticed.
          while (iLength > 0) {
            uint32_t iColour = palette::pack_argb(0xFF, 0, 0, 0);
            push_pixel(iColour);
            iLength--;
          }
        }
        break;
      }
    }

    if (y >= height) break;
  }
  if (y != height || x != 0) {
    throw std::logic_error("Image data does not match given dimensions");
  }
}

full_colour_storing::full_colour_storing(uint32_t* pDest, int iWidth,
                                         int iHeight)
    : full_colour_renderer(iWidth, iHeight) {
  destination = pDest;
}

void full_colour_storing::store_argb(uint32_t pixel) { *destination++ = pixel; }

wx_storing::wx_storing(uint8_t* pRGBData, uint8_t* pAData, int iWidth,
                       int iHeight)
    : full_colour_renderer(iWidth, iHeight) {
  rgb_data = pRGBData;
  alpha_data = pAData;
}

void wx_storing::store_argb(uint32_t pixel) {
  rgb_data[0] = palette::get_red(pixel);
  rgb_data[1] = palette::get_green(pixel);
  rgb_data[2] = palette::get_blue(pixel);
  rgb_data += 3;

  *alpha_data++ = palette::get_alpha(pixel);
}

render_target::scoped_target_texture::scoped_target_texture(
    render_target* pTarget, vec2<float> pos, int iWidth, int iHeight,
    bool bScale)
    : scoped_target_texture(pTarget, pos.x, pos.y, iWidth, iHeight, bScale,
                            0.0f, 0.0f, 0.0f) {}

render_target::scoped_target_texture::scoped_target_texture(
    render_target* pTarget, float iX, float iY, int iWidth, int iHeight,
    bool bScale, float iExitScale, float iCompositeX, float iCompositeY)
    : target(pTarget),
      previous_target(target->current_target),
      rect({iX, iY, static_cast<float>(iWidth), static_cast<float>(iHeight)}),
      scale(bScale),
      exit_scale(iExitScale),
      composite_x(iCompositeX),
      composite_y(iCompositeY) {
  if (!target->supports_target_textures) return;

  texture = target->acquire_target_texture(iWidth, iHeight);
  if (!texture) return;

  if (!SDL_SetRenderTarget(target->renderer, texture)) {
    std::fprintf(stderr, "scoped_target_texture error: %s", SDL_GetError());
    target->release_target_texture(texture);
    texture = nullptr;
    return;
  }

  // Clear the entire backing texture (including any bucket padding) to
  // transparent black, then restrict the viewport to the logical region.
  SDL_SetRenderClipRect(target->renderer, nullptr);
  SDL_SetRenderViewport(target->renderer, nullptr);
  SDL_SetRenderDrawColor(target->renderer, 0, 0, 0, SDL_ALPHA_TRANSPARENT);
  SDL_RenderClear(target->renderer);
  SDL_Rect viewport = {0, 0, iWidth, iHeight};
  SDL_SetRenderViewport(target->renderer, &viewport);
  target->current_target = this;
}

void render_target::scoped_target_texture::offset(SDL_FRect& targetRect) const {
  targetRect.x -= rect.x;
  targetRect.y -= rect.y;
}

double render_target::scoped_target_texture::scale_factor() const {
  return scale ? target->global_scale_factor : 1.0;
}

bool render_target::scoped_target_texture::is_target() const { return texture; }

void render_target::scoped_target_texture::queue_text(
    const font* pFont, const char* sMessage, size_t iMessageLength, float iX,
    float iY, float iWidth, int iMaxRows, int iSkipRows, int iAlign,
    bool bWrapped) {
  queued_text oEntry;
  oEntry.font_ptr = pFont;
  oEntry.message.assign(sMessage, iMessageLength);
  oEntry.x = iX;
  oEntry.y = iY;
  oEntry.width = iWidth;
  oEntry.max_rows = iMaxRows;
  oEntry.skip_rows = iSkipRows;
  oEntry.align = iAlign;
  oEntry.wrapped = bWrapped;
  text_queue.push_back(std::move(oEntry));
}

void render_target::scoped_target_texture::discard() { discarded = true; }

render_target::scoped_target_texture::~scoped_target_texture() {
  if (!texture) return;

  // Restore previous context.
  if (!SDL_SetRenderTarget(target->renderer, previous_target
                                                 ? previous_target->texture
                                                 : nullptr)) {
    std::fprintf(stderr, "scoped_target_texture destructor error: %s",
                 SDL_GetError());
  }
  SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND);
  target->current_target = previous_target;
  if (discarded) {
    target->release_target_texture(texture);
    return;
  }
  if (exit_scale > 0.0f) {
    // Premultiplied buffer: the backing holds premultiplied content, so
    // composite it with the premultiplied over operator at the buffer
    // position.
    SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND_PREMULTIPLIED);
    SDL_FRect src_rect = {0.0f, 0.0f, rect.w, rect.h};
    SDL_FRect dst_rect = {composite_x, composite_y, rect.w * exit_scale,
                          rect.h * exit_scale};
    if (!SDL_RenderTexture(target->renderer, texture, &src_rect, &dst_rect)) {
      std::fprintf(stderr,
                   "scoped_target_texture failed to composite buffer: %s",
                   SDL_GetError());
    }
    // Replay text queued while the buffer was active. Queued positions are
    // buffer-local at native scale; shift them by the buffer position.
    for (const queued_text& oText : text_queue) {
      float iX = oText.x + composite_x;
      float iY = oText.y + composite_y;
      if (oText.wrapped) {
        oText.font_ptr->draw_text_wrapped(
            target, oText.message.data(), oText.message.size(), {iX, iY},
            static_cast<int>(oText.width), oText.max_rows, oText.skip_rows,
            static_cast<text_alignment>(oText.align));
      } else {
        oText.font_ptr->draw_text(target, oText.message.data(),
                                  oText.message.size(), {iX, iY});
      }
    }
  } else if (scale) {
    // If the target texture is already scaled, skip the global scale factor
    // by drawing directly.
    SDL_FRect src_rect = {0.0f, 0.0f, rect.w, rect.h};
    if (!SDL_RenderTexture(target->renderer, texture, &src_rect, &rect)) {
      std::fprintf(stderr,
                   "scoped_target_texture destructor failed to render: %s",
                   SDL_GetError());
    }
  } else {
    SDL_Rect src_rect = {0, 0, static_cast<int>(rect.w),
                         static_cast<int>(rect.h)};
    target->draw(texture, &src_rect, &rect, 0);
  }
  target->release_target_texture(texture);
}

render_target::render_target(const render_target_creation_params& params)
    : direct_zoom{params.direct_zoom},
      aspect_ratio_4_3{params.aspect_ratio_4_3 && !params.override_resolution},
      override_resolution{params.override_resolution},
      override_resolution_scale_mode{params.resolution_scale_mode} {
  pixel_format = SDL_GetPixelFormatDetails(SDL_PIXELFORMAT_ABGR8888);

  SDL_PropertiesID winProps = SDL_CreateProperties();
  SDL_SetStringProperty(winProps, SDL_PROP_WINDOW_CREATE_TITLE_STRING,
                        "CorsixTH");
  SDL_SetNumberProperty(winProps, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER,
                        params.size.width);
  SDL_SetNumberProperty(winProps, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER,
                        params.size.height);
  SDL_SetNumberProperty(winProps, SDL_PROP_WINDOW_CREATE_FLAGS_NUMBER,
                        SDL_WINDOW_RESIZABLE);
  SDL_SetBooleanProperty(winProps, SDL_PROP_WINDOW_CREATE_HIDDEN_BOOLEAN, true);
  SDL_SetBooleanProperty(winProps, SDL_PROP_WINDOW_CREATE_FULLSCREEN_BOOLEAN,
                         params.fullscreen);
  SDL_SetBooleanProperty(winProps, SDL_PROP_WINDOW_CREATE_MAXIMIZED_BOOLEAN,
                         params.maximised);
  SDL_SetBooleanProperty(winProps,
                         SDL_PROP_WINDOW_CREATE_HIGH_PIXEL_DENSITY_BOOLEAN,
                         params.hidpi);
  window = SDL_CreateWindowWithProperties(winProps);
  SDL_DestroyProperties(winProps);
  if (!window) {
    throw std::runtime_error(SDL_GetError());
  }

  SDL_PropertiesID renderProps = SDL_CreateProperties();
  SDL_SetPointerProperty(renderProps, SDL_PROP_RENDERER_CREATE_WINDOW_POINTER,
                         window);
  SDL_SetNumberProperty(renderProps,
                        SDL_PROP_RENDERER_CREATE_PRESENT_VSYNC_NUMBER,
                        params.present_immediate ? 0 : 1);
  renderer = SDL_CreateRendererWithProperties(renderProps);
  SDL_DestroyProperties(renderProps);
  if (!renderer) {
    throw std::runtime_error(SDL_GetError());
  }

  const Sint64 max_tex_prop =
      SDL_GetNumberProperty(SDL_GetRendererProperties(renderer),
                            SDL_PROP_RENDERER_MAX_TEXTURE_SIZE_NUMBER, 0);
  if (max_tex_prop > 0) {
    max_texture_size = static_cast<int>(
        std::min<Sint64>(max_tex_prop, std::numeric_limits<int>::max()));
  }

  auto testTexture = SDL_CreateTexture(renderer, SDL_PIXELFORMAT_ARGB8888,
                                       SDL_TEXTUREACCESS_TARGET, 16, 16);
  if (!testTexture) {
    std::fprintf(stderr,
                 "Could not create target texture, assuming unsupported: %s",
                 SDL_GetError());
  }
  supports_target_textures = !!testTexture;
  SDL_DestroyTexture(testTexture);

  SDL_SetWindowMinimumSize(window, params.min_size.width,
                           params.min_size.height);

  SDL_ShowWindow(window);
  SDL_SyncWindow(window);

  // Apply after showing and syncing the window, otherwise the dimensions
  // don't take into account fullscreen as seen on Wayland in SDL 3.6.10
  apply_letterbox(renderer, aspect_ratio_4_3);

  if (params.override_resolution) {
    apply_resolution_override(renderer, params.resolution,
                              override_resolution_scale_mode);
  }

  // Workaround for https://github.com/libsdl-org/SDL/issues/13920 on MacOS
  SDL_Event evt;
  while (SDL_PollEvent(&evt)) {
  }
  SDL_RaiseWindow(window);
}

render_target::~render_target() {
  zoom_buffer.reset();
  destroy_target_texture_pool();

  if (renderer) {
    SDL_DestroyRenderer(renderer);
    renderer = nullptr;
  }

  if (window) {
    SDL_DestroyWindow(window);
    window = nullptr;
  }
}

bool render_target::update(const render_target_creation_params& params) {
  this->aspect_ratio_4_3 =
      params.aspect_ratio_4_3 && !params.override_resolution;
  this->override_resolution = params.override_resolution;
  this->override_resolution_scale_mode = params.resolution_scale_mode;
  bool bIsFullscreen = ((SDL_GetWindowFlags(window) & SDL_WINDOW_FULLSCREEN) ==
                        SDL_WINDOW_FULLSCREEN);
  if (bIsFullscreen != params.fullscreen) {
    SDL_SetWindowFullscreen(window, params.fullscreen);
  }

  if (!params.fullscreen && !params.maximised) {
    SDL_RestoreWindow(window);
  } else if (params.maximised) {
    SDL_MaximizeWindow(window);
  }

  SDL_SetWindowSize(window, params.size.width, params.size.height);

  int old_min_width;
  int old_min_height;
  SDL_GetWindowMinimumSize(window, &old_min_width, &old_min_height);
  if (old_min_width != params.min_size.width ||
      old_min_height != params.min_size.height) {
    SDL_SetWindowMinimumSize(window, params.min_size.width,
                             params.min_size.height);
  }

  SDL_SyncWindow(window);

  apply_letterbox(renderer, aspect_ratio_4_3);
  if (params.override_resolution) {
    apply_resolution_override(renderer, params.resolution,
                              override_resolution_scale_mode);
  } else {
    SDL_SetRenderLogicalPresentation(renderer, params.resolution.width,
                                     params.resolution.height,
                                     SDL_LOGICAL_PRESENTATION_DISABLED);
  }
  trigger_mouse_motion();

  return true;
}

void render_target::on_pixel_size_change() {
  apply_letterbox(renderer, aspect_ratio_4_3);
}

bool render_target::set_scale_factor(double fScale, scaled_items eWhatToScale) {
  zoom_buffer.reset();
  scale_bitmaps = false;

  bool no_zoom = fScale >= 0.999 && fScale <= 1.001;
  if (no_zoom) {
    fScale = 1.0;
  }

  if (eWhatToScale == scaled_items::bitmaps) {
    scale_bitmaps = true;
    bitmap_scale_factor = fScale;
    return true;
  }

  if (fScale <= 0.000 || eWhatToScale != scaled_items::all) {
    return false;
  }

  // no zoom case
  if (direct_zoom || no_zoom) {
    if (supports_target_textures && override_resolution &&
        override_resolution_scale_mode == scale_mode::linear) {
      // Even when not using zoom textures, we need to draw to a full screen
      // texture to support linear scaling.
      auto [width, height] = get_size();
      zoom_buffer = std::make_unique<scoped_target_texture>(
          this, vec2<float>{}, width, height, /* bScale = */ true);
    }
    global_scale_factor = fScale;
    return true;
  }

  // without target textures we cannot zoom
  if (!supports_target_textures) {
    return false;
  }

  // Draw everything from now until the next scale to zoom_texture
  // with the appropriate virtual size, which will be copied scaled to
  // fit the window.
  auto [width, height] = get_size();
  int virtWidth = static_cast<int>(width / fScale);
  int virtHeight = static_cast<int>(height / fScale);

  zoom_buffer = std::make_unique<scoped_target_texture>(
      this, vec2<float>{}, virtWidth, virtHeight, /* bScale = */ false);
  if (!zoom_buffer->is_target()) {
    std::cout << "Warning: Could not render to zoom texture - "
              << SDL_GetError() << "\n";

    return false;
  }

  global_scale_factor = fScale;
  return true;
}

void render_target::set_caption(const char* sCaption) {
  SDL_SetWindowTitle(window, sCaption);
}

const char* render_target::get_renderer_details() const {
  return SDL_GetRendererName(renderer);
}

const char* render_target::get_last_error() { return SDL_GetError(); }

bool render_target::start_frame() {
  ++frame_seq;
  prune_target_texture_pool();

  fill_black();
  return true;
}

bool render_target::end_frame() {
  zoom_buffer.reset();

  // End the frame by adding the cursor and possibly a filter.
  if (game_cursor) {
    game_cursor->draw(this, cursor_pos);
  }
  if (blue_filter_active) {
    SDL_SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_BLEND);
    SDL_SetRenderDrawColor(renderer, 51, 51, 255,
                           128);  // r=0.2, g=0.2, b=1, a=0.5 .
    SDL_RenderFillRect(renderer, nullptr);
  }

  SDL_RenderPresent(renderer);
  FrameMark;
  return true;
}

bool render_target::fill_black() {
  SDL_SetRenderDrawColor(renderer, 0, 0, 0, SDL_ALPHA_OPAQUE);
  SDL_RenderClear(renderer);

  return true;
}

bool render_target::fill_colour(uint32_t colour) {
  SDL_SetRenderDrawColor(renderer, palette::get_red(colour),
                         palette::get_green(colour), palette::get_blue(colour),
                         palette::get_alpha(colour));
  SDL_RenderClear(renderer);

  return true;
}

void render_target::set_blue_filter_active(bool bActivate) {
  blue_filter_active = bActivate;
}

// Activate or Deactivate SDL function to capture mouse to window
void render_target::set_window_grab(bool bActivate) {
  SDL_SetWindowMouseGrab(window, bActivate);
}

bool render_target::fill_rect(uint32_t iColour, vec2<float> pos, float iW,
                              float iH) {
  SDL_FRect rcDest = {pos.x, pos.y, iW, iH};
  get_scale_rect(&rcDest, draw_scale(), &rcDest);

  Uint8 r, g, b, a;
  SDL_GetRGBA(iColour, pixel_format, nullptr, &r, &g, &b, &a);

  SDL_SetRenderDrawBlendMode(renderer, in_intermediate_buffer()
                                           ? premultiplied_accumulate_blend()
                                           : SDL_BLENDMODE_BLEND);
  SDL_SetRenderDrawColor(renderer, r, g, b, a);

  SDL_RenderFillRect(renderer, &rcDest);

  return true;
}

render_target::scoped_clip::scoped_clip(render_target* pTarget,
                                        const clip_rect* pRect)
    : target(pTarget) {
  target->push_clip_rect(pRect);
}

render_target::scoped_clip::~scoped_clip() { target->pop_clip_rect(); }

void render_target::push_clip_rect(const clip_rect* pRect) {
  const SDL_Rect* previous_clip = nullptr;
  if (!clip_rects.empty()) {
    previous_clip = &clip_rects.top();
  }
  clip_rects.push(SDL_Rect());
  SDL_Rect& clip = clip_rects.top();
  getEnclosingScaleRect(pRect, draw_scale(), &clip);
  if (previous_clip) {
    // Ensure that this new clip does not escape any previous clips applied.
    intersectRect(clip, *previous_clip, &clip);
  }

  SDL_SetRenderClipRect(renderer, &clip);
}

void render_target::pop_clip_rect() {
  clip_rects.pop();
  if (clip_rects.empty()) {
    SDL_SetRenderClipRect(renderer, nullptr);
  } else {
    SDL_SetRenderClipRect(renderer, &clip_rects.top());
  }
}

render_size render_target::get_size() const {
  SDL_Rect rect;
  SDL_GetRenderViewport(renderer, &rect);
  return {rect.w, rect.h};
}

int render_target::get_scaled_width() const {
  int w = get_size().width;
  return static_cast<int>(w / draw_scale());
}

int render_target::get_scaled_height() const {
  int h = get_size().height;
  return static_cast<int>(h / draw_scale());
}

render_size render_target::get_display_size() const {
  const SDL_DisplayID display = SDL_GetDisplayForWindow(window);
  const SDL_DisplayMode* dm = SDL_GetDesktopDisplayMode(display);

  float pd = dm->pixel_density;
  if (pd == 0.0) {
    pd = 1.0f;
  }
  return {static_cast<int>(std::round(static_cast<float>(dm->w) * pd)),
          static_cast<int>(std::round(static_cast<float>(dm->h) * pd))};
}

window_size render_target::get_window_size() const {
  int w;
  int h;
  SDL_GetWindowSize(window, &w, &h);
  return {w, h};
}

window_size render_target::get_max_window_size() const {
  SDL_Rect rect;
  SDL_DisplayID display = SDL_GetDisplayForWindow(window);
  SDL_GetDisplayUsableBounds(display, &rect);
  return {rect.w, rect.h};
}

float render_target::get_display_scale() const {
  if (override_resolution) {
    return 1.0f;
  }

  float ds = SDL_GetWindowDisplayScale(window);
  // Returns 0 on error, but we want to just not scale in that case.
  if (ds == 0.0f) {
    ds = 1.0f;
  }
  return ds;
}

void render_target::start_nonoverlapping_draws() {
  // SDL has no optimisations for drawing lots of non-overlapping sprites
}

void render_target::finish_nonoverlapping_draws() {
  // SDL has no optimisations for drawing lots of non-overlapping sprites
}

void render_target::set_cursor(cursor* pCursor) { game_cursor = pCursor; }

void render_target::set_cursor_position(vec2<int> pos) { cursor_pos = pos; }

bool render_target::take_screenshot(const char* file_path) const {
  SDL_Surface* surface = SDL_RenderReadPixels(renderer, nullptr);
  if (surface == nullptr) return false;

  const bool ok = SDL_SavePNG(surface, file_path);

  SDL_DestroySurface(surface);

  return ok;
}

bool render_target::should_scale_bitmaps(double* pFactor) {
  if (!scale_bitmaps) return false;
  if (pFactor) *pFactor = bitmap_scale_factor;
  return true;
}

namespace {

//! Convert legacy 8bpp sprite data to recoloured 32bpp data, using special
//! recolour table 0xFF.
/*!
    @param pPixelData Legacy 8bpp pixels.
    @param iPixelDataLength Number of pixels in the \a pPixelData.
    @return Converted 32bpp pixel data, if succeeded else nullptr is returned.
   Caller should free the returned memory.
 */
uint8_t* convertLegacySprite(const uint8_t* pPixelData,
                             size_t iPixelDataLength) {
  // Recolour blocks are 63 pixels long.
  // XXX To reduce the size of the 32bpp data, transparent pixels can be
  // stored more compactly.
  size_t iNumFilled = iPixelDataLength / 63;
  size_t iRemaining = iPixelDataLength - iNumFilled * 63;
  size_t iNewSize =
      iNumFilled * (3 + 63) + ((iRemaining > 0) ? 3 + iRemaining : 0);
  uint8_t* pData = new uint8_t[iNewSize];

  uint8_t* pDest = pData;
  while (iPixelDataLength > 0) {
    size_t iLength = (iPixelDataLength >= 63) ? 63 : iPixelDataLength;
    *pDest++ =
        static_cast<uint8_t>(iLength + 0xC0);  // Recolour layer type of block.
    *pDest++ = 0xFF;  // Use special table 0xFF (which uses the palette as
                      // table).
    *pDest++ = 0xFF;  // Non-transparent.
    std::memcpy(pDest, pPixelData, iLength);
    pDest += iLength;
    pPixelData += iLength;
    iPixelDataLength -= iLength;
  }
  return pData;
}

}  // namespace

SDL_Texture* render_target::create_palettized_texture(
    int iWidth, int iHeight, const uint8_t* pPixels, const palette* pPalette,
    uint32_t iSpriteFlags) const {
  uint32_t* pARGBPixels = new uint32_t[iWidth * iHeight];

  full_colour_storing oRenderer(pARGBPixels, iWidth, iHeight);
  oRenderer.decode_image(pPixels, pPalette, iSpriteFlags);

  SDL_Texture* pTexture =
      create_texture(iWidth, iHeight, pARGBPixels, iSpriteFlags);
  delete[] pARGBPixels;
  return pTexture;
}

SDL_Texture* render_target::create_texture(int iWidth, int iHeight,
                                           const uint32_t* pPixels,
                                           uint32_t sprite_flags) const {
  SDL_Texture* pTexture =
      SDL_CreateTexture(renderer, pixel_format->format,
                        SDL_TEXTUREACCESS_STATIC, iWidth, iHeight);

  if (pTexture == nullptr) {
    throw std::runtime_error(SDL_GetError());
  }

  if (sprite_flags & thdf_nearest) {
    SDL_SetTextureScaleMode(pTexture, SDL_SCALEMODE_NEAREST);
  }

  if (!SDL_UpdateTexture(pTexture, nullptr, pPixels,
                         static_cast<int>(sizeof(*pPixels) * iWidth))) {
    throw std::runtime_error(SDL_GetError());
  }

  if (!SDL_SetTextureBlendMode(pTexture, SDL_BLENDMODE_BLEND)) {
    throw std::runtime_error(SDL_GetError());
  }

  if (!SDL_SetTextureColorMod(pTexture, 0xFF, 0xFF, 0xFF)) {
    throw std::runtime_error(SDL_GetError());
  }

  if (!SDL_SetTextureAlphaMod(pTexture, 0xFF)) {
    throw std::runtime_error(SDL_GetError());
  }

  return pTexture;
}

SDL_Texture* render_target::create_texture(SDL_Surface* surface,
                                           uint32_t sprite_flags) const {
  SDL_Texture* texture = SDL_CreateTextureFromSurface(renderer, surface);
  if (!texture) {
    throw std::runtime_error(SDL_GetError());
  }

  if (sprite_flags & thdf_nearest) {
    SDL_SetTextureScaleMode(texture, SDL_SCALEMODE_NEAREST);
  }

  if (!SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND)) {
    throw std::runtime_error(SDL_GetError());
  }

  if (!SDL_SetTextureColorMod(texture, 0xFF, 0xFF, 0xFF)) {
    throw std::runtime_error(SDL_GetError());
  }

  if (!SDL_SetTextureAlphaMod(texture, 0xFF)) {
    throw std::runtime_error(SDL_GetError());
  }
  return texture;
}

void render_target::draw(SDL_Texture* pTexture, const SDL_Rect* prcSrcRect,
                         const SDL_FRect* prcDstRect, int iFlags) {
  SDL_SetTextureAlphaMod(pTexture, 0xFF);
  if (iFlags & thdf_alpha_50) {
    SDL_SetTextureAlphaMod(pTexture, 0x80);
  } else if (iFlags & thdf_alpha_75) {
    SDL_SetTextureAlphaMod(pTexture, 0x40);
  }

  int iSDLFlip = SDL_FLIP_NONE;
  if (iFlags & thdf_flip_horizontal) iSDLFlip |= SDL_FLIP_HORIZONTAL;
  if (iFlags & thdf_flip_vertical) iSDLFlip |= SDL_FLIP_VERTICAL;

  SDL_FRect scaledDstRect;
  get_scale_rect(prcDstRect, draw_scale(), &scaledDstRect);

  std::unique_ptr<SDL_FRect> fSrcRect;
  if (prcSrcRect != nullptr) {
    fSrcRect = std::make_unique<SDL_FRect>();
    SDL_RectToFRect(prcSrcRect, fSrcRect.get());
  }
  if (current_target) current_target->offset(scaledDstRect);
  if (in_intermediate_buffer()) {
    // Accumulate straight-alpha sources into the premultiplied buffer.
    SDL_SetTextureBlendMode(pTexture, premultiplied_accumulate_blend());
  }
  if (iSDLFlip != 0) {
    // iSDLFlip may be 3 (HORIZONTAL | VERTICAL) but there is no enum value for
    // that
    if (!SDL_RenderTextureRotated(renderer, pTexture, fSrcRect.get(),
                                  &scaledDstRect, 0, nullptr,
                                  (SDL_FlipMode)iSDLFlip)) {  // NOLINT
      std::fprintf(stderr, "draw, failed to render flipped texture: %s",
                   SDL_GetError());
    }
  } else {
    if (!SDL_RenderTexture(renderer, pTexture, fSrcRect.get(),
                           &scaledDstRect)) {
      std::fprintf(stderr, "draw, failed to render texture: %s",
                   SDL_GetError());
    }
  }
  if (in_intermediate_buffer()) {
    SDL_SetTextureBlendMode(pTexture, SDL_BLENDMODE_BLEND);
  }
}

void render_target::draw_line(line_sequence* pLine, vec2<float> pos) {
  SDL_SetRenderDrawBlendMode(renderer, in_intermediate_buffer()
                                           ? premultiplied_accumulate_blend()
                                           : SDL_BLENDMODE_BLEND);
  SDL_SetRenderDrawColor(renderer, pLine->red, pLine->green, pLine->blue,
                         pLine->alpha);

  double scale = draw_scale();
  vec2<double> last = pLine->line_elements[0].pos;
  for (const line_sequence::line_element& op : pLine->line_elements) {
    if (op.type == line_sequence::line_command::line) {
      // Not the true width, but good enough for graphs
      for (int i = 0; i < pLine->width; ++i) {
        int adjI = static_cast<int>(i - pLine->width / 2);
        SDL_RenderLine(renderer, static_cast<float>((last.x + pos.x) * scale),
                       static_cast<float>((last.y + pos.y + adjI) * scale),
                       static_cast<float>((op.pos.x + pos.x) * scale),
                       static_cast<float>((op.pos.y + pos.y + adjI) * scale));
      }
    }

    last = op.pos;
  }
}

std::unique_ptr<render_target::scoped_buffer>
render_target::begin_intermediate_drawing(vec2<int> pos, int iWidth,
                                          int iHeight) {
  // We only need an intermediate drawing if there is active scaling.
  if (draw_scale() == 1.0) return nullptr;

  return std::make_unique<scoped_target_texture>(this, pos, iWidth, iHeight,
                                                 /* bScale = */ false);
}

std::unique_ptr<render_target::scoped_buffer>
render_target::create_intermediate_buffer(float iX, float iY, int iWidth,
                                          int iHeight, float iExitScale) {
  if (!supports_target_textures || iWidth <= 0 || iHeight <= 0) {
    return nullptr;
  }

  // The scope rectangle stays at the origin so that contained draws in
  // buffer-local coordinates are not offset; the exit position is carried
  // separately.
  SDL_Texture* previous_sdl_target = SDL_GetRenderTarget(renderer);
  auto buffer = std::make_unique<scoped_target_texture>(
      this, 0.0f, 0.0f, iWidth, iHeight, /* bScale = */ false, iExitScale, iX,
      iY);
  if (!buffer->is_target()) return nullptr;

  // Buffer objects do not become the persistent render target: they are
  // drawn into through explicit buffer_draw_contexts only.
  current_target = nullptr;
  SDL_SetRenderTarget(renderer, previous_sdl_target);
  return buffer;
}

void render_target::queue_intermediate_buffer_text(
    const font* pFont, const char* sMessage, size_t iMessageLength, float iX,
    float iY, float iWidth, int iMaxRows, int iSkipRows, int iAlign,
    bool bWrapped) {
  if (current_target && current_target->is_premultiplied()) {
    current_target->queue_text(pFont, sMessage, iMessageLength, iX, iY, iWidth,
                               iMaxRows, iSkipRows, iAlign, bWrapped);
  }
}

render_target::buffer_draw_context::buffer_draw_context(
    render_target* pCanvas, scoped_target_texture* pBuffer)
    : canvas(pCanvas),
      previous_target(canvas->current_target),
      previous_sdl_target(SDL_GetRenderTarget(canvas->renderer)) {
  canvas->current_target = pBuffer;
  SDL_SetRenderTarget(canvas->renderer, pBuffer->get_texture());
}

render_target::buffer_draw_context::~buffer_draw_context() {
  canvas->current_target = previous_target;
  SDL_SetRenderTarget(canvas->renderer, previous_sdl_target);
}

th_buffer::th_buffer(render_target* pCanvas,
                     render_target::scoped_buffer* pSession)
    : canvas_ptr(pCanvas), session(pSession) {}

th_buffer::~th_buffer() {
  if (session) {
    // Destroying the buffer without compositing discards its content.
    static_cast<render_target::scoped_target_texture&>(*session).discard();
    session.reset();
  }
}

void th_buffer::composite() {
  // Destroying the session composites it at the buffer position and replays
  // the queued text.
  session.reset();
}

render_target::buffer_draw_context* th_buffer::begin_draw() {
  if (!session) return nullptr;
  active_context = std::make_unique<render_target::buffer_draw_context>(
      canvas_ptr,
      static_cast<render_target::scoped_target_texture*>(session.get()));
  return active_context.get();
}

void th_buffer::end_draw() { active_context.reset(); }

double render_target::draw_scale() const {
  if (current_target) return current_target->scale_factor();
  return global_scale_factor;
}

SDL_Texture* render_target::acquire_target_texture(int width, int height) {
  if (!pixel_format || width <= 0 || height <= 0) return nullptr;

  auto [cap_w, cap_h] = bucket_target_size(width, height, max_texture_size);
  const size_t bucket_area =
      static_cast<size_t>(cap_w) * static_cast<size_t>(cap_h);
  const size_t max_reuse_area =
      bucket_area <= std::numeric_limits<size_t>::max() /
                         max_target_pool_oversize_factor
          ? bucket_area * max_target_pool_oversize_factor
          : std::numeric_limits<size_t>::max();

  // Best-fit reuse: pick the smallest idle texture that fits the requested
  // region within the oversize bound, avoiding cross-frame reuse of textures
  // already used this frame and preventing tiny UI targets from pinning large
  // zoom buffers.
  target_texture_entry* best_entry = nullptr;
  size_t best_area = std::numeric_limits<size_t>::max();
  for (target_texture_entry& entry : target_texture_pool) {
    if (entry.in_use || entry.last_used_frame >= frame_seq ||
        entry.width < width || entry.height < height) {
      continue;
    }
    const size_t entry_area =
        static_cast<size_t>(entry.width) * static_cast<size_t>(entry.height);
    if (entry_area <= max_reuse_area && entry_area < best_area) {
      best_entry = &entry;
      best_area = entry_area;
    }
  }
  if (best_entry) {
    best_entry->in_use = true;
    best_entry->last_used_frame = frame_seq;
    return best_entry->texture;
  }

  // Pool miss: allocate a bucketed texture first.
  int tex_w = std::max(cap_w, width);
  int tex_h = std::max(cap_h, height);
  SDL_Texture* texture = SDL_CreateTexture(
      renderer, pixel_format->format, SDL_TEXTUREACCESS_TARGET, tex_w, tex_h);
  if (!texture && (tex_w != width || tex_h != height)) {
    // Fallback to exact dimensions if the bucketed allocation fails despite
    // max-size clamping.
    tex_w = width;
    tex_h = height;
    texture = SDL_CreateTexture(renderer, pixel_format->format,
                                SDL_TEXTUREACCESS_TARGET, tex_w, tex_h);
  }
  if (!texture) return nullptr;

  size_t total_bytes = texture_byte_size(tex_w, tex_h, pixel_format);
  for (const target_texture_entry& entry : target_texture_pool) {
    total_bytes += texture_byte_size(entry.width, entry.height, pixel_format);
  }

  while (target_texture_pool.size() >= max_target_pool_entries ||
         total_bytes > max_target_pool_bytes) {
    size_t lru_idx = target_texture_pool.size();
    uint64_t oldest_frame = std::numeric_limits<uint64_t>::max();
    for (size_t i = 0; i < target_texture_pool.size(); ++i) {
      const target_texture_entry& entry = target_texture_pool[i];
      if (!entry.in_use && entry.last_used_frame < frame_seq &&
          entry.last_used_frame < oldest_frame) {
        oldest_frame = entry.last_used_frame;
        lru_idx = i;
      }
    }
    if (lru_idx == target_texture_pool.size()) break;

    total_bytes -=
        texture_byte_size(target_texture_pool[lru_idx].width,
                          target_texture_pool[lru_idx].height, pixel_format);
    SDL_DestroyTexture(target_texture_pool[lru_idx].texture);
    target_texture_pool[lru_idx] = target_texture_pool.back();
    target_texture_pool.pop_back();
  }

  target_texture_pool.push_back({texture, tex_w, tex_h, frame_seq, true});
  return texture;
}

void render_target::release_target_texture(SDL_Texture* texture) {
  if (!texture) return;
  for (target_texture_entry& entry : target_texture_pool) {
    if (entry.texture == texture) {
      entry.in_use = false;
      entry.last_used_frame = frame_seq;
      return;
    }
  }
  SDL_DestroyTexture(texture);
}

void render_target::prune_target_texture_pool() {
  size_t i = 0;
  while (i < target_texture_pool.size()) {
    const target_texture_entry& entry = target_texture_pool[i];
    if (!entry.in_use &&
        frame_seq - entry.last_used_frame > target_pool_idle_ttl_frames) {
      SDL_DestroyTexture(entry.texture);
      target_texture_pool[i] = target_texture_pool.back();
      target_texture_pool.pop_back();
    } else {
      ++i;
    }
  }
}

void render_target::destroy_target_texture_pool() {
  for (const target_texture_entry& entry : target_texture_pool) {
    SDL_DestroyTexture(entry.texture);
  }
  target_texture_pool.clear();
}

raw_bitmap::~raw_bitmap() {
  if (texture) {
    SDL_DestroyTexture(texture);
  }
}

render_size raw_bitmap::get_size() const { return {width, height}; }

void raw_bitmap::set_palette(const palette* pPalette) {
  bitmap_palette = pPalette;
}

void raw_bitmap::load_from_th_file(const uint8_t* pPixelData,
                                   size_t iPixelDataLength, int iWidth,
                                   render_target* pEventualCanvas,
                                   uint32_t spriteFlags) {
  if (pEventualCanvas == nullptr) {
    throw std::invalid_argument("pEventualCanvas cannot be null");
  }

  uint8_t* converted_sprite = convertLegacySprite(pPixelData, iPixelDataLength);

  int iHeight = static_cast<int>(iPixelDataLength) / iWidth;
  texture = pEventualCanvas->create_palettized_texture(
      iWidth, iHeight, converted_sprite, bitmap_palette,
      thdf_alt32_plain | spriteFlags);
  delete[] converted_sprite;

  width = iWidth;
  height = iHeight;
  target = pEventualCanvas;
}

void raw_bitmap::load_from_png(const uint8_t* pixelData,
                               const size_t pixelDataLength,
                               render_target* eventualCanvas,
                               uint32_t spriteFlags) {
  if (eventualCanvas == nullptr) {
    throw std::invalid_argument("pEventualCanvas cannot be null");
  }

  SDL_IOStream* pngStream = SDL_IOFromConstMem(pixelData, pixelDataLength);
  SDL_Surface* s = SDL_LoadPNG_IO(pngStream, true);
  texture = eventualCanvas->create_texture(s, spriteFlags);

  width = s->w;
  height = s->h;
  target = eventualCanvas;

  SDL_DestroySurface(s);
}

namespace {

/**
 * Test whether the loaded full colour sprite loads correctly.
 * @param pData Data of the sprite.
 * @param iDataLength Length of the sprite data.
 * @param iWidth Width of the sprite.
 * @param iHeight Height of the sprite.
 * @return Whether the sprite loads correctly (at the end of the sprite, all
 * data is used).
 */
bool testSprite(const uint8_t* pData, size_t iDataLength, int iWidth,
                int iHeight) {
  if (iWidth <= 0 || iHeight <= 0) return true;

  size_t iCount = iWidth * iHeight;
  while (iCount > 0) {
    if (iDataLength < 1) return false;
    iDataLength--;
    uint8_t iType = *pData++;

    size_t iLength = iType & 63;
    switch (iType >> 6) {
      case 0:  // Fixed fully opaque 32bpp pixels
        if (iCount < iLength || iDataLength < iLength * 3) return false;
        iCount -= iLength;
        iDataLength -= iLength * 3;
        pData += iLength * 3;
        break;

      case 1:  // Fixed partially transparent 32bpp pixels
        if (iDataLength < 1) return false;
        iDataLength--;
        pData++;  // Opacity byte.

        if (iCount < iLength || iDataLength < iLength * 3) return false;
        iCount -= iLength;
        iDataLength -= iLength * 3;
        pData += iLength * 3;
        break;

      case 2:  // Fixed fully transparent pixels
        if (iCount < iLength) return false;
        iCount -= iLength;
        break;

      case 3:  // Recolour layer
        if (iDataLength < 2) return false;
        iDataLength -= 2;
        pData += 2;  // Table number, opacity byte.

        if (iCount < iLength || iDataLength < iLength) return false;
        iCount -= iLength;
        iDataLength -= iLength;
        pData += iLength;
        break;
    }
  }
  return iDataLength == 0;
}

}  // namespace

void raw_bitmap::draw(render_target* pCanvas, vec2<float> pos) {
  draw(pCanvas, pos, {}, width, height);
}

void raw_bitmap::draw(render_target* pCanvas, vec2<float> pos, vec2<int> src,
                      int iWidth, int iHeight, double fScaleFactor) {
  if (texture == nullptr) return;

  if (fScaleFactor <= 0 && !pCanvas->should_scale_bitmaps(&fScaleFactor)) {
    fScaleFactor = 1;
  }

  const SDL_Rect rcSrc = {src.x, src.y, iWidth, iHeight};
  const SDL_FRect rcDest = {pos.x, pos.y,
                            static_cast<float>(iWidth * fScaleFactor),
                            static_cast<float>(iHeight * fScaleFactor)};

  pCanvas->draw(texture, &rcSrc, &rcDest, 0);
}

sprite_sheet::~sprite_sheet() { _freeSprites(); }

void sprite_sheet::_freeSingleSprite(size_t iNumber) {
  if (iNumber >= sprite_count) return;

  if (sprites[iNumber].texture != nullptr) {
    SDL_DestroyTexture(sprites[iNumber].texture);
    sprites[iNumber].texture = nullptr;
  }
  if (sprites[iNumber].alt_texture != nullptr) {
    SDL_DestroyTexture(sprites[iNumber].alt_texture);
    sprites[iNumber].alt_texture = nullptr;
  }
  if (sprites[iNumber].data != nullptr) {
    delete[] sprites[iNumber].data;
    sprites[iNumber].data = nullptr;
  }
}

void sprite_sheet::_freeSprites() {
  for (size_t i = 0; i < sprite_count; ++i) _freeSingleSprite(i);

  delete[] sprites;
  sprites = nullptr;
  sprite_count = 0;
}

void sprite_sheet::set_palette(const ::palette* pPalette) {
  palette = pPalette;
}

bool sprite_sheet::set_sprite_count(size_t iCount, render_target* pCanvas) {
  _freeSprites();

  if (pCanvas == nullptr) return false;
  target = pCanvas;

  sprite_count = iCount;
  sprites = new (std::nothrow) sprite[sprite_count];
  if (sprites == nullptr) {
    sprite_count = 0;
    return false;
  }

  for (size_t i = 0; i < sprite_count; i++) {
    sprite& spr = sprites[i];
    spr.texture = nullptr;
    spr.alt_texture = nullptr;
    spr.data = nullptr;
    spr.alt_palette_map = nullptr;
    spr.sprite_flags = thdf_alt32_plain;
    spr.width = 0;
    spr.height = 0;
  }

  return true;
}

//! Sprite structure in the table file.
/*!
    https://github.com/CorsixTH/theme-hospital-spec/blob/master/format-specification.md#spritetable
*/
struct th_sprite_properties {
  static constexpr size_t size = 6;

  explicit th_sprite_properties(const uint8_t* pData)
      : position{bytes_to_uint32_le(pData)},
        width{pData[4]},
        height{pData[5]} {}

  //! Position of the sprite in the chunk data file.
  uint32_t position;

  //! Width of the sprite.
  uint8_t width;

  //! Height of the sprite.
  uint8_t height;
};

bool sprite_sheet::load_from_th_file(const uint8_t* pTableData,
                                     size_t iTableDataLength,
                                     const uint8_t* pChunkData,
                                     size_t iChunkDataLength,
                                     bool bComplexChunks,
                                     render_target* pCanvas) {
  _freeSprites();
  if (pCanvas == nullptr) return false;

  size_t iCount = iTableDataLength / th_sprite_properties::size;
  if (!set_sprite_count(iCount, pCanvas)) return false;

  for (size_t i = 0; i < sprite_count; ++i) {
    sprite* pSprite = sprites + i;
    const th_sprite_properties thSprite(pTableData +
                                        i * th_sprite_properties::size);

    pSprite->texture = nullptr;
    pSprite->alt_texture = nullptr;
    pSprite->data = nullptr;
    pSprite->alt_palette_map = nullptr;
    pSprite->width = thSprite.width;
    pSprite->height = thSprite.height;

    if (pSprite->width == 0 || pSprite->height == 0) continue;

    {
      std::vector<uint8_t> pData(pSprite->width * pSprite->height);
      chunk_renderer oRenderer(pSprite->width, pSprite->height, pData.begin());
      int iDataLen = static_cast<int>(iChunkDataLength) -
                     static_cast<int>(thSprite.position);
      if (iDataLen < 0) iDataLen = 0;
      oRenderer.decode_chunks(pChunkData + thSprite.position, iDataLen,
                              bComplexChunks);
      pSprite->data =
          convertLegacySprite(pData.data(), pSprite->width * pSprite->height);
    }
  }
  return true;
}

bool sprite_sheet::set_sprite_data(size_t iSprite, const uint8_t* pData,
                                   bool bTakeData, size_t iDataLength,
                                   int iWidth, int iHeight) {
  if (iSprite >= sprite_count) return false;

  if (!testSprite(pData, iDataLength, iWidth, iHeight)) {
    std::printf("Sprite number %zu has a bad encoding, skipping", iSprite);
    return false;
  }

  _freeSingleSprite(iSprite);
  sprite* pSprite = sprites + iSprite;
  if (bTakeData) {
    pSprite->data = pData;
  } else {
    uint8_t* pNewData = new (std::nothrow) uint8_t[iDataLength];
    if (pNewData == nullptr) return false;

    std::memcpy(pNewData, pData, iDataLength);
    pSprite->data = pNewData;
  }

  pSprite->width = iWidth;
  pSprite->height = iHeight;
  return true;
}

void sprite_sheet::set_sprite_alt_palette_map(size_t iSprite,
                                              const uint8_t* pMap,
                                              uint32_t iAlt32) {
  if (iSprite >= sprite_count) return;

  sprite* pSprite = sprites + iSprite;
  if (pSprite->alt_palette_map != pMap) {
    pSprite->alt_palette_map = pMap;
    pSprite->sprite_flags = iAlt32;
    if (pSprite->alt_texture) {
      SDL_DestroyTexture(pSprite->alt_texture);
      pSprite->alt_texture = nullptr;
    }
  }
}

size_t sprite_sheet::get_sprite_count() const { return sprite_count; }

bool sprite_sheet::get_sprite_size(size_t iSprite, int* pWidth,
                                   int* pHeight) const {
  if (iSprite >= sprite_count) return false;
  if (pWidth != nullptr) *pWidth = sprites[iSprite].width;
  if (pHeight != nullptr) *pHeight = sprites[iSprite].height;
  return true;
}

void sprite_sheet::get_sprite_size_unchecked(size_t iSprite,
                                             vec2<int>* pSize) const {
  *pSize = {sprites[iSprite].width, sprites[iSprite].height};
}

bool sprite_sheet::get_sprite_average_colour(size_t iSprite,
                                             argb_colour* pColour) const {
  if (iSprite >= sprite_count) return false;
  const sprite* pSprite = sprites + iSprite;
  int iCountTotal = 0;
  int iUsageCounts[256] = {0};
  for (long i = 0; i < pSprite->width * pSprite->height; ++i) {
    uint8_t cPalIndex = pSprite->data[i];
    uint32_t iColour = palette->get_argb_data()[cPalIndex];
    if ((iColour >> 24) == 0) continue;

    // - Convert from nonlinear RGB to linear RGB.
    //   gamma = around 2.2 but depends on the screen.
    //   R, G and B are fractions.
    const double gamma = 2.2;
    double linR = std::pow(palette::get_red(iColour) / 255.0, gamma);
    double linG = std::pow(palette::get_green(iColour) / 255.0, gamma);
    double linB = std::pow(palette::get_blue(iColour) / 255.0, gamma);
    // - Compute luminance Y in XYZ space.
    //   Y = .2126 * R^gamma + .7152 * G^gamma + .0722 * B^gamma
    double Y = 0.2126 * linR + 0.7152 * linG + 0.0722 * linB;
    // - Compute lightness L*.
    //   L* = 116 * Y ^ 1/3 - 16, range is from 0 to 100.
    double L = std::min(100.0, std::max(0.0, 116 * std::cbrt(Y) - 16));
    uint8_t cIntensity = static_cast<uint8_t>(L / 100 * 255.0);

    // Grant higher score to pixels with high or low intensity (helps avoid
    // grey fonts)
    int iScore = 1 + std::max(0, 3 - ((255 - cIntensity) / 32)) +
                 std::max(0, 3 - (cIntensity / 32));
    iUsageCounts[cPalIndex] += iScore;
    iCountTotal += iScore;
  }
  if (iCountTotal == 0) return false;
  int iHighestCountIndex = 0;
  for (int i = 0; i < 256; ++i) {
    if (iUsageCounts[i] > iUsageCounts[iHighestCountIndex])
      iHighestCountIndex = i;
  }
  *pColour = palette->get_argb_data()[iHighestCountIndex];
  return true;
}

bool sprite_sheet::is_sprite_visible(size_t iSprite) const {
  if (iSprite >= sprite_count) return false;

  const sprite* pSprite = sprites + iSprite;
  for (long i = 0; i < pSprite->width * pSprite->height; ++i) {
    uint8_t cPalIndex = pSprite->data[i];
    uint32_t iColour = palette->get_argb_data()[cPalIndex];
    if ((iColour >> 24) != 0) return true;
  }
  return false;
}

void sprite_sheet::draw_sprite(render_target* pCanvas, size_t iSprite,
                               vec2<float> pos, uint32_t iFlags,
                               size_t effect_ticks, animation_effect effect,
                               int scale_factor) {
  if (iSprite >= sprite_count || pCanvas == nullptr || pCanvas != target)
    return;
  sprite& sprite = sprites[iSprite];

  // Find or create the texture
  SDL_Texture* pTexture = sprite.texture;
  if (!pTexture) {
    if (sprite.data == nullptr) return;

    uint32_t iSprFlags = (sprite.sprite_flags & ~thdf_alt32_mask) |
                         thdf_alt32_plain | (iFlags & thdf_nearest);
    pTexture = target->create_palettized_texture(
        sprite.width, sprite.height, sprite.data, palette, iSprFlags);
    sprite.texture = pTexture;
  }
  if (iFlags & thdf_alt_palette) {
    pTexture = sprite.alt_texture;
    if (!pTexture) {
      pTexture = _makeAltBitmap(&sprite);
      if (!pTexture) return;
    }
  }

  std::unique_ptr<scoped_color_mod> color_mod;
  if (effect == animation_effect::glowing) {
    // We want this to vary between 155 -> 205 -> 255.
    // Use the target cycle length (15 cycles) to calculate the angle from 0 to
    // 2*pi.
    int currentVariation = static_cast<int>(
        sin(static_cast<double>(effect_ticks % 15) / 15.0 * 2 * pi) * 50);
    color_mod = std::make_unique<scoped_color_mod>(pTexture, 0,
                                                   205 + currentVariation, 0);
  }

  if (effect == animation_effect::jelly &&
      effect_ticks % jelly_effect_period < jelly_effect_duration) {
    int jelly_tick = static_cast<int>(effect_ticks % jelly_effect_period);
    // Draw the sprite a few lines at a time following a sine wave x offset.
    // To cut down on the number of draw calls, we will draw all of the lines
    // that have the same x offset in a single draw call. This results in about
    // a third of the draw calls as drawing each line individually.
    // TODO: We could move this effect into render_target which is aware of the
    // screen scale and could optimize this further when zooming out.
    int y1 = 0;
    float x_offset = 0;
    // Scale the effect up as it ramps in and down as it finishes.
    int scale =
        std::min(jelly_tick, std::min(jelly_effect_duration - jelly_tick, 2));
    for (int y2 = 0; y2 <= sprite.height; y2++) {
      // TODO: Ideally this should use the offset of the current line from
      // the map location so that multiple layers have the same jelly offset
      // at the same vertical line. We can't just use iY because it varies as
      // the user scrolls or zooms or the character walks.
      float offset = static_cast<float>(
          sin((y2 / 16.0 + static_cast<double>(effect_ticks % 50) / 50) * 2 *
              pi) *
          scale);
      if (x_offset != offset || y2 == sprite.height) {
        if (y2 > y1) {
          // If the current offset rounds to a different value, render the
          // previous offset and start a new offset.
          SDL_Rect rcSrc = {0, y1, sprite.width, y2 - y1};
          SDL_FRect rcDest = {pos.x + x_offset, pos.y + static_cast<float>(y1),
                              static_cast<float>(sprite.width * scale_factor),
                              static_cast<float>((y2 - y1) * scale_factor)};
          pCanvas->draw(pTexture, &rcSrc, &rcDest, iFlags);
        }
        y1 = y2;
        x_offset = offset;
      }
    }
  } else {
    SDL_Rect rcSrc = {0, 0, sprite.width, sprite.height};
    SDL_FRect rcDest = {pos.x, pos.y,
                        static_cast<float>(sprite.width * scale_factor),
                        static_cast<float>(sprite.height * scale_factor)};

    pCanvas->draw(pTexture, &rcSrc, &rcDest, iFlags);
  }
}

void sprite_sheet::wx_draw_sprite(size_t iSprite, uint8_t* pRGBData,
                                  uint8_t* pAData) {
  if (iSprite >= sprite_count || pRGBData == nullptr || pAData == nullptr)
    return;
  sprite* pSprite = sprites + iSprite;

  wx_storing oRenderer(pRGBData, pAData, pSprite->width, pSprite->height);
  oRenderer.decode_image(pSprite->data, palette, pSprite->sprite_flags);
}

SDL_Texture* sprite_sheet::_makeAltBitmap(sprite* pSprite) {
  const auto& argb_data = palette->get_argb_data();

  if (!pSprite->alt_palette_map) {
    // Use normal palette
    uint32_t iSprFlags =
        (pSprite->sprite_flags & ~thdf_alt32_mask) | thdf_alt32_plain;
    pSprite->alt_texture = target->create_palettized_texture(
        pSprite->width, pSprite->height, pSprite->data, palette, iSprFlags);
  } else if (!palette) {
    // Draw 32bpp image without palette
    pSprite->alt_texture = target->create_palettized_texture(
        pSprite->width, pSprite->height, pSprite->data, palette,
        pSprite->sprite_flags);
  } else {
    // Create a palette remapping
    ::palette oPalette;
    for (int iColour = 0; iColour < 255; iColour++) {
      oPalette.set_argb(iColour, argb_data[pSprite->alt_palette_map[iColour]]);
    }
    // Index 255 is typically transparent and not remapped.
    oPalette.set_argb(255, argb_data[255]);

    pSprite->alt_texture = target->create_palettized_texture(
        pSprite->width, pSprite->height, pSprite->data, &oPalette,
        pSprite->sprite_flags);
  }

  return pSprite->alt_texture;
}

namespace {

/**
 * Get the colour data of pixel \a iPixelNumber (\a iWidth * y + x)
 * @param pImg 32bpp image data.
 * @param iWidth Width of the image.
 * @param iHeight Height of the image.
 * @param pPalette Palette of the image, or \c nullptr.
 * @param iPixelNumber Number of the pixel to retrieve.
 */
uint32_t get32BppPixel(const uint8_t* pImg, int iWidth, int iHeight,
                       const ::palette* pPalette, size_t iPixelNumber) {
  if (iWidth <= 0 || iHeight <= 0 ||
      iPixelNumber >= static_cast<size_t>(iWidth) * iHeight) {
    return palette::pack_argb(0, 0, 0, 0);
  }

  for (;;) {
    uint8_t iType = *pImg++;
    size_t iLength = iType & 63;
    switch (iType >> 6) {
      case 0:  // Fixed fully opaque 32bpp pixels
        if (iPixelNumber >= iLength) {
          pImg += 3 * iLength;
          iPixelNumber -= iLength;
          break;
        }

        while (iLength > 0) {
          if (iPixelNumber == 0)
            return palette::pack_argb(0xFF, pImg[0], pImg[1], pImg[2]);

          iPixelNumber--;
          pImg += 3;
          iLength--;
        }
        break;

      case 1:  // Fixed partially transparent 32bpp pixels
      {
        uint8_t iOpacity = *pImg++;
        if (iPixelNumber >= iLength) {
          pImg += 3 * iLength;
          iPixelNumber -= iLength;
          break;
        }

        while (iLength > 0) {
          if (iPixelNumber == 0)
            return palette::pack_argb(iOpacity, pImg[0], pImg[1], pImg[2]);

          iPixelNumber--;
          pImg += 3;
          iLength--;
        }
        break;
      }

      case 2:  // Fixed fully transparent pixels
      {
        if (iPixelNumber >= iLength) {
          iPixelNumber -= iLength;
          break;
        }

        return palette::pack_argb(0, 0, 0, 0);
      }

      case 3:  // Recolour layer
      {
        uint8_t iTable = *pImg++;
        pImg++;  // Skip reading the opacity for now.
        if (iPixelNumber >= iLength) {
          pImg += iLength;
          iPixelNumber -= iLength;
          break;
        }

        if (iTable == 0xFF && pPalette != nullptr) {
          // Legacy sprite data. Use the palette to recolour the
          // layer. Note that the iOpacity is ignored here.
          return pPalette->get_argb_data()[pImg[iPixelNumber]];
        } else {
          // TODO: Add proper recolour layers, where RGB comes from
          // table 'iTable' at index *pImg (iLength times), and
          // opacity comes from the byte after the iTable byte.
          //
          // For now just draw black pixels, so it won't go unnoticed.
          return palette::pack_argb(0xFF, 0, 0, 0);
        }
      }
    }
  }
}

}  // namespace

bool sprite_sheet::hit_test_sprite(size_t iSprite, vec2<int> pos,
                                   uint32_t iFlags) const {
  if (pos.x < 0 || pos.y < 0 || iSprite >= sprite_count) return false;

  sprite& sprite = sprites[iSprite];
  int iWidth = sprite.width;
  int iHeight = sprite.height;
  if (pos.x >= iWidth || pos.y >= iHeight) return false;
  if (iFlags & thdf_flip_horizontal) pos.x = iWidth - pos.x - 1;
  if (iFlags & thdf_flip_vertical) pos.y = iHeight - pos.y - 1;

  uint32_t iCol = get32BppPixel(sprite.data, iWidth, iHeight, palette,
                                pos.y * iWidth + pos.x);
  return palette::get_alpha(iCol) != 0;
}

cursor::~cursor() {
  SDL_DestroySurface(bitmap);
  SDL_DestroyCursor(hidden_cursor);
}

bool cursor::create_from_sprite(sprite_sheet* pSheet, size_t iSprite,
                                vec2<int> hotspot) {
#if 0
    SDL_DestroySurface(m_pBitmap);
    m_pBitmap = nullptr;

    if(pSheet == nullptr || iSprite >= pSheet->getSpriteCount())
        return false;
    SDL_Surface *pSprite = pSheet->_getSpriteBitmap(iSprite, 0);
    if(pSprite == nullptr || (m_pBitmap = SDL_DisplayFormat(pSprite)) == nullptr)
        return false;
    m_iHotspotX = iHotspotX;
    m_iHotspotY = iHotspotY;
    return true;
#else
  return false;
#endif
}

void cursor::use(render_target* pTarget) {
#if 0
    //SDL_ShowCursor(0) is buggy in fullscreen until 1.3 (they say)
    //  use transparent cursor for same effect
    uint8_t uData = 0;
    m_pCursorHidden = SDL_CreateCursor(&uData, &uData, 8, 1, 0, 0);
    SDL_SetCursor(m_pCursorHidden);
    pTarget->setCursor(this);
#endif
}

bool cursor::set_position(render_target* pTarget, vec2<float> pos) {
#if 0
    pTarget->setCursorPosition(pos);
    return true;
#else
  return false;
#endif
}

void cursor::draw(render_target* pCanvas, vec2<int> pos) {
#if 0
    SDL_Rect rcDest;
    rcDest.x = (Sint16)(iX - m_iHotspotX);
    rcDest.y = (Sint16)(iY - m_iHotspotY);
    SDL_BlitSurface(m_pBitmap, nullptr, pCanvas->getRawSurface(), &rcDest);
#endif
}

line_sequence::line_sequence() { move_to({}); }

void line_sequence::move_to(vec2<double> pos) {
  line_elements.emplace_back(line_command::move, pos);
}

void line_sequence::line_to(vec2<double> pos) {
  line_elements.emplace_back(line_command::line, pos);
}

void line_sequence::set_width(double pLineWidth) { width = pLineWidth; }

void line_sequence::set_colour(uint8_t iR, uint8_t iG, uint8_t iB, uint8_t iA) {
  red = iR;
  green = iG;
  blue = iB;
  alpha = iA;
}

void line_sequence::draw(render_target* pCanvas, vec2<float> pos) {
  pCanvas->draw_line(this, pos);
}

void line_sequence::persist(lua_persist_writer* pWriter) const {
  pWriter->write_uint(static_cast<uint32_t>(red));
  pWriter->write_uint(static_cast<uint32_t>(green));
  pWriter->write_uint(static_cast<uint32_t>(blue));
  pWriter->write_uint(static_cast<uint32_t>(alpha));
  pWriter->write_float<double>(width);

  uint32_t numOps = static_cast<uint32_t>(line_elements.size());
  pWriter->write_uint(numOps);

  for (const line_element& op : line_elements) {
    pWriter->write_uint(static_cast<uint32_t>(op.type));
    pWriter->write_float<double>(op.pos.x);
    pWriter->write_float<double>(op.pos.y);
  }
}

void line_sequence::depersist(lua_persist_reader* pReader) {
  pReader->read_uint(red);
  pReader->read_uint(green);
  pReader->read_uint(blue);
  pReader->read_uint(alpha);
  pReader->read_float(width);

  uint32_t numOps = 0;
  pReader->read_uint(numOps);

  for (uint32_t i = 0; i < numOps; i++) {
    // Initialize to invalid in case the read fails.
    uint32_t type_val = std::numeric_limits<uint32_t>::max();
    vec2<double> pos{std::nan(""), std::nan("")};
    pReader->read_uint(type_val);
    pReader->read_float(pos.x);
    pReader->read_float(pos.y);

    if (std::isnan(pos.x) || std::isnan(pos.y)) {
      return;
    }

    if (type_val == static_cast<uint32_t>(line_command::move)) {
      move_to(pos);
    } else if (type_val == static_cast<uint32_t>(line_command::line)) {
      line_to(pos);
    }
  }
}

bool freetype_font::is_monochrome() const { return false; }

void freetype_font::free_texture(cached_text* pCacheEntry) const {
  if (pCacheEntry->texture != nullptr) {
    SDL_DestroyTexture(pCacheEntry->texture);
    pCacheEntry->texture = nullptr;
  }
}

void freetype_font::make_texture(const render_target* pEventualCanvas,
                                 cached_text* pCacheEntry) const {
  std::vector<argb_colour> pPixels(pCacheEntry->width * pCacheEntry->height, 0);
  auto outIter = pPixels.begin();

  if (shadow_opts.enabled) {
    // When drawing a shadow we need to draw the text twice, first the shadow
    // then the text itself. The top left corner of the text area is fixed so
    // when the shadow is above or to the left of the text we need to offset the
    // text itself down or right, otherwise we offset the shadow text.
    copy_pixel_data(pCacheEntry, shadow_opts.color,
                    tensor_max(shadow_opts.offset, 0), outIter);
    outIter = pPixels.begin();
    copy_pixel_data(pCacheEntry, font_color, tensor_max(-shadow_opts.offset, 0),
                    outIter);
  } else {
    copy_pixel_data(pCacheEntry, font_color, {}, outIter);
  }

  pCacheEntry->texture = pEventualCanvas->create_texture(
      pCacheEntry->width, pCacheEntry->height, pPixels.data(), thdf_nearest);
}

void freetype_font::copy_pixel_data(
    const cached_text* cacheEntry, const argb_colour color,
    const vec2<int> offset, std::vector<argb_colour>::iterator outIter) {
  const uint32_t colorBase = color & 0xFFFFFF;
  const uint32_t alphaBase = (color >> 24) & 0xFF;

  const uint8_t* inData = cacheEntry->data;

  for (int iY = 0; iY < cacheEntry->height; ++iY) {
    for (int iX = 0; iX < cacheEntry->width; ++iX) {
      if (const int inIndex =
              (iY - offset.y) * cacheEntry->width + (iX - offset.x);
          inIndex >= 0 && inIndex < cacheEntry->width * cacheEntry->height &&
          inData[inIndex]) {
        *outIter = (inData[inIndex] * alphaBase / 255) << 24 | colorBase;
      }
      ++outIter;
    }
  }
}

void freetype_font::draw_texture(render_target* pCanvas,
                                 cached_text* pCacheEntry,
                                 vec2<float> pos) const {
  if (pCacheEntry->texture == nullptr) return;

  SDL_FRect rcDest = {pos.x, pos.y, static_cast<float>(pCacheEntry->width),
                      static_cast<float>(pCacheEntry->height)};
  pCanvas->draw(pCacheEntry->texture, nullptr, &rcDest, 0);
}
