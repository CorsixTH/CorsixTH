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
#include <array>
#include <cmath>
#include <iostream>
#include <iterator>
#include <type_traits>
#include <utility>

template <typename T>
struct vec2 : std::array<T, 2> {
  static constexpr vec2 ind() { return {1, 1}; }

  template <typename U>
  static constexpr vec2 ind(const U& i) {
    return {i, i};
  }

  constexpr const T& x() const { return std::get<0>(*this); }
  constexpr T& x() { return std::get<0>(*this); }
  constexpr const T& y() const { return std::get<1>(*this); }
  constexpr T& y() { return std::get<1>(*this); }

  template <typename U>
  constexpr vec2& operator=(const U& o) {
    x() = o.x();
    y() = o.y();
    return *this;
  }

  template <typename U>
  operator vec2<U>() const {
    return {static_cast<U>(x()), static_cast<U>(y())};
  }

  constexpr vec2 operator-() const { return {-x(), -y()}; }

  template <typename U>
  constexpr auto operator+(const U& o) const -> vec2<decltype(x() + o.x())> {
    return {x() + o.x(), y() + o.y()};
  }

  template <typename U>
  constexpr auto operator-(const U& o) const -> vec2<decltype(x() - o.x())> {
    return {x() - o.x(), y() - o.y()};
  }

  template <typename U>
  constexpr auto operator*(const U& s) const -> vec2<decltype(x() * s)> {
    return {x() * s, y() * s};
  }

  template <typename U>
  constexpr auto operator/(const U& s) const -> vec2<decltype(x() / s)> {
    return {x() / s, y() / s};
  }

  template <typename U>
  constexpr auto operator>>(const U& s) const -> vec2<decltype(x() >> s)> {
    return {x() >> s, y() >> s};
  }

  template <typename U>
  constexpr auto operator<<(const U& s) const -> vec2<decltype(x() << s)> {
    return {x() << s, y() << s};
  }

  template <std::size_t I, typename U>
  constexpr vec2&& shift(const U& s) && {
    std::get<I>(*this) += s;
    return std::move(*this);
  }

  template <std::size_t I, typename U>
  constexpr vec2 shift(const U& s) const& {
    return vec2{*this}.shift<I>(s);
  }

  constexpr T area() const { return x() * y(); }

  constexpr T lengthSquared() const { return x() * x() + y() * y(); }

  constexpr double length() const { return std::sqrt(lengthSquared()); }

  constexpr T manhattan() const { return std::abs(x()) + std::abs(y()); }

  template <typename U>
  constexpr bool in(const vec2<U>& o) const {
    for (decltype(std::size(*this)) i = 0; i < std::size(*this); ++i) {
      const T& vi = (*this)[i];
      const U& oi = o[i];
      if (!(oi >= 0 ? vi >= 0 && vi < oi : vi <= 0 && vi > oi)) {
        return false;
      }
    }
    return true;
  }

  template <typename U>
  constexpr vec2& operator+=(const U& o) {
    x() += o.x();
    y() += o.y();
    return *this;
  }

  template <typename U>
  constexpr vec2& operator-=(const U& o) {
    x() -= o.x();
    y() -= o.y();
    return *this;
  }

  template <typename U>
  constexpr vec2& operator*=(const U& s) {
    x() *= s;
    y() *= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator/=(const U& s) {
    x() /= s;
    y() /= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator>>=(const U& s) {
    x() >>= s;
    y() >>= s;
    return *this;
  }

  template <typename U>
  constexpr vec2& operator<<=(const U& s) {
    x() <<= s;
    y() <<= s;
    return *this;
  }

  // rectangle

  constexpr const T& base() const { return std::get<0>(*this); }
  constexpr T& base() { return std::get<0>(*this); }
  constexpr const T& span() const { return std::get<1>(*this); }
  constexpr T& span() { return std::get<1>(*this); }

  constexpr const auto& left() const { return base().x(); }
  constexpr auto& left() { return base().x(); }
  constexpr const auto& bottom() const { return base().y(); }
  constexpr auto& bottom() { return base().y(); }
  constexpr auto right() const { return left() + span().x(); }
  constexpr auto top() const { return bottom() + span().y(); }

  template <typename U>
  constexpr bool inRect(const vec2<U>& v) const {
    return (v - base()).in(span());
  }

  //! Expand the rectangle to cover another rectangle
  //!
  //! \param o The rectangle to cover
  template <typename U>
  constexpr vec2& expand(const vec2<U>& o) {
    for (decltype(std::size(base())) i = 0; i < std::size(base()); ++i) {
      auto& b = base()[i];
      auto& s = span()[i];
      const auto& ob = o.base()[i];
      const auto& os = o.span()[i];
      if (s == 0) {
        b = ob;
        s = os;
      } else if (os != 0) {
        auto lo = std::min(b, ob);
        auto hi = std::max(b + s, ob + os);
        b = lo;
        s = hi - lo;
      }
    }
    return *this;
  }
};

namespace std {

template <typename T>
struct tuple_size<vec2<T>> : std::integral_constant<std::size_t, 2> {};

template <typename T>
struct tuple_element<0, vec2<T>> {
  using type = T;
};

template <typename T>
struct tuple_element<1, vec2<T>> {
  using type = T;
};

}  // namespace std

template <typename T>
using rect = vec2<vec2<T>>;

template <typename T>
inline std::ostream& operator<<(std::ostream& os, const vec2<T>& v) {
  return os << "(" << v.x() << ", " << v.y() << ")";
}

template <typename T, typename U>
inline constexpr auto operator*(const U& s, const vec2<T>& v)
    -> decltype(v * s) {
  return v * s;
}

template <typename T, typename U>
inline constexpr auto operator/(const U& s, const vec2<T>& v)
    -> decltype(v / s) {
  return v / s;
}

template <typename T>
inline constexpr T tensor_max(const T& a, const T& b) {
  return std::max(a, b);
}

template <typename T>
inline constexpr vec2<T> tensor_max(const vec2<T>& v, const T& s) {
  return {tensor_max(v.x(), s), tensor_max(v.y(), s)};
}

template <typename T>
inline constexpr vec2<T> tensor_max(const vec2<T>& a, const vec2<T>& b) {
  return {tensor_max(a.x(), b.x()), tensor_max(a.y(), b.y())};
}

template <typename T>
inline constexpr T tensor_min(const T& a, const T& b) {
  return std::min(a, b);
}

template <typename T>
inline constexpr vec2<T> tensor_min(const vec2<T>& v, const T& s) {
  return {tensor_min(v.x(), s), tensor_min(v.y(), s)};
}

template <typename T>
inline constexpr vec2<T> tensor_min(const vec2<T>& a, const vec2<T>& b) {
  return {tensor_min(a.x(), b.x()), tensor_min(a.y(), b.y())};
}

template <typename T>
inline constexpr T round(const T& v) {
  return std::round(v);
}

template <typename T>
inline constexpr vec2<T> round(const vec2<T>& v) {
  return {round(v.x()), round(v.y())};
}

#endif  // CORSIX_TH_VEC2_H_
