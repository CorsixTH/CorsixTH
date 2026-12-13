/*
Copyright (c) 2026 David "yangfl" Yang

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

#ifndef CORSIX_TH_VEC2_H_
#define CORSIX_TH_VEC2_H_

#include <iostream>

template <typename T>
struct vec2 {
  T x;
  T y;

  constexpr vec2() = default;
  constexpr vec2(const vec2&) = default;
  constexpr vec2(vec2&&) = default;

  constexpr vec2& operator=(const vec2&) = default;
  constexpr vec2& operator=(vec2&&) = default;

  constexpr vec2 operator-() const { return {-x, -y}; }

  template <typename U>
  constexpr vec2 operator+(const U& o) const {
    return {x + o.x, y + o.y};
  }

  template <typename U>
  constexpr vec2 operator-(const U& o) const {
    return {x - o.x, y - o.y};
  }

  template <typename U>
  constexpr vec2 operator*(const U& s) const {
    return {x * s, y * s};
  }

  template <typename U>
  constexpr vec2 operator/(const U& s) const {
    return {x / s, y / s};
  }

  template <typename U>
  constexpr vec2 operator>>(const U& s) const {
    return {x >> s, y >> s};
  }

  template <typename U>
  constexpr vec2 operator<<(const U& s) const {
    return {x << s, y << s};
  }

  template <typename U>
  constexpr auto& operator+=(const U& o) {
    x += o.x;
    y += o.y;
    return *this;
  }

  template <typename U>
  constexpr auto& operator-=(const U& o) {
    x -= o.x;
    y -= o.y;
    return *this;
  }

  template <typename U>
  constexpr auto& operator*=(const U& s) {
    x *= s;
    y *= s;
    return *this;
  }

  template <typename U>
  constexpr auto& operator/=(const U& s) {
    x /= s;
    y /= s;
    return *this;
  }

  template <typename U>
  constexpr auto& operator>>=(const U& s) {
    x >>= s;
    y >>= s;
    return *this;
  }

  template <typename U>
  constexpr auto& operator<<=(const U& s) {
    x <<= s;
    y <<= s;
    return *this;
  }
};

template <typename T>
inline std::ostream& operator<<(std::ostream& os, const vec2<T>& v) {
  return os << "(" << v.x << ", " << v.y << ")";
}

template <typename T, typename U>
inline constexpr vec2<T> operator*(const U& s, const vec2<T>& v) {
  return v * s;
}

template <typename T, typename U>
inline constexpr vec2<T> operator/(const U& s, const vec2<T>& v) {
  return v / s;
}

#endif  // CORSIX_TH_VEC2_H_
