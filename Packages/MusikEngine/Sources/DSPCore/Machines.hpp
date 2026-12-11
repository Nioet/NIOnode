// Klangerzeuger und Effekt-Maschinen des DSP-Kerns (intern, nicht Teil der C-Schnittstelle).
#pragma once

#include "DSPCore.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace mk {

constexpr float kTwoPi = 6.28318530717958647692f;
constexpr float kPi = 3.14159265358979323846f;

inline float clampf(float v, float lo, float hi) { return std::min(std::max(v, lo), hi); }

inline int tableIndex(float u, int count) {
    return std::min(count - 1, std::max(0, int(u * float(count))));
}

/// Koeffizient für exponentiellen Abfall auf -60 dB nach `seconds`.
inline float decayCoef(float seconds, float sr) {
    return std::exp(-6.907755279f / std::max(seconds * sr, 1.0f));
}

struct Rng {
    uint32_t s;
    explicit Rng(uint32_t seed) : s(seed ? seed : 0x9E3779B9u) {}
    uint32_t next() {
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        return s;
    }
    float uniform() { return float(next() >> 8) * (1.0f / 16777216.0f); }  // 0...1
    float bipolar() { return uniform() * 2.f - 1.f; }
};

constexpr float kStutterLengths[] = {0.125f, 0.25f, 0.5f, 1.f, 2.f, 4.f};  // in Rows
constexpr int kStutterLengthCount = 6;
constexpr float kDelayRows[] = {0.5f, 1.f, 1.5f, 2.f, 3.f, 4.f, 6.f, 8.f};
constexpr int kDelayRowCount = 8;

struct Context {
    float sampleRate;
    double samplesPerRow;
    Rng *rng;
    /// Puffer der Spuren (schon gerechnet, wenn Effekte laufen) – für Maschinen mit Seitenkette (Vocoder)
    const float *trackL[MK_MAX_TRACKS] = {};
    const float *trackR[MK_MAX_TRACKS] = {};
    const bool *silent = nullptr;
};

// MARK: - FM-Drum-Stimme (Generator einer Spur)

struct Voice {
    float param[MK_TP_COUNT];

    float baseFreq = 50.f, pitchEnvSemis = 0.f, pitchCoef = 0.f, ampCoef = 0.f;
    float fmRatio = 1.f, fmIndex = 0.f, fmCoef = 0.f, feedback = 0.f;
    float noiseMix = 0.f, noiseColor = 0.5f, noiseCoef = 0.f;
    float drive = 1.f, driveNorm = 1.f, level = 0.5f, panL = 0.7071f, panR = 0.7071f;
    float attackInc = 0.01f;
    // Klatschen: Rauschstöße; Metall: sechs Rechtecke (Verhältnisse wie bei der 808) durch einen Hochpass
    int clapBursts = 0, burstsLeft = 0;
    float clapSpacing = 0.f, burstTimer = 0.f, burstCoef = 0.f;
    float metalMix = 0.f, metalHP = 0.f, metalLP = 0.f;
    float metalPh[6] = {};

    float carPhase = 0.f, modPhase = 0.f, prevMod = 0.f;
    float pitchEnv = 0.f, amp = 0.f, fmEnv = 0.f, noiseEnv = 0.f, noiseLP = 0.f;
    float attack = 1.f, velocity = 0.f, pitchRatio = 1.f, bright = 1.f;
    bool active = false;

    Voice() {
        for (float &p : param) p = 0.5f;
        param[MK_TP_CLAP] = 0.f;
        param[MK_TP_METAL] = 0.f;
    }

    void update(float sr) {
        auto m = [this](int p) { return mk_map_track_param(p, param[p]); };
        baseFreq = m(MK_TP_TUNE);
        pitchEnvSemis = m(MK_TP_PITCH_ENV);
        pitchCoef = decayCoef(m(MK_TP_PITCH_DECAY), sr);
        ampCoef = decayCoef(m(MK_TP_DECAY), sr);
        fmRatio = m(MK_TP_FM_RATIO);
        fmIndex = m(MK_TP_FM_AMOUNT);
        fmCoef = decayCoef(m(MK_TP_FM_DECAY), sr);
        feedback = m(MK_TP_FEEDBACK);
        noiseMix = m(MK_TP_NOISE);
        noiseColor = m(MK_TP_NOISE_COLOR);
        noiseCoef = decayCoef(m(MK_TP_NOISE_DECAY), sr);
        drive = m(MK_TP_DRIVE);
        driveNorm = std::tanh(drive);
        level = m(MK_TP_LEVEL);
        const float angle = (m(MK_TP_PAN) + 1.f) * 0.25f * kPi;
        panL = std::cos(angle);
        panR = std::sin(angle);
        attackInc = 1.f / (0.0005f * sr);  // 0.5 ms Anstieg gegen Knackser
        clapBursts = int(m(MK_TP_CLAP));
        clapSpacing = (0.007f + 0.006f * param[MK_TP_CLAP]) * sr;
        burstCoef = decayCoef(0.006f, sr);
        metalMix = m(MK_TP_METAL);
        metalHP = 1.f - std::exp(-kTwoPi * (1500.f + 6000.f * noiseColor) / sr);
    }

    void trigger(float vel, float pitchSemis) {
        carPhase = 0.f;
        modPhase = 0.f;
        prevMod = 0.f;
        pitchEnv = 1.f;
        amp = 1.f;
        fmEnv = 1.f;
        noiseEnv = 1.f;
        attack = 0.f;
        velocity = clampf(vel, 0.f, 1.f);
        bright = 0.4f + 0.6f * velocity;  // leise = weicher
        pitchRatio = std::exp2(pitchSemis / 12.f);
        burstsLeft = clapBursts > 0 ? clapBursts - 1 : 0;
        burstTimer = clapSpacing;
        active = true;
    }

    inline float tick(Rng &rng, float sr) {
        const float semis = pitchEnvSemis * pitchEnv;
        pitchEnv *= pitchCoef;
        const float freq = baseFreq * pitchRatio * std::exp2(semis * (1.f / 12.f));
        const float inc = std::min(freq / sr, 0.49f);

        modPhase += inc * fmRatio;
        modPhase -= std::floor(modPhase);
        const float mod = std::sin(kTwoPi * modPhase + feedback * prevMod);
        prevMod = mod;

        carPhase += inc;
        carPhase -= std::floor(carPhase);
        const float index = fmIndex * fmEnv * bright;
        fmEnv *= fmCoef;
        float tone = std::sin(kTwoPi * carPhase + index * mod);
        if (metalMix > 0.f) {
            static const float ratios[6] = {1.f, 1.4836f, 1.8001f, 2.5464f, 2.6303f, 3.8968f};
            float sq = 0.f;
            for (int k = 0; k < 6; ++k) {
                metalPh[k] += std::min(inc * ratios[k], 0.49f);
                metalPh[k] -= std::floor(metalPh[k]);
                sq += metalPh[k] < 0.5f ? 1.f : -1.f;
            }
            metalLP += metalHP * (sq - metalLP);
            const float metal = (sq - metalLP) * (1.f / 3.f);
            tone += (metal - tone) * metalMix;
        }
        tone *= amp;
        amp *= ampCoef;

        const float white = rng.bipolar();
        noiseLP += 0.2f * (white - noiseLP);
        const float colored = noiseLP * (1.f - noiseColor) + (white - noiseLP) * noiseColor;
        const float noise = colored * noiseEnv * 1.5f;
        if (burstsLeft > 0) {  // Klatschen: schnelle Stöße, erst der letzte klingt normal aus
            noiseEnv *= burstCoef;
            if (--burstTimer <= 0.f) {
                noiseEnv = 1.f;
                burstTimer = clapSpacing;
                --burstsLeft;
            }
        } else {
            noiseEnv *= noiseCoef;
        }

        float s = tone * (1.f - noiseMix) + noise * noiseMix;
        attack = std::min(1.f, attack + attackInc);
        s *= velocity * attack;
        if (drive > 1.01f) s = std::tanh(s * drive) / driveNorm;

        if (amp < 1e-4f && noiseEnv < 1e-4f && burstsLeft == 0) active = false;
        return s * level;
    }
};

// MARK: - Slicer (Sample in Scheiben, Generator einer Spur)

/// Sampledaten; werden auf dem Steuer-Thread angelegt und dort auch wieder gelöscht.
struct SampleData {
    std::vector<float> l, r;  // r leer = mono
    int frames = 0;
    float sampleRate = 44100.f;

    inline float left(int i) const { return l[size_t(i)]; }
    inline float right(int i) const { return r.empty() ? l[size_t(i)] : r[size_t(i)]; }
};

struct Slicer {
    float param[MK_SP_COUNT];
    const SampleData *sample = nullptr;

    int slices = 16, mode = 0;
    float tuneSemis = 0.f, lengthSlices = 1.f, decaySeconds = 0.f;
    float reverseChance = 0.f, jumbleChance = 0.f;
    bool sync = true;
    float decayMul = 1.f;

    /// Ein Lesekopf; zwei davon, damit ein neuer Schlag den alten weich ausblendet.
    struct Head {
        double pos = 0, inc = 1;
        double remaining = 0;  // Ausgabe-Samples bis zum Ausblenden
        float gain = 0.f, env = 1.f, attack = 1.f, fade = 1.f, fadeStep = 0.f;
        bool active = false;
    };
    Head heads[2];
    int current = 0;
    float attackInc = 0.01f, fadeInc = 0.003f;
    int lastSlice = -1;

    Slicer() {
        for (int p = 0; p < MK_SP_COUNT; ++p) param[p] = mk_slicer_param_default(p);
    }

    bool active() const { return heads[0].active || heads[1].active; }

    void update(float sr) {
        auto m = [this](int p) { return mk_map_slicer_param(p, param[p]); };
        slices = std::max(1, int(m(MK_SP_SLICES)));
        mode = int(m(MK_SP_MODE));
        tuneSemis = m(MK_SP_TUNE);
        lengthSlices = m(MK_SP_LENGTH);
        decaySeconds = m(MK_SP_DECAY);
        decayMul = decaySeconds > 0.f ? decayCoef(decaySeconds, sr) : 1.f;
        reverseChance = m(MK_SP_REVERSE);
        jumbleChance = m(MK_SP_JUMBLE);
        sync = m(MK_SP_SYNC) > 0.5f;
        attackInc = 1.f / (0.001f * sr);  // 1 ms
        fadeInc = 1.f / (0.004f * sr);    // 4 ms
    }

    void setSample(const SampleData *s) {
        sample = s;
        heads[0].active = heads[1].active = false;
        lastSlice = -1;
    }

    /// slice >= 0 erzwingt eine Scheibe (Vorhören), sonst entscheidet der Modus.
    void trigger(float vel, float pitch, int row, int forcedSlice, Rng &rng, float sr, double samplesPerRow) {
        if (!sample || sample->frames < 2) return;
        const int n = slices;
        const int p = int(std::lround(pitch));
        int idx;
        if (forcedSlice >= 0) {
            idx = forcedSlice;
        } else {
            switch (mode) {
                case 1: idx = p; break;
                case 2: idx = row; break;
                default: idx = row + p; break;
            }
            if (jumbleChance > 0.f && rng.uniform() < jumbleChance) idx = int(rng.next() % uint32_t(n));
        }
        idx = ((idx % n) + n) % n;
        const bool reverse = forcedSlice < 0 && reverseChance > 0.f && rng.uniform() < reverseChance;

        const double frames = double(sample->frames);
        const double sliceLen = frames / double(n);
        double rate = sync ? sliceLen / std::max(1.0, samplesPerRow) : double(sample->sampleRate) / double(sr);
        const float semis = tuneSemis + (mode == 2 && forcedSlice < 0 ? pitch : 0.f);
        rate *= double(std::exp2(semis / 12.f));
        rate = std::min(16.0, std::max(1.0 / 64.0, rate));

        const double start = double(idx) * sliceLen;
        double gate = double(lengthSlices) * sliceLen;  // Quell-Frames
        double pos;
        if (reverse) {
            pos = start + sliceLen - 1.0;
            gate = std::min(gate, pos);
        } else {
            pos = start;
            gate = std::min(gate, frames - 1.0 - start);
        }

        // alten Kopf ausblenden
        Head &old = heads[current];
        if (old.active) old.fadeStep = fadeInc;
        current ^= 1;
        Head &h = heads[current];
        h.pos = pos;
        h.inc = reverse ? -rate : rate;
        h.remaining = std::max(0.0, gate / rate);
        h.gain = clampf(vel, 0.f, 1.f);
        h.env = 1.f;
        h.attack = 0.f;
        h.fade = 1.f;
        h.fadeStep = 0.f;
        h.active = true;
        lastSlice = idx;
    }

    inline void tickHead(Head &h, float &outL, float &outR) {
        if (!h.active) return;
        const int last = sample->frames - 1;
        if (h.pos < 0.0 || h.pos >= double(last)) {
            h.active = false;
            return;
        }
        const int i = int(h.pos);
        const float f = float(h.pos - double(i));
        const float l = sample->left(i) + (sample->left(i + 1) - sample->left(i)) * f;
        const float r = sample->right(i) + (sample->right(i + 1) - sample->right(i)) * f;

        h.attack = std::min(1.f, h.attack + attackInc);
        if (h.remaining <= 0.0 && h.fadeStep == 0.f) h.fadeStep = fadeInc;
        h.fade -= h.fadeStep;
        if (h.fade <= 0.f) {
            h.active = false;
            return;
        }
        const float g = h.gain * h.env * h.attack * h.fade;
        outL += l * g;
        outR += r * g;
        h.env *= decayMul;
        if (h.env < 1e-4f) h.active = false;
        h.pos += h.inc;
        h.remaining -= 1.0;
    }

    inline void tick(float &outL, float &outR) {
        outL = outR = 0.f;
        if (!sample) {
            heads[0].active = heads[1].active = false;
            return;
        }
        tickHead(heads[0], outL, outR);
        tickHead(heads[1], outL, outR);
    }
};

// MARK: - Bass-Synth

/// Monophoner Synth für Bässe und Leads: Sägezahn/Rechteck (+ verstimmter Zweitoszillator, Sub),
/// 4-Pol-Tiefpass mit Resonanz und eigener Hüllkurve, Akzent über die Velocity, Glide.
struct BassSynth {
    float param[MK_BP_COUNT];

    // Abgebildete Werte (update)
    float wave = 0.f, sub = 0.f, detuneRatio = 1.f, cutoff = 400.f, k = 0.f, envOct = 3.f;
    float envMul = 0.999f, accent = 0.5f, attackInc = 0.01f, decayMul = 0.999f, sustain = 0.6f;
    float releaseMul = 0.999f, gateRows = 1.f, glideMul = 0.f;
    float shape = 0.f, vibInc = 0.f, vibDepth = 0.f, vibFadeInc = 1.f, wobble = 0.f;
    float waves = 0.f, waveRows = 8.f;
    double wavePh = 0, waveInc = 0;
    int octave = 0;
    bool hold = false, detuned = false;
    float sr = 48000.f;

    enum Stage { Off, Attack, Decay, Release };
    Stage stage = Off;
    double ph1 = 0, ph2 = 0, phSub = 0;
    float note = 36.f, target = 36.f;
    float amp = 0.f, fenv = 0.f, velGain = 1.f, envScale = 1.f;
    double vibPh = 0, wowPh = 0, flutPh = 0;
    float vibFade = 0.f;
    double gate = 0;  // Samples bis zum Loslassen
    float st[4] = {0.f, 0.f, 0.f, 0.f};
    float y = 0.f;

    BassSynth() {
        for (int p = 0; p < MK_BP_COUNT; ++p) param[p] = mk_bass_param_default(p);
    }

    bool active() const { return stage != Off; }

    void kill() {
        stage = Off;
        amp = 0.f;
        for (float &v : st) v = 0.f;
        y = 0.f;
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_bass_param(p, param[p]); };
        wave = m(MK_BP_WAVE);
        sub = m(MK_BP_SUB);
        const float cents = m(MK_BP_DETUNE);
        detuned = cents > 0.05f;
        detuneRatio = std::exp2(cents / 1200.f);
        cutoff = m(MK_BP_CUTOFF);
        k = 3.9f * m(MK_BP_RESO);
        envOct = m(MK_BP_ENV_AMOUNT);
        envMul = decayCoef(m(MK_BP_ENV_DECAY), sr);
        accent = m(MK_BP_ACCENT);
        attackInc = 1.f / std::max(1.f, m(MK_BP_ATTACK) * sr);
        decayMul = decayCoef(m(MK_BP_DECAY), sr);
        sustain = m(MK_BP_SUSTAIN);
        releaseMul = decayCoef(m(MK_BP_RELEASE), sr);
        const float len = m(MK_BP_LENGTH);
        hold = len <= 0.f;
        gateRows = len;
        const float glide = m(MK_BP_GLIDE);
        glideMul = glide > 0.f ? std::exp(-1.f / (glide * 0.25f * sr)) : 0.f;
        octave = int(m(MK_BP_OCTAVE));
        shape = m(MK_BP_SHAPE);
        vibInc = m(MK_BP_VIB_RATE) / sr;
        vibDepth = m(MK_BP_VIB_DEPTH);
        const float vd = m(MK_BP_VIB_DELAY);
        vibFadeInc = vd > 0.001f ? 1.f / (vd * sr) : 1.f;
        wobble = m(MK_BP_WOBBLE);
        waves = m(MK_BP_WAVES);
        waveRows = m(MK_BP_WAVES_RATE);
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        target = 36.f + pitch + 12.f * float(octave);
        if (glideMul <= 0.f || stage == Off) note = target;
        const float v = clampf(velocity, 0.f, 1.f);
        velGain = (1.f - accent) + accent * (0.35f + 0.9f * v);
        envScale = (1.f - accent) + accent * (0.25f + 1.2f * v);
        fenv = 1.f;
        vibFade = vibFadeInc >= 1.f ? 1.f : 0.f;  // Vibrato setzt verzögert ein (wie ein Thereminspieler)
        stage = Attack;  // steigt vom aktuellen Pegel aus an – kein Knacksen
        gate = hold ? maxHold : std::max(1.0, double(gateRows) * samplesPerRow);
        wavePh = 0;  // Wellen starten mit jeder Note im Takt
        waveInc = 1.0 / std::max(1.0, double(waveRows) * samplesPerRow);
    }

    static inline float blep(double t, double dt) {
        if (t < dt) {
            const double x = t / dt;
            return float(x + x - x * x - 1.0);
        }
        if (t > 1.0 - dt) {
            const double x = (t - 1.0) / dt;
            return float(x * x + x + x + 1.0);
        }
        return 0.f;
    }

    static inline float square(double ph, double dt) {
        double h = ph + 0.5;
        if (h >= 1.0) h -= 1.0;
        return (ph < 0.5 ? 1.f : -1.f) + blep(ph, dt) - blep(h, dt);
    }

    inline float osc(double ph, double dt) const {
        float classic = 0.f;
        if (shape < 0.5f) {
            const float saw = float(2.0 * ph - 1.0) - blep(ph, dt);
            classic = wave <= 0.f ? saw : saw + (square(ph, dt) - saw) * wave;
            if (shape <= 0.f) return classic;
        }
        // weich: Dreieck, dann Sinus (Theremin, Flöte, frühe Oszillator-Melodien)
        const float tri = float(1.0 - 4.0 * std::abs(ph - 0.5));
        if (shape < 0.5f) return classic + (tri - classic) * (shape * 2.f);
        const float sine = float(std::sin(2.0 * kPi * ph));
        return tri + (sine - tri) * ((shape - 0.5f) * 2.f);
    }

    static inline void advance(double &ph, double dt) {
        ph += dt;
        if (ph >= 1.0) ph -= 1.0;
    }

    inline float tick() {
        if (stage == Off) return 0.f;

        note = target + (note - target) * glideMul;
        float bend = 0.f;
        if (vibDepth > 0.f) {
            vibFade = std::min(1.f, vibFade + vibFadeInc);
            bend += vibDepth * vibFade * float(std::sin(2.0 * kPi * vibPh));
            advance(vibPh, vibInc);
        }
        if (wobble > 0.f) {  // Band: langsames Leiern (0.6 Hz) und schnelles Flattern (6.5 Hz)
            bend += wobble * (0.45f * float(std::sin(2.0 * kPi * wowPh)) + 0.08f * float(std::sin(2.0 * kPi * flutPh)));
            advance(wowPh, 0.6 / sr);
            advance(flutPh, 6.5 / sr);
        }
        const double dt = std::min(0.45, 440.0 * std::exp2((double(note + bend) - 69.0) / 12.0) / double(sr));
        float o = osc(ph1, dt);
        advance(ph1, dt);
        if (detuned) {
            const double dt2 = std::min(0.45, dt * detuneRatio);
            o = 0.62f * (o + osc(ph2, dt2));
            advance(ph2, dt2);
        }
        if (sub > 0.f) {
            o += 0.8f * sub * square(phSub, dt * 0.5);
        }
        advance(phSub, dt * 0.5);

        // Lautstärke-Hüllkurve
        if (--gate <= 0 && stage != Release) stage = Release;
        switch (stage) {
            case Attack:
                amp += attackInc;
                if (amp >= 1.f) {
                    amp = 1.f;
                    stage = Decay;
                }
                break;
            case Decay:
                amp = sustain + (amp - sustain) * decayMul;
                break;
            case Release:
                amp *= releaseMul;
                if (amp < 0.0001f) {
                    amp = 0.f;
                    stage = Off;
                }
                break;
            case Off:
                break;
        }
        fenv *= envMul;

        // 4-Pol-Tiefpass (vier TPT-Stufen, Resonanz über Rückkopplung mit Sättigung)
        float filterWave = 0.f;
        if (waves > 0.f) {  // Filter-Welle: öffnet und schließt im Takt
            filterWave = waves * float(0.5 - 0.5 * std::cos(2.0 * kPi * wavePh));
            advance(wavePh, waveInc);
        }
        const float fc = clampf(cutoff * std::exp2(envOct * fenv * envScale + filterWave), 20.f, 0.42f * sr);
        const float g = std::tan(kPi * fc / sr);
        const float G = g / (1.f + g);
        float x = std::tanh(0.7f * o) - k * std::tanh(y);
        for (float &s : st) {
            const float v = (x - s) * G;
            const float out = v + s;
            s = out + v;
            x = out;
        }
        y = x;
        return y * (1.f + 0.3f * k) * amp * velGain * 0.55f;
    }
};

// MARK: - Effekt-Maschinen

class Machine {
public:
    explicit Machine(int kind) : kind_(kind) {
        for (int p = 0; p < MK_MAX_MACHINE_PARAMS; ++p) param[p] = mk_machine_param_default(kind, p);
    }
    virtual ~Machine() = default;

    virtual void setParam(int p, float v, const Context &) { param[p] = v; }
    virtual void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) = 0;
    virtual void onRow(const Context &) {}
    virtual void onStop() {}
    /// Stopp: alle Fahnen und Puffer leeren (Hall, Delay, Stutter …)
    virtual void reset() {}
    virtual bool active() const { return false; }

    float param[MK_MAX_MACHINE_PARAMS];

protected:
    float mapped(int p) const { return mk_map_machine_param(kind_, p, param[p]); }
    int kind_;
};

/// Beat-Repeat: wiederholt die zuletzt gehörten Samples – auf Knopfdruck oder per Zufall auf Row-Grenzen.
class StutterMachine final : public Machine {
public:
    explicit StutterMachine(float sr) : Machine(MK_MACHINE_STUTTER) {
        size_ = int(sr * 4.f);
        l_.assign(size_, 0.f);
        r_.assign(size_, 0.f);
        gainStep_ = 1.f / (0.002f * sr);
    }

    void setParam(int p, float v, const Context &ctx) override {
        param[p] = v;
        if (p != 0) return;
        if (v > 0.5f && !held_) {
            start(mapped(2) * ctx.samplesPerRow, -1);
            held_ = true;
        } else if (v <= 0.5f && held_) {
            active_ = false;
            held_ = false;
        }
    }

    void onRow(const Context &ctx) override {
        const float chance = param[1];
        if (active_ || chance <= 0.f || ctx.rng->uniform() >= chance * 0.3f) return;
        const int maxIdx = tableIndex(param[2], kStutterLengthCount);
        const int idx = std::min(maxIdx, int(ctx.rng->uniform() * float(maxIdx + 1)));
        const int rows = 1 + std::min(3, int(ctx.rng->uniform() * 4.f));
        start(kStutterLengths[idx] * ctx.samplesPerRow, double(rows) * ctx.samplesPerRow);
    }

    void onStop() override {
        if (!held_) active_ = false;
    }

    void reset() override {
        std::fill(l_.begin(), l_.end(), 0.f);
        std::fill(r_.begin(), r_.end(), 0.f);
        if (!held_) active_ = false;
        gain_ = 0.f;
    }

    bool active() const override { return active_; }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float pitchDrop = param[3];
        for (int i = 0; i < n; ++i) {
            const float L = inL[i], R = inR[i];
            l_[write_] = L;
            r_[write_] = R;
            if (++write_ >= size_) write_ = 0;

            const float target = active_ ? 1.f : 0.f;
            if (gain_ < target) gain_ = std::min(target, gain_ + gainStep_);
            else if (gain_ > target) gain_ = std::max(target, gain_ - gainStep_);
            if (gain_ <= 0.f && !active_) {
                outL[i] = L;
                outR[i] = R;
                continue;
            }

            float sl = 0.f, sr = 0.f;
            if (loopLen_ > 0) {
                const double fade = 48.0;
                float w = float(std::min({1.0, readPos_ / fade, (loopLen_ - readPos_) / fade}));
                w = std::max(0.f, w);
                sl = tap(l_, loopStart_ + readPos_) * w;
                sr = tap(r_, loopStart_ + readPos_) * w;
                readPos_ += rate_;
                if (readPos_ >= loopLen_) {
                    readPos_ -= loopLen_;
                    rate_ = std::max(0.25f, rate_ * (1.f - pitchDrop * 0.12f));
                }
            }
            if (active_ && remaining_ > 0) {
                remaining_ -= 1;
                if (remaining_ <= 0) active_ = false;
            }
            outL[i] = L * (1.f - gain_) + sl * gain_;
            outR[i] = R * (1.f - gain_) + sr * gain_;
        }
    }

private:
    void start(double lenSamples, double duration) {
        loopLen_ = std::max(16.0, std::min(lenSamples, double(size_ - 1)));
        loopStart_ = double(write_) - loopLen_;
        if (loopStart_ < 0) loopStart_ += size_;
        readPos_ = 0;
        rate_ = 1.f;
        remaining_ = duration;
        active_ = true;
    }

    float tap(const std::vector<float> &b, double pos) const {
        while (pos >= size_) pos -= size_;
        const int i0 = int(pos);
        const float frac = float(pos - i0);
        const int i1 = (i0 + 1 >= size_) ? 0 : i0 + 1;
        return b[i0] + (b[i1] - b[i0]) * frac;
    }

    std::vector<float> l_, r_;
    int size_ = 0, write_ = 0;
    bool active_ = false, held_ = false;
    double loopStart_ = 0, loopLen_ = 0, readPos_ = 0, remaining_ = -1;
    float rate_ = 1.f, gain_ = 0.f, gainStep_ = 0.01f;
};

class CrushMachine final : public Machine {
public:
    CrushMachine() : Machine(MK_MACHINE_CRUSH) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float bits = mapped(0), factor = mapped(1), mix = param[2];
        const bool bypass = mix <= 0.f || (bits >= 15.9f && factor <= 1.01f);
        const float steps = std::exp2(bits - 1.f);
        for (int i = 0; i < n; ++i) {
            float L = inL[i], R = inR[i];
            if (!bypass) {
                phase_ += 1.f;
                if (phase_ >= factor) {
                    phase_ -= factor;
                    holdL_ = std::round(L * steps) / steps;
                    holdR_ = std::round(R * steps) / steps;
                }
                L += (holdL_ - L) * mix;
                R += (holdR_ - R) * mix;
            }
            outL[i] = L;
            outR[i] = R;
        }
    }

private:
    float holdL_ = 0.f, holdR_ = 0.f, phase_ = 0.f;
};

/// Zustandsvariablen-Filter (TPT), LP -> BP -> HP überblendbar.
class FilterMachine final : public Machine {
public:
    FilterMachine() : Machine(MK_MACHINE_FILTER) { cutoff_ = param[0]; }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        cutoff_ += (param[0] - cutoff_) * std::min(1.f, float(n) / 256.f);
        const float mode = param[2];
        if (cutoff_ > 0.995f && mode < 0.01f) {
            std::copy(inL, inL + n, outL);
            std::copy(inR, inR + n, outR);
            return;
        }
        const float fc = clampf(mk_map_machine_param(MK_MACHINE_FILTER, 0, cutoff_), 20.f, 0.45f * ctx.sampleRate);
        const float g = std::tan(kPi * fc / ctx.sampleRate);
        const float k = 2.f - 2.f * mapped(1);
        const float a1 = 1.f / (1.f + g * (g + k)), a2 = g * a1, a3 = g * a2;
        float lpMix, bpMix, hpMix;
        if (mode < 0.5f) {
            lpMix = 1.f - mode * 2.f;
            bpMix = mode * 2.f;
            hpMix = 0.f;
        } else {
            lpMix = 0.f;
            bpMix = 2.f - mode * 2.f;
            hpMix = mode * 2.f - 1.f;
        }
        auto tick = [&](int ch, float x) {
            const float v3 = x - ic2_[ch];
            const float v1 = a1 * ic1_[ch] + a2 * v3;
            const float v2 = ic2_[ch] + a2 * ic1_[ch] + a3 * v3;
            ic1_[ch] = 2.f * v1 - ic1_[ch];
            ic2_[ch] = 2.f * v2 - ic2_[ch];
            const float hp = x - k * v1 - v2;
            return v2 * lpMix + v1 * bpMix + hp * hpMix;
        };
        for (int i = 0; i < n; ++i) {
            outL[i] = tick(0, inL[i]);
            outR[i] = tick(1, inR[i]);
        }
    }

private:
    float ic1_[2] = {0, 0}, ic2_[2] = {0, 0};
    float cutoff_ = 1.f;
};

/// Tempo-synchrones Ping-Pong-Delay mit getrenntem Dry/Wet – als Insert oder als Send nutzbar.
class DelayMachine final : public Machine {
public:
    explicit DelayMachine(float sr) : Machine(MK_MACHINE_DELAY) {
        size_ = int(sr * 4.f) + 4;
        l_.assign(size_, 0.f);
        r_.assign(size_, 0.f);
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float target = mapped(0) * float(ctx.samplesPerRow);
        const float fb = mapped(1), dry = param[2], wet = param[3];
        for (int i = 0; i < n; ++i) {
            current_ += (target - current_) * 0.0008f;
            const float d = clampf(current_, 1.f, float(size_ - 2));
            const float dl = read(l_, d), dr = read(r_, d);
            lpL_ += 0.35f * (dl - lpL_);
            lpR_ += 0.35f * (dr - lpR_);
            l_[write_] = (inL[i] + inR[i]) * 0.5f + lpR_ * fb;
            r_[write_] = lpL_ * fb;
            if (++write_ >= size_) write_ = 0;
            outL[i] = inL[i] * dry + dl * wet;
            outR[i] = inR[i] * dry + dr * wet;
        }
    }

    void reset() override {
        std::fill(l_.begin(), l_.end(), 0.f);
        std::fill(r_.begin(), r_.end(), 0.f);
        lpL_ = lpR_ = 0.f;
    }

private:
    float read(const std::vector<float> &b, float d) const {
        float pos = float(write_) - d;
        if (pos < 0) pos += float(size_);
        int i0 = int(pos);
        if (i0 >= size_) i0 -= size_;
        const float frac = pos - float(int(pos));
        const int i1 = (i0 + 1 >= size_) ? 0 : i0 + 1;
        return b[i0] + (b[i1] - b[i0]) * frac;
    }

    std::vector<float> l_, r_;
    int size_ = 0, write_ = 0;
    float current_ = 1000.f, lpL_ = 0.f, lpR_ = 0.f;
};

/// Sättigung mit Klangregelung danach.
class DriveMachine final : public Machine {
public:
    DriveMachine() : Machine(MK_MACHINE_DRIVE) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float drive = mapped(0), norm = std::tanh(drive);
        const float coef = 1.f - std::exp(-kTwoPi * mapped(1) / ctx.sampleRate);
        const float mix = param[2];
        for (int i = 0; i < n; ++i) {
            const float yl = std::tanh(inL[i] * drive) / norm;
            const float yr = std::tanh(inR[i] * drive) / norm;
            lpL_ += coef * (yl - lpL_);
            lpR_ += coef * (yr - lpR_);
            outL[i] = inL[i] + (lpL_ - inL[i]) * mix;
            outR[i] = inR[i] + (lpR_ - inR[i]) * mix;
        }
    }

private:
    float lpL_ = 0.f, lpR_ = 0.f;
};

/// Fuzz: brutal verstärken und hart (leicht asymmetrisch) abschneiden, davor ein Gate gegen Rauschfahnen.
class FuzzMachine final : public Machine {
public:
    FuzzMachine() : Machine(MK_MACHINE_FUZZ) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float gain = mapped(0), gate = mapped(1);
        const float coef = 1.f - std::exp(-kTwoPi * mapped(2) / ctx.sampleRate);
        const float mix = param[3];
        const float envUp = 1.f - std::exp(-1.f / (0.001f * ctx.sampleRate));
        const float envDown = 1.f - std::exp(-1.f / (0.05f * ctx.sampleRate));
        const float gateStep = 1.f / (0.004f * ctx.sampleRate);
        for (int i = 0; i < n; ++i) {
            const float a = std::max(std::fabs(inL[i]), std::fabs(inR[i]));
            env_ += (a > env_ ? envUp : envDown) * (a - env_);
            const float open = (gate <= 0.f || env_ > gate) ? 1.f : 0.f;
            gateGain_ += open > gateGain_ ? std::min(gateStep, open - gateGain_) : std::max(-gateStep * 0.25f, open - gateGain_);
            auto clip = [](float x) { return x > 0.f ? std::min(x, 0.8f) : std::max(x, -1.f); };
            const float yl = clip(std::tanh(inL[i] * gain * 0.5f) * 1.2f) * 0.75f;
            const float yr = clip(std::tanh(inR[i] * gain * 0.5f) * 1.2f) * 0.75f;
            lpL_ += coef * (yl - lpL_);
            lpR_ += coef * (yr - lpR_);
            dcL_ += 0.002f * (lpL_ - dcL_);
            dcR_ += 0.002f * (lpR_ - dcR_);
            const float wl = (lpL_ - dcL_) * gateGain_, wr = (lpR_ - dcR_) * gateGain_;
            outL[i] = inL[i] + (wl - inL[i]) * mix;
            outR[i] = inR[i] + (wr - inR[i]) * mix;
        }
    }

private:
    float lpL_ = 0.f, lpR_ = 0.f, dcL_ = 0.f, dcR_ = 0.f, env_ = 0.f, gateGain_ = 1.f;
};

/// Wavefolder: statt abzuschneiden faltet die Welle zurück – je mehr Falten, desto metallischer und obertonreicher.
class FoldMachine final : public Machine {
public:
    FoldMachine() : Machine(MK_MACHINE_FOLD) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float folds = mapped(0), bias = mapped(1) * 0.5f * kPi;
        const float coef = 1.f - std::exp(-kTwoPi * mapped(2) / ctx.sampleRate);
        const float mix = param[3];
        const float off = std::sin(bias);
        for (int i = 0; i < n; ++i) {
            const float yl = std::sin(inL[i] * folds * 0.5f * kPi + bias) - off;
            const float yr = std::sin(inR[i] * folds * 0.5f * kPi + bias) - off;
            lpL_ += coef * (yl - lpL_);
            lpR_ += coef * (yr - lpR_);
            dcL_ += 0.002f * (lpL_ - dcL_);
            dcR_ += 0.002f * (lpR_ - dcR_);
            const float wl = (lpL_ - dcL_) * 0.8f, wr = (lpR_ - dcR_) * 0.8f;
            outL[i] = inL[i] + (wl - inL[i]) * mix;
            outR[i] = inR[i] + (wr - inR[i]) * mix;
        }
    }

private:
    float lpL_ = 0.f, lpR_ = 0.f, dcL_ = 0.f, dcR_ = 0.f;
};

/// Röhre: Low-Cut, asymmetrische Sättigung (Wärme = geradzahlige Obertöne), danach ein Boxen-Tiefpass.
class TubeMachine final : public Machine {
public:
    TubeMachine() : Machine(MK_MACHINE_TUBE) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float drive = mapped(0), warm = mapped(1);
        const float hp = 1.f - std::exp(-kTwoPi * mapped(2) / ctx.sampleRate);
        const float lp = 1.f - std::exp(-kTwoPi * mapped(3) / ctx.sampleRate);
        const float mix = param[4];
        const float off = std::tanh(warm), norm = 1.f / std::max(0.3f, std::tanh(drive * 0.5f + warm) - off);
        for (int i = 0; i < n; ++i) {
            hpL_ += hp * (inL[i] - hpL_);
            hpR_ += hp * (inR[i] - hpR_);
            const float xl = inL[i] - hpL_, xr = inR[i] - hpR_;
            const float yl = (std::tanh(xl * drive + warm) - off) * norm;
            const float yr = (std::tanh(xr * drive + warm) - off) * norm;
            // Box: zwei Tiefpass-Stufen
            a1L_ += lp * (yl - a1L_); a2L_ += lp * (a1L_ - a2L_);
            a1R_ += lp * (yr - a1R_); a2R_ += lp * (a1R_ - a2R_);
            dcL_ += 0.002f * (a2L_ - dcL_);
            dcR_ += 0.002f * (a2R_ - dcR_);
            const float wl = (a2L_ - dcL_) * 0.7f, wr = (a2R_ - dcR_) * 0.7f;
            outL[i] = inL[i] + (wl - inL[i]) * mix;
            outR[i] = inR[i] + (wr - inR[i]) * mix;
        }
    }

private:
    float hpL_ = 0.f, hpR_ = 0.f, a1L_ = 0.f, a2L_ = 0.f, a1R_ = 0.f, a2R_ = 0.f, dcL_ = 0.f, dcR_ = 0.f;
};

/// Ringmodulator: multipliziert das Signal mit einem Sinus – metallisch, unharmonisch.
class RingModMachine final : public Machine {
public:
    RingModMachine() : Machine(MK_MACHINE_RINGMOD) {}

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float inc = mapped(0) / ctx.sampleRate, mix = param[1];
        for (int i = 0; i < n; ++i) {
            phase_ += inc;
            phase_ -= std::floor(phase_);
            const float m = 1.f + (std::sin(kTwoPi * phase_) - 1.f) * mix;
            outL[i] = inL[i] * m;
            outR[i] = inR[i] * m;
        }
    }

private:
    float phase_ = 0.f;
};


/// Hall: Feedback-Delay-Netz aus 8 Leitungen (Hadamard-Matrix), davor Pre-Delay, Low-Cut und Diffusoren.
/// Nachhall ganz rechts = Freeze: die Fahne bleibt stehen, neues Signal kommt nicht mehr hinein.
class ReverbMachine final : public Machine {
public:
    explicit ReverbMachine(float sr) : Machine(MK_MACHINE_REVERB), sr_(sr) {
        lineSize_ = int(sr * 0.2f) + 8;
        for (auto &l : lines_) l.assign(size_t(lineSize_), 0.f);
        preSize_ = int(sr * 0.26f) + 4;
        preL_.assign(size_t(preSize_), 0.f);
        preR_.assign(size_t(preSize_), 0.f);
        for (int i = 0; i < 4; ++i) {
            apL_[i].init(int(kAllpassMs[i] * 0.001f * sr));
            apR_[i].init(int(kAllpassMs[i] * 1.13f * 0.001f * sr));
        }
        for (int i = 0; i < 8; ++i) cur_[i] = kLineMs[i] * 0.001f * sr;
    }

    bool active() const override { return freeze_; }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float size = mapped(0), decay = mapped(1);
        freeze_ = decay <= 0.f;
        const float dampC = 1.f - std::exp(-kTwoPi * mapped(2) / sr_);
        const int pre = std::min(preSize_ - 2, std::max(0, int(mapped(3) * sr_)));
        const float hpC = std::exp(-kTwoPi * mapped(4) / sr_);
        const float modDepth = mapped(5) * 0.0015f * sr_;
        const float dry = param[6], wet = param[7];
        const float lfoInc = kTwoPi * 0.31f / sr_;

        float target[8], gain[8];
        for (int i = 0; i < 8; ++i) {
            target[i] = kLineMs[i] * 0.001f * sr_ * size;
            gain[i] = freeze_ ? 1.f : std::pow(10.f, -3.f * target[i] / (decay * sr_));
        }

        for (int k = 0; k < n; ++k) {
            // Pre-Delay
            preL_[size_t(pw_)] = inL[k];
            preR_[size_t(pw_)] = inR[k];
            int rp = pw_ - pre;
            if (rp < 0) rp += preSize_;
            float xl = preL_[size_t(rp)], xr = preR_[size_t(rp)];
            if (++pw_ >= preSize_) pw_ = 0;
            // Low-Cut (einpoliger Hochpass)
            const float hl = hpC * (hpYL_ + xl - hpXL_);
            hpXL_ = xl;
            hpYL_ = hl;
            const float hr = hpC * (hpYR_ + xr - hpXR_);
            hpXR_ = xr;
            hpYR_ = hr;
            xl = freeze_ ? 0.f : hl;
            xr = freeze_ ? 0.f : hr;
            for (int i = 0; i < 4; ++i) {
                xl = apL_[i].process(xl);
                xr = apR_[i].process(xr);
            }

            // Leitungen lesen (leicht moduliert gegen metallisches Klingeln)
            lfo_ += lfoInc;
            if (lfo_ > kTwoPi) lfo_ -= kTwoPi;
            const float sn = std::sin(lfo_), cs = std::cos(lfo_);
            const float mods[4] = {sn, cs, -sn, -cs};
            float d[8];
            for (int i = 0; i < 8; ++i) {
                cur_[i] += (target[i] - cur_[i]) * 0.0005f;
                d[i] = read(i, cur_[i] + modDepth * mods[i & 3]);
            }
            const float wl = 0.5f * (d[0] - d[2] + d[4] - d[6]);
            const float wr = 0.5f * (d[1] - d[3] + d[5] - d[7]);

            // Dämpfung + Nachhall, dann mischen (schnelle Hadamard-Transformation, energieerhaltend)
            for (int i = 0; i < 8; ++i) {
                lp_[i] += dampC * (d[i] - lp_[i]);
                d[i] = lp_[i] * gain[i];
            }
            for (int len = 1; len < 8; len <<= 1)
                for (int i = 0; i < 8; i += len << 1)
                    for (int j = i; j < i + len; ++j) {
                        const float a = d[j], b = d[j + len];
                        d[j] = a + b;
                        d[j + len] = a - b;
                    }
            for (int i = 0; i < 8; ++i)
                lines_[i][size_t(w_)] = d[i] * 0.35355339f + ((i & 1) ? xr : xl) * 0.4f;
            if (++w_ >= lineSize_) w_ = 0;

            outL[k] = inL[k] * dry + wl * wet;
            outR[k] = inR[k] * dry + wr * wet;
        }
    }

    void reset() override {
        for (auto &l : lines_) std::fill(l.begin(), l.end(), 0.f);
        std::fill(preL_.begin(), preL_.end(), 0.f);
        std::fill(preR_.begin(), preR_.end(), 0.f);
        for (int k = 0; k < 4; ++k) {
            std::fill(apL_[k].buf.begin(), apL_[k].buf.end(), 0.f);
            std::fill(apR_[k].buf.begin(), apR_[k].buf.end(), 0.f);
        }
        for (float &v : lp_) v = 0.f;
        hpXL_ = hpYL_ = hpXR_ = hpYR_ = 0.f;
    }

private:
    struct Allpass {
        std::vector<float> buf;
        int idx = 0;
        void init(int len) { buf.assign(size_t(std::max(1, len)), 0.f); }
        inline float process(float x) {
            const float b = buf[size_t(idx)];
            const float y = b - 0.6f * x;
            buf[size_t(idx)] = x + 0.6f * y;
            if (++idx >= int(buf.size())) idx = 0;
            return y;
        }
    };

    inline float read(int line, float delay) const {
        delay = clampf(delay, 1.f, float(lineSize_ - 2));
        float pos = float(w_) - delay;
        if (pos < 0.f) pos += float(lineSize_);
        int i0 = int(pos);
        const float frac = pos - float(i0);
        if (i0 >= lineSize_) i0 -= lineSize_;
        const int i1 = i0 + 1 >= lineSize_ ? 0 : i0 + 1;
        const std::vector<float> &b = lines_[line];
        return b[size_t(i0)] + (b[size_t(i1)] - b[size_t(i0)]) * frac;
    }

    static constexpr float kLineMs[8] = {29.7f, 37.1f, 41.1f, 43.7f, 53.3f, 59.9f, 67.7f, 73.1f};
    static constexpr float kAllpassMs[4] = {4.77f, 3.59f, 2.73f, 1.73f};

    float sr_;
    std::vector<float> lines_[8];
    std::vector<float> preL_, preR_;
    Allpass apL_[4], apR_[4];
    int lineSize_ = 0, preSize_ = 0, w_ = 0, pw_ = 0;
    float cur_[8] = {}, lp_[8] = {};
    float hpXL_ = 0.f, hpYL_ = 0.f, hpXR_ = 0.f, hpYR_ = 0.f, lfo_ = 0.f;
    bool freeze_ = false;
};

/// Resonator: vier gestimmte Kammfilter. Struktur links = Saite (harmonisch), rechts = Metall/Fell
/// (unharmonische Teiltöne). Macht aus Rauschen und Snares einen seltsamen, gestimmten Ton.
class ResonatorMachine final : public Machine {
public:
    explicit ResonatorMachine(float sr) : Machine(MK_MACHINE_RESONATOR), sr_(sr) {
        size_ = int(sr / 30.f) + 8;
        for (auto &l : lines_) l.assign(size_t(size_), 0.f);
        for (int i = 0; i < 4; ++i) delay_[i] = targetDelay(i);
    }

    void reset() override {
        for (auto &l : lines_) std::fill(l.begin(), l.end(), 0.f);
        for (float &v : lp_) v = 0.f;
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float decay = mapped(2);
        const float damp = 0.15f + 0.85f * param[3];
        const float dry = param[4], wet = param[5];
        float g[4], target[4], scale[4];
        for (int i = 0; i < 4; ++i) {
            target[i] = targetDelay(i);
            g[i] = std::pow(10.f, -3.f * target[i] / (decay * sr_));
            scale[i] = 2.5f * std::sqrt(1.f - g[i] * g[i]);  // hohe Resonanz nicht lauter als kurze
        }
        const float glide = std::min(1.f, 64.f / float(std::max(1, n)) * 0.02f);
        for (int k = 0; k < n; ++k) {
            const float x = (inL[k] + inR[k]) * 0.5f;
            float y[4];
            for (int i = 0; i < 4; ++i) {
                delay_[i] += (target[i] - delay_[i]) * glide * 0.05f;
                const float d = read(i, delay_[i]);
                lp_[i] += damp * (d - lp_[i]);
                lines_[i][size_t(w_)] = x * scale[i] + lp_[i] * g[i];
                y[i] = d;
            }
            if (++w_ >= size_) w_ = 0;
            const float l = std::tanh((y[0] + y[2] + 0.5f * (y[1] + y[3])) * 0.5f);
            const float r = std::tanh((y[1] + y[3] + 0.5f * (y[0] + y[2])) * 0.5f);
            outL[k] = inL[k] * dry + l * wet;
            outR[k] = inR[k] * dry + r * wet;
        }
    }

private:
    float targetDelay(int i) const {
        static constexpr float harmonic[4] = {1.f, 2.f, 3.f, 4.f};
        static constexpr float metal[4] = {1.f, 1.593f, 2.136f, 2.296f};  // Teiltöne eines Fells
        const float s = param[1];
        const float ratio = harmonic[i] * (1.f - s) + metal[i] * s;
        return clampf(sr_ / (mapped(0) * ratio), 2.f, float(size_ - 3));
    }

    inline float read(int line, float delay) const {
        float pos = float(w_) - delay;
        if (pos < 0.f) pos += float(size_);
        int i0 = int(pos);
        const float frac = pos - float(i0);
        if (i0 >= size_) i0 -= size_;
        const int i1 = i0 + 1 >= size_ ? 0 : i0 + 1;
        const std::vector<float> &b = lines_[line];
        return b[size_t(i0)] + (b[size_t(i1)] - b[size_t(i0)]) * frac;
    }

    float sr_;
    std::vector<float> lines_[4];
    int size_ = 0, w_ = 0;
    float delay_[4] = {}, lp_[4] = {};
};

// MARK: - Klangdesign-Maschinen (Wunschliste)

/// Kleiner Zufallsgenerator nur für eine Maschine (stört die Sequenzer-Zufallsfolge nicht)
struct MiniRng {
    uint32_t s = 0x9E3779B9u;
    inline float uniform() {  // 0...1
        s ^= s << 13; s ^= s >> 17; s ^= s << 5;
        return float(s >> 8) * (1.f / 16777216.f);
    }
    inline float bipolar() { return uniform() * 2.f - 1.f; }
};

/// Zustandsvariablen-Filter (TPT), liefert Bandpass
struct BandPass {
    float ic1 = 0.f, ic2 = 0.f;
    inline float process(float x, float g, float k) {
        const float a1 = 1.f / (1.f + g * (g + k));
        const float v1 = a1 * (ic1 + g * (x - ic2));
        const float v2 = ic2 + g * v1;
        ic1 = 2.f * v1 - ic1;
        ic2 = 2.f * v2 - ic2;
        return v1;
    }
    void clear() { ic1 = ic2 = 0.f; }
};

/// Stimme: Formant-Filter – macht aus allem Vokale (A E I O U). Vokal per Effekt-Pattern bewegt = sprechende Maschine.
class VoiceMachine final : public Machine {
public:
    explicit VoiceMachine(float sr) : Machine(MK_MACHINE_VOICE), sr_(sr) {}

    void reset() override {
        for (auto &ch : bp_) for (auto &b : ch) b.clear();
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        static constexpr float F[5][3] = {{730, 1090, 2440}, {530, 1840, 2480}, {270, 2290, 3010},
                                          {570, 840, 2410}, {300, 870, 2240}};  // A E I O U
        static constexpr float A[3] = {1.f, 0.6f, 0.3f};
        const float pos = param[0] * 4.f;
        const int i0 = std::min(3, int(pos));
        const float t = pos - float(i0);
        const float shift = mapped(1), q = mapped(2), drive = mapped(3), mix = param[4];
        const float k = 1.f / q;
        float g[3];
        for (int f = 0; f < 3; ++f) {
            const float target = (F[i0][f] + (F[i0 + 1][f] - F[i0][f]) * t) * shift;
            // Formanten gleiten, damit Vokalwechsel nicht knacken
            freq_[f] += (target - freq_[f]) * std::min(1.f, float(n) / (0.01f * sr_));
            g[f] = std::tan(kPi * clampf(freq_[f], 60.f, 0.45f * sr_) / sr_);
        }
        const float norm = std::tanh(drive);
        const float makeup = 1.2f * std::sqrt(q / 6.f);
        for (int s = 0; s < n; ++s) {
            const float x[2] = {std::tanh(inL[s] * drive) / norm, std::tanh(inR[s] * drive) / norm};
            float y[2];
            for (int c = 0; c < 2; ++c) {
                float sum = 0.f;
                for (int f = 0; f < 3; ++f) sum += A[f] * bp_[c][f].process(x[c], g[f], k);
                y[c] = sum * makeup;
            }
            outL[s] = inL[s] + (y[0] - inL[s]) * mix;
            outR[s] = inR[s] + (y[1] - inR[s]) * mix;
        }
    }

private:
    float sr_;
    float freq_[3] = {730.f, 1090.f, 2440.f};
    BandPass bp_[2][3];
};

/// Pitch: Tonhöhe verschieben ohne Tempo zu ändern (zwei überblendete Körner aus einer Verzögerung).
/// Streuung macht es körnig-kaputt, Feedback stapelt Oktaven (Shimmer).
class PitchMachine final : public Machine {
public:
    explicit PitchMachine(float sr) : Machine(MK_MACHINE_PITCH), sr_(sr) {
        size_ = int(sr * 0.8f);
        l_.assign(size_t(size_), 0.f);
        r_.assign(size_t(size_), 0.f);
    }

    void reset() override {
        std::fill(l_.begin(), l_.end(), 0.f);
        std::fill(r_.begin(), r_.end(), 0.f);
        fbL_ = fbR_ = 0.f;
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float ratio = std::exp2((mapped(0) + mapped(1) / 100.f) / 12.f);
        const float grain = std::max(64.f, mapped(2) * sr_);
        const float scatter = param[3], fb = mapped(4), dry = param[5], wet = param[6];
        const float step = (1.f - ratio) / grain;  // Phasenänderung je Sample
        for (int s = 0; s < n; ++s) {
            l_[size_t(w_)] = inL[s] + fbL_ * fb;
            r_[size_t(w_)] = inR[s] + fbR_ * fb;
            float yl = 0.f, yr = 0.f;
            for (int v = 0; v < 2; ++v) {
                float &ph = phase_[v];
                ph += step;
                if (ph >= 1.f || ph < 0.f) {
                    ph -= std::floor(ph);
                    offset_[v] = scatter * rng_.uniform() * grain;  // neues Korn, evtl. versetzt
                }
                const float win = std::sin(kPi * ph);
                const float d = 2.f + ph * grain + offset_[v];
                yl += read(l_, d) * win * win;
                yr += read(r_, d) * win * win;
            }
            if (++w_ >= size_) w_ = 0;
            fbL_ = yl;
            fbR_ = yr;
            outL[s] = inL[s] * dry + yl * wet;
            outR[s] = inR[s] * dry + yr * wet;
        }
    }

private:
    inline float read(const std::vector<float> &b, float delay) const {
        float pos = float(w_) - delay;
        while (pos < 0.f) pos += float(size_);
        int i0 = int(pos);
        const float frac = pos - float(i0);
        if (i0 >= size_) i0 -= size_;
        const int i1 = i0 + 1 >= size_ ? 0 : i0 + 1;
        return b[size_t(i0)] + (b[size_t(i1)] - b[size_t(i0)]) * frac;
    }

    float sr_;
    std::vector<float> l_, r_;
    int size_ = 0, w_ = 0;
    float phase_[2] = {0.f, 0.5f}, offset_[2] = {0.f, 0.f};
    float fbL_ = 0.f, fbR_ = 0.f;
    MiniRng rng_;
};

/// Körner: Granular-Wolke aus dem, was gerade hereinkommt – von feinen Klick-Wolken (kurze Körner, hohe Dichte)
/// bis zu verschmierten, gefrorenen Flächen. „Einfrieren“ hält den Puffer fest.
class GrainMachine final : public Machine {
public:
    explicit GrainMachine(float sr) : Machine(MK_MACHINE_GRAIN), sr_(sr) {
        size_ = int(sr * 3.f);
        buf_.assign(size_t(size_), 0.f);
    }

    void reset() override {
        std::fill(buf_.begin(), buf_.end(), 0.f);
        for (auto &g : grains_) g.left = 0;
    }

    bool active() const override { return param[6] > 0.5f; }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float len = std::max(32.f, mapped(0) * sr_);
        const float rate = mapped(1) / sr_;
        const float scatter = mapped(2) * sr_;
        const float pitch = mapped(3), spread = mapped(4), reverse = param[5];
        const bool freeze = param[6] > 0.5f;
        const float mix = param[7];
        const float gain = 1.6f / std::sqrt(std::max(1.f, mapped(1) * mapped(0)));  // dichte Wolken nicht lauter
        for (int s = 0; s < n; ++s) {
            if (!freeze) {
                buf_[size_t(w_)] = 0.5f * (inL[s] + inR[s]);
                if (++w_ >= size_) w_ = 0;
            }
            acc_ += rate;
            if (acc_ >= 1.f) {
                acc_ -= 1.f;
                spawn(len, scatter, pitch, spread, reverse);
            }
            float yl = 0.f, yr = 0.f;
            for (auto &g : grains_) {
                if (g.left <= 0) continue;
                const float t = 1.f - float(g.left) / g.length;
                const float win = 0.5f - 0.5f * std::cos(kTwoPi * t);
                const float x = read(g.pos) * win;
                yl += x * g.panL;
                yr += x * g.panR;
                g.pos += g.step;
                --g.left;
            }
            outL[s] = inL[s] + (yl * gain - inL[s]) * mix;
            outR[s] = inR[s] + (yr * gain - inR[s]) * mix;
        }
    }

private:
    struct Grain {
        double pos = 0;
        float step = 1.f, length = 1.f, panL = 0.7f, panR = 0.7f;
        int left = 0;
    };

    void spawn(float len, float scatter, float pitch, float spread, float reverse) {
        for (auto &g : grains_) {
            if (g.left > 0) continue;
            const float semis = pitch + spread * rng_.bipolar();
            const float ratio = std::exp2(semis / 12.f);
            const bool back = rng_.uniform() < reverse;
            g.step = back ? -ratio : ratio;
            g.length = len;
            g.left = int(len);
            // Start hinter dem Schreibkopf, so weit, dass das Korn ihn nicht überholt
            const float need = ratio > 1.f && !back ? len * (ratio - 1.f) : 0.f;
            const float back0 = 64.f + need + (back ? len * ratio : 0.f) + scatter * rng_.uniform();
            g.pos = double(w_) - double(std::min(back0, float(size_ - 2)));
            const float pan = 0.5f + 0.4f * rng_.bipolar();
            g.panL = std::cos(pan * 0.5f * kPi);
            g.panR = std::sin(pan * 0.5f * kPi);
            return;
        }
    }

    inline float read(double pos) const {
        double p = std::fmod(pos, double(size_));
        if (p < 0) p += double(size_);
        const int i0 = int(p);
        const float frac = float(p - double(i0));
        const int i1 = i0 + 1 >= size_ ? 0 : i0 + 1;
        return buf_[size_t(i0)] + (buf_[size_t(i1)] - buf_[size_t(i0)]) * frac;
    }

    float sr_;
    std::vector<float> buf_;
    int size_ = 0, w_ = 0;
    float acc_ = 0.f;
    Grain grains_[48];
    MiniRng rng_;
};

/// Band: altes Tonband – Leiern (Wow), Flattern (Flutter), Sättigung, dumpfer Ton, Rauschen.
class TapeMachine final : public Machine {
public:
    explicit TapeMachine(float sr) : Machine(MK_MACHINE_TAPE), sr_(sr) {
        size_ = int(sr * 0.05f);
        l_.assign(size_t(size_), 0.f);
        r_.assign(size_t(size_), 0.f);
    }

    void reset() override {
        std::fill(l_.begin(), l_.end(), 0.f);
        std::fill(r_.begin(), r_.end(), 0.f);
        lpL_ = lpR_ = 0.f;
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &) override {
        const float wow = param[0] * 0.004f * sr_;      // bis 4 ms Auslenkung
        const float flutter = param[1] * 0.0004f * sr_; // bis 0,4 ms
        const float drive = mapped(2), norm = std::tanh(drive);
        const float coef = 1.f - std::exp(-kTwoPi * mapped(3) / sr_);
        const float hiss = param[4] * 0.03f, mix = param[5];
        for (int s = 0; s < n; ++s) {
            l_[size_t(w_)] = inL[s];
            r_[size_t(w_)] = inR[s];
            // Leiern driftet leicht zufällig, damit es nicht wie ein LFO klingt
            drift_ += (rng_.bipolar() - drift_) * 0.00005f;
            wowPh_ += (0.55f + 0.3f * drift_) / sr_;
            if (wowPh_ >= 1.f) wowPh_ -= 1.f;
            flPh_ += 7.3f / sr_;
            if (flPh_ >= 1.f) flPh_ -= 1.f;
            const float d = 0.012f * sr_ + wow * (0.5f + 0.5f * std::sin(kTwoPi * wowPh_))
                            + flutter * std::sin(kTwoPi * flPh_);
            float yl = read(l_, d), yr = read(r_, d);
            yl = std::tanh(yl * drive) / norm;
            yr = std::tanh(yr * drive) / norm;
            lpL_ += coef * (yl - lpL_);
            lpR_ += coef * (yr - lpR_);
            yl = lpL_ + hiss * rng_.bipolar();
            yr = lpR_ + hiss * rng_.bipolar();
            if (++w_ >= size_) w_ = 0;
            outL[s] = inL[s] + (yl - inL[s]) * mix;
            outR[s] = inR[s] + (yr - inR[s]) * mix;
        }
    }

private:
    inline float read(const std::vector<float> &b, float delay) const {
        float pos = float(w_) - delay;
        while (pos < 0.f) pos += float(size_);
        int i0 = int(pos);
        const float frac = pos - float(i0);
        if (i0 >= size_) i0 -= size_;
        const int i1 = i0 + 1 >= size_ ? 0 : i0 + 1;
        return b[size_t(i0)] + (b[size_t(i1)] - b[size_t(i0)]) * frac;
    }

    float sr_;
    std::vector<float> l_, r_;
    int size_ = 0, w_ = 0;
    float wowPh_ = 0.f, flPh_ = 0.f, drift_ = 0.f, lpL_ = 0.f, lpR_ = 0.f;
    MiniRng rng_;
};

/// Pumpe: Sidechain-Pumpen im Tempo, ohne Kabel – duckt auf jeden Schlag und atmet wieder auf.
class PumpMachine final : public Machine {
public:
    PumpMachine() : Machine(MK_MACHINE_PUMP) {}

    void onRow(const Context &) override {
        ++row_;
        sinceRow_ = 0;
    }

    void onStop() override { row_ = -1; }

    void reset() override {
        row_ = -1;
        sinceRow_ = 0;
    }

    bool active() const override { return gain_ < 0.7f; }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const float depth = param[0];
        const int period = int(mapped(1));
        const float recover = mapped(2);
        const float curve = 0.5f + 3.5f * param[3];
        const double spr = std::max(1.0, ctx.samplesPerRow);
        for (int s = 0; s < n; ++s) {
            // ohne Sequenzer (gestoppt) läuft das Pumpen frei im Tempo weiter
            if (++sinceRow_ > spr * 1.5) {
                sinceRow_ -= spr;
                ++row_;
            }
            const double rowPos = double(((row_ % period) + period) % period) + double(sinceRow_) / spr;
            const float t = clampf(float(rowPos / (double(period) * recover)), 0.f, 1.f);
            gain_ = 1.f - depth * (1.f - std::pow(t, 1.f / curve));
            outL[s] = inL[s] * gain_;
            outR[s] = inR[s] * gain_;
        }
    }

private:
    int64_t row_ = -1;
    double sinceRow_ = 0;
    float gain_ = 1.f;
};

/// Vocoder: das Eingangssignal (Stimme, Kabel rein) wird in Bänder zerlegt; deren Lautstärke formt einen Träger –
/// interne Säge/Puls/Rauschen oder eine beliebige Spur (z. B. der Poly-Synth). Träger-Bänder werden geglättet
/// (auf gleiche Lautstärke gebracht), damit jede Trägerart gleich verständlich spricht.
class VocoderMachine final : public Machine {
public:
    static constexpr int kMaxBands = 32;

    explicit VocoderMachine(float sr) : Machine(MK_MACHINE_VOCODER), sr_(sr) {
        attack_ = 1.f - std::exp(-1.f / (0.003f * sr));
        smooth_ = 1.f - std::exp(-kTwoPi * 60.f / sr);  // zweite Glättung: Grundton der Stimme bleibt draußen
        hpA_ = 1.f / (1.f + kTwoPi * 4500.f / sr);
    }

    void reset() override {
        for (auto &b : bands_) b = Band{};
        hpL_ = hpX_ = 0.f;
        hp2L_ = hp2X_ = 0.f;
        phase_ = 0.0;
    }

    void process(const float *inL, const float *inR, float *outL, float *outR, int n, const Context &ctx) override {
        const int carrier = int(mapped(0));
        const float note = mapped(1);
        const int count = int(mapped(2));
        const float release = mapped(3);
        const float shift = mapped(4);
        const float sib = param[5] * 2.f, dry = param[6], wet = param[7];
        if (count != count_ || shift != shift_) design(count, shift);
        if (release != release_) {
            release_ = release;
            releaseCoef_ = 1.f - std::exp(-1.f / (release * sr_));
        }
        const float *cl = nullptr, *cr = nullptr;
        if (carrier >= 3) {
            const int t = carrier - 3;
            if (t < MK_MAX_TRACKS && ctx.trackL[t] && !(ctx.silent && ctx.silent[t])) {
                cl = ctx.trackL[t];
                cr = ctx.trackR[t];
            }
        }
        const double inc = 440.0 * std::exp2((double(note) - 69.0) / 12.0) / double(sr_);
        Rng &rng = *ctx.rng;

        for (int s = 0; s < n; ++s) {
            const float m = 0.5f * (inL[s] + inR[s]);
            // Träger
            float xl, xr;
            if (carrier >= 3) {
                xl = cl ? cl[s] : 0.f;
                xr = cl ? cr[s] : 0.f;
            } else if (carrier == 2) {
                xl = xr = rng.bipolar() * 0.6f;
            } else {
                phase_ += inc;
                if (phase_ >= 1.0) phase_ -= 1.0;
                const float t = float(phase_), dt = float(inc);
                float v;
                if (carrier == 0) {
                    v = 2.f * t - 1.f - blep(t, dt);
                } else {
                    float t2 = t + 0.75f;  // Puls 25 %
                    if (t2 >= 1.f) t2 -= 1.f;
                    v = (t < 0.25f ? 1.f : -1.f) + blep(t, dt) - blep(t2, dt);
                }
                xl = xr = v * 0.5f;
            }
            const float xm = 0.5f * (xl + xr);

            float yl = 0.f, yr = 0.f;
            for (int b = 0; b < count_; ++b) {
                Band &B = bands_[b];
                const float mb = B.m2.run(B.m1.run(m, B.mc), B.mc);
                const float am = std::fabs(mb);
                B.menvRaw += (am > B.menvRaw ? attack_ : releaseCoef_) * (am - B.menvRaw);
                B.menv += smooth_ * (B.menvRaw - B.menv);
                const float bl = B.l2.run(B.l1.run(xl, B.cc), B.cc);
                const float br = B.r2.run(B.r1.run(xr, B.cc), B.cc);
                const float ac = std::fabs(0.5f * (bl + br));
                B.cenv += (ac > B.cenv ? attack_ : 0.002f) * (ac - B.cenv);
                const float gain = B.menv / (B.cenv + 0.004f);
                yl += bl * gain;
                yr += br * gain;
            }
            // Zischlaute (S, T, F): Höhen der Stimme direkt dazu, sie hat der Träger meist nicht
            const float h1 = hpA_ * (hpL_ + m - hpX_);
            hpX_ = m;
            hpL_ = h1;
            const float h2 = hpA_ * (hp2L_ + h1 - hp2X_);
            hp2X_ = h1;
            hp2L_ = h2;
            yl = soft(yl + h2 * sib);
            yr = soft(yr + h2 * sib);
            outL[s] = inL[s] * dry + yl * wet;
            outR[s] = inR[s] * dry + yr * wet;
        }
    }

private:
    /// TPT-State-Variable-Filter, nur Bandpass (Pegel 1 in der Mitte)
    struct Coef {
        float a1 = 0.f, a2 = 0.f, a3 = 0.f, k = 1.f;
    };
    struct Svf {
        float ic1 = 0.f, ic2 = 0.f;
        float run(float x, const Coef &c) {
            const float v3 = x - ic2;
            const float v1 = c.a1 * ic1 + c.a2 * v3;
            const float v2 = ic2 + c.a2 * ic1 + c.a3 * v3;
            ic1 = 2.f * v1 - ic1;
            ic2 = 2.f * v2 - ic2;
            return c.k * v1;
        }
    };
    struct Band {
        Coef mc, cc;
        Svf m1, m2, l1, l2, r1, r2;
        float menvRaw = 0.f, menv = 0.f, cenv = 0.f;
    };

    static Coef coef(float f, float q, float sr) {
        Coef c;
        const float g = std::tan(kPi * clampf(f, 20.f, 0.45f * sr) / sr);
        c.k = 1.f / q;
        c.a1 = 1.f / (1.f + g * (g + c.k));
        c.a2 = g * c.a1;
        c.a3 = g * c.a2;
        return c;
    }

    void design(int count, float shift) {
        count_ = std::min(count, kMaxBands);
        shift_ = shift;
        const float lo = 90.f, hi = std::min(7500.f, 0.42f * sr_);
        const float r = std::pow(hi / lo, 1.f / float(count_ - 1));
        // zwei Filter hintereinander werden schmaler – Güte etwas niedriger, damit sich Bänder treffen
        const float q = 0.7f * std::sqrt(r) / (r - 1.f);
        for (int b = 0; b < count_; ++b) {
            const float f = lo * std::pow(r, float(b));
            bands_[b].mc = coef(f, q, sr_);
            bands_[b].cc = coef(f * shift, q, sr_);
        }
    }

    static float blep(float t, float dt) {
        if (t < dt) {
            t /= dt;
            return t + t - t * t - 1.f;
        }
        if (t > 1.f - dt) {
            t = (t - 1.f) / dt;
            return t * t + t + t + 1.f;
        }
        return 0.f;
    }

    static float soft(float x) { return x / std::sqrt(1.f + x * x * 0.1f); }

    float sr_;
    Band bands_[kMaxBands];
    int count_ = 0;
    float shift_ = 0.f, release_ = -1.f, releaseCoef_ = 0.f, attack_ = 0.f, smooth_ = 0.f;
    float hpA_ = 0.5f, hpL_ = 0.f, hpX_ = 0.f, hp2L_ = 0.f, hp2X_ = 0.f;
    double phase_ = 0.0;
};

// MARK: - Poly-Synth

/// Polyphoner Supersaw-/Flächen-Synth: bis zu 7 verstimmte Oszillatoren je Note, Akkord aus einer Tracker-Note,
/// Tiefpass mit Hüllkurve je Stimme, Stereo-Breite. Neue Note = alte Töne klingen mit Release aus.
struct PolySynth {
    static constexpr int kVoices = 16;
    static constexpr int kMaxSaws = 7;
    float param[MK_PP_COUNT];

    // Abgebildete Werte
    int saws = 5, octave = 0, chord = 0, voicing = 0;
    float detune = 0.25f, width = 0.7f, wave = 0.f, cutoff = 2000.f, k = 0.f, envOct = 2.f, envMul = 0.999f;
    float attackInc = 0.01f, decayMul = 0.999f, sustain = 0.7f, releaseMul = 0.999f, gateRows = 0.f;
    float strum = 0.f, drift = 0.f;
    bool hold = true;
    float sr = 48000.f;

    enum Stage { Off, Wait, Attack, Decay, Release };
    struct PVoice {
        Stage stage = Off;
        float note = 48.f, amp = 0.f, fenv = 0.f, vel = 1.f;
        double ph[kMaxSaws] = {};
        double gate = 0, wait = 0;
        float stL[4] = {}, stR[4] = {}, yL = 0.f, yR = 0.f;
        uint32_t age = 0;
    };
    PVoice voices[kVoices];
    uint32_t clock = 0;
    double driftPh = 0;
    MiniRng rng;

    PolySynth() {
        for (int p = 0; p < MK_PP_COUNT; ++p) param[p] = mk_poly_param_default(p);
    }

    bool active() const {
        for (const auto &v : voices) if (v.stage != Off) return true;
        return false;
    }

    void kill() {
        for (auto &v : voices) {
            v.stage = Off;
            v.amp = 0.f;
            for (float &s : v.stL) s = 0.f;
            for (float &s : v.stR) s = 0.f;
            v.yL = v.yR = 0.f;
        }
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_poly_param(p, param[p]); };
        saws = int(m(MK_PP_SAWS));
        detune = m(MK_PP_DETUNE);
        width = param[MK_PP_WIDTH];
        wave = param[MK_PP_WAVE];
        cutoff = m(MK_PP_CUTOFF);
        k = 3.6f * param[MK_PP_RESO];
        envOct = m(MK_PP_ENV_AMOUNT);
        envMul = decayCoef(m(MK_PP_ENV_DECAY), sr);
        attackInc = 1.f / std::max(1.f, m(MK_PP_ATTACK) * sr);
        decayMul = decayCoef(m(MK_PP_DECAY), sr);
        sustain = param[MK_PP_SUSTAIN];
        releaseMul = decayCoef(m(MK_PP_RELEASE), sr);
        chord = int(m(MK_PP_CHORD));
        voicing = int(m(MK_PP_VOICING));
        const float len = m(MK_PP_LENGTH);
        hold = len <= 0.f;
        gateRows = len;
        octave = int(m(MK_PP_OCTAVE));
        strum = m(MK_PP_STRUM) * sr;
        drift = param[MK_PP_DRIFT];
    }

    /// Intervalle des Akkords (Halbtöne über dem Grundton), Lage: 0 eng, 1 offen, 2 weit
    int chordNotes(int out[6]) const { return chordNotes(chord, voicing, out); }

    static int chordNotes(int chord, int voicing, int out[6]) {
        static constexpr int table[MK_POLY_CHORD_COUNT][6] = {
            {0, -1}, {0, 12, -1}, {0, 7, -1}, {0, 4, 7, -1}, {0, 3, 7, -1}, {0, 2, 7, -1}, {0, 5, 7, -1},
            {0, 4, 7, 10, -1}, {0, 3, 7, 10, -1}, {0, 4, 7, 11, -1}, {0, 3, 7, 10, 14, -1}, {0, 4, 7, 14, -1},
            {0, 3, 6, -1}, {0, 1, 2, -1},
        };
        int n = 0;
        for (int i = 0; i < 6 && table[chord][i] >= 0; ++i) out[n++] = table[chord][i];
        if (voicing >= 1 && n >= 3) out[1] += 12;           // offen: Terz eine Oktave hoch
        if (voicing >= 2 && n >= 3) out[n - 1] += 12, out[0] -= 12;  // weit: Grundton tiefer, oben höher
        return n;
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        // Alles, was noch gehalten wird, loslassen – Akkordwechsel klingen weich über
        for (auto &v : voices)
            if (v.stage == Attack || v.stage == Decay || v.stage == Wait) {
                if (v.stage == Wait) v.stage = Off; else v.stage = Release;
            }
        int notes[6];
        const int n = chordNotes(notes);
        const float root = 48.f + pitch + 12.f * float(octave);
        const double gate = hold ? maxHold : std::max(1.0, double(gateRows) * samplesPerRow);
        for (int i = 0; i < n; ++i) {
            PVoice &v = allocate();
            const bool wasSilent = v.stage == Off;
            v.note = root + float(notes[i]);
            v.vel = 0.35f + 0.65f * clampf(velocity, 0.f, 1.f);
            v.fenv = 1.f;
            v.gate = gate;
            v.wait = double(strum) * double(i);
            v.stage = v.wait > 0 ? Wait : Attack;
            v.age = ++clock;
            if (wasSilent) {
                v.amp = 0.f;
                for (int s = 0; s < kMaxSaws; ++s) v.ph[s] = rng.uniform();  // freie Phasen = breiter Supersaw
            }
        }
    }

    PVoice &allocate() {
        PVoice *best = &voices[0];
        for (auto &v : voices) {
            if (v.stage == Off) return v;
            // sonst die leiseste ausklingende, dann die älteste Stimme nehmen
            const bool vr = v.stage == Release, br = best->stage == Release;
            if ((vr && !br) || (vr == br && (vr ? v.amp < best->amp : v.age < best->age))) best = &v;
        }
        return *best;
    }

    static inline float blep(double t, double dt) {
        if (t < dt) { const double x = t / dt; return float(x + x - x * x - 1.0); }
        if (t > 1.0 - dt) { const double x = (t - 1.0) / dt; return float(x * x + x + x + 1.0); }
        return 0.f;
    }

    inline float osc(double ph, double dt) const {
        const float saw = float(2.0 * ph - 1.0) - blep(ph, dt);
        if (wave <= 0.f) return saw;
        double h = ph + 0.5;
        if (h >= 1.0) h -= 1.0;
        const float sq = (ph < 0.5 ? 1.f : -1.f) + blep(ph, dt) - blep(h, dt);
        return saw + (sq - saw) * wave;
    }

    static inline void ladder(float x, float *st, float &y, float G, float k) {
        x = std::tanh(0.8f * x) - k * std::tanh(y);
        for (int i = 0; i < 4; ++i) {
            const float v = (x - st[i]) * G;
            const float out = v + st[i];
            st[i] = out + v;
            x = out;
        }
        y = x;
    }

    inline void tick(float &outL, float &outR) {
        outL = outR = 0.f;
        const int ns = std::max(1, saws);
        const float norm = 1.f / std::sqrt(float(ns));
        driftPh += 0.27 / double(sr);
        if (driftPh >= 1.0) driftPh -= 1.0;
        for (auto &v : voices) {
            if (v.stage == Off) continue;
            if (v.stage == Wait) {
                if (--v.wait > 0) continue;
                v.stage = Attack;
            }
            if (--v.gate <= 0 && v.stage != Release) v.stage = Release;
            switch (v.stage) {
                case Attack:
                    v.amp += attackInc;
                    if (v.amp >= 1.f) { v.amp = 1.f; v.stage = Decay; }
                    break;
                case Decay: v.amp = sustain + (v.amp - sustain) * decayMul; break;
                case Release:
                    v.amp *= releaseMul;
                    if (v.amp < 0.0001f) { v.stage = Off; v.amp = 0.f; continue; }
                    break;
                default: break;
            }
            v.fenv *= envMul;
            const double base = 440.0 * std::exp2((double(v.note) - 69.0) / 12.0) / double(sr);
            float l = 0.f, r = 0.f;
            for (int s = 0; s < ns; ++s) {
                // gleichmäßig verteilte Verstimmung -1…+1, Mitte unverstimmt; Breite verteilt im Stereobild
                const float pos = ns == 1 ? 0.f : float(s) / float(ns - 1) * 2.f - 1.f;
                // Drift: jeder Oszillator schwankt langsam mit eigener Phase (wie alte Analog-Synths)
                const float cents = detune * pos + drift * 8.f * std::sin(kTwoPi * float(driftPh + 0.137 * s + 0.07 * v.note));
                const double dt = std::min(0.45, base * std::exp2(double(cents) / 1200.0));
                const float o = osc(v.ph[s], dt);
                v.ph[s] += dt;
                if (v.ph[s] >= 1.0) v.ph[s] -= 1.0;
                const float pan = 0.5f + 0.5f * pos * width;
                l += o * (1.f - pan);
                r += o * pan;
            }
            const float fc = clampf(cutoff * std::exp2(envOct * v.fenv), 30.f, 0.42f * sr);
            const float g = std::tan(kPi * fc / sr);
            const float G = g / (1.f + g);
            ladder(l * norm, v.stL, v.yL, G, k);
            ladder(r * norm, v.stR, v.yR, G, k);
            const float a = v.amp * v.vel * 0.4f * (1.f + 0.25f * k);
            outL += v.yL * a;
            outR += v.yR * a;
        }
    }
};

// MARK: - Blech

/// Blech-Generator: Trompete, Horn, Posaune, Tuba – und Braaam. Je Ton bis zu 8 Spieler (leicht verstimmt, versetzt
/// einsetzend), der Klang wird heller, je lauter angeblasen wird; Lippen-Rutsch, Atem, verzögertes Vibrato,
/// Flatterzunge, Dämpfer, Trichter-Formanten. Braaam: Oktaven darunter, Verzerrung je Ton, Aufreißen der Helligkeit.
struct BrassSynth {
    static constexpr int kVoices = 12;
    static constexpr int kPlayers = 8;
    static constexpr int kLayers = 3;  // Ton, eine und zwei Oktaven tiefer
    float param[MK_BR_COUNT];

    // Abgebildete Werte
    int instrument = 0, players = 1, chord = 0, octave = 0;
    float bright = 0.5f, dynamic = 0.5f, swellCoef = 0.01f, decayMul = 1.f, releaseMul = 0.999f;
    float breath = 0.f, lip = 0.f, vibrato = 0.f, growl = 0.f, mute = 0.f, spread = 0.f;
    float layerGain[kLayers] = {1.f, 0.f, 0.f};
    float dirt = 1.f, dirtNorm = 1.f, openOct = 0.f, openRise = 0.01f, openFall = 0.9999f;
    float gateRows = 0.f, instBright = 1.f, lipCoef = 0.999f, vibDelayInc = 0.f;
    float bodyF1 = 1300.f, bodyF2 = 2800.f, bodyG1 = 1.f, bodyG2 = 0.6f;
    float b1g = 0.1f, b2g = 0.2f, b1k = 0.7f, b2k = 0.7f, muteG = 0.1f, hpA = 0.99f;
    bool hold = true;
    float sr = 48000.f;

    enum Stage { Off, Wait, Swell, Release };
    struct BVoice {
        Stage stage = Off;
        float note = 48.f, amp = 0.f, peak = 1.f, open = 0.f, openTarget = 1.f, vel = 1.f, chordGain = 1.f;
        float scoop = 0.f, vib = 0.f, lp1L = 0.f, lp2L = 0.f, lp3L = 0.f, lp1R = 0.f, lp2R = 0.f, lp3R = 0.f;
        float hpX = 0.f, hpY = 0.f;
        double ph[kPlayers][kLayers] = {};
        float delay[kPlayers] = {}, detune[kPlayers] = {}, vibPh[kPlayers] = {};
        double gate = 0, wait = 0, age = 0;
        uint32_t order = 0;
    };
    BVoice voices[kVoices];
    uint32_t clock = 0;
    float growlPh = 0.f;
    BandPass body1L, body1R, body2L, body2R, muteL, muteR;
    MiniRng rng;

    BrassSynth() {
        for (int p = 0; p < MK_BR_COUNT; ++p) param[p] = mk_brass_param_default(p);
    }

    bool active() const {
        for (const auto &v : voices) if (v.stage != Off) return true;
        return false;
    }

    void kill() {
        for (auto &v : voices) {
            v.stage = Off;
            v.amp = 0.f;
            v.lp1L = v.lp2L = v.lp3L = v.lp1R = v.lp2R = v.lp3R = v.hpX = v.hpY = 0.f;
        }
        body1L.clear(); body1R.clear(); body2L.clear(); body2R.clear(); muteL.clear(); muteR.clear();
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_brass_param(p, param[p]); };
        instrument = int(m(MK_BR_INSTRUMENT));
        // Trichter: zwei Formanten und Grundhelligkeit je Instrument
        static constexpr float body[MK_BRASS_INSTRUMENT_COUNT][5] = {
            {1250.f, 1.0f, 2700.f, 0.7f, 1.0f},   // Trompete: hell, Glanz um 1–3 kHz
            {420.f, 1.3f, 950.f, 0.35f, 0.42f},   // Horn: weich, rund
            {620.f, 1.1f, 1350.f, 0.5f, 0.72f},   // Posaune
            {250.f, 1.3f, 620.f, 0.45f, 0.5f},    // Tuba
        };
        const float *b = body[std::min(instrument, MK_BRASS_INSTRUMENT_COUNT - 1)];
        bodyF1 = b[0]; bodyG1 = b[1]; bodyF2 = b[2]; bodyG2 = b[3]; instBright = b[4];
        b1g = std::tan(kPi * std::min(bodyF1, 0.45f * sr) / sr);
        b2g = std::tan(kPi * std::min(bodyF2, 0.45f * sr) / sr);
        b1k = 1.f / 1.6f;
        b2k = 1.f / 2.2f;
        muteG = std::tan(kPi * std::min(1700.f, 0.45f * sr) / sr);
        hpA = 1.f / (1.f + kTwoPi * 2500.f / sr);
        dcA = 1.f - std::exp(-kTwoPi * 20.f / sr);
        bright = param[MK_BR_BRIGHT];
        dynamic = param[MK_BR_DYNAMIC];
        swellCoef = 1.f - std::exp(-1.f / std::max(1.f, m(MK_BR_SWELL) * 0.33f * sr));
        const float dec = m(MK_BR_DECAY);
        decayMul = dec <= 0.f ? 1.f : decayCoef(dec * 3.f, sr);  // nach `dec` Sekunden auf 10 %
        releaseMul = decayCoef(m(MK_BR_RELEASE), sr);
        breath = param[MK_BR_BREATH];
        lip = m(MK_BR_LIP);
        lipCoef = std::exp(-1.f / (0.045f * sr));
        vibrato = m(MK_BR_VIBRATO);
        vibDelayInc = 1.f / (0.45f * sr);
        growl = param[MK_BR_GROWL];
        mute = param[MK_BR_MUTE];
        players = int(m(MK_BR_PLAYERS));
        spread = m(MK_BR_SPREAD);
        chord = int(m(MK_BR_CHORD));
        octave = int(m(MK_BR_OCTAVE));
        const float len = m(MK_BR_LENGTH);
        hold = len <= 0.f;
        gateRows = len;
        const float depth = param[MK_BR_DEPTH];
        layerGain[1] = clampf(depth * 2.f, 0.f, 1.f) * 0.9f;
        layerGain[2] = clampf(depth * 2.f - 1.f, 0.f, 1.f) * 0.8f;
        dirt = m(MK_BR_DIRT);
        dirtNorm = 0.85f / std::sqrt(std::min(dirt, 4.f));
        openOct = m(MK_BR_OPEN);
        const float swell = m(MK_BR_SWELL);
        openRise = 1.f - std::exp(-1.f / std::max(1.f, (0.08f + swell * 0.8f) * sr));
        openFall = std::exp(-1.f / ((0.6f + swell) * sr));
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &v : voices)
            if (v.stage == Swell || v.stage == Wait) v.stage = v.stage == Wait ? Off : Release;
        int notes[6];
        const int n = PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, notes);
        const float root = 48.f + pitch + 12.f * float(octave);
        const double gate = hold ? maxHold : std::max(1.0, double(gateRows) * samplesPerRow);
        for (int i = 0; i < n; ++i) {
            BVoice &v = allocate();
            const bool wasSilent = v.stage == Off;
            v.note = root + float(notes[i]);
            v.vel = 0.3f + 0.7f * clampf(velocity, 0.f, 1.f);
            v.chordGain = 1.f / std::sqrt(float(n));  // Akkorde nicht lauter als Einzeltöne
            v.gate = gate;
            v.wait = 0;
            v.stage = Swell;
            v.order = ++clock;
            v.age = 0;
            v.peak = 1.f;
            v.open = 0.f;
            v.vib = 0.f;
            v.scoop = wasSilent || v.amp < 0.2f ? -lip : -lip * 0.3f;  // gebunden: nur kleiner Rutscher
            for (int p = 0; p < kPlayers; ++p) {
                const float pos = players <= 1 ? 0.f : float(p) / float(players - 1) * 2.f - 1.f;
                v.detune[p] = spread * pos + rng.bipolar() * spread * 0.25f;
                // Spieler setzen nicht ganz gleichzeitig ein (bis 35 ms)
                v.delay[p] = players <= 1 ? 0.f : rng.uniform() * (0.004f + 0.031f * spread / 25.f) * sr;
                v.vibPh[p] = rng.uniform();
                if (wasSilent)
                    for (int l = 0; l < kLayers; ++l) v.ph[p][l] = rng.uniform();
            }
            if (wasSilent) v.amp = 0.f;
        }
    }

    BVoice &allocate() {
        BVoice *best = &voices[0];
        for (auto &v : voices) {
            if (v.stage == Off) return v;
            const bool vr = v.stage == Release, br = best->stage == Release;
            if ((vr && !br) || (vr == br && (vr ? v.amp < best->amp : v.order < best->order))) best = &v;
        }
        return *best;
    }

    static inline float saw(double ph, double dt) { return float(2.0 * ph - 1.0) - PolySynth::blep(ph, dt); }

    inline void tick(float &outL, float &outR) {
        float sumL = 0.f, sumR = 0.f;
        // Flatterzunge: ~27 Hz mit etwas Zufall
        growlPh += (27.f + 6.f * rng.bipolar()) / sr;
        if (growlPh >= 1.f) growlPh -= 1.f;
        const float flutter = growl > 0.f ? 1.f - growl * 0.75f * (0.5f + 0.5f * std::sin(kTwoPi * growlPh)) : 1.f;
        const int np = std::max(1, players);
        float layerNorm = 0.f;
        for (int l = 0; l < kLayers; ++l) layerNorm += layerGain[l] * layerGain[l];
        const float norm = 1.f / std::sqrt(float(np) * layerNorm);

        for (auto &v : voices) {
            if (v.stage == Off) continue;
            if (--v.gate <= 0 && v.stage != Release) v.stage = Release;
            if (v.stage == Swell) {
                v.amp += swellCoef * (v.peak - v.amp);
                v.peak *= decayMul;
                v.open += openRise * (v.openTarget - v.open);
                v.openTarget *= openFall;
            } else {
                v.amp *= releaseMul;
                v.open *= releaseMul;
                if (v.amp < 0.0001f) { v.stage = Off; v.amp = 0.f; continue; }
            }
            v.age += 1.0;
            v.scoop *= lipCoef;
            v.vib = std::min(1.f, v.vib + vibDelayInc);
            const float level = v.amp * v.vel;
            // Helligkeit folgt der Lautstärke: leise = fast nur Grundton, laut = viele Obertöne
            const float dyn = std::pow(std::max(level, 0.0001f), 0.4f + 2.2f * dynamic);
            const float harmonics = 1.2f + (2.f + 38.f * bright * bright) * instBright * (dynamic * dyn + (1.f - dynamic) * std::min(1.f, level * 1.5f)) *
                                    std::exp2(openOct * v.open) * (growl > 0.f ? (0.7f + 0.3f * flutter) : 1.f);
            const float f0 = 440.f * std::exp2((v.note - 69.f) / 12.f);
            const float fc = clampf(f0 * harmonics, 40.f, 0.42f * sr);
            const float g = std::tan(kPi * fc / sr);
            const float G = g / (1.f + g);

            float l = 0.f, r = 0.f;
            for (int p = 0; p < np; ++p) {
                if (v.age < v.delay[p]) continue;
                v.vibPh[p] += (5.1f + 0.35f * float(p % 3)) / sr;
                if (v.vibPh[p] >= 1.f) v.vibPh[p] -= 1.f;
                const float cents = v.detune[p] + v.vib * vibrato * std::sin(kTwoPi * v.vibPh[p]) + 100.f * v.scoop +
                                    (growl > 0.f ? growl * 18.f * (flutter - 0.6f) : 0.f);
                const double base = double(f0) * std::exp2(double(cents) / 1200.0) / double(sr);
                float o = 0.f;
                for (int L = 0; L < kLayers; ++L) {
                    if (layerGain[L] <= 0.f) continue;
                    const double dt = std::min(0.45, base / double(1 << L));
                    o += saw(v.ph[p][L], dt) * layerGain[L];
                    v.ph[p][L] += dt;
                    if (v.ph[p][L] >= 1.0) v.ph[p][L] -= 1.0;
                }
                const float pos = np == 1 ? 0.f : float(p) / float(np - 1) * 2.f - 1.f;
                const float pan = 0.5f + 0.4f * pos * std::min(1.f, spread / 12.f);
                l += o * (1.f - pan);
                r += o * pan;
            }
            l *= norm * 1.41f;
            r *= norm * 1.41f;
            // Lippen: leicht asymmetrische Sättigung – das „Schmettern“
            const float edge = 0.25f + 0.6f * dyn;
            l = l + edge * 0.3f * l * l;
            r = r + edge * 0.3f * r * r;
            // Atem: hohes Rauschen, stärker beim Anblasen
            if (breath > 0.f) {
                const float nz = rng.bipolar();
                v.hpY = hpA * (v.hpY + nz - v.hpX);
                v.hpX = nz;
                const float chiff = std::max(0.f, 1.f - float(v.age) / (0.08f * sr));
                const float b = v.hpY * breath * (0.25f + 1.2f * chiff) * 0.6f;
                l += b;
                r += b;
            }
            // Tiefpass (18 dB), Grenze wandert mit der Lautstärke
            auto lp = [G](float x, float &s) { const float y = s + G * (x - s); s = y + G * (x - s); return y; };
            l = lp(lp(lp(l, v.lp1L), v.lp2L), v.lp3L);
            r = lp(lp(lp(r, v.lp1R), v.lp2R), v.lp3R);
            if (dirt > 1.01f) {
                l = std::tanh(l * dirt) * dirtNorm;
                r = std::tanh(r * dirt) * dirtNorm;
            }
            const float a = level * flutter * 0.45f * v.chordGain;
            sumL += l * a;
            sumR += r * a;
        }
        // Trichter-Formanten und Dämpfer auf der Summe (linear, also wie je Ton)
        float yl = sumL * 0.55f + bodyG1 * body1L.process(sumL, b1g, b1k) + bodyG2 * body2L.process(sumL, b2g, b2k);
        float yr = sumR * 0.55f + bodyG1 * body1R.process(sumR, b1g, b1k) + bodyG2 * body2R.process(sumR, b2g, b2k);
        if (mute > 0.f) {
            const float k = 1.f / (1.f + 5.f * mute);
            yl += mute * (1.4f * muteL.process(yl, muteG, k) - yl);
            yr += mute * (1.4f * muteR.process(yr, muteG, k) - yr);
        }
        // Gleichanteil (aus der Lippen-Sättigung) entfernen
        dcL += dcA * (yl - dcL);
        dcR += dcA * (yr - dcR);
        outL = yl - dcL;
        outR = yr - dcR;
    }
    float dcL = 0.f, dcR = 0.f, dcA = 0.0026f;
};

inline Machine *createMachine(int kind, float sampleRate) {
    switch (kind) {
        case MK_MACHINE_STUTTER: return new StutterMachine(sampleRate);
        case MK_MACHINE_CRUSH: return new CrushMachine();
        case MK_MACHINE_FILTER: return new FilterMachine();
        case MK_MACHINE_DELAY: return new DelayMachine(sampleRate);
        case MK_MACHINE_DRIVE: return new DriveMachine();
        case MK_MACHINE_FUZZ: return new FuzzMachine();
        case MK_MACHINE_FOLD: return new FoldMachine();
        case MK_MACHINE_TUBE: return new TubeMachine();
        case MK_MACHINE_RINGMOD: return new RingModMachine();
        case MK_MACHINE_VOICE: return new VoiceMachine(sampleRate);
        case MK_MACHINE_PITCH: return new PitchMachine(sampleRate);
        case MK_MACHINE_GRAIN: return new GrainMachine(sampleRate);
        case MK_MACHINE_TAPE: return new TapeMachine(sampleRate);
        case MK_MACHINE_PUMP: return new PumpMachine();
        case MK_MACHINE_VOCODER: return new VocoderMachine(sampleRate);
        case MK_MACHINE_REVERB: return new ReverbMachine(sampleRate);
        case MK_MACHINE_RESONATOR: return new ResonatorMachine(sampleRate);
        default: return nullptr;
    }
}

// MARK: - Sprache

/// Gesprochener Text: Aufnahme (mono) plus Wortanfänge
struct SpeechData {
    std::vector<float> s;
    std::vector<int> starts;
    int frames = 0;
    float sampleRate = 22050.f;

    int words() const { return std::max(1, int(starts.size())); }
    void word(int w, double &a, double &b) const {
        if (starts.empty()) { a = 0; b = frames; return; }
        w = std::min(int(starts.size()) - 1, std::max(0, w));
        a = starts[size_t(w)];
        b = size_t(w + 1) < starts.size() ? starts[size_t(w + 1)] : frames;
        if (b <= a) b = std::min(double(frames), a + 1);
    }
};

/// Spielt Satz oder Wörter. Tonhöhe und Tempo getrennt über zwei überlappende Körner (Granular);
/// bei Originaltempo und -tonhöhe direkt ohne Körner (klingt wie das Original).
struct SpeechPlayer {
    float param[MK_SK_COUNT];
    const SpeechData *data = nullptr;

    int mode = 0;
    float tune = 0.f, speed = 1.f, grainSec = 0.06f, scatter = 0.f, start = 0.f, reverse = 0.f, lengthRows = 0.f;
    float attackInc = 1.f, releaseMul = 0.999f, sr = 48000.f;
    int nextWord = 0;

    struct Head {
        bool active = false;
        int dir = 1;
        double pos = 0, segA = 0, segB = 0;
        double step = 1, read = 1;   // Quell-Samples je Ausgabe-Sample: Fortschritt / Lesen im Korn
        bool direct = true;
        double grainLen = 2000;      // Ausgabe-Samples
        double phase[2] = {0, 0.5};
        double gpos[2] = {0, 0};
        float amp = 0.f, vel = 1.f, fade = 1.f;
        int stage = 0;               // 0 Anstieg, 1 halten, 2 ausklingen
        double gate = -1;            // Samples bis zum Loslassen (< 0 = bis zum Ende)
        int word = -1;
    };
    Head heads[2];
    int lastWord = -1;

    SpeechPlayer() {
        for (int p = 0; p < MK_SK_COUNT; ++p) param[p] = mk_speech_param_default(p);
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_speech_param(p, param[p]); };
        mode = int(m(MK_SK_MODE));
        tune = m(MK_SK_TUNE);
        speed = m(MK_SK_SPEED);
        grainSec = m(MK_SK_GRAIN);
        scatter = m(MK_SK_SCATTER);
        start = m(MK_SK_START);
        reverse = m(MK_SK_REVERSE);
        lengthRows = m(MK_SK_LENGTH);
        attackInc = 1.f / std::max(1.f, m(MK_SK_ATTACK) * sr);
        releaseMul = decayCoef(m(MK_SK_RELEASE), sr);
        // laufende Töne folgen Tempo/Tonhöhe nicht nachträglich (würde Körner springen lassen)
    }

    bool active() const { return heads[0].active || heads[1].active; }
    void kill() { heads[0].active = heads[1].active = false; lastWord = -1; }

    void trigger(float velocity, float pitch, int forcedWord, Rng &rng, double samplesPerRow) {
        if (!data || data->frames < 2) return;
        if (heads[0].active) {  // alten Ton schnell ausblenden statt hart abschneiden
            heads[1] = heads[0];
            heads[1].stage = 2;
            heads[1].fade = 1.f;
        }
        Head &h = heads[0];
        const int n = data->words();
        int w = 0;
        float semis = pitch + tune;
        if (forcedWord >= 0) {
            w = forcedWord % n;
            semis = tune;
        } else {
            switch (mode) {
                case 1: w = nextWord % n; nextWord = w + 1; break;
                case 2: w = ((int(std::lround(pitch)) % n) + n) % n; semis = tune; break;
                case 3: w = int(rng.uniform() * float(n)) % n; break;
                default: w = -1; break;
            }
        }
        if (w < 0 || (mode == 0 && forcedWord < 0)) {
            h.segA = 0;
            h.segB = data->frames;
            h.word = -1;
        } else {
            data->word(w, h.segA, h.segB);
            h.word = w;
        }
        h.dir = rng.uniform() < reverse ? -1 : 1;
        const double len = h.segB - h.segA;
        h.pos = h.dir > 0 ? h.segA + double(start) * len : h.segB - 1 - double(start) * len;
        const double srcRatio = double(data->sampleRate) / double(sr);
        const double pitchRatio = std::exp2(double(semis) / 12.0);
        h.step = srcRatio * double(speed) * h.dir;
        h.read = srcRatio * pitchRatio * h.dir;
        h.direct = std::fabs(pitchRatio - 1.0) < 1e-4 && std::fabs(speed - 1.f) < 1e-4f && scatter <= 0.f;
        h.grainLen = std::max(32.0, double(grainSec) * sr);
        h.phase[0] = 0.0;
        h.phase[1] = 0.5;
        h.gpos[0] = h.gpos[1] = h.pos;
        h.amp = 0.f;
        h.vel = clampf(velocity, 0.f, 1.f);
        h.fade = 1.f;
        h.stage = 0;
        h.gate = lengthRows > 0.f ? double(lengthRows) * samplesPerRow : -1.0;
        h.active = true;
        lastWord = h.word;
    }

    inline float at(const Head &h, double x) const {
        if (x < h.segA || x >= h.segB - 1) return 0.f;
        const int i = int(x);
        const float f = float(x - double(i));
        return data->s[size_t(i)] + (data->s[size_t(i + 1)] - data->s[size_t(i)]) * f;
    }

    float tickHead(Head &h, Rng &rng) {
        float v;
        if (h.direct) {
            v = at(h, h.pos);
        } else {
            v = 0.f;
            for (int k = 0; k < 2; ++k) {
                const double ph = h.phase[k];
                const float win = std::sin(float(ph) * 3.14159265f);
                v += win * win * at(h, h.gpos[k] + ph * h.grainLen * h.read);
                double next = ph + 1.0 / h.grainLen;
                if (next >= 1.0) {  // neues Korn an der aktuellen Stelle (plus Streuung)
                    next -= 1.0;
                    h.gpos[k] = h.pos + (scatter > 0.f ? double(rng.bipolar() * scatter * data->sampleRate) : 0.0);
                }
                h.phase[k] = next;
            }
        }
        h.pos += h.step;
        if (h.gate >= 0) {
            h.gate -= 1.0;
            if (h.gate < 0 && h.stage < 2) h.stage = 2;
        }
        if ((h.dir > 0 && h.pos >= h.segB) || (h.dir < 0 && h.pos <= h.segA)) {
            if (h.stage < 2) h.stage = 2;
        }
        switch (h.stage) {
            case 0:
                h.amp += attackInc;
                if (h.amp >= 1.f) { h.amp = 1.f; h.stage = 1; }
                break;
            case 1: break;
            default:
                h.amp *= releaseMul;
                if (h.amp < 1e-4f) h.active = false;
        }
        return v * h.amp * h.vel;
    }

    float tick(Rng &rng) {
        float out = 0.f;
        if (heads[1].active) {
            Head &o = heads[1];
            o.fade -= 1.f / (0.004f * sr);  // 4 ms
            if (o.fade <= 0.f) o.active = false;
            else out += tickHead(o, rng) * o.fade;
        }
        if (heads[0].active) out += tickHead(heads[0], rng);
        else lastWord = -1;
        return out;
    }
};

}  // namespace mk
