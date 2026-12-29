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

#include <cmath>
#include <iostream>
#include <iterator>
#include <utility>

//! A 2-dimensional container.
/*!
    Pass it by value for primitive type T.
*/
template <typename T>
struct vec2 {
  T x;
  T y;

  template <typename U>
  operator vec2<U>() const {
    return {static_cast<U>(x), static_cast<U>(y)};
  }

  constexpr vec2 operator-() const { return {-x, -y}; }

  template <typename U>
  constexpr auto operator+(const U& o) const -> vec2<decltype(x + o.x)> {
    return {x + o.x, y + o.y};
  }

  template <typename U>
  constexpr auto operator-(const U& o) const -> vec2<decltype(x - o.x)> {
    return {x - o.x, y - o.y};
  }

  template <typename U>
  constexpr auto operator*(const U& s) const -> vec2<decltype(x * s)> {
    return {x * s, y * s};
  }

  template <typename U>
  constexpr auto operator/(const U& s) const -> vec2<decltype(x / s)> {
    return {x / s, y / s};
  }

  template <typename U>
  constexpr auto operator>>(const U& s) const -> vec2<decltype(x >> s)> {
    return {x >> s, y >> s};
  }

  template <typename U>
  constexpr auto operator<<(const U& s) const -> vec2<decltype(x << s)> {
    return {x << s, y << s};
  }

  template <typename U>
  constexpr bool operator==(const U& o) const {
    return x == o.x && y == o.y;
  }

  template <typename U>
  constexpr bool operator!=(const U& o) const {
    return !(*this == o);
  }

  constexpr bool is_zero() const { return x == 0 && y == 0; }

  constexpr T area() const { return x * y; }

  constexpr T lengthSquared() const { return x * x + y * y; }

  constexpr double length() const { return std::sqrt(lengthSquared()); }

  constexpr T manhattan() const { return std::abs(x) + std::abs(y); }

  template <typename U>
  constexpr vec2& operator+=(const U& o) {
    x += o.x;
    y += o.y;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator-=(const U& o) {
    x -= o.x;
    y -= o.y;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator*=(const U& s) {
    x *= s;
    y *= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator/=(const U& s) {
    x /= s;
    y /= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator>>=(const U& s) {
    x >>= s;
    y >>= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator<<=(const U& s) {
    x <<= s;
    y <<= s;
    return *this;
  }
};

template <typename T_>
vec2(const T_&, const T_&) -> vec2<T_>;

template <typename T>
inline std::ostream& operator<<(std::ostream& os, const vec2<T>& v) {
  return os << "(" << v.x << ", " << v.y << ")";
}

template <typename T, typename U>
inline constexpr auto operator*(const U& s, const vec2<T>& v)
    -> decltype(v * s) {
  return v * s;
}

template <typename T>
inline constexpr T tensor_max(const T& a, const T& b) {
  return std::max(a, b);
}

template <typename T>
inline constexpr vec2<T> tensor_max(const vec2<T>& v, const T& s) {
  return {tensor_max(v.x, s), tensor_max(v.y, s)};
}

template <typename T>
inline constexpr vec2<T> tensor_max(const vec2<T>& a, const vec2<T>& b) {
  return {tensor_max(a.x, b.x), tensor_max(a.y, b.y)};
}

template <typename T>
inline constexpr T tensor_min(const T& a, const T& b) {
  return std::min(a, b);
}

template <typename T>
inline constexpr vec2<T> tensor_min(const vec2<T>& v, const T& s) {
  return {tensor_min(v.x, s), tensor_min(v.y, s)};
}

template <typename T>
inline constexpr vec2<T> tensor_min(const vec2<T>& a, const vec2<T>& b) {
  return {tensor_min(a.x, b.x), tensor_min(a.y, b.y)};
}

template <typename T>
inline constexpr T round(const T& v) {
  return std::round(v);
}

template <typename T>
inline constexpr vec2<T> round(const vec2<T>& v) {
  return {round(v.x), round(v.y)};
}

#endif  // CORSIX_TH_VEC2_H_
