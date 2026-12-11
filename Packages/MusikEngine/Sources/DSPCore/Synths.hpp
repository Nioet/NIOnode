// Neue Generatoren: Wavetable, Physik, Granular, Sampler, Drone, Chip (intern, nicht Teil der C-Schnittstelle).
// Alle haben dieselbe Form: param[] (normiert), update(), trigger(), tick(l, r), active(), kill(), source().
#pragma once

#include "Machines.hpp"

namespace mk {

inline float mtof(float note) { return 440.f * std::exp2((note - 69.f) / 12.f); }

/// Hüllkurve: linearer Anstieg, exponentieller Abfall
struct Adsr {
    enum Stage : uint8_t { Off, Attack, Decay, Sustain, Release };
    Stage stage = Off;
    float v = 0.f;
    inline void start() { stage = Attack; }
    inline void release() { if (stage != Off) stage = Release; }
    inline float tick(float aInc, float dCoef, float sus, float rCoef) {
        switch (stage) {
            case Attack:
                v += aInc;
                if (v >= 1.f) { v = 1.f; stage = Decay; }
                break;
            case Decay:
                v = sus + (v - sus) * dCoef;
                if (v - sus < 0.0005f) stage = sus < 0.0005f ? Off : Sustain;
                break;
            case Sustain: v = sus; break;
            case Release:
                v *= rCoef;
                if (v < 0.0001f) { v = 0.f; stage = Off; }
                break;
            default: break;
        }
        return v;
    }
};

/// Zustandsvariablen-Filter (TPT): Tiefpass
struct Svf {
    float ic1 = 0.f, ic2 = 0.f;
    inline float lp(float x, float g, float k) {
        const float a1 = 1.f / (1.f + g * (g + k));
        const float v1 = a1 * (ic1 + g * (x - ic2));
        const float v2 = ic2 + g * v1;
        ic1 = 2.f * v1 - ic1;
        ic2 = 2.f * v2 - ic2;
        return v2;
    }
    void clear() { ic1 = ic2 = 0.f; }
};

inline float svfG(float hz, float sr) { return std::tan(kPi * clampf(hz, 10.f, 0.45f * sr) / sr); }
inline float svfK(float reso) { return 2.f - 1.93f * clampf(reso, 0.f, 1.f); }

/// Bit- und Ratenreduktion
struct Crusher {
    float holdL = 0.f, holdR = 0.f, count = 0.f;
    inline void process(float &l, float &r, float amount) {
        if (amount <= 0.001f) return;
        const float factor = 1.f + amount * amount * 30.f;
        count += 1.f;
        if (count >= factor) {
            count -= factor;
            const float q = std::exp2(14.f - 11.f * amount);
            holdL = std::round(l * q) / q;
            holdR = std::round(r * q) / q;
        }
        l = holdL;
        r = holdR;
    }
};

/// Gemeinsames für Notenlänge, Akkord und Oktave
struct NoteSetup {
    static double gate(float rows, double samplesPerRow, double maxHold) {
        return rows <= 0.f ? maxHold : std::max(1.0, double(rows) * samplesPerRow);
    }
};

// MARK: - Eingebaute Quellen (für Granular und Sampler, wenn kein Sample geladen ist)

/// Vier kurze Klänge, einmal berechnet: Fläche, Glocken, Rauschen, Vokal – alle mit Grundton C-3.
struct BuiltinSources {
    static constexpr int kCount = 4;
    static constexpr float kRate = 48000.f;
    static constexpr int kFrames = 96000;  // 2 s
    SampleData data[kCount];

    static const BuiltinSources &get() {
        static const BuiltinSources s;
        return s;
    }

    BuiltinSources() {
        const float f0 = mtof(48.f);
        Rng rng(1234);
        for (auto &d : data) {
            d.frames = kFrames;
            d.sampleRate = kRate;
            d.l.assign(kFrames, 0.f);
            d.r.assign(kFrames, 0.f);
        }
        // Fläche: verstimmte Sägen (Grundton, Quinte, Oktave), Filter öffnet sich langsam
        {
            const float notes[3] = {0.f, 7.f, 12.f};
            double ph[9] = {};
            for (int k = 0; k < 9; ++k) ph[k] = rng.uniform();
            float lpL = 0.f, lpR = 0.f;
            for (int i = 0; i < kFrames; ++i) {
                const float t = float(i) / kRate;
                float l = 0.f, r = 0.f;
                for (int k = 0; k < 9; ++k) {
                    const float cents = (float(k % 3) - 1.f) * 11.f;
                    const double dt = f0 * std::exp2((notes[k / 3] + cents / 100.f) / 12.f) / kRate;
                    ph[k] += dt;
                    if (ph[k] >= 1.0) ph[k] -= 1.0;
                    const float s = float(2.0 * ph[k] - 1.0) - PolySynth::blep(ph[k], dt);
                    (k % 2 ? l : r) += s;
                    (k % 2 ? r : l) += s * 0.4f;
                }
                const float fc = 400.f + 2400.f * (0.5f - 0.5f * std::cos(kTwoPi * t / 2.f));
                const float a = 1.f - std::exp(-kTwoPi * fc / kRate);
                lpL += a * (l - lpL);
                lpR += a * (r - lpR);
                const float fade = std::min(1.f, t / 0.03f);
                data[0].l[i] = lpL * 0.12f * fade;
                data[0].r[i] = lpR * 0.12f * fade;
            }
        }
        // Glocken: unharmonische Teiltöne, klingen über 2 s aus
        {
            const float ratio[6] = {1.f, 2.f, 2.4f, 3.f, 4.2f, 5.4f};
            const float amp[6] = {1.f, 0.6f, 0.5f, 0.35f, 0.25f, 0.18f};
            for (int i = 0; i < kFrames; ++i) {
                const float t = float(i) / kRate;
                float s = 0.f;
                for (int k = 0; k < 6; ++k)
                    s += amp[k] * std::exp(-t * (1.2f + 1.4f * float(k))) * std::sin(kTwoPi * f0 * 2.f * ratio[k] * t);
                const float click = std::min(1.f, t / 0.002f);
                data[1].l[i] = s * 0.3f * click;
                data[1].r[i] = s * 0.3f * click;
            }
        }
        // Rauschen: Bandpass, der langsam auf und ab fährt
        {
            BandPass bl, br;
            for (int i = 0; i < kFrames; ++i) {
                const float t = float(i) / kRate;
                const float fc = 300.f * std::exp2(4.f * (0.5f - 0.5f * std::cos(kTwoPi * t / 2.f)));
                const float g = std::tan(kPi * fc / kRate);
                data[2].l[i] = bl.process(rng.bipolar(), g, 0.5f) * 0.6f;
                data[2].r[i] = br.process(rng.bipolar(), g, 0.5f) * 0.6f;
            }
        }
        // Vokal: Pulswelle durch zwei Formanten, wandert A → E → I → O → U
        {
            const float f1[5] = {800.f, 400.f, 300.f, 450.f, 325.f}, f2[5] = {1150.f, 1700.f, 2300.f, 800.f, 700.f};
            BandPass a1, a2;
            double ph = 0.0;
            for (int i = 0; i < kFrames; ++i) {
                const float t = float(i) / kRate;
                const float pos = std::min(3.999f, t / 2.f * 4.f);
                const int v = int(pos);
                const float w = pos - float(v);
                const float F1 = f1[v] + (f1[v + 1] - f1[v]) * w, F2 = f2[v] + (f2[v + 1] - f2[v]) * w;
                const double dt = f0 * (1.0 + 0.004 * std::sin(kTwoPi * 5.3f * t)) / kRate;
                ph += dt;
                if (ph >= 1.0) ph -= 1.0;
                const float pulse = (ph < 0.3 ? 1.f : -0.43f) + rng.bipolar() * 0.05f;
                const float s = a1.process(pulse, std::tan(kPi * F1 / kRate), 0.15f) +
                                0.7f * a2.process(pulse, std::tan(kPi * F2 / kRate), 0.12f);
                const float fade = std::min(1.f, t / 0.03f);
                data[3].l[i] = s * 0.45f * fade;
                data[3].r[i] = s * 0.45f * fade;
            }
        }
    }
};

/// Quelle 0 = Sample der Spur (ohne Sample: Fläche), 1…4 = eingebaut
inline const SampleData *pickSource(int source, const SampleData *sample) {
    if (source == 0 && sample && sample->frames > 1) return sample;
    const int i = std::max(0, std::min(BuiltinSources::kCount - 1, source - 1));
    return &BuiltinSources::get().data[i];
}

inline void readSample(const SampleData *s, double pos, float &l, float &r) {
    const int n = s->frames;
    int i = int(pos);
    if (i < 0) i = 0;
    if (i >= n - 1) i = n - 2;
    const float f = clampf(float(pos - double(i)), 0.f, 1.f);
    const float a = s->left(i), b = s->left(i + 1);
    l = a + (b - a) * f;
    if (s->r.empty()) {
        r = l;
    } else {
        const float c = s->right(i), d = s->right(i + 1);
        r = c + (d - c) * f;
    }
}

// MARK: - Wavetable

/// Sechs Tabellen mit je acht Wellen, je Welle sieben Stufen mit weniger Obertönen (gegen Aliasing).
struct WaveTables {
    static constexpr int kTables = MK_WAVE_TABLE_COUNT, kFrames = 8, kLevels = 7, kSize = 2048, kHarm = 64;
    std::vector<float> data;

    const float *frame(int t, int f, int level) const {
        return &data[((size_t(t) * kFrames + size_t(f)) * kLevels + size_t(level)) * kSize];
    }

    static const WaveTables &get() {
        static const WaveTables w;
        return w;
    }

    static float amplitude(int table, float f, int h, uint32_t seed) {
        const float hf = float(h);
        switch (table) {
            case 0: {  // Analog: Sinus → Dreieck → Säge → Rechteck
                auto spec = [&](int k) {
                    switch (k) {
                        case 0: return h == 1 ? 1.f : 0.f;
                        case 1: return (h % 2) ? ((h / 2) % 2 ? -1.f : 1.f) / (hf * hf) * 0.81f * 1.23f : 0.f;
                        case 2: return 1.f / hf;
                        default: return (h % 2) ? 1.f / hf : 0.f;
                    }
                };
                const float x = f * 3.f;
                const int k = std::min(2, int(x));
                const float w = x - float(k);
                return spec(k) * (1.f - w) + spec(k + 1) * w;
            }
            case 1: {  // Vokal: Säge durch zwei Formanten, A → E → I → O → U
                const float f1[5] = {7.3f, 3.6f, 2.7f, 4.1f, 3.f}, f2[5] = {10.5f, 15.5f, 21.f, 7.3f, 6.4f};
                const float x = f * 4.f;
                const int v = std::min(3, int(x));
                const float w = x - float(v);
                const float F1 = f1[v] + (f1[v + 1] - f1[v]) * w, F2 = f2[v] + (f2[v + 1] - f2[v]) * w;
                const float g = std::exp(-0.5f * (hf - F1) * (hf - F1) / 2.f) +
                                0.7f * std::exp(-0.5f * (hf - F2) * (hf - F2) / 5.f);
                return (0.15f + 1.6f * g) / std::sqrt(hf);
            }
            case 2: {  // Digital: ein Obertonband wandert nach oben
                const float c = 1.f + f * 40.f;
                return std::exp(-0.5f * (hf - c) * (hf - c) / 4.f) + (h == 1 ? 0.35f : 0.f);
            }
            case 3: {  // Glas: wenige, weit auseinander liegende Teiltöne
                static const int partials[8] = {1, 2, 4, 7, 11, 16, 22, 29};
                const float reach = 1.f + f * 7.f;
                for (int i = 0; i < 8; ++i)
                    if (partials[i] == h) {
                        const float on = clampf(reach - float(i), 0.f, 1.f);
                        return on * (i == 0 ? 1.f : 0.75f / std::sqrt(float(i + 1)));
                    }
                return 0.f;
            }
            case 4: {  // Puls: Pulsbreite 50 % → 5 %
                const float d = 0.5f - 0.45f * f;
                return std::sin(kPi * hf * d) / hf;
            }
            default: {  // Chaos: zufällige Obertöne, weich überblendet
                const float x = f * 7.f;
                const int a = std::min(6, int(x));
                const float w = x - float(a);
                auto rnd = [&](int fr) {
                    uint32_t s = seed ^ (uint32_t(fr) * 2654435761u) ^ (uint32_t(h) * 40503u);
                    s ^= s << 13; s ^= s >> 17; s ^= s << 5;
                    return float(s >> 8) / 16777216.f;
                };
                const float va = rnd(a), vb = rnd(a + 1);
                return ((va * va) * (1.f - w) + (vb * vb) * w) / std::pow(hf, 0.6f);
            }
        }
    }

    WaveTables() {
        data.assign(size_t(kTables) * kFrames * kLevels * kSize, 0.f);
        std::vector<float> sinT(kSize);
        for (int i = 0; i < kSize; ++i) sinT[size_t(i)] = std::sin(kTwoPi * float(i) / float(kSize));
        std::vector<float> acc(kSize);
        for (int t = 0; t < kTables; ++t)
            for (int fr = 0; fr < kFrames; ++fr) {
                float amp[kHarm + 1];
                for (int h = 1; h <= kHarm; ++h) amp[h] = amplitude(t, float(fr) / float(kFrames - 1), h, 0xC0FFEEu);
                float norm = 1.f;
                for (int level = 0; level < kLevels; ++level) {
                    const int maxH = kHarm >> level;
                    std::fill(acc.begin(), acc.end(), 0.f);
                    for (int h = 1; h <= maxH; ++h) {
                        if (amp[h] == 0.f) continue;
                        for (int i = 0; i < kSize; ++i) acc[size_t(i)] += amp[h] * sinT[size_t((h * i) & (kSize - 1))];
                    }
                    if (level == 0) {
                        float peak = 0.f;
                        for (float v : acc) peak = std::max(peak, std::fabs(v));
                        norm = peak > 0.f ? 1.f / peak : 1.f;
                    }
                    float *dst = &data[((size_t(t) * kFrames + size_t(fr)) * kLevels + size_t(level)) * kSize];
                    for (int i = 0; i < kSize; ++i) dst[i] = acc[size_t(i)] * norm;
                }
            }
    }
};

struct WaveSynth {
    static constexpr int kVoices = 8, kUnison = 7;
    float param[MK_WT_COUNT];

    int table = 0, unison = 3, chord = 0, octave = 0;
    float position = 0.3f, envAmount = 0.f, envCoef = 0.999f, lfoInc = 0.f, lfoDepth = 0.f, warp = 0.f, crush = 0.f;
    float detune = 10.f, cutoff = 6000.f, reso = 0.15f, filterEnv = 0.f;
    float aInc = 0.01f, dCoef = 0.999f, sustain = 0.7f, rCoef = 0.999f, gateRows = 0.f, glideCoef = 0.f;
    float sr = 48000.f, lfoPh = 0.f, lastNote = 48.f;

    struct WVoice {
        Adsr env;
        float note = 48.f, cur = 48.f, vel = 1.f, mod = 0.f, chordGain = 1.f;
        double ph[kUnison] = {};
        Svf fl, fr;
        double gate = 0;
        uint32_t order = 0;
    };
    WVoice voices[kVoices];
    uint32_t clock = 0;
    Crusher crusher;
    MiniRng rng;
    const WaveTables *tables = &WaveTables::get();

    static constexpr uint32_t varyMask = (1u << MK_WT_POSITION) | (1u << MK_WT_WARP) | (1u << MK_WT_CUTOFF) |
                                         (1u << MK_WT_DETUNE);

    WaveSynth() {
        for (int p = 0; p < MK_WT_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_WAVE, p);
        WaveTables::get();
    }
    void source(const SampleData *) {}

    bool active() const {
        for (const auto &v : voices) if (v.env.stage != Adsr::Off) return true;
        return false;
    }
    void kill() {
        for (auto &v : voices) { v.env = Adsr(); v.fl.clear(); v.fr.clear(); }
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_WAVE, p, param[p]); };
        table = int(m(MK_WT_TABLE));
        position = param[MK_WT_POSITION];
        envAmount = m(MK_WT_ENV_AMOUNT);
        envCoef = decayCoef(m(MK_WT_ENV_DECAY), sr);
        lfoInc = m(MK_WT_LFO_RATE) / sr;
        lfoDepth = param[MK_WT_LFO_DEPTH];
        warp = param[MK_WT_WARP];
        crush = param[MK_WT_CRUSH];
        unison = int(m(MK_WT_UNISON));
        detune = m(MK_WT_DETUNE);
        cutoff = m(MK_WT_CUTOFF);
        reso = param[MK_WT_RESO];
        filterEnv = m(MK_WT_FILTER_ENV);
        aInc = 1.f / std::max(1.f, m(MK_WT_ATTACK) * sr);
        dCoef = decayCoef(m(MK_WT_DECAY), sr);
        sustain = param[MK_WT_SUSTAIN];
        rCoef = decayCoef(m(MK_WT_RELEASE), sr);
        chord = int(m(MK_WT_CHORD));
        octave = int(m(MK_WT_OCTAVE));
        gateRows = m(MK_WT_LENGTH);
        const float glide = m(MK_WT_GLIDE);
        glideCoef = glide > 0.f ? std::exp(-1.f / (glide * 0.3f * sr)) : 0.f;
    }

    WVoice &allocate() {
        WVoice *best = &voices[0];
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) return v;
            const bool vr = v.env.stage == Adsr::Release, br = best->env.stage == Adsr::Release;
            if ((vr && !br) || (vr == br && v.order < best->order)) best = &v;
        }
        return *best;
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &v : voices) v.env.release();
        int notes[6];
        const int n = PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, notes);
        const float root = 48.f + pitch + 12.f * float(octave);
        for (int i = 0; i < n; ++i) {
            WVoice &v = allocate();
            const bool silent = v.env.stage == Adsr::Off;
            v.note = root + float(notes[i]);
            v.cur = glideCoef > 0.f ? lastNote + float(notes[i]) : v.note;
            v.vel = 0.3f + 0.7f * clampf(velocity, 0.f, 1.f);
            v.chordGain = 1.f / std::sqrt(float(n));
            v.mod = 1.f;
            v.gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
            v.order = ++clock;
            if (silent) {
                v.env.v = 0.f;
                for (auto &p : v.ph) p = rng.uniform();
                v.fl.clear();
                v.fr.clear();
            }
            v.env.start();
        }
        lastNote = root;
    }

    inline float read(int fr, int level, double ph) const {
        const float *w = tables->frame(table, fr, level);
        const double x = ph * WaveTables::kSize;
        const int i = int(x);
        const float f = float(x - double(i));
        const float a = w[i & (WaveTables::kSize - 1)], b = w[(i + 1) & (WaveTables::kSize - 1)];
        return a + (b - a) * f;
    }

    inline void tick(float &outL, float &outR) {
        lfoPh += lfoInc;
        if (lfoPh >= 1.f) lfoPh -= 1.f;
        const float lfo = std::sin(kTwoPi * lfoPh) * lfoDepth * 0.5f;
        const float k = svfK(reso);
        const float bend = 0.5f - 0.45f * warp;
        const int nu = std::max(1, unison);
        const float uniNorm = 1.f / std::sqrt(float(nu));
        float uniRatio[kUnison], uniPan[kUnison];
        for (int u = 0; u < nu; ++u) {
            const float spread = nu == 1 ? 0.f : float(u) / float(nu - 1) * 2.f - 1.f;
            uniRatio[u] = std::exp2(spread * detune / 1200.f);
            uniPan[u] = 0.5f + 0.45f * spread;
        }
        float sumL = 0.f, sumR = 0.f;
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) continue;
            if (--v.gate <= 0 && v.env.stage != Adsr::Release) v.env.release();
            const float e = v.env.tick(aInc, dCoef, sustain, rCoef);
            if (v.env.stage == Adsr::Off) continue;
            v.mod *= envCoef;
            if (glideCoef > 0.f) v.cur = v.note + (v.cur - v.note) * glideCoef; else v.cur = v.note;
            const float pos = clampf(position + envAmount * v.mod + lfo, 0.f, 1.f) * float(WaveTables::kFrames - 1);
            const int fa = std::min(WaveTables::kFrames - 2, int(pos));
            const float fw = pos - float(fa);
            const float f0 = mtof(v.cur);
            const float allowed = 0.45f * sr / f0;
            int level = 0;
            while (level < WaveTables::kLevels - 1 && float(WaveTables::kHarm >> level) > allowed) ++level;
            float l = 0.f, r = 0.f;
            for (int u = 0; u < nu; ++u) {
                const double dt = double(f0 * uniRatio[u]) / double(sr);
                v.ph[u] += dt;
                if (v.ph[u] >= 1.0) v.ph[u] -= 1.0;
                double p = v.ph[u];
                if (warp > 0.001f) p = p < bend ? p * 0.5 / bend : 0.5 + (p - bend) * 0.5 / (1.0 - bend);
                const float s = read(fa, level, p) * (1.f - fw) + read(fa + 1, level, p) * fw;
                const float pan = uniPan[u];
                l += s * (1.f - pan);
                r += s * pan;
            }
            const float fc = cutoff * std::exp2(filterEnv * v.mod * v.vel);
            const float g = svfG(fc, sr);
            l = v.fl.lp(l * uniNorm, g, k);
            r = v.fr.lp(r * uniNorm, g, k);
            const float a = e * v.vel * v.chordGain * 0.75f;
            sumL += l * a;
            sumR += r * a;
        }
        crusher.process(sumL, sumR, crush);
        outL = sumL;
        outR = sumR;
    }
};

// MARK: - Physik

struct PhysSynth {
    static constexpr int kVoices = 6, kModes = 6, kDelay = 2048;
    float param[MK_PH_COUNT];

    int model = 0, chord = 0, octave = 0;
    float hardness = 0.6f, decay = 2.f, tone = 0.55f, position = 0.13f, inharm = 0.f, body = 0.3f;
    float detune = 1.f, width = 0.5f, bow = 0.f, relCoef = 0.999f, gateRows = 0.f, strum = 0.f;
    float sr = 48000.f;

    struct PVoice {
        bool on = false, released = false;
        float note = 48.f, vel = 1.f, out = 1.f, follow = 0.f, chordGain = 1.f;
        double gate = 0, age = 0, wait = 0;
        // Saite: zwei Verzögerungsleitungen (zweite leicht verstimmt)
        std::vector<float> line[2];
        int write = 0;
        float len[2] = {100.f, 100.f}, loss[2] = {0.99f, 0.99f}, lpState[2] = {0.f, 0.f};
        // Resonatoren
        float a1[kModes] = {}, a2[kModes] = {}, gain[kModes] = {}, y1[kModes] = {}, y2[kModes] = {};
        float y1b[kModes] = {}, y2b[kModes] = {}, a1b[kModes] = {};
        int modes = 0;
        // Anregung (Schlägel)
        int exciteLeft = 0, exciteLen = 1;
        uint32_t order = 0;
    };
    PVoice voices[kVoices];
    BandPass bodyL1, bodyR1, bodyL2, bodyR2;
    uint32_t clock = 0;
    MiniRng rng;

    static constexpr uint32_t varyMask = (1u << MK_PH_HARDNESS) | (1u << MK_PH_TONE) | (1u << MK_PH_POSITION) |
                                         (1u << MK_PH_DECAY);

    PhysSynth() {
        for (int p = 0; p < MK_PH_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_PHYS, p);
        for (auto &v : voices) { v.line[0].assign(kDelay, 0.f); v.line[1].assign(kDelay, 0.f); }
    }
    void source(const SampleData *) {}

    bool active() const {
        for (const auto &v : voices) if (v.on) return true;
        return false;
    }
    void kill() {
        for (auto &v : voices) {
            v.on = false;
            std::fill(v.line[0].begin(), v.line[0].end(), 0.f);
            std::fill(v.line[1].begin(), v.line[1].end(), 0.f);
            for (int k = 0; k < kModes; ++k) v.y1[k] = v.y2[k] = v.y1b[k] = v.y2b[k] = 0.f;
        }
        bodyL1.clear(); bodyR1.clear(); bodyL2.clear(); bodyR2.clear();
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_PHYS, p, param[p]); };
        model = int(m(MK_PH_MODEL));
        hardness = param[MK_PH_HARDNESS];
        decay = m(MK_PH_DECAY);
        tone = param[MK_PH_TONE];
        position = m(MK_PH_POSITION);
        inharm = param[MK_PH_INHARM];
        body = param[MK_PH_BODY];
        detune = m(MK_PH_DETUNE);
        width = param[MK_PH_WIDTH];
        bow = param[MK_PH_BOW];
        relCoef = decayCoef(m(MK_PH_RELEASE), sr);
        chord = int(m(MK_PH_CHORD));
        octave = int(m(MK_PH_OCTAVE));
        gateRows = m(MK_PH_LENGTH);
        strum = m(MK_PH_STRUM) * 0.001f * sr;
    }

    PVoice &allocate() {
        PVoice *best = &voices[0];
        for (auto &v : voices) {
            if (!v.on) return v;
            if (v.follow < best->follow * 0.5f || (v.released && !best->released)) best = &v;
            else if (v.released == best->released && v.order < best->order) best = &v;
        }
        return *best;
    }

    /// Teiltöne je Modell: Verhältnis, Lautstärke
    static int modeTable(int model, const float *&ratio, const float *&amp) {
        static const float bellR[6] = {0.5f, 1.f, 1.183f, 1.506f, 2.f, 2.514f}, bellA[6] = {0.5f, 1.f, 0.7f, 0.5f, 0.6f, 0.35f};
        static const float marR[6] = {1.f, 3.99f, 10.65f, 0, 0, 0}, marA[6] = {1.f, 0.45f, 0.15f, 0, 0, 0};
        static const float woodR[6] = {1.f, 2.57f, 4.21f, 6.33f, 0, 0}, woodA[6] = {1.f, 0.6f, 0.4f, 0.25f, 0, 0};
        static const float tineR[6] = {1.f, 5.4f, 11.3f, 0, 0, 0}, tineA[6] = {1.f, 0.3f, 0.12f, 0, 0, 0};
        static const float glassR[6] = {1.f, 2.32f, 4.25f, 6.63f, 9.38f, 0}, glassA[6] = {1.f, 0.5f, 0.35f, 0.25f, 0.15f, 0};
        switch (model) {
            case 1: ratio = bellR; amp = bellA; return 6;
            case 2: ratio = marR; amp = marA; return 3;
            case 3: ratio = woodR; amp = woodA; return 4;
            case 4: ratio = tineR; amp = tineA; return 3;
            default: ratio = glassR; amp = glassA; return 5;
        }
    }

    void startVoice(PVoice &v, float note, float velocity, double gate, double wait, int n) {
        v.on = true;
        v.released = false;
        v.note = note;
        v.vel = 0.25f + 0.75f * clampf(velocity, 0.f, 1.f);
        v.out = 1.f;
        v.follow = 1.f;
        v.gate = gate + wait;
        v.age = 0;
        v.wait = wait;
        v.order = ++clock;
        v.chordGain = 1.f / std::sqrt(float(n));
        const float f0 = mtof(note);
        // Schlägel: harter Anschlag = kurzer Stoß = hell
        v.exciteLen = std::max(2, int((0.0004f + (1.f - hardness) * 0.006f) * sr));
        v.exciteLeft = v.exciteLen;
        if (model == 0) {
            for (int s = 0; s < 2; ++s) {
                const float f = f0 * std::exp2((s == 0 ? -0.5f : 0.5f) * detune / 1200.f);
                const float b = (1.f - tone) * 0.5f;
                v.len[s] = clampf(sr / f - b, 2.f, float(kDelay - 4));
                v.loss[s] = std::exp(-6.907755f / (f * std::max(0.05f, decay)));
                // Leitung mit gefiltertem Rauschen füllen, Anschlagstelle als Kamm
                const int L = int(v.len[s]);
                float lp = 0.f;
                const float a = 0.05f + 0.95f * hardness * hardness;
                std::vector<float> &line = v.line[s];
                std::fill(line.begin(), line.end(), 0.f);
                for (int i = 0; i < L; ++i) {
                    lp += a * (rng.bipolar() - lp);
                    line[size_t(i)] = lp;
                }
                const int P = std::max(1, int(position * float(L)));
                for (int i = L - 1; i >= P; --i) line[size_t(i)] -= line[size_t(i - P)];
                for (int i = 0; i < L; ++i) line[size_t(i)] *= v.vel * 0.9f;
                v.lpState[s] = 0.f;
            }
            v.write = int(v.len[0]) + 1;
            v.exciteLeft = 0;
        } else {
            const float *ratio, *amp;
            v.modes = modeTable(model, ratio, amp);
            const float decayScale = model == 3 ? 0.25f : 1.f;
            for (int k = 0; k < v.modes; ++k) {
                const float r = ratio[k] * (1.f + inharm * 0.08f * (ratio[k] - 1.f));
                const float f = std::min(f0 * r, 0.45f * sr);
                const float t60 = std::max(0.02f, decay * decayScale / (1.f + (r - 1.f) * (1.6f - tone * 1.5f)));
                const float R = std::exp(-6.907755f / (t60 * sr));
                const float w = kTwoPi * f / sr;
                v.a1[k] = 2.f * R * std::cos(w);
                v.a2[k] = -R * R;
                const float wb = kTwoPi * std::min(f * std::exp2(detune / 1200.f), 0.45f * sr) / sr;
                v.a1b[k] = 2.f * R * std::cos(wb);
                const float place = 0.35f + 0.65f * std::fabs(std::sin(kPi * float(k + 1) * position * 2.f));
                const float modelGain = model == 1 ? 0.55f : (model == 5 ? 0.6f : 1.f);  // Glocke/Glas klingen lange
                v.gain[k] = amp[k] * place * std::sin(w) * modelGain;
                if (f0 * r >= 0.45f * sr) v.gain[k] = 0.f;
            }
        }
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &v : voices)
            if (v.on && !v.released) v.gate = std::min(v.gate, 1.0);
        int notes[6];
        const int n = PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, notes);
        const float root = 48.f + pitch + 12.f * float(octave);
        const double gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
        for (int i = 0; i < n; ++i) startVoice(allocate(), root + float(notes[i]), velocity, gate, double(i) * strum, n);
    }

    inline void tick(float &outL, float &outR) {
        float sumL = 0.f, sumR = 0.f;
        const float b = (1.f - tone) * 0.5f;
        const float buzz = 0.3f * (1.f - inharm) + 0.02f;
        for (auto &v : voices) {
            if (!v.on) continue;
            v.age += 1.0;
            if (v.age < v.wait) continue;
            if (--v.gate <= 0 && !v.released) v.released = true;
            if (v.released) v.out *= relCoef;
            const float bowIn = (!v.released && bow > 0.f) ? rng.bipolar() * bow * 0.03f * v.vel : 0.f;
            float l = 0.f, r = 0.f;
            if (model == 0) {
                for (int s = 0; s < 2; ++s) {
                    std::vector<float> &line = v.line[s];
                    float rp = float(v.write) - v.len[s];
                    while (rp < 0.f) rp += float(kDelay);
                    const int i0 = int(rp);
                    const float fr = rp - float(i0);
                    const float x0 = line[size_t(i0 % kDelay)], x1 = line[size_t((i0 + 1) % kDelay)];
                    float y = x0 + (x1 - x0) * fr;
                    const float filtered = y * (1.f - b) + v.lpState[s] * b;
                    v.lpState[s] = y;
                    y = filtered * v.loss[s] + bowIn;
                    if (inharm > 0.01f && y > buzz) y = buzz + (y - buzz) * 0.3f;  // Schnarren
                    line[size_t(v.write % kDelay)] = y;
                    if (s == 0) l = y; else r = y;
                }
                v.write = (v.write + 1) % kDelay;
            } else {
                float e = bowIn * 4.f;
                if (v.exciteLeft > 0) {
                    const float t = float(v.exciteLen - v.exciteLeft);
                    e += std::sin(kPi * t / float(v.exciteLen)) * (kPi / (2.f * float(v.exciteLen))) * v.vel * 2.f;
                    --v.exciteLeft;
                }
                for (int k = 0; k < v.modes; ++k) {
                    const float ya = v.gain[k] * e + v.a1[k] * v.y1[k] + v.a2[k] * v.y2[k];
                    v.y2[k] = v.y1[k];
                    v.y1[k] = ya;
                    const float yb = v.gain[k] * e + v.a1b[k] * v.y1b[k] + v.a2[k] * v.y2b[k];
                    v.y2b[k] = v.y1b[k];
                    v.y1b[k] = yb;
                    l += ya * 0.35f;
                    r += yb * 0.35f;
                }
            }
            const float mid = (l + r) * 0.5f, side = (l - r) * 0.5f * width;
            l = (mid + side) * v.out * v.chordGain;
            r = (mid - side) * v.out * v.chordGain;
            const float lvl = std::max(std::fabs(l), std::fabs(r));
            v.follow = std::max(lvl, v.follow * 0.9995f);
            if (v.age > v.wait + 0.05 * sr && v.follow < 0.00003f) v.on = false;
            sumL += l;
            sumR += r;
        }
        if (body > 0.01f) {
            const float g1 = std::tan(kPi * 220.f / sr), g2 = std::tan(kPi * 950.f / sr);
            sumL += body * (1.2f * bodyL1.process(sumL, g1, 0.5f) + 0.7f * bodyL2.process(sumL, g2, 0.7f));
            sumR += body * (1.2f * bodyR1.process(sumR, g1, 0.5f) + 0.7f * bodyR2.process(sumR, g2, 0.7f));
        }
        outL = std::tanh(sumL * 0.8f);
        outR = std::tanh(sumR * 0.8f);
    }
};

// MARK: - Granular

struct GrainSynth {
    static constexpr int kNotes = 4, kGrains = 64;
    float param[MK_GR_COUNT];
    const SampleData *sample = nullptr;

    int sourceIndex = 0, chord = 0, octave = 0;
    float position = 0.3f, scan = 0.f, spray = 0.1f, size = 0.08f, density = 30.f, pitchRand = 0.f;
    float reverse = 0.f, shape = 0.2f, width = 0.6f, aInc = 0.001f, rCoef = 0.999f, gateRows = 0.f, tune = 0.f;
    float sr = 48000.f;

    struct Note {
        Adsr env;
        float note = 48.f, vel = 1.f, chordGain = 1.f, spawn = 0.f;
        double pos = 0.0, gate = 0;
    };
    struct Grain {
        bool on = false;
        const SampleData *src = nullptr;
        double pos = 0.0, rate = 1.0;
        int age = 0, len = 1;
        float amp = 0.f, panL = 0.7f, panR = 0.7f;
    };
    Note notes[kNotes];
    Grain grains[kGrains];
    int nextNote = 0;
    MiniRng rng;

    static constexpr uint32_t varyMask = (1u << MK_GR_POSITION) | (1u << MK_GR_SPRAY) | (1u << MK_GR_SIZE) |
                                         (1u << MK_GR_PITCH_RAND);

    GrainSynth() {
        for (int p = 0; p < MK_GR_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_GRAIN, p);
        BuiltinSources::get();
    }
    void source(const SampleData *s) { sample = s; }

    bool active() const {
        for (const auto &n : notes) if (n.env.stage != Adsr::Off) return true;
        for (const auto &g : grains) if (g.on) return true;
        return false;
    }
    void kill() {
        for (auto &n : notes) n.env = Adsr();
        for (auto &g : grains) g.on = false;
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_GRAIN, p, param[p]); };
        sourceIndex = int(m(MK_GR_SOURCE));
        position = param[MK_GR_POSITION];
        scan = m(MK_GR_SCAN);
        spray = m(MK_GR_SPRAY);
        size = m(MK_GR_SIZE);
        density = m(MK_GR_DENSITY);
        pitchRand = m(MK_GR_PITCH_RAND);
        reverse = param[MK_GR_REVERSE];
        shape = param[MK_GR_SHAPE];
        width = param[MK_GR_WIDTH];
        aInc = 1.f / std::max(1.f, m(MK_GR_ATTACK) * sr);
        rCoef = decayCoef(m(MK_GR_RELEASE), sr);
        chord = int(m(MK_GR_CHORD));
        octave = int(m(MK_GR_OCTAVE));
        gateRows = m(MK_GR_LENGTH);
        tune = m(MK_GR_TUNE);
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &n : notes) n.env.release();
        int idx[6];
        const int count = std::min(kNotes, PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, idx));
        const float root = 48.f + pitch + 12.f * float(octave) + tune;
        for (int i = 0; i < count; ++i) {
            Note &n = notes[nextNote];
            nextNote = (nextNote + 1) % kNotes;
            n.note = root + float(idx[i]);
            n.vel = 0.3f + 0.7f * clampf(velocity, 0.f, 1.f);
            n.chordGain = 1.f / std::sqrt(float(count));
            n.pos = position;
            n.spawn = 1.f;  // sofort ein Korn
            n.gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
            if (n.env.stage == Adsr::Off) n.env.v = 0.f;
            n.env.start();
        }
    }

    void spawn(const Note &n, float level) {
        const SampleData *src = pickSource(sourceIndex, sample);
        Grain *g = nullptr;
        for (auto &c : grains) if (!c.on) { g = &c; break; }
        if (!g) return;
        const double frames = double(src->frames);
        double p = n.pos + double(rng.bipolar() * spray * 0.5f);
        p -= std::floor(p);
        const float cents = rng.bipolar() * pitchRand;
        double rate = std::exp2((double(n.note) - 48.0) / 12.0 + double(cents) / 1200.0) * double(src->sampleRate) / double(sr);
        if (rng.uniform() < reverse) rate = -rate;
        g->on = true;
        g->src = src;
        g->pos = p * (frames - 2.0);
        g->rate = rate;
        g->age = 0;
        g->len = std::max(16, int(size * sr));
        const float overlap = std::max(1.f, density * size);
        g->amp = level * n.vel * n.chordGain / std::sqrt(overlap) * 0.9f;
        const float pan = 0.5f + 0.5f * width * rng.bipolar();
        g->panL = std::sqrt(1.f - pan) * 1.41f;
        g->panR = std::sqrt(pan) * 1.41f;
    }

    inline void tick(float &outL, float &outR) {
        const SampleData *src = pickSource(sourceIndex, sample);
        const double scanStep = double(scan) * double(src->sampleRate) / double(sr) / double(std::max(2, src->frames));
        for (auto &n : notes) {
            if (n.env.stage == Adsr::Off) continue;
            if (--n.gate <= 0 && n.env.stage != Adsr::Release) n.env.release();
            const float e = n.env.tick(aInc, 1.f, 1.f, rCoef);
            if (n.env.stage == Adsr::Off) continue;
            n.pos += scanStep;
            n.pos -= std::floor(n.pos);
            n.spawn += density / sr;
            if (n.spawn >= 1.f) {
                n.spawn -= 1.f;
                spawn(n, e);
            }
        }
        float l = 0.f, r = 0.f;
        const float flat = shape * 0.9f;
        for (auto &g : grains) {
            if (!g.on) continue;
            const float t = float(g.age) / float(g.len);
            // Fenster: Hann (weich) bis Trapez (kantig)
            float w;
            const float edge = (1.f - flat) * 0.5f;
            if (t < edge) w = 0.5f - 0.5f * std::cos(kPi * t / edge);
            else if (t > 1.f - edge) w = 0.5f - 0.5f * std::cos(kPi * (1.f - t) / edge);
            else w = 1.f;
            float a, b;
            readSample(g.src, g.pos, a, b);
            l += a * w * g.amp * g.panL;
            r += b * w * g.amp * g.panR;
            g.pos += g.rate;
            const double frames = double(g.src->frames);
            if (g.pos < 0.0) g.pos += frames - 2.0;
            if (g.pos >= frames - 1.0) g.pos -= frames - 2.0;
            if (++g.age >= g.len) g.on = false;
        }
        outL = l;
        outR = r;
    }
};

// MARK: - Sampler

struct SamplerSynth {
    static constexpr int kVoices = 8;
    float param[MK_SA_COUNT];
    const SampleData *sample = nullptr;

    int sourceIndex = 0, loop = 0, chord = 0, octave = 0;
    bool reverse = false;
    float tune = 0.f, start = 0.f, end = 1.f, aInc = 0.5f, dCoef = 0.999f, sustain = 1.f, rCoef = 0.999f;
    float cutoff = 18000.f, reso = 0.1f, velFilter = 0.3f, crush = 0.f, gateRows = 0.f, sr = 48000.f;

    struct SVoice {
        Adsr env;
        const SampleData *src = nullptr;
        double pos = 0.0, rate = 1.0, gate = 0;
        int dir = 1;
        float vel = 1.f, chordGain = 1.f;
        Svf fl, fr;
        uint32_t order = 0;
    };
    SVoice voices[kVoices];
    uint32_t clock = 0;
    Crusher crusher;

    static constexpr uint32_t varyMask = (1u << MK_SA_START) | (1u << MK_SA_CUTOFF) | (1u << MK_SA_TUNE);

    SamplerSynth() {
        for (int p = 0; p < MK_SA_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_SAMPLER, p);
        BuiltinSources::get();
    }
    void source(const SampleData *s) { sample = s; }

    bool active() const {
        for (const auto &v : voices) if (v.env.stage != Adsr::Off) return true;
        return false;
    }
    void kill() {
        for (auto &v : voices) { v.env = Adsr(); v.fl.clear(); v.fr.clear(); }
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_SAMPLER, p, param[p]); };
        sourceIndex = int(m(MK_SA_SOURCE));
        tune = m(MK_SA_TUNE);
        start = m(MK_SA_START);
        end = std::max(start + 0.01f, m(MK_SA_END));
        loop = int(m(MK_SA_LOOP));
        reverse = m(MK_SA_REVERSE) > 0.5f;
        aInc = 1.f / std::max(1.f, m(MK_SA_ATTACK) * sr);
        dCoef = decayCoef(m(MK_SA_DECAY), sr);
        sustain = param[MK_SA_SUSTAIN];
        rCoef = decayCoef(m(MK_SA_RELEASE), sr);
        cutoff = m(MK_SA_CUTOFF);
        reso = param[MK_SA_RESO];
        velFilter = param[MK_SA_VEL_FILTER];
        crush = param[MK_SA_CRUSH];
        chord = int(m(MK_SA_CHORD));
        octave = int(m(MK_SA_OCTAVE));
        gateRows = m(MK_SA_LENGTH);
    }

    SVoice &allocate() {
        SVoice *best = &voices[0];
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) return v;
            const bool vr = v.env.stage == Adsr::Release, br = best->env.stage == Adsr::Release;
            if ((vr && !br) || (vr == br && v.order < best->order)) best = &v;
        }
        return *best;
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &v : voices) v.env.release();
        int notes[6];
        const int n = PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, notes);
        const float root = 48.f + pitch + 12.f * float(octave) + tune;
        const SampleData *src = pickSource(sourceIndex, sample);
        for (int i = 0; i < n; ++i) {
            SVoice &v = allocate();
            v.src = src;
            const double frames = double(src->frames - 2);
            v.dir = reverse ? -1 : 1;
            v.pos = (reverse ? end : start) * frames;
            v.rate = std::exp2((double(root + float(notes[i])) - 48.0) / 12.0) * double(src->sampleRate) / double(sr);
            v.vel = 0.3f + 0.7f * clampf(velocity, 0.f, 1.f);
            v.chordGain = 1.f / std::sqrt(float(n));
            v.gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
            v.order = ++clock;
            v.env.v = 0.f;
            v.fl.clear();
            v.fr.clear();
            v.env.start();
        }
    }

    inline void tick(float &outL, float &outR) {
        float sumL = 0.f, sumR = 0.f;
        const float k = svfK(reso);
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) continue;
            if (--v.gate <= 0 && v.env.stage != Adsr::Release) v.env.release();
            const float e = v.env.tick(aInc, dCoef, sustain, rCoef);
            if (v.env.stage == Adsr::Off) continue;
            const double frames = double(v.src->frames - 2);
            const double lo = start * frames, hi = end * frames;
            float l, r;
            readSample(v.src, v.pos, l, r);
            v.pos += v.rate * double(v.dir);
            if (v.pos > hi || v.pos < lo) {
                if (loop == 0) {
                    v.env.stage = Adsr::Off;
                    continue;
                } else if (loop == 1) {
                    v.pos = v.dir > 0 ? lo + (v.pos - hi) : hi - (lo - v.pos);
                } else {
                    v.dir = -v.dir;
                    v.pos = v.pos > hi ? hi - (v.pos - hi) : lo + (lo - v.pos);
                }
                v.pos = std::min(hi, std::max(lo, v.pos));
            }
            const float fc = cutoff * std::exp2(-velFilter * (1.f - v.vel) * 4.f);
            if (fc < 17000.f || reso > 0.15f) {
                const float g = svfG(fc, sr);
                l = v.fl.lp(l, g, k);
                r = v.fr.lp(r, g, k);
            }
            const float a = e * v.vel * v.chordGain;
            sumL += l * a;
            sumR += r * a;
        }
        crusher.process(sumL, sumR, crush);
        outL = sumL;
        outR = sumR;
    }
};

// MARK: - Drone

struct DroneSynth {
    static constexpr int kVoices = 4, kPartials = 8;
    float param[MK_DR_COUNT];

    int partials = 5, chord = 0, octave = 0;
    float tone = 0.4f, color = 0.45f, focus = 30.f, stretch = 0.f, drift = 0.4f, motion = 0.15f, sweep = 0.2f;
    float cutoff = 3000.f, crackle = 0.f, width = 0.7f, aInc = 0.0001f, rCoef = 0.9999f, gateRows = 0.f;
    float sr = 48000.f, motionPh = 0.f;

    struct DVoice {
        Adsr env;
        float note = 48.f, vel = 1.f, chordGain = 1.f;
        double gate = 0;
        double ph[kPartials] = {};
        BandPass bl[kPartials], br[kPartials];
        float driftNow[kPartials] = {}, driftTarget[kPartials] = {}, driftPh[kPartials] = {};
        float g[kPartials] = {}, amp[kPartials] = {};
        double dt[kPartials] = {};
        int count = 0;
    };
    int ctl = 0;
    DVoice voices[kVoices];
    Svf lpL, lpR;
    float crackleEnv = 0.f, crackleSign = 1.f;
    MiniRng rng;

    static constexpr uint32_t varyMask = (1u << MK_DR_COLOR) | (1u << MK_DR_DRIFT) | (1u << MK_DR_CUTOFF);

    DroneSynth() {
        for (int p = 0; p < MK_DR_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_DRONE, p);
    }
    void source(const SampleData *) {}

    bool active() const {
        for (const auto &v : voices) if (v.env.stage != Adsr::Off) return true;
        return false;
    }
    void kill() {
        for (auto &v : voices) {
            v.env = Adsr();
            for (int k = 0; k < kPartials; ++k) { v.bl[k].clear(); v.br[k].clear(); }
        }
        lpL.clear();
        lpR.clear();
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_DRONE, p, param[p]); };
        tone = param[MK_DR_TONE];
        color = param[MK_DR_COLOR];
        focus = m(MK_DR_FOCUS);
        partials = int(m(MK_DR_PARTIALS));
        stretch = param[MK_DR_STRETCH];
        drift = param[MK_DR_DRIFT];
        motion = m(MK_DR_MOTION);
        sweep = param[MK_DR_SWEEP];
        cutoff = m(MK_DR_CUTOFF);
        crackle = param[MK_DR_CRACKLE];
        width = param[MK_DR_WIDTH];
        aInc = 1.f / std::max(1.f, m(MK_DR_ATTACK) * sr);
        rCoef = decayCoef(m(MK_DR_RELEASE), sr);
        chord = int(m(MK_DR_CHORD));
        octave = int(m(MK_DR_OCTAVE));
        gateRows = m(MK_DR_LENGTH);
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        for (auto &v : voices) v.env.release();
        int idx[6];
        const int n = std::min(kVoices, PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, idx));
        const float root = 48.f + pitch + 12.f * float(octave);
        for (int i = 0; i < n; ++i) {
            // freie Stimme, sonst die leiseste
            DVoice *best = &voices[0];
            for (auto &v : voices) {
                if (v.env.stage == Adsr::Off) { best = &v; break; }
                if (v.env.stage == Adsr::Release && (best->env.stage != Adsr::Release || v.env.v < best->env.v)) best = &v;
            }
            DVoice &v = *best;
            v.note = root + float(idx[i]);
            v.vel = 0.4f + 0.6f * clampf(velocity, 0.f, 1.f);
            v.chordGain = 1.f / std::sqrt(float(n));
            v.gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
            ctl = 0;
            if (v.env.stage == Adsr::Off) {
                v.env.v = 0.f;
                v.count = 0;
                for (int k = 0; k < kPartials; ++k) {
                    v.ph[k] = rng.uniform();
                    v.driftPh[k] = rng.uniform();
                    v.driftNow[k] = v.driftTarget[k] = rng.uniform();
                }
            }
            v.env.start();
        }
    }

    inline void tick(float &outL, float &outR) {
        motionPh += motion / sr;
        if (motionPh >= 1.f) motionPh -= 1.f;
        const float k = 1.f / focus;
        const float noiseGain = 4.f / std::sqrt(focus);  // normierter Bandpass: Pegel bleibt bei jeder Güte ähnlich
        const float tilt = 1.25f - color * 1.1f;
        const bool control = ctl == 0;
        ctl = (ctl + 1) & 31;
        const float driftStep = motion / sr * 32.f;
        float sumL = 0.f, sumR = 0.f;
        bool any = false;
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) continue;
            if (--v.gate <= 0 && v.env.stage != Adsr::Release) v.env.release();
            const float e = v.env.tick(aInc, 1.f, 1.f, rCoef);
            if (v.env.stage == Adsr::Off) continue;
            any = true;
            if (control) {  // Teiltöne alle 32 Samples neu berechnen
                const float f0 = mtof(v.note);
                v.count = 0;
                for (int p = 0; p < partials; ++p) {
                    v.driftPh[p] += driftStep * (0.7f + 0.15f * float(p));
                    if (v.driftPh[p] >= 1.f) {
                        v.driftPh[p] -= 1.f;
                        v.driftTarget[p] = rng.uniform();
                    }
                    v.driftNow[p] += 0.016f * (v.driftTarget[p] - v.driftNow[p]);
                    const float h = float(p + 1);
                    const float ratio = h * (1.f + stretch * 0.06f * std::pow(h - 1.f, 1.2f));
                    const float f = f0 * ratio * std::exp2(drift * (v.driftNow[p] - 0.5f) * 0.15f / 12.f);
                    if (f > 0.45f * sr) break;
                    v.amp[p] = std::pow(h, -tilt) * (1.f - drift * 0.8f * v.driftNow[p]);
                    v.dt[p] = double(f) / double(sr);
                    v.g[p] = std::tan(kPi * f / sr);
                    v.count = p + 1;
                }
            }
            const float nl = rng.bipolar(), nr = width > 0.01f ? rng.bipolar() * width + nl * (1.f - width) : nl;
            float l = 0.f, r = 0.f;
            for (int p = 0; p < v.count; ++p) {
                v.ph[p] += v.dt[p];
                if (v.ph[p] >= 1.0) v.ph[p] -= 1.0;
                const float sine = std::sin(kTwoPi * float(v.ph[p]));
                const float rl = v.bl[p].process(nl, v.g[p], k) * noiseGain;
                const float rr = v.br[p].process(nr, v.g[p], k) * noiseGain;
                const float pan = 0.5f + (p % 2 ? 0.4f : -0.4f) * width;
                l += v.amp[p] * (tone * sine * (1.f - pan) * 0.85f + (1.f - tone) * rl);
                r += v.amp[p] * (tone * sine * pan * 0.85f + (1.f - tone) * rr);
            }
            const float a = e * v.vel * v.chordGain * 1.1f;
            sumL += l * a;
            sumR += r * a;
        }
        if (any && crackle > 0.f) {
            if (rng.uniform() < crackle * crackle * 0.002f) {
                crackleEnv = 0.2f + 0.8f * rng.uniform();
                crackleSign = rng.bipolar() > 0.f ? 1.f : -1.f;
            }
            if (crackleEnv > 0.001f) {
                const float c = crackleEnv * crackleSign * crackle * 0.5f;
                sumL += c;
                sumR += c * (1.f - width * 0.5f);
                crackleEnv *= 0.6f;
                crackleSign = -crackleSign * 0.8f;
            }
        }
        const float fc = cutoff * std::exp2(sweep * 3.f * std::sin(kTwoPi * motionPh));
        const float g = svfG(fc, sr), kk = svfK(0.1f);
        outL = lpL.lp(sumL, g, kk);
        outR = lpR.lp(sumR, g, kk);
    }
};

// MARK: - Chip

struct ChipSynth {
    float param[MK_CH_COUNT];

    int wave = 1, arp = 0, arpSpeed = 1, octave = 0;
    float pwm = 0.f, vibrato = 0.f, vibRate = 5.f, sweep = 0.f, sweepTime = 0.1f;
    float aInc = 1.f, dCoef = 0.999f, sustain = 0.6f, rCoef = 0.999f, lofi = 0.f, detune = 0.f, gateRows = 0.f;
    float glideCoef = 0.f, sr = 48000.f;

    Adsr env;
    float note = 48.f, cur = 48.f, vel = 1.f;
    double ph[2] = {0.0, 0.5}, gate = 0, age = 0, arpTime = 0, arpPeriod = 6000;
    int arpStep = 0;
    float vibPh = 0.f, pwmPh = 0.f;
    uint32_t lfsr = 1;
    double noiseClock = 0;
    float noiseOut = 1.f;
    Crusher crusher;

    static constexpr uint32_t varyMask = (1u << MK_CH_PWM) | (1u << MK_CH_DETUNE);

    ChipSynth() {
        for (int p = 0; p < MK_CH_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_CHIP, p);
    }
    void source(const SampleData *) {}

    bool active() const { return env.stage != Adsr::Off; }
    void kill() { env = Adsr(); }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_CHIP, p, param[p]); };
        wave = int(m(MK_CH_WAVE));
        pwm = param[MK_CH_PWM];
        arp = int(m(MK_CH_ARP));
        arpSpeed = int(m(MK_CH_ARP_SPEED));
        vibrato = m(MK_CH_VIBRATO);
        vibRate = m(MK_CH_VIB_RATE);
        sweep = m(MK_CH_SWEEP);
        sweepTime = m(MK_CH_SWEEP_TIME);
        aInc = 1.f / std::max(1.f, m(MK_CH_ATTACK) * sr);
        dCoef = decayCoef(m(MK_CH_DECAY), sr);
        sustain = param[MK_CH_SUSTAIN];
        rCoef = decayCoef(m(MK_CH_RELEASE), sr);
        lofi = param[MK_CH_LOFI];
        detune = m(MK_CH_DETUNE);
        octave = int(m(MK_CH_OCTAVE));
        gateRows = m(MK_CH_LENGTH);
        const float glide = m(MK_CH_GLIDE);
        glideCoef = glide > 0.f ? std::exp(-1.f / (glide * 0.3f * sr)) : 0.f;
    }

    static int arpNotes(int arp, int out[4]) {
        static constexpr int table[MK_CHIP_ARP_COUNT][4] = {
            {0, -1}, {0, 4, 7, -1}, {0, 3, 7, -1}, {0, 12, -1}, {0, 7, -1}, {0, 4, 7, 10}, {0, 3, 7, 10},
        };
        int n = 0;
        for (int i = 0; i < 4 && table[arp][i] >= 0; ++i) out[n++] = table[arp][i];
        return n;
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        const bool legato = env.stage != Adsr::Off && env.stage != Adsr::Release && glideCoef > 0.f;
        note = 48.f + pitch + 12.f * float(octave);
        if (!legato) cur = note;
        vel = 0.35f + 0.65f * clampf(velocity, 0.f, 1.f);
        gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
        age = 0;
        arpTime = 0;
        arpStep = 0;
        const double periods[MK_CHIP_ARP_SPEED_COUNT] = {samplesPerRow, samplesPerRow / 2, samplesPerRow / 4, sr / 50.0};
        arpPeriod = std::max(32.0, periods[std::min(arpSpeed, MK_CHIP_ARP_SPEED_COUNT - 1)]);
        if (env.stage == Adsr::Off) env.v = 0.f;
        env.start();
    }

    inline float osc(double &p, double dt, float duty) {
        p += dt;
        if (p >= 1.0) p -= 1.0;
        switch (wave) {
            case 3: {  // Dreieck in 16 Stufen
                const float tri = p < 0.5 ? float(p) * 4.f - 1.f : 3.f - float(p) * 4.f;
                return std::round(tri * 7.5f) / 7.5f;
            }
            case 4: return noiseOut;
            default: {
                float s = p < duty ? 1.f : -1.f;
                s += PolySynth::blep(p, dt);
                double q = p - double(duty);
                if (q < 0.0) q += 1.0;
                s -= PolySynth::blep(q, dt);
                return s;
            }
        }
    }

    inline void tick(float &outL, float &outR) {
        if (env.stage == Adsr::Off) { outL = outR = 0.f; return; }
        if (--gate <= 0 && env.stage != Adsr::Release) env.release();
        float e = env.tick(aInc, dCoef, sustain, rCoef);
        e = std::ceil(e * 15.f) / 15.f;  // Lautstärke in 16 Stufen wie auf der Konsole
        age += 1.0;
        if (glideCoef > 0.f) cur = note + (cur - note) * glideCoef; else cur = note;
        int offs[4];
        const int n = arpNotes(arp, offs);
        if ((arpTime += 1.0) >= arpPeriod) { arpTime -= arpPeriod; arpStep = (arpStep + 1) % std::max(1, n); }
        vibPh += vibRate / sr;
        if (vibPh >= 1.f) vibPh -= 1.f;
        pwmPh += 0.6f / sr;
        if (pwmPh >= 1.f) pwmPh -= 1.f;
        const float sw = sweep * std::min(1.f, float(age) / std::max(1.f, sweepTime * sr));
        const float vibDelay = std::min(1.f, float(age) / (0.25f * sr));
        const float pitch = cur + float(offs[arpStep % std::max(1, n)]) + sw + vibrato * vibDelay * std::sin(kTwoPi * vibPh);
        const float f = mtof(pitch);
        static const float duties[3] = {0.125f, 0.25f, 0.5f};
        const float base = duties[std::min(wave, 2)];
        const float duty = clampf(base + pwm * 0.35f * std::sin(kTwoPi * pwmPh) * (wave == 2 ? 1.f : 0.6f), 0.05f, 0.95f);
        if (wave == 4) {  // Rauschen: Schieberegister, getaktet mit der Tonhöhe
            noiseClock += double(f) * 8.0 / double(sr);
            while (noiseClock >= 1.0) {
                noiseClock -= 1.0;
                const uint32_t bit = (lfsr ^ (lfsr >> 1)) & 1u;
                lfsr = (lfsr >> 1) | (bit << 14);
                noiseOut = (lfsr & 1u) ? 1.f : -1.f;
            }
        }
        const double dt = std::min(0.45, double(f) / double(sr));
        const float s1 = osc(ph[0], dt, duty);
        float l = s1, r = s1;
        if (detune > 0.5f && wave != 4) {
            const float s2 = osc(ph[1], dt * std::exp2(double(detune) / 1200.0), duty);
            l = 0.6f * s1 + 0.4f * s2;
            r = 0.4f * s1 + 0.6f * s2;
        }
        const float a = e * vel * 0.5f;
        l *= a;
        r *= a;
        crusher.process(l, r, lofi);
        outL = l;
        outR = r;
    }
};

// MARK: - Streicher

/// Streichersatz: je Note mehrere Spieler (bandbegrenzte Sägen, jeder mit eigenem Vibrato und eigener Verstimmung),
/// Bogenrauschen und -druck, Kontaktstelle Griffbrett ↔ Steg, Korpus-Resonanzen je Instrument.
/// Pizzicato ist eine gezupfte Saite (Karplus-Strong), Flageolett ein fast reiner Oberton.
struct StringSynth {
    static constexpr int kVoices = 6, kPlayers = 8, kKs = 4096, kBands = 4;
    enum Artic { Bowed = 0, Marcato, Spiccato, Pizzicato, Tremolo, Harmonic };
    float param[MK_ST_COUNT];

    int players = 5, body = 0, artic = 0, chord = 0, octave = 0;
    float pressure = 0.45f, position = 0.45f, air = 0.25f, detune = 9.f, vibrato = 0.35f, vibRate = 5.5f;
    float vibDelay = 0.25f, tremRate = 12.f, cutoff = 7000.f, width = 0.7f, attackSec = 0.25f;
    float rCoef = 0.9999f, gateRows = 0.f, glideCoef = 0.f, sr = 48000.f;

    struct Player {
        double ph = 0.0;
        float dt = 0.f, cents = 0.f, pan = 0.5f, vibPh = 0.f, vibMul = 1.f, drift = 0.f, driftTarget = 0.f;
        float tremPh = 0.f, tremMul = 1.f;
    };
    struct SVoice {
        Adsr env;
        float note = 48.f, cur = 48.f, vel = 1.f, chordGain = 1.f, age = 0.f, burst = 0.f;
        double gate = 0;
        Player p[kPlayers];
        Svf lpL, lpR;
        float g = 0.5f;
        BandPass noiseBp;
        float noiseG = 0.3f;
        // Pizzicato: zwei leicht verstimmte Saiten
        float ks[2][kKs] = {};
        float ksLen[2] = {100.f, 100.f}, ksLp[2] = {}, ksFb = 0.99f, ksDamp = 0.5f;
        int ksPos = 0;
        float ring = 1.f, excLp[2] = {};
    };
    int ctl = 0;
    SVoice voices[kVoices];
    BandPass bodyL[kBands], bodyR[kBands];
    float shelfL = 0.f, shelfR = 0.f;
    MiniRng rng;

    static constexpr uint32_t varyMask = (1u << MK_ST_PRESSURE) | (1u << MK_ST_POSITION) | (1u << MK_ST_DETUNE);

    StringSynth() {
        for (int p = 0; p < MK_ST_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_STRINGS, p);
    }
    void source(const SampleData *) {}

    bool active() const {
        for (const auto &v : voices) if (v.env.stage != Adsr::Off) return true;
        return false;
    }
    void kill() {
        for (auto &v : voices) {
            v.env = Adsr();
            v.lpL.clear();
            v.lpR.clear();
            v.noiseBp.clear();
        }
        for (int b = 0; b < kBands; ++b) { bodyL[b].clear(); bodyR[b].clear(); }
        shelfL = shelfR = 0.f;
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_STRINGS, p, param[p]); };
        static constexpr int counts[MK_STRING_SECTION_COUNT] = {1, 3, 5, 8};
        players = counts[std::min(MK_STRING_SECTION_COUNT - 1, int(m(MK_ST_SECTION)))];
        body = int(m(MK_ST_BODY));
        artic = int(m(MK_ST_ARTIC));
        pressure = param[MK_ST_PRESSURE];
        position = param[MK_ST_POSITION];
        air = param[MK_ST_AIR];
        detune = m(MK_ST_DETUNE);
        vibrato = param[MK_ST_VIBRATO];
        vibRate = m(MK_ST_VIB_RATE);
        vibDelay = m(MK_ST_VIB_DELAY);
        tremRate = m(MK_ST_TREM_RATE);
        cutoff = m(MK_ST_CUTOFF);
        width = param[MK_ST_WIDTH];
        attackSec = m(MK_ST_ATTACK);
        rCoef = decayCoef(m(MK_ST_RELEASE), sr);
        chord = int(m(MK_ST_CHORD));
        octave = int(m(MK_ST_OCTAVE));
        gateRows = m(MK_ST_LENGTH);
        const float glide = m(MK_ST_GLIDE);
        glideCoef = glide > 0.f ? std::exp(-1.f / (glide * 0.3f * sr)) : 0.f;
    }

    /// Hüllkurve je Spielweise: Anstieg, Abfall, Halten
    void envelope(float &aInc, float &dCoef, float &sus, const SVoice &v) const {
        switch (artic) {
            case Marcato:
                aInc = 1.f / std::max(1.f, std::min(attackSec, 0.015f) * sr);
                dCoef = decayCoef(0.3f, sr);
                sus = 0.55f;
                break;
            case Spiccato:
                aInc = 1.f / (0.003f * sr);
                dCoef = decayCoef(0.12f, sr);
                sus = 0.f;
                break;
            case Pizzicato:
                aInc = 1.f;
                dCoef = decayCoef(v.ring * 1.4f, sr);
                sus = 0.f;
                break;
            default:
                aInc = 1.f / std::max(1.f, attackSec * sr);
                dCoef = 1.f;
                sus = 1.f;
                break;
        }
    }

    void pluck(SVoice &v) {
        // Länge der Saiten aus der Tonhöhe; Grundton fest, damit die Saite stimmt
        const float f = mtof(v.note);
        v.ring = clampf(2.2f - (v.note - 28.f) * 0.03f, 0.35f, 2.2f);
        v.ksFb = std::pow(0.001f, 1.f / std::max(1.f, f * v.ring));
        v.ksDamp = clampf(0.15f + 0.7f * (1.f - pressure) * (1.f - position * 0.6f), 0.05f, 0.9f);
        for (int s = 0; s < 2; ++s) {
            const float cents = (s == 0 ? -0.5f : 0.5f) * std::min(detune, 12.f) * (players > 1 ? 1.f : 0.f);
            v.ksLen[s] = clampf(sr / (f * std::exp2(cents / 1200.f)), 2.f, float(kKs - 2));
            std::fill(v.ks[s], v.ks[s] + kKs, 0.f);
            v.ksLp[s] = 0.f;
            v.excLp[s] = 0.f;
        }
        v.ksPos = 0;
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        const float root = 48.f + pitch + 12.f * float(octave);
        const float vel = 0.3f + 0.7f * clampf(velocity, 0.f, 1.f);
        const double gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
        // Portamento: einstimmig gebunden – die klingende Note gleitet zur neuen
        if (chord == 0 && glideCoef > 0.f && artic != Pizzicato && artic != Spiccato) {
            for (auto &v : voices) {
                if (v.env.stage == Adsr::Attack || v.env.stage == Adsr::Decay || v.env.stage == Adsr::Sustain) {
                    v.note = root;
                    v.vel = vel;
                    v.gate = gate;
                    return;
                }
            }
        }
        for (auto &v : voices) v.env.release();
        int idx[6];
        const int n = std::min(kVoices, PolySynth::chordNotes(chord, chord >= 3 ? 1 : 0, idx));
        for (int i = 0; i < n; ++i) {
            SVoice *best = &voices[0];
            for (auto &v : voices) {
                if (v.env.stage == Adsr::Off) { best = &v; break; }
                if (v.env.stage == Adsr::Release && (best->env.stage != Adsr::Release || v.env.v < best->env.v)) best = &v;
            }
            SVoice &v = *best;
            const bool fresh = v.env.stage == Adsr::Off;
            v.note = root + float(idx[i]);
            if (fresh || glideCoef <= 0.f) v.cur = v.note;
            v.vel = vel;
            v.chordGain = 1.f / std::sqrt(float(n));
            v.gate = gate;
            v.age = 0.f;
            v.burst = artic == Marcato ? 1.f : (artic == Spiccato ? 0.8f : (artic == Pizzicato ? 0.f : 0.35f));
            if (fresh) {
                v.env.v = 0.f;
                v.lpL.clear();
                v.lpR.clear();
                for (int k = 0; k < kPlayers; ++k) {
                    Player &p = v.p[k];
                    p.ph = rng.uniform();
                    p.vibPh = rng.uniform();
                    p.vibMul = 0.88f + 0.24f * rng.uniform();
                    p.tremPh = rng.uniform();
                    p.tremMul = 0.9f + 0.2f * rng.uniform();
                    p.drift = p.driftTarget = rng.bipolar();
                    // Spieler gleichmäßig über die Breite verteilt
                    p.pan = players > 1 ? float(k % players) / float(players - 1) : 0.5f;
                    p.cents = players > 1 ? (float(k % players) / float(players - 1) * 2.f - 1.f) : 0.f;
                    p.cents += 0.3f * rng.bipolar();
                }
            }
            if (artic == Pizzicato) pluck(v);
            ctl = 0;
            v.env.start();
        }
    }

    inline void tick(float &outL, float &outR) {
        const bool control = ctl == 0;
        ctl = (ctl + 1) & 15;
        float aInc, dCoef, sus;
        float sumL = 0.f, sumR = 0.f;
        bool any = false;
        const float playerGain = 1.f / std::sqrt(float(players));
        for (auto &v : voices) {
            if (v.env.stage == Adsr::Off) continue;
            if (--v.gate <= 0 && v.env.stage != Adsr::Release) v.env.release();
            envelope(aInc, dCoef, sus, v);
            const float e = v.env.tick(aInc, dCoef, sus, rCoef);
            if (v.env.stage == Adsr::Off) continue;
            any = true;
            v.age += 1.f / sr;
            if (glideCoef > 0.f) v.cur = v.note + (v.cur - v.note) * glideCoef;
            else v.cur = v.note;

            float l = 0.f, r = 0.f;
            if (artic == Pizzicato) {
                // zwei Saiten (Karplus-Strong), je mit Tiefpass in der Schleife;
                // während der ersten Periode wird gefiltertes Rauschen eingespeist (weicher Finger = dumpfer)
                const float hard = 0.15f + 0.85f * pressure;
                const float samples = v.age * sr;
                for (int s = 0; s < 2; ++s) {
                    float readPos = float(v.ksPos) - v.ksLen[s];
                    if (readPos < 0.f) readPos += float(kKs);
                    const int i0 = int(readPos);
                    const float fr = readPos - float(i0);
                    const float a = v.ks[s][i0], b = v.ks[s][(i0 + 1) % kKs];
                    const float y = a + (b - a) * fr;
                    v.ksLp[s] += (1.f - v.ksDamp) * (y - v.ksLp[s]);
                    float w = v.ksLp[s] * v.ksFb;
                    if (samples <= v.ksLen[s]) {
                        v.excLp[s] += hard * (rng.bipolar() - v.excLp[s]);
                        w += v.excLp[s] * 0.8f;
                    }
                    v.ks[s][v.ksPos] = w;
                    (s == 0 ? l : r) += w;
                }
                v.ksPos = (v.ksPos + 1) % kKs;
                const float mid = (l + r) * 0.5f, side = (l - r) * 0.5f * width;
                l = (mid + side) * 2.f;
                r = (mid - side) * 2.f;
            } else {
                const float vibEnv = clampf((v.age - vibDelay) / 0.4f, 0.f, 1.f);
                const bool harmonic = artic == Harmonic;
                const float noteNow = v.cur + (harmonic ? 12.f : 0.f);
                if (control) {
                    const float f0 = mtof(noteNow);
                    for (int k = 0; k < players; ++k) {
                        Player &p = v.p[k];
                        p.vibPh += vibRate * p.vibMul * 16.f / sr;
                        if (p.vibPh >= 1.f) p.vibPh -= 1.f;
                        if (rng.uniform() < 0.002f) p.driftTarget = rng.bipolar();
                        p.drift += 0.01f * (p.driftTarget - p.drift);
                        const float cents = p.cents * detune + p.drift * 3.f +
                                            vibEnv * vibrato * 45.f * std::sin(kTwoPi * p.vibPh);
                        p.dt = std::min(0.45f, f0 * std::exp2(cents / 1200.f) / sr);
                    }
                    // Klangfilter je Stimme: Velocity und Druck machen heller, Griffbrett dunkler
                    const float fc = cutoff * (0.35f + 0.65f * v.vel) * (0.6f + 0.8f * pressure) *
                                     std::exp2((position - 0.45f) * 2.5f);
                    v.g = svfG(std::max(f0 * 1.5f, fc), sr);
                    v.noiseG = std::tan(kPi * clampf(f0 * 6.f, 1500.f, 7000.f) / sr);
                }
                float s0 = 0.f;
                for (int k = 0; k < players; ++k) {
                    Player &p = v.p[k];
                    p.ph += p.dt;
                    if (p.ph >= 1.0) p.ph -= 1.0;
                    float x;
                    if (harmonic) {
                        const float a = kTwoPi * float(p.ph);
                        x = 0.6f * (std::sin(a) + 0.12f * std::sin(2.f * a));
                    } else {
                        x = float(2.0 * p.ph - 1.0) - PolySynth::blep(p.ph, double(p.dt));
                    }
                    if (artic == Tremolo) {
                        p.tremPh += tremRate * p.tremMul / sr;
                        if (p.tremPh >= 1.f) p.tremPh -= 1.f;
                        x *= 0.2f + 0.8f * std::sqrt(std::fabs(std::sin(kPi * p.tremPh)));
                    }
                    if (k == 0) s0 = x;
                    l += x * (1.f - p.pan * width - (1.f - width) * 0.5f);
                    r += x * (p.pan * width + (1.f - width) * 0.5f);
                }
                l *= playerGain;
                r *= playerGain;
                // Bogen: Rauschen (Luft, Anstrich) und Kratzen beim Druck, im Takt der Schwingung
                v.burst *= 1.f - 30.f / sr;
                const float rasp = s0 > 0.6f ? pressure * pressure * 0.5f : pressure * pressure * 0.06f;
                const float noiseAmt = (harmonic ? 0.4f : 1.f) * (air * 0.12f + rasp + v.burst * (0.15f + 0.3f * air));
                const float n = v.noiseBp.process(rng.bipolar(), v.noiseG, 0.8f) * noiseAmt;
                l = v.lpL.lp(l + n, v.g, svfK(0.05f));
                r = v.lpR.lp(r + n * (1.f - 0.3f * width), v.g, svfK(0.05f));
            }
            const float a = e * v.vel * v.chordGain;
            sumL += l * a;
            sumR += r * a;
        }
        if (!any) {
            outL = outR = 0.f;
            return;
        }
        // Korpus: vier Resonanzen je Instrument + Steg-Glanz
        static constexpr float freq[MK_STRING_BODY_COUNT][kBands] = {
            {290.f, 480.f, 1050.f, 2800.f}, {230.f, 400.f, 880.f, 2300.f},
            {110.f, 220.f, 460.f, 1700.f}, {62.f, 125.f, 290.f, 1100.f}};
        static constexpr float gain[kBands] = {0.9f, 0.7f, 0.45f, 0.6f};
        float bl = 0.f, br = 0.f;
        const float k = 0.3f;
        for (int b = 0; b < kBands; ++b) {
            const float g = std::tan(kPi * std::min(freq[body][b], 0.45f * sr) / sr);
            bl += gain[b] * k * bodyL[b].process(sumL, g, k);
            br += gain[b] * k * bodyR[b].process(sumR, g, k);
        }
        float l = sumL * 0.6f + bl * 1.6f, r = sumR * 0.6f + br * 1.6f;
        // am Steg: Höhen anheben (glasig, sul ponticello)
        const float ponti = std::max(0.f, position - 0.55f) * 3.f;
        if (ponti > 0.f) {
            const float c = 1.f - std::exp(-kTwoPi * 1500.f / sr);
            shelfL += c * (l - shelfL);
            shelfR += c * (r - shelfR);
            l += (l - shelfL) * ponti;
            r += (r - shelfR) * ponti;
        }
        outL = l * 0.55f;
        outR = r * 0.55f;
    }
};

}  // namespace mk
