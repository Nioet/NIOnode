// Sprechapparat: C++-Nachbau des Physikmodells von CHIMERA (github.com/jamesondh/chimera-vocal-synth, MIT-Lizenz,
// siehe LICENSE-CHIMERA.txt). Mathematik-Hilfen, Zufall, Drift und Dezimierer.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace mk::vt {

constexpr double PI = 3.14159265358979323846;
constexpr double TAU = 2.0 * PI;

inline double clamp(double x, double lo, double hi) { return x < lo ? lo : (x > hi ? hi : x); }
inline double lerp(double a, double b, double t) { return a + (b - a) * t; }
inline double smoothstep(double e0, double e1, double x) {
    const double t = clamp((x - e0) / (e1 - e0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}
inline double jmin(double a, double b) { return a < b ? a : b; }
inline double jmax(double a, double b) { return a > b ? a : b; }
inline double jsign(double x) { return x > 0 ? 1.0 : (x < 0 ? -1.0 : x); }
inline double jround(double x) {
    const double r = std::floor(x);
    return x - r >= 0.5 ? r + 1.0 : r;
}
inline int truncI(double x) { return std::isfinite(x) ? int(int64_t(std::trunc(x))) : 0; }
inline double midiToHz(double m) { return 440.0 * std::pow(2.0, (m - 69.0) / 12.0); }

/// mulberry32, gleichverteilt in [0,1)
struct Rng {
    uint32_t s = 0x9e3779b9u;
    Rng() = default;
    explicit Rng(uint32_t seed) : s(seed == 0 ? 1 : seed) {}
    double next() {
        s += 0x6d2b79f5u;
        uint32_t t = s;
        t = (t ^ (t >> 15)) * (t | 1u);
        t ^= t + (t ^ (t >> 7)) * (t | 61u);
        return double(t ^ (t >> 14)) / 4294967296.0;
    }
    double bipolar() { return next() * 2.0 - 1.0; }
    double gauss() {
        const double a = next(), b = next(), c = next(), d = next();
        return (a + b + c + d - 2.0) * 1.7320508;
    }
};

/// langsame 1/f-Drift (drei gefilterte Rauschbänder)
struct Drift {
    double y[3] = {0, 0, 0}, a[3] = {0, 0, 0};
    Rng rng;
    Drift() = default;
    Drift(double controlRate, double baseHz, uint32_t seed) : rng(seed) {
        const double f[3] = {baseHz, baseHz * 3.0, baseHz * 9.0};
        for (int i = 0; i < 3; ++i) a[i] = std::exp(-TAU * f[i] / controlRate);
    }
    double step() {
        double s = 0;
        for (int i = 0; i < 3; ++i) {
            y[i] = a[i] * y[i] + std::sqrt(1.0 - a[i] * a[i]) * rng.gauss();
            s += y[i] / double(i + 1);
        }
        return s / 1.4;
    }
};

inline double besselI0(double x) {
    double sum = 1, term = 1;
    for (int k = 1; k < 30; ++k) {
        const double q = x / (2.0 * k);
        term *= q * q;
        sum += term;
        if (term < 1e-12 * sum) break;
    }
    return sum;
}

/// FIR-Dezimierer (Kaiser-Sinc-Tiefpass), ganzzahliger Faktor
struct Decimator {
    int factor = 1;
    std::vector<double> h, buf;
    size_t pos = 0;
    int count = 0;
    double value = 0;

    explicit Decimator(int f = 1, int tapsPerPhase = 24) : factor(f) {
        const size_t taps = f == 1 ? 1 : size_t(f * tapsPerPhase + 1);
        if (f == 1) h = {1.0};
        else {
            h.assign(taps, 0.0);
            const double cutoff = 0.46 / f, beta = 8.5, mid = (double(taps) - 1.0) / 2.0, i0b = besselI0(beta);
            double sum = 0;
            for (size_t i = 0; i < taps; ++i) {
                const double x = double(i) - mid;
                const double sinc = x == 0 ? 2.0 * cutoff : std::sin(2.0 * PI * cutoff * x) / (PI * x);
                const double r = 2.0 * double(i) / (double(taps) - 1.0) - 1.0;
                h[i] = sinc * besselI0(beta * std::sqrt(jmax(0.0, 1.0 - r * r))) / i0b;
                sum += h[i];
            }
            for (auto &v : h) v /= sum;
        }
        buf.assign(taps * 2, 0.0);
    }
    bool push(double x) {
        const size_t n = h.size();
        buf[pos] = x;
        buf[pos + n] = x;
        pos = pos + 1 == n ? 0 : pos + 1;
        if (++count < factor) return false;
        count = 0;
        const double *b = &buf[pos];
        double acc = 0;
        for (size_t i = 0; i < n; ++i) acc += h[n - 1 - i] * b[i];
        value = acc;
        return true;
    }
};

// physikalische Konstanten, CGS
constexpr double RHO = 1.14e-3, C_SOUND = 35000.0, MU = 1.86e-4, NU = MU / RHO, RHO_C2 = RHO * C_SOUND * C_SOUND;
constexpr double CM_H2O = 980.665, RE_CRIT = 1800.0;
struct WallParams {
    double mass, resistance, stiffness;
};
constexpr WallParams WALL_SOFT{1.5, 1600.0, 3.0e5}, WALL_TRACHEA{0.6, 1000.0, 1.0e6}, WALL_NASAL{1.0, 3000.0, 1.0e6};

inline void tiny(double &x) {
    if (std::fabs(x) < 1e-30) x = 0.0;
}

}  // namespace mk::vt
