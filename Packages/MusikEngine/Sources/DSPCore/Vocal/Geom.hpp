// Sprechapparat: 2D-Geometrie für den Mittelschnitt des Kopfes (Nachbau von CHIMERA anatomy/geom.rs)
#pragma once

#include <optional>

#include "VtMath.hpp"

namespace mk::vt {

struct Vec2 {
    double x = 0, y = 0;
};
inline Vec2 v2(double x, double y) { return {x, y}; }
inline Vec2 add(Vec2 a, Vec2 b) { return {a.x + b.x, a.y + b.y}; }
inline Vec2 sub(Vec2 a, Vec2 b) { return {a.x - b.x, a.y - b.y}; }
inline Vec2 scale(Vec2 a, double s) { return {a.x * s, a.y * s}; }
inline double len(Vec2 a) { return std::hypot(a.x, a.y); }
inline double dist(Vec2 a, Vec2 b) { return std::hypot(a.x - b.x, a.y - b.y); }
inline Vec2 norm(Vec2 a) {
    double l = std::hypot(a.x, a.y);
    if (l == 0 || std::isnan(l)) l = 1;
    return {a.x / l, a.y / l};
}
inline Vec2 lerpV(Vec2 a, Vec2 b, double t) { return {a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t}; }
inline Vec2 polar(Vec2 c, double r, double ang) { return {c.x + r * std::cos(ang), c.y + r * std::sin(ang)}; }
inline Vec2 rotateAbout(Vec2 p, Vec2 c, double ang) {
    const double s = std::sin(ang), co = std::cos(ang), dx = p.x - c.x, dy = p.y - c.y;
    return {c.x + dx * co - dy * s, c.y + dx * s + dy * co};
}

struct Polyline {
    std::vector<double> xs, ys;
    Polyline &push(Vec2 p) {
        xs.push_back(p.x);
        ys.push_back(p.y);
        return *this;
    }
    Polyline &append(const std::vector<Vec2> &pts, bool skipFirst) {
        for (size_t i = std::min(size_t(skipFirst ? 1 : 0), pts.size()); i < pts.size(); ++i) push(pts[i]);
        return *this;
    }
    size_t size() const { return xs.size(); }
    bool empty() const { return xs.empty(); }
    Vec2 point(size_t i) const { return {xs[i], ys[i]}; }
    void clear() {
        xs.clear();
        ys.clear();
    }
    void reserve(size_t n) {
        xs.reserve(n);
        ys.reserve(n);
    }
};

inline double crossingT(double ox, double oy, double dx, double dy, double ax, double ay, double bx, double by) {
    const bool sa = dx * (ay - oy) - dy * (ax - ox) >= 0.0;
    const bool sb = dx * (by - oy) - dy * (bx - ox) >= 0.0;
    if (sa == sb) return NAN;
    const double ex = bx - ax, ey = by - ay, den = dx * ey - dy * ex;
    if (std::fabs(den) < 1e-15) return NAN;
    return ((ax - ox) * ey - (ay - oy) * ex) / den;
}

inline size_t rayPolyline(double ox, double oy, double dx, double dy, const Polyline &pl, double tMin, double tMax, double *out,
                          size_t outLen) {
    size_t n = 0;
    for (size_t i = 0; i + 1 < pl.xs.size(); ++i) {
        const double t = crossingT(ox, oy, dx, dy, pl.xs[i], pl.ys[i], pl.xs[i + 1], pl.ys[i + 1]);
        if (t >= tMin && t <= tMax && n < outLen) out[n++] = t;
    }
    return n;
}

inline size_t rayCrossings(double ox, double oy, double dx, double dy, const Polyline &pl, double tMin, double tMax, double *outT,
                           bool *exitOut, size_t outLen) {
    size_t n = 0;
    for (size_t i = 0; i + 1 < pl.xs.size(); ++i) {
        const double t = crossingT(ox, oy, dx, dy, pl.xs[i], pl.ys[i], pl.xs[i + 1], pl.ys[i + 1]);
        if (t >= tMin && t <= tMax && n < outLen) {
            outT[n] = t;
            exitOut[n] = dx * (pl.ys[i + 1] - pl.ys[i]) - dy * (pl.xs[i + 1] - pl.xs[i]) < 0.0;
            ++n;
        }
    }
    return n;
}

inline void bezier3(Vec2 p0, Vec2 p1, Vec2 p2, Vec2 p3, size_t count, std::vector<Vec2> &out) {
    out.clear();
    for (size_t i = 0; i < count; ++i) {
        const double t = double(i) / (double(count) - 1.0), u = 1.0 - t;
        const double a = u * u * u, b = 3.0 * u * u * t, c = 3.0 * u * t * t, d = t * t * t;
        out.push_back({a * p0.x + b * p1.x + c * p2.x + d * p3.x, a * p0.y + b * p1.y + c * p2.y + d * p3.y});
    }
}
inline void bezier2(Vec2 p0, Vec2 p1, Vec2 p2, size_t count, std::vector<Vec2> &out) {
    out.clear();
    for (size_t i = 0; i < count; ++i) {
        const double t = double(i) / (double(count) - 1.0), u = 1.0 - t;
        out.push_back({u * u * p0.x + 2.0 * u * t * p1.x + t * t * p2.x, u * u * p0.y + 2.0 * u * t * p1.y + t * t * p2.y});
    }
}
inline void arc(Vec2 c, double r, double a0, double a1, size_t count, std::vector<Vec2> &out) {
    out.clear();
    for (size_t i = 0; i < count; ++i) out.push_back(polar(c, r, a0 + (a1 - a0) * double(i) / (double(count) - 1.0)));
}
inline std::vector<Vec2> catmullRom(const std::vector<Vec2> &pts, size_t per) {
    if (pts.size() < 3) return pts;
    std::vector<Vec2> out;
    out.reserve((pts.size() - 1) * per + 1);
    for (size_t i = 0; i + 1 < pts.size(); ++i) {
        const Vec2 p0 = pts[i == 0 ? 0 : i - 1], p1 = pts[i], p2 = pts[i + 1], p3 = pts[std::min(i + 2, pts.size() - 1)];
        for (size_t k = 0; k < per; ++k) {
            const double t = double(k) / double(per), t2 = t * t, t3 = t2 * t;
            out.push_back({0.5 * (2.0 * p1.x + (-p0.x + p2.x) * t + (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 +
                                  (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3),
                           0.5 * (2.0 * p1.y + (-p0.y + p2.y) * t + (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 +
                                  (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3)});
        }
    }
    out.push_back(pts.back());
    return out;
}
inline std::optional<double> tangentAngle(Vec2 c, double r, Vec2 p, bool upper) {
    const double d = dist(c, p);
    if (d <= r * 1.0001) return std::nullopt;
    const double base = std::atan2(p.y - c.y, p.x - c.x), off = std::acos(r / d);
    return upper ? base + off : base - off;
}

}  // namespace mk::vt
