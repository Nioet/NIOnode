// Sprechapparat: Stimmlippen als Flächen-Puls, der den Glottis-Port des Luftnetzes steuert
// (Nachbau von CHIMERA sources/glottis.rs). Der Luftstrom entsteht im Netz.
#pragma once

#include "VtMath.hpp"

namespace mk::vt {

struct GlottisParams {
    double f0 = 110, amplitude = 0.16, abduction = 0, chink = 0.006, openQuotient = 0.62, openWithAbduction = 0;
    double skew = 0.62, closureSharpness = 0.6, effort = 0.7, jitter = 0.004, shimmer = 0.03;
    double vibratoDepth = 0, vibratoRate = 6, drift = 6, fry = 0, diplophonia = 0, closure = 0, chaos = 0;
};

inline double glottalShape(double ph, double oq, double skew, double sharp) {
    if (ph >= oq) return 0.0;
    const double t = ph / oq, s = clamp(skew, 0.3, 0.9);
    if (t < s) return 0.5 - 0.5 * std::cos(PI * t / s);
    const double u = (t - s) / (1.0 - s);
    const double soft = 0.5 + 0.5 * std::cos(PI * u), hard = std::cos(0.5 * PI * u);
    return soft + (hard - soft) * sharp;
}

struct ParametricGlottis {
    double fs;
    GlottisParams params;
    double phase = 0, cycleAmp = 1, cyclePeriodScale = 1;
    uint64_t cycleIndex = 0;
    double chaosX = 0.37, vibPhase = 0;
    Rng rng{777};
    Drift drift;
    double driftValue = 0;
    int driftCounter = 0;
    double pitchFactor = 1, voicing = 0, voicingSm = 0, dpSm = 0, dpCoef, voiceCoef, area = 0, f0Now = 110;
    double threshold = 2.5 * CM_H2O, staticSm = 0, closureSm = 0, ampSm = 0, smCoef;

    explicit ParametricGlottis(double fs_ = 96000)
        : fs(fs_), drift(fs_ / 32.0, 0.3, 4242), dpCoef(1.0 - std::exp(-TAU * 30.0 / fs_)),
          voiceCoef(1.0 - std::exp(-TAU * 25.0 / fs_)), smCoef(1.0 - std::exp(-1.0 / (0.004 * fs_))) {}

    double next(double dp) {
        const GlottisParams &p = params;
        dpSm += dpCoef * (dp - dpSm);
        if (--driftCounter <= 0) {
            driftCounter = 32;
            driftValue = drift.step();
            vibPhase += (p.vibratoRate * 32.0 / fs) * (1.0 + 0.04 * driftValue);
            if (vibPhase > 1.0) vibPhase -= 1.0;
            const double cents = p.vibratoDepth * std::sin(TAU * vibPhase) + p.drift * driftValue;
            pitchFactor = std::pow(2.0, cents / 1200.0);
        }
        double f0 = p.f0 * pitchFactor;
        if (p.fry > 0) f0 = f0 * (1.0 - p.fry) + jmin(f0, 48.0) * p.fry;
        f0Now = f0;
        const double pressureGate = smoothstep(threshold * 0.8, threshold * 1.6, dpSm);
        const double adductGate = 1.0 - smoothstep(0.08, 0.22, staticSm - p.chink);
        const double target = pressureGate * adductGate * (1.0 - closureSm);
        voicingSm += voiceCoef * (target - voicingSm);
        voicing = voicingSm;

        phase += (f0 / fs) / cyclePeriodScale;
        if (phase >= 1.0) {
            phase -= 1.0;
            ++cycleIndex;
            const double alt = (cycleIndex & 1) ? 1.0 : -1.0;
            double chaosP = 0, chaosA = 0;
            if (p.chaos > 0) {
                const double r = 2.9 + 1.1 * jmin(1.0, p.chaos);
                chaosX = r * chaosX * (1.0 - chaosX);
                if (!(chaosX > 0 && chaosX < 1)) chaosX = 0.37;
                const double dev = chaosX - 0.5;
                chaosP = 0.45 * p.chaos * dev;
                chaosA = 1.1 * p.chaos * dev;
            }
            cyclePeriodScale = clamp(1.0 + p.jitter * rng.gauss() + p.diplophonia * 0.08 * alt + chaosP, 0.55, 1.8);
            cycleAmp = jmax(0.12, 1.0 + p.shimmer * rng.gauss() - p.diplophonia * 0.35 * (alt > 0 ? 1.0 : 0.0) + chaosA);
        }
        double oq = clamp(p.openQuotient - 0.18 * (p.effort - 0.5), 0.25, 0.98);
        oq = jmin(0.98, oq + p.openWithAbduction * jmax(0.0, staticSm - p.chink));
        if (p.fry > 0) oq = oq * (1.0 - p.fry) + 0.28 * p.fry;
        double pulse = glottalShape(phase, oq, p.skew, p.closureSharpness);
        if (p.fry > 0.3) {
            const double ph2 = phase - 0.38;
            if (ph2 > 0) pulse += 0.55 * smoothstep(0.3, 0.8, p.fry) * glottalShape(ph2, oq * 0.8, p.skew, p.closureSharpness);
        }
        const double effortScale = 0.45 + 0.75 * p.effort, sc = smCoef;
        ampSm += sc * (p.amplitude * effortScale - ampSm);
        closureSm += sc * (p.closure - closureSm);
        staticSm += sc * (p.abduction + p.chink - staticSm);
        const double vib = ampSm * cycleAmp * voicingSm * pulse;
        const double statics = staticSm * (1.0 - 0.92 * closureSm);
        area = jmax(0.0, vib + statics);
        return area;
    }
    double cyclePhase() const { return phase; }
    void flushTiny() {
        tiny(dpSm);
        tiny(voicingSm);
        tiny(ampSm);
        tiny(closureSm);
        tiny(staticSm);
    }
};

}  // namespace mk::vt
