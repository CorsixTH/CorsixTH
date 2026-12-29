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

#include <algorithm>
#include <cmath>
#include <iostream>
#include <iterator>
#include <utility>

//! A 2-dimensional container.
/*!
    Pass it by value for primitive type T.
*/
template <typename T_>
struct vec2 {
  T_ x;
  T_ y;

  template <typename U>
  constexpr operator vec2<U>() const {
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

  //! Whether a point lies in the rectangle.
  template <typename U>
  constexpr bool contains(const U& o) const {
    return x.contains(o.x) && y.contains(o.y);
  }

  constexpr bool is_zero() const { return x == 0 && y == 0; }

  constexpr T_ area() const { return x * y; }

  constexpr T_ lengthSquared() const { return x * x + y * y; }

  constexpr auto length() const { return std::sqrt(lengthSquared()); }

  constexpr T_ manhattan() const { return std::abs(x) + std::abs(y); }

  // Component-wise projections.

  constexpr auto base() const { return vec2<decltype(x.base)>{x.base, y.base}; }

  constexpr auto span() const { return vec2<decltype(x.span)>{x.span, y.span}; }

  constexpr auto end() const {
    return vec2<decltype(x.end())>{x.end(), y.end()};
  }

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

  constexpr vec2& T() {
    std::swap(x, y);
    return *this;
  }

  //! Expand the rectangle to cover the incoming rectangle.
  template <typename U_>
  constexpr vec2& expand_to(const U_& o) {
    x.expand_to(o.x);
    y.expand_to(o.y);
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

//! A left-closed right-open interval [base, base+span) (span>=0).
/*!
    Pass it by value for primitive type T.
*/
template <typename T_>
struct interval {
  T_ base;
  T_ span;

  template <typename U_>
  constexpr operator interval<U_>() const {
    return {static_cast<U_>(base), static_cast<U_>(span)};
  }

  template <typename U_>
  constexpr auto operator+(const U_& s) const -> interval<decltype(base + s)> {
    return {base + s, span};
  }

  template <typename U_>
  constexpr auto operator-(const U_& s) const -> interval<decltype(base - s)> {
    return {base - s, span};
  }

  template <typename U_>
  constexpr auto operator*(const U_& s) const -> interval<decltype(base * s)> {
    return {base * s, span * s};
  }

  template <typename U_>
  constexpr auto operator/(const U_& s) const -> interval<decltype(base / s)> {
    return {base / s, span / s};
  }

  template <typename U_>
  constexpr bool operator==(const U_& o) const {
    return base == o.base && span == o.span;
  }

  template <typename U_>
  constexpr bool operator!=(const U_& o) const {
    return !(*this == o);
  }

  //! Whether a scalar lies in the interval.
  template <typename U_>
  constexpr bool contains(const U_& s) const {
    return span > 0 && s >= base && s < base + span;
  }

  constexpr T_ end() const { return base + span; }

  template <typename U_>
  constexpr interval& operator+=(const U_& s) {
    base += s;
    return *this;
  }

  template <typename U_>
  constexpr interval& operator-=(const U_& s) {
    base -= s;
    return *this;
  }

  template <typename U_>
  constexpr interval& operator*=(const U_& s) {
    base *= s;
    span *= s;
    return *this;
  }

  template <typename U_>
  constexpr interval& operator/=(const U_& s) {
    base /= s;
    span /= s;
    return *this;
  }

  //! Expand the interval to cover the incoming interval.
  /*!
      Empty intervals are the identity element of this operation: an empty
      incoming interval is ignored, and an empty interval becomes the
      incoming interval.
  */
  template <typename U_>
  constexpr interval& expand_to(const U_& o) {
    if (span == 0) {
      base = o.base;
      span = o.span;
    } else if (o.span != 0) {
      T_ end = std::max<T_>(base + span, o.base + o.span);
      base = std::min(base, o.base);
      span = end - base;
    }
    return *this;
  }
};

template <typename T_>
interval(const T_&, const T_&) -> interval<T_>;

template <typename T_, typename U_>
inline constexpr auto operator*(const U_& s, const interval<T_>& v)
    -> decltype(v * s) {
  return v * s;
}

template <typename T_>
using rect2 = vec2<interval<T_>>;

//! Construct a rectangle from a base point and a span.
template <typename B_, typename S_>
constexpr auto make_rect2(const B_& base, const S_& span)
    -> rect2<decltype(base.x + span.x)> {
  using T_ = decltype(base.x + span.x);
  return {interval<T_>{static_cast<T_>(base.x), static_cast<T_>(span.x)},
          interval<T_>{static_cast<T_>(base.y), static_cast<T_>(span.y)}};
}

#endif  // CORSIX_TH_VEC2_H_
