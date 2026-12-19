#ifndef CORSIX_TH_TH_STRINGS_H_
#define CORSIX_TH_TH_STRINGS_H_

#include "config.h"

#include <string>
#include <string_view>
#include <utility>

constexpr unsigned int invalid_char_codepoint = 0xFFFD;

[[nodiscard]] inline constexpr bool is_ascii_space(unsigned char c) noexcept {
  return c == ' ' || (c >= '\t' && c <= '\r');
}

inline std::string& rstrip(std::string& s,
                           std::string_view chars = " \t\n\r\f\v") {
  auto pos = s.find_last_not_of(chars);
  if (pos == std::string::npos) {
    s.clear();
  } else {
    s.erase(pos + 1);
  }
  return s;
}

[[nodiscard]] inline std::string_view rstrip(
    std::string_view sv, std::string_view chars = " \t\n\r\f\v") {
  auto pos = sv.find_last_not_of(chars);
  if (pos == std::string_view::npos) {
    return {};
  }
  return sv.substr(0, pos + 1);
}

//! Decode the first UTF-8 codepoint of a string.
/*!
    If failed to decode, `invalid_char_codepoint` is returned.

    Non-zero sequence length is guaranteed for non-empty `sv`, even for invalid
    codepoints.

    @param sv String view starting at the codepoint to decode.
    @return The decoded codepoint and the length of its byte sequence.
*/
[[nodiscard]] std::pair<unsigned int, size_t> next_utf8_codepoint(
    std::string_view sv);

unsigned int unicode_to_codepage_437(unsigned int iCodePoint);

unsigned int unicode_to_codepage_mik(unsigned int iCodePoint);

#endif
