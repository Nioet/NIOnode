// Sprechapparat: Artikulatoren-Dynamik und Gesten-Partitur (Nachbau von CHIMERA control/articulators.rs
// und control/score.rs). Gesten treiben einzelne Artikulatoren mit weichen Rampen zu ihren Zielen.
#pragma once

#include "Anatomy.hpp"

namespace mk::vt {

enum SourceKey : int { S_ABDUCTION = N_ARTIC, S_CLOSURE, S_BREATH, S_F0, S_VIBRATO, N_CONTROL };

struct ArticSpec {
    double min, max, hz;
};
inline const ArticSpec &articSpec(int k) {
    static const ArticSpec s[N_ARTIC] = {{-0.1, 2.6, 10}, {1.0, 4.8, 12}, {4.8, 9.2, 12}, {3.5, 8.0, 13}, {5.0, 10.8, 13},
                                         {0.0, 1.0, 9},   {-1.0, 1.0, 9}, {-0.4, 2.4, 11}, {-0.2, 1.5, 11}, {0.0, 1.0, 11},
                                         {0.0, 1.0, 10},  {-0.25, 1.4, 12}, {-1.6, 1.6, 8}, {0.0, 1.0, 6},   {0.0, 1.0, 6},
                                         {0.0, 1.0, 10},  {0.0, 1.0, 9}};
    return s[k];
}

struct Blended {
    double value = 0, weight = 0, speed = 1;
};

struct ArticulatorBank {
    Artic x, target, effective;
    double v[N_ARTIC] = {};
    bool tipFree = true;
    double speed[N_ARTIC], omega[N_ARTIC];

    ArticulatorBank() : x(neutralArtic()), target(neutralArtic()), effective(neutralArtic()) {
        for (int i = 0; i < N_ARTIC; ++i) {
            speed[i] = 1;
            omega[i] = 2.0 * PI * articSpec(i).hz;
        }
        const Vec2 tip = restTip(x[A_JAW], x[A_TBX], x[A_TBY]);
        x[A_TTX] = target[A_TTX] = tip.x;
        x[A_TTY] = target[A_TTY] = tip.y;
    }
    void setTarget(const ArticPatch &p) {
        for (int k = 0; k < N_ARTIC; ++k)
            if (p.has[k] && std::isfinite(p.v[k])) target[size_t(k)] = clamp(p.v[k], articSpec(k).min, articSpec(k).max);
    }
    void step(double dt, const Blended *blend, double baseWeight) {
        if (tipFree) {
            const Vec2 tip = restTip(x[A_JAW], x[A_TBX], x[A_TBY]);
            target[A_TTX] = tip.x;
            target[A_TTY] = tip.y;
        }
        for (int i = 0; i < N_ARTIC; ++i) {
            double tgt = target[size_t(i)], sp = speed[i];
            if (blend && blend[i].weight > 0) {
                const Blended &b = blend[i];
                if (i == A_VELUM) tgt += jmin(1.0, b.weight / 2.0) * (b.value - tgt);
                else tgt = (tgt * baseWeight + b.value * b.weight) / (baseWeight + b.weight);
                sp *= b.speed;
            }
            const ArticSpec &s = articSpec(i);
            tgt = clamp(tgt, s.min, s.max);
            effective[size_t(i)] = tgt;
            const double w = omega[i] * sp;
            const double xi = x[size_t(i)];
            const double acc = w * w * (tgt - xi) - 2.0 * w * v[i];
            v[i] += acc * dt;
            double nx = xi + v[i] * dt;
            if (tgt == 0.0) tiny(nx);
            tiny(v[i]);
            x[size_t(i)] = nx;
        }
    }
};

struct Gesture {
    double t0 = 0, t1 = 0, rampIn = 0, rampOut = 0, strength = 1;
    double targets[N_CONTROL];
    double speed = 0, releaseHold = 0;  // 0 = keine
    bool hasSpeed = false;

    Gesture() {
        for (double &t : targets) t = NAN;
    }
    Gesture(double a, double b, double ri, double ro, double st) : Gesture() {
        t0 = a;
        t1 = b;
        rampIn = ri;
        rampOut = ro;
        strength = st;
    }
    Gesture &set(int k, double x) {
        targets[k] = x;
        return *this;
    }
    bool has(int k) const { return !std::isnan(targets[k]); }
    Gesture &withSpeed(double s) {
        speed = s;
        hasSpeed = true;
        return *this;
    }
    Gesture &withReleaseHold(double s) {
        releaseHold = s;
        return *this;
    }
    double end() const { return t1 + rampOut + releaseHold; }
};

inline double activation(const Gesture &g, double t) {
    if (t <= g.t0 - g.rampIn || t >= g.t1 + g.rampOut) return 0.0;
    if (t < g.t0) return 0.5 - 0.5 * std::cos(PI * (t - (g.t0 - g.rampIn)) / jmax(1e-6, g.rampIn));
    if (t > g.t1) return 0.5 + 0.5 * std::cos(PI * (t - g.t1) / jmax(1e-6, g.rampOut));
    return 1.0;
}

struct GestureScore {
    std::vector<Gesture> gestures;
    double end = 0;

    GestureScore() { gestures.reserve(2048); }
    void add(const Gesture &g) {
        if (gestures.size() >= 2048) return;
        gestures.push_back(g);
        end = jmax(end, g.end());
    }
    void clear() {
        gestures.clear();
        end = 0;
    }
    void prune(double t) {
        gestures.erase(std::remove_if(gestures.begin(), gestures.end(), [t](const Gesture &g) { return g.end() <= t; }), gestures.end());
    }
    size_t size() const { return gestures.size(); }
    void blendAll(double t, Blended *out) const {
        double wsum[N_CONTROL] = {}, vsum[N_CONTROL] = {}, sp[N_CONTROL];
        for (double &s : sp) s = 1;
        for (const Gesture &g : gestures) {
            const double lo = g.t0 - g.rampIn;
            const bool inSpeed = g.hasSpeed && g.speed != 0 && t >= lo && t <= g.end();
            const double act = activation(g, t);
            if (act <= 0 && !inSpeed) continue;
            const double w = act * g.strength;
            for (int i = 0; i < N_CONTROL; ++i) {
                const double target = g.targets[i];
                if (std::isnan(target)) continue;
                if (inSpeed && g.speed > sp[i]) sp[i] = g.speed;
                if (act <= 0) continue;
                wsum[i] += w;
                vsum[i] += w * target;
            }
        }
        for (int i = 0; i < N_CONTROL; ++i) out[i] = {wsum[i] > 0 ? vsum[i] / wsum[i] : 0.0, wsum[i], sp[i]};
    }
};

}  // namespace mk::vt
