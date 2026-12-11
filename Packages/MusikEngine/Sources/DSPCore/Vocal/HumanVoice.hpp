// Sprechapparat: menschliche Stimme in Echtzeit (Nachbau von CHIMERA voice/human_voice.rs).
// Lunge → Stimmlippen → artikulierte Atemwege, intern überabgetastet und dezimiert.
#pragma once

#include "Glottis.hpp"
#include "HumanAirway.hpp"
#include "Score.hpp"

namespace mk::vt {

struct VoiceSource {
    double f0 = 110, glide = 0.06, pressure = 7.2, breathiness = 0.15, tension = 0.5, fry = 0, roughness = 0.1;
    double vibratoDepth = 0, vibratoRate = 6, drift = 5, brightness = 0.25;
    bool voiced = true;
};

inline double effortAt(double pressure) { return clamp((std::fabs(pressure) - 2.2) / 10.0, 0.0, 1.0); }

struct HumanVoice {
    static constexpr double SCORE_GLIDE = 0.03, DEFAULT_BRIGHTNESS = 0.25;
    double fsOut, fs;
    int m;
    HumanAirway airway;
    ParametricGlottis glottis;
    ArticulatorBank artic;
    VoiceSource source;
    Decimator dec;
    int ctrlEvery;
    long ctrlCounter = 0;
    double gate = 0, gateTarget = 0, scoreBreathHold = 0, pLung = 0, pLungNow = 0, pLungStep = 0, lungFlow = 0, f0;
    double outputGain = 5.5e-7, dcX = 0, dcY = 0, dcCoef;
    GestureScore score;
    double clock = 0;
    Blended blend[N_CONTROL];
    double baseAbduction = 0, baseClosure = 0;
    bool scoreF0 = false;
    double limEnv = 0, limRelease;
    long limHold = 0, limHoldN;
    double maxPenetration = 0.1;

    static int oversampleFor(double fsOut) { return int(jmax(1.0, std::floor(60000.0 / fsOut) + 1.0)); }

    HumanVoice(double fsOut_, HumanBody body = BODY_MALE)
        : fsOut(fsOut_), fs(fsOut_ * oversampleFor(fsOut_)), m(oversampleFor(fsOut_)), airway(fsOut_ * oversampleFor(fsOut_), body),
          glottis(fsOut_ * oversampleFor(fsOut_)), dec(oversampleFor(fsOut_)), ctrlEvery(64 * oversampleFor(fsOut_)),
          f0(110), dcCoef(std::exp(-2.0 * PI * 25.0 / fsOut_)), limRelease(std::exp(-1.0 / (0.2 * fsOut_))),
          limHoldN(long(jround(0.025 * fsOut_))) {
        airway.apply(artic.x, 0.0);
        airway.net.snapToTargets();
        const double sc = airway.body.scale;
        outputGain *= sc >= 1.0 ? 1.0 : (sc <= 0.9 ? 0.875 : 0.875 + 0.125 * (sc - 0.9) / 0.1);
        applySource();
    }

    void setGate(double level) { gateTarget = clamp(level, 0.0, 1.5); }

    void applySource() {
        const VoiceSource &s = source;
        GlottisParams &g = glottis.params;
        const double k2 = airway.body.scale * airway.body.scale;
        const HumanBody &body = airway.body;
        g.amplitude = 0.17 * body.foldLength * body.scale * (s.voiced ? 1.0 : 0.0);
        const double scored = g.abduction - baseAbduction;
        baseAbduction = (s.voiced ? 0.1 * s.breathiness * s.breathiness : 0.2 + 0.1 * s.breathiness) * k2;
        g.abduction = baseAbduction + scored;
        baseClosure = 0;
        g.chink = (0.008 + 0.03 * s.breathiness) * k2;
        g.openQuotient = 0.78 - 0.36 * s.tension + body.openPhase;
        g.openWithAbduction = 0.98;
        const double bright = s.brightness - DEFAULT_BRIGHTNESS;
        const double byTension = 0.4 * s.tension + 1.375 * jmax(0.0, s.tension - 0.6);
        g.closureSharpness = clamp(byTension + 0.8 * bright, 0.0, 1.0);
        g.skew = 0.56 + 0.16 * s.tension + 0.2 * bright;
        g.fry = s.fry;
        g.jitter = 0.0021 + 0.0245 * s.roughness;
        g.shimmer = 0.02 + 0.22 * s.roughness;
        g.diplophonia = s.roughness > 0.5 ? (s.roughness - 0.5) * 1.4 : 0.0;
        g.vibratoRate = s.vibratoRate;
        g.drift = s.drift;
        if (score.size() == 0) {
            g.vibratoDepth = s.vibratoDepth;
            g.effort = effortAt(s.pressure);
        }
    }

    /// ein Ausgabe-Sample
    double tick() {
        const int sub = airway.trachea.lastNode(), supra = airway.pharynx.firstNode(), gp = airway.glottisPort;
        for (int i = 0; i < m; ++i) {
            if (ctrlCounter <= 0) control();
            --ctrlCounter;
            AirwayNetwork &net = airway.net;
            pLungNow += pLungStep;
            lungFlow += airway.lungPortCoef * (net.u[size_t(airway.lungPort)] - lungFlow);
            net.setFixedPressure(airway.lungs, pLungNow + airway.lungPortExcess * lungFlow);
            const double a = glottis.next(net.p[size_t(sub)] - net.p[size_t(supra)]);
            net.setPortArea(gp, a);
            const double y = net.step();
            if (dec.push(y)) {
                double v = dec.value * outputGain;
                const double hp = v - dcX + dcCoef * dcY;
                dcX = v;
                dcY = hp;
                v = hp;
                const double av = std::fabs(v);
                if (av >= limEnv) {
                    limEnv = av;
                    limHold = limHoldN;
                } else if (limHold > 0) --limHold;
                else limEnv *= limRelease;
                if (limEnv > 0.75) v *= 0.75 / limEnv;
                const double al = std::fabs(v);
                if (al > 0.85) v = jsign(v) * (0.85 + 0.15 * std::tanh((al - 0.85) / 0.15));
                if (!std::isfinite(v)) {  // Sicherheitsnetz: nie NaN weitergeben
                    reset();
                    v = 0;
                }
                out = v;
            }
        }
        return out;
    }
    double out = 0;

    void control() {
        const double dt = double(ctrlEvery) / fs;
        const double t = clock;
        double breathAct = 0, breathVal = 0, f0Target = source.f0;
        if (score.size() > 0) {
            score.blendAll(t, blend);
            artic.step(dt, blend, 0.05);
            GlottisParams &gp = glottis.params;
            const double k2 = airway.body.scale * airway.body.scale;
            const Blended ab = blend[S_ABDUCTION];
            const double abAct = ab.weight > 0 ? jmin(1.0, ab.weight / 2.0) : 0.0;
            gp.abduction = baseAbduction + ab.value * abAct * k2;
            const Blended cl = blend[S_CLOSURE];
            gp.closure = jmax(baseClosure, cl.weight > 0 ? cl.value * jmin(1.0, cl.weight / 2.0) : 0.0);
            const Blended br = blend[S_BREATH];
            if (br.weight > 0) {
                breathAct = jmin(1.0, br.weight);
                breathVal = br.value;
            }
            const Blended vb = blend[S_VIBRATO];
            gp.vibratoDepth = vb.weight > 0 ? (source.vibratoDepth * 0.05 + vb.value * vb.weight) / (0.05 + vb.weight) : source.vibratoDepth;
            const Blended pf = blend[S_F0];
            if (pf.weight > 0) {
                f0Target = (source.f0 * 0.02 + pf.value * pf.weight) / (0.02 + pf.weight);
                scoreF0 = true;
            } else scoreF0 = false;
            if (truncI(clock * 10.0) != truncI((clock - dt) * 10.0)) score.prune(t - 0.2);
        } else {
            artic.step(dt, nullptr, 1.0);
            glottis.params.abduction = baseAbduction;
            glottis.params.closure = baseClosure;
            scoreF0 = false;
        }
        clock += dt;
        airway.apply(artic.x, dt);
        if (enforceContacts()) airway.reapply(artic.x);
        airway.net.beginBlock(ctrlEvery);
        ctrlCounter = ctrlEvery;
        const double scoreBreath = breathVal * breathAct;
        const double gateGoal = scoreBreath < 0 ? scoreBreath : jmax(gateTarget, scoreBreath);
        scoreBreathHold = breathAct > 0 ? 0.15 : jmax(0.0, scoreBreathHold - dt);
        const double tau = gateGoal > gate ? 0.025 : (scoreBreathHold > 0 ? 0.02 : 0.07);
        gate += (gateGoal - gate) * (1.0 - std::exp(-dt / tau));
        tiny(gate);
        glottis.flushTiny();
        tiny(dcX);
        tiny(dcY);
        tiny(limEnv);
        tiny(lungFlow);
        pLung = source.pressure * CM_H2O * gate;
        if (pLung == 0) tiny(pLungNow);
        pLungStep = (pLung - pLungNow) / ctrlEvery;
        glottis.params.effort = effortAt(source.pressure * gate);
        const double g = scoreF0 ? SCORE_GLIDE : jmax(0.002, source.glide);
        f0 *= std::pow(f0Target / f0, 1.0 - std::exp(-dt / g));
        glottis.params.f0 = f0;
    }

    bool enforceContacts() {
        const HumanVocalTract &tract = airway.tract;
        const double k = tract.sizeK();
        const double lim = -maxPenetration * k;
        bool changed = false;
        auto fix = [&](double d, Vec2 n, int kx, int ky) {
            if (!(d < lim)) return;
            changed = true;
            const double depth = lim - d;
            const double sx = (artic.x[size_t(kx)] > 0.5 ? 1.0 / 0.86 : 1.0) / k, sy = 1.0 / k;
            artic.x[size_t(kx)] += n.x * depth * sx;
            artic.x[size_t(ky)] += n.y * depth * sy;
            const double vn = artic.v[kx] * n.x / sx + artic.v[ky] * n.y / sy;
            if (vn < 0) {
                artic.v[kx] -= vn * n.x * sx;
                artic.v[ky] -= vn * n.y * sy;
            }
        };
        fix(tract.contactTip, tract.contactTipN, A_TTX, A_TTY);
        fix(tract.contactBody, tract.contactBodyN, A_TBX, A_TBY);
        return changed;
    }

    void reset() {
        airway.net.reset();
        pLungNow = pLungStep = lungFlow = 0;
        dcX = dcY = limEnv = 0;
    }
};

}  // namespace mk::vt
