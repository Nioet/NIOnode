// NIOnode DSP-Kern: Sequencer + frei verkabelbarer Signalgraph.
// Echtzeitsicher: keine Allokationen, keine Locks im Audio-Thread.
// Steuer-Thread -> Audio: lock-freie Kommando-Queue. Neue Maschinen und Routings werden auf dem
// Steuer-Thread gebaut und als Zeiger übergeben; alte gehen über eine zweite Queue zurück und
// werden dort gelöscht (mk_collect_garbage).

#include "DSPCore.h"
#include "Machines.hpp"
#include "Robo.hpp"

#include <atomic>
#include <cstring>
#include <new>
#include <type_traits>

using namespace mk;

namespace {

// MARK: - Parameter-Tabellen

struct MachineInfo {
    int count;
    float defaults[MK_MAX_MACHINE_PARAMS];
};

constexpr MachineInfo kMachineInfo[MK_MACHINE_KIND_COUNT] = {
    {0, {}},                              // NONE
    {4, {0.f, 0.f, 0.5f, 0.f}},           // STUTTER: hold, chance, length, pitch drop
    {3, {0.f, 0.f, 1.f}},                 // CRUSH: bits, rate, mix
    {3, {1.f, 0.15f, 0.f}},               // FILTER: cutoff, resonance, mode
    {4, {0.45f, 0.4f, 1.f, 0.4f}},        // DELAY: time, feedback, dry, wet
    {3, {0.4f, 0.8f, 1.f}},               // DRIVE: drive, tone, mix
    {2, {0.5f, 0.5f}},                    // RINGMOD: frequency, mix
    {8, {0.5f, 0.548f, 0.35f, 0.08f, 0.5f, 0.3f, 1.f, 0.3f}},  // REVERB: Größe 1.0, 2.5 s, 20 ms, 100 Hz
    {6, {0.45f, 0.6f, 0.45f, 0.6f, 1.f, 0.5f}},  // RESONATOR: 230 Hz, eher metallisch, 0.3 s, hell
    {5, {0.f, 0.5f, 0.55f, 0.25f, 1.f}},           // VOICE: A, ohne Verschiebung
    {7, {0.745f, 0.5f, 0.4f, 0.f, 0.f, 0.f, 1.f}}, // PITCH: +12 Halbtöne, nur Wet
    {8, {0.45f, 0.55f, 0.3f, 0.5f, 0.f, 0.f, 0.f, 0.5f}},  // GRAIN
    {6, {0.3f, 0.2f, 0.3f, 0.7f, 0.f, 1.f}},       // TAPE
    {4, {0.7f, 0.5f, 0.6f, 0.5f}},                 // PUMP: Viertel
    {8, {0.f, 0.5f, 0.5f, 0.35f, 0.5f, 0.2f, 0.f, 1.f}},  // VOCODER: Säge C3, 16 Bänder
    {4, {0.5f, 0.15f, 0.6f, 1.f}},                 // FUZZ
    {4, {0.35f, 0.5f, 0.75f, 1.f}},                // FOLD
    {5, {0.4f, 0.4f, 0.35f, 0.55f, 1.f}},          // TUBE
};

inline bool validKind(int kind) { return kind > MK_MACHINE_NONE && kind < MK_MACHINE_KIND_COUNT; }

// MARK: - Queues

template <typename T, size_t N>
class SpscQueue {
    static_assert((N & (N - 1)) == 0, "N muss eine Zweierpotenz sein");

public:
    bool push(const T &v) {
        const size_t head = head_.load(std::memory_order_relaxed);
        const size_t next = (head + 1) & (N - 1);
        if (next == tail_.load(std::memory_order_acquire)) return false;
        buf_[head] = v;
        head_.store(next, std::memory_order_release);
        return true;
    }
    bool pop(T &v) {
        const size_t tail = tail_.load(std::memory_order_relaxed);
        if (tail == head_.load(std::memory_order_acquire)) return false;
        v = buf_[tail];
        tail_.store((tail + 1) & (N - 1), std::memory_order_release);
        return true;
    }

private:
    T buf_[N];
    std::atomic<size_t> head_{0};
    std::atomic<size_t> tail_{0};
};

enum class CmdType : uint8_t {
    Playing, Bpm, Swing, Cell, Length, Active, TrackParam, Trigger,
    MasterVolume, SetEffect, EffectParam, SetRouting, ConnectionGain,
    Generator, SlicerParam, SetSample, BassParam, Variation, EffectPattern, EffectEdit, EffectSong, EffectState, PolyParam, SetLfo, SpeechParam, SetSpeech, BrassParam, GenParam, SetPhonemes,
    SetPattern, EditPattern, SongTrack, PlayMode, Loop, StartBar, TrackVolume, BarTempo
};

struct PatternBlock {
    MKCell cells[MK_MAX_ROWS];
    int32_t length;
};

struct SongBlock {
    int16_t patterns[MK_MAX_BARS];
    int16_t starts[MK_MAX_BARS];
};

struct EffectPatternBlock {
    float values[MK_MAX_MACHINE_PARAMS][MK_MAX_ROWS];
    int32_t length;
};

/// Effekt-Automation eines Slots: Patterns, Abfolge im Song, Grundwerte zum Zurücksetzen.
struct EffectAuto {
    float values[MK_MAX_EFFECT_PATTERNS][MK_MAX_MACHINE_PARAMS][MK_MAX_ROWS];
    int32_t length[MK_MAX_EFFECT_PATTERNS];
    bool used[MK_MAX_EFFECT_PATTERNS];
    int16_t seqPattern[MK_MAX_BARS];
    int16_t seqStart[MK_MAX_BARS];
    int editPattern = -1;
    float base[MK_MAX_MACHINE_PARAMS];
    float autoVal[MK_MAX_MACHINE_PARAMS] = {};  // zuletzt vom Pattern gesetzt (Grundlage für LFOs)
    uint32_t automated = 0;  // Parameter, die gerade vom Pattern gesetzt sind

    EffectAuto() {
        for (int p = 0; p < MK_MAX_EFFECT_PATTERNS; ++p) {
            length[p] = 16;
            used[p] = false;
            for (auto &lane : values[p])
                for (float &v : lane) v = -1.f;
        }
        for (int b = 0; b < MK_MAX_BARS; ++b) {
            seqPattern[b] = -1;
            seqStart[b] = 0;
        }
        for (float &v : base) v = 0.f;
    }
};

struct Routing;

struct Command {
    CmdType type;
    int32_t a;
    int32_t b;
    int32_t c;
    float f;
    float g;
    MKCell cell;
    Machine *machine;
    Routing *routing;
    SampleData *sample;
    PatternBlock *pattern;
    SongBlock *song;
    EffectPatternBlock *effectPattern = nullptr;
    MKLfo *lfo = nullptr;
    SpeechData *speech = nullptr;
    PhonemeData *phonemes = nullptr;
};

struct Garbage {
    Machine *machine;
    Routing *routing;
    SampleData *sample;
    PatternBlock *pattern;
    SongBlock *song;
    EffectPatternBlock *effectPattern;
    MKLfo *lfo = nullptr;
    SpeechData *speech = nullptr;
    PhonemeData *phonemes = nullptr;
};

/// Laufzeit-Zustand eines LFO. Die Phase zählt Zyklen seit dem Start (Zufall: neuer Wert je Zyklus).
struct LfoState {
    MKLfo cfg{};
    bool used = false;
    double phase = 0.0;
    int64_t lastCycle = 0;
    float rndPrev = 0.f, rndNext = 0.f;
    uint32_t rs = 1;
    float value = 0.f;

    float rnd() {
        rs ^= rs << 13;
        rs ^= rs >> 17;
        rs ^= rs << 5;
        return float(rs >> 8) * (2.f / 16777216.f) - 1.f;
    }

    /// Start: gleiche Ausgangslage bei jedem Abspielen (reproduzierbar, auch im WAV-Export)
    void restart(int slot, double startPhase) {
        phase = startPhase;
        rs = 0x2545F491u + uint32_t(slot) * 0x9E3779B9u;
        rndPrev = rnd();
        rndNext = rnd();
        lastCycle = int64_t(std::floor(phase + double(cfg.phase)));
    }

    float eval() {
        const double pos = phase + double(cfg.phase);
        const int64_t cyc = int64_t(std::floor(pos));
        const float p = float(pos - double(cyc));
        if (cyc != lastCycle) {
            rndPrev = rndNext;
            rndNext = rnd();
            lastCycle = cyc;
        }
        switch (cfg.shape) {
            case MK_LFO_TRIANGLE: return p < 0.5f ? -1.f + 4.f * p : 3.f - 4.f * p;
            case MK_LFO_RAMP_UP: return 2.f * p - 1.f;
            case MK_LFO_RAMP_DOWN: return 1.f - 2.f * p;
            case MK_LFO_SQUARE: return p < 0.5f ? 1.f : -1.f;
            case MK_LFO_RANDOM: return rndNext;
            case MK_LFO_SMOOTH: {
                const float t = 0.5f - 0.5f * std::cos(p * 3.14159265f);
                return rndPrev + (rndNext - rndPrev) * t;
            }
            default: return std::sin(p * 6.28318531f);
        }
    }
};

constexpr int kLfoSyncRows[] = {1, 2, 3, 4, 5, 6, 7, 8, 12, 16, 24, 32, 48, 64, 128, 256};
constexpr int kLfoSyncCount = int(sizeof(kLfoSyncRows) / sizeof(kLfoSyncRows[0]));
constexpr int kModSpaces = MK_SPACE_COUNT;  // Index MK_SPACE_EFFECT bleibt bei Spuren ungenutzt
constexpr int kControlBlock = 64;            // LFO-Takt: alle 64 Samples (~1,3 ms)

// MARK: - Routing

struct Routing {
    MKConnection conns[MK_MAX_CONNECTIONS];
    float current[MK_MAX_CONNECTIONS];  // geglättete Lautstärke
    int count = 0;
    int order[MK_MAX_EFFECTS];          // Effekt-Slots in Verarbeitungsreihenfolge
    int orderCount = 0;
    int inStart[MK_NODE_COUNT + 1];     // eingehende Verbindungen je Knoten (CSR)
    int inList[MK_MAX_CONNECTIONS];
};

inline bool isEffectNode(int node) { return node >= MK_NODE_FIRST_EFFECT && node < MK_NODE_COUNT; }

/// Prüft die Verbindungen und sortiert die Effekte topologisch. nullptr bei Fehler oder Kreis.
Routing *buildRouting(const MKConnection *src, int count) {
    if (count < 0 || count > MK_MAX_CONNECTIONS || (count > 0 && !src)) return nullptr;
    Routing *r = new (std::nothrow) Routing();
    if (!r) return nullptr;
    r->count = count;
    for (int i = 0; i < count; ++i) {
        const MKConnection c = src[i];
        const bool fromOk = c.from >= 0 && c.from < MK_NODE_COUNT && c.from != MK_NODE_MASTER;
        const bool toOk = c.to >= MK_NODE_MASTER && c.to < MK_NODE_COUNT && c.to != c.from;
        if (!fromOk || !toOk) {
            delete r;
            return nullptr;
        }
        r->conns[i] = MKConnection{c.from, c.to, clampf(c.gain, 0.f, 1.5f)};
        r->current[i] = r->conns[i].gain;
    }

    // Kahn-Algorithmus über die Effekt-Knoten
    int indeg[MK_MAX_EFFECTS] = {};
    for (int i = 0; i < count; ++i)
        if (isEffectNode(r->conns[i].from) && isEffectNode(r->conns[i].to))
            ++indeg[r->conns[i].to - MK_NODE_FIRST_EFFECT];
    int queue[MK_MAX_EFFECTS], qh = 0, qt = 0;
    for (int s = 0; s < MK_MAX_EFFECTS; ++s)
        if (indeg[s] == 0) queue[qt++] = s;
    while (qh < qt) {
        const int s = queue[qh++];
        r->order[r->orderCount++] = s;
        for (int i = 0; i < count; ++i) {
            const MKConnection &c = r->conns[i];
            if (c.from == MK_NODE_FIRST_EFFECT + s && isEffectNode(c.to)) {
                const int t = c.to - MK_NODE_FIRST_EFFECT;
                if (--indeg[t] == 0) queue[qt++] = t;
            }
        }
    }
    if (r->orderCount != MK_MAX_EFFECTS) {  // Kreis
        delete r;
        return nullptr;
    }

    int counts[MK_NODE_COUNT] = {};
    for (int i = 0; i < count; ++i) ++counts[r->conns[i].to];
    r->inStart[0] = 0;
    for (int n = 0; n < MK_NODE_COUNT; ++n) r->inStart[n + 1] = r->inStart[n] + counts[n];
    int fill[MK_NODE_COUNT];
    for (int n = 0; n < MK_NODE_COUNT; ++n) fill[n] = r->inStart[n];
    for (int i = 0; i < count; ++i) r->inList[fill[r->conns[i].to]++] = i;
    return r;
}

struct PatternSlot {
    MKCell cells[MK_MAX_ROWS];
    int32_t length = 16;
};

constexpr MKCell kEmptyCell{0.f, 0.f, 1.f, 1, 0.f};

/// Glitch pro Schritt: Rückblick-Puffer der Spur, aus dem Stutter, Körner, Rückwärts und Bremse lesen.
struct StepGlitcher {
    static constexpr int kSize = 1 << 15;  // ~0,7 s bei 48 kHz
    static constexpr int kMask = kSize - 1;
    float histL[kSize] = {}, histR[kSize] = {};
    int write = 0;
    int quiet = kSize;  // so viele Samples ist der Puffer schon still
    int type = 0;       // 0 = aus, sonst MKCell.glitch
    int left = 0, length = 1, start = 0, slice = 1, fadeLen = 96;
    double read = 0.0;
    struct Grain { double pos = 0.0, step = 1.0; int age = 0; };
    Grain grains[2];
    int grainLen = 1024;

    void trigger(int kind, int rowSamples, float sr) {
        type = kind;
        length = left = std::max(64, std::min(rowSamples, kSize / 2));
        start = write;
        slice = std::max(48, length / 4);  // Stutter: vier Schleifen pro Schritt
        fadeLen = std::max(8, int(0.002f * sr));
        read = 0.0;
        grainLen = std::max(256, std::min(length / 3, int(0.06f * sr)));
        grains[0].age = 0;
        grains[1].age = grainLen / 2;
        grains[0].pos = grains[1].pos = -1.0;  // neu würfeln
    }

    inline float at(const float *h, double pos) const {
        const double f = std::floor(pos);
        const int i = int(f);
        const float t = float(pos - f);
        const float a = h[i & kMask], b = h[(i + 1) & kMask];
        return a + (b - a) * t;
    }

    /// bearbeitet den Block der Spur an Ort und Stelle
    void process(float *l, float *r, int n, Rng &rng) {
        for (int i = 0; i < n; ++i) {
            histL[write] = l[i];
            histR[write] = r[i];
            if (type) {
                const int e = length - left;
                float gl = l[i], gr = r[i], win = 1.f;
                switch (type) {
                    case 1: {  // Stutter: Anfang aufnehmen, dann wiederholen
                        if (e >= slice) {
                            const int k = e % slice;
                            const int idx = (start + k) & kMask;
                            gl = histL[idx];
                            gr = histR[idx];
                            win = std::min(1.f, std::min(float(k) / float(fadeLen), float(slice - k) / float(fadeLen)));
                        }
                        break;
                    }
                    case 2: {  // Körner: zwei überlappende Hann-Körner aus dem Rückblick
                        gl = gr = 0.f;
                        for (Grain &g : grains) {
                            if (g.age >= grainLen || g.pos < 0.0) {
                                g.age = g.pos < 0.0 ? g.age % grainLen : 0;
                                const int back = grainLen + int(rng.uniform() * float(std::min(kSize / 2, length * 2)));
                                g.pos = double(write - back + kSize);
                                g.step = rng.uniform() < 0.3f ? -1.0 : (rng.uniform() < 0.3f ? 2.0 : 1.0);
                            }
                            const float ph = float(g.age) / float(grainLen);
                            const float w = 0.5f - 0.5f * std::cos(kTwoPi * ph);
                            gl += at(histL, g.pos) * w;
                            gr += at(histR, g.pos) * w;
                            g.pos += g.step;
                            ++g.age;
                        }
                        break;
                    }
                    case 3: {  // Rückwärts: der vorige Schritt von hinten nach vorn
                        const int idx = (start - 1 - e) & kMask;
                        gl = histL[idx];
                        gr = histR[idx];
                        break;
                    }
                    case 4: {  // Bremse: Lesekopf wird bis zum Stillstand langsamer
                        const double rate = double(left) / double(length);
                        read += rate * rate;
                        gl = at(histL, double(start) + read);
                        gr = at(histR, double(start) + read);
                        win = float(rate);
                        break;
                    }
                    default: break;
                }
                // Ein- und Ausblenden gegen Knackser
                const float mix = std::min(1.f, std::min(float(e) / float(fadeLen), float(left) / float(fadeLen)));
                l[i] += (gl * win - l[i]) * mix;
                r[i] += (gr * win - r[i]) * mix;
                if (--left <= 0) type = 0;
            }
            write = (write + 1) & kMask;
        }
    }

    /// stille Spur: Rückblick mit Nullen füllen (bis der Puffer einmal ganz leer ist)
    void silence(int n) {
        if (quiet >= kSize) return;
        for (int i = 0; i < n; ++i) {
            histL[write] = histR[write] = 0.f;
            write = (write + 1) & kMask;
        }
        quiet += n;
    }
};

struct Track {
    PatternSlot patterns[MK_MAX_PATTERNS];
    int editPattern = 0;
    int16_t seqPattern[MK_MAX_BARS];  // je Takt: Pattern oder -1
    int16_t seqStart[MK_MAX_BARS];    // Takt, an dem dieser Eintrag begann
    bool active = true;
    float volume = 1.f;  // Kanal-Lautstärke (Faktor)
    float gain = 1.f;  // geglättet: Stumm/Solo blenden in 5 ms aus statt hart zu schneiden
    float variation = 0.f;    // 0...1: Zufall je Schlag
    bool hitOverride = false;  // letzter Schlag hatte eigene Werte → beim nächsten normalen zurücksetzen
    int hitSpace = -1;         // Reglergruppe dieser Werte (MKModSpace)
    float hitParam[MK_MOD_SPACE_MAX_PARAMS] = {};  // Werte des letzten Schlags (Schritt-Werte, Variation)
    int generator = MK_GEN_FM;
    Voice voice;
    Slicer slicer;
    BassSynth bass;
    PolySynth poly;
    SpeechPlayer speech;
    BrassSynth brass;
    WaveSynth wave;
    PhysSynth phys;
    GrainSynth grain;
    SamplerSynth sampler;
    DroneSynth drone;
    ChipSynth chip;
    StringSynth strings;
    RoboSynth robo;
    StepGlitcher glitch;

    /// Die neuen Generatoren einheitlich ansprechen: f(synth, Parameterzahl, Reglergruppe)
    template <class F>
    bool visitGen(int gen, F &&f) {
        switch (gen) {
            case MK_GEN_WAVE: f(wave, int(MK_WT_COUNT), int(MK_SPACE_WAVE)); return true;
            case MK_GEN_PHYS: f(phys, int(MK_PH_COUNT), int(MK_SPACE_PHYS)); return true;
            case MK_GEN_GRAIN: f(grain, int(MK_GR_COUNT), int(MK_SPACE_GRAIN)); return true;
            case MK_GEN_SAMPLER: f(sampler, int(MK_SA_COUNT), int(MK_SPACE_SAMPLER)); return true;
            case MK_GEN_DRONE: f(drone, int(MK_DR_COUNT), int(MK_SPACE_DRONE)); return true;
            case MK_GEN_CHIP: f(chip, int(MK_CH_COUNT), int(MK_SPACE_CHIP)); return true;
            case MK_GEN_STRINGS: f(strings, int(MK_ST_COUNT), int(MK_SPACE_STRINGS)); return true;
            case MK_GEN_ROBO: f(robo, int(MK_RB_COUNT), int(MK_SPACE_ROBO)); return true;
            default: return false;
        }
    }

    /// Alles, was gerade klingt, sofort beenden (Stumm, Stopp)
    void kill() {
        glitch.type = 0;
        voice.active = false;
        slicer.heads[0].active = slicer.heads[1].active = false;
        bass.kill();
        poly.kill();
        speech.kill();
        brass.kill();
        // alle neuen Generatoren – auch künftige, ohne dass einer vergessen werden kann
        for (int g = MK_GEN_WAVE; g < MK_GEN_COUNT; ++g) visitGen(g, [](auto &s, int, int) { s.kill(); });
    }

    Track() {
        for (PatternSlot &p : patterns)
            for (MKCell &c : p.cells) c = kEmptyCell;
        for (int b = 0; b < MK_MAX_BARS; ++b) {
            seqPattern[b] = 0;
            seqStart[b] = 0;
        }
    }
};

struct Event {
    double time;
    int64_t row;      // globaler Zähler
    int64_t songRow;  // Song-Zeile (nur Song-Modus)
    int32_t track;    // < 0 = Row-Marker
    int32_t local;    // Zeile im Pattern
    int32_t pattern;  // für Schritt-Werte der Zelle
    float velocity;
    float pitch;
};

constexpr int kMaxEvents = 2048;
constexpr int kBlock = 256;

}  // namespace

// MARK: - Parameter-Abbildung (einzige Quelle der Wahrheit, auch für die UI-Anzeige)

extern "C" float mk_map_track_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_TP_TUNE: return 20.f * std::pow(100.f, u);           // Hz, 20...2000
        case MK_TP_PITCH_ENV: return 48.f * u;                       // Halbtöne
        case MK_TP_PITCH_DECAY: return 0.001f * std::pow(300.f, u);  // s, 1 ms...300 ms
        case MK_TP_DECAY: return 0.005f * std::pow(400.f, u);        // s, 5 ms...2 s
        case MK_TP_FM_RATIO: return 0.25f * std::pow(64.f, u);       // 0.25...16
        case MK_TP_FM_AMOUNT: return 12.f * u * u;                   // Modulationsindex
        case MK_TP_FM_DECAY: return 0.002f * std::pow(500.f, u);     // s, 2 ms...1 s
        case MK_TP_FEEDBACK: return 1.5f * u;
        case MK_TP_NOISE: return u;
        case MK_TP_NOISE_COLOR: return u;
        case MK_TP_NOISE_DECAY: return 0.005f * std::pow(400.f, u);  // s
        case MK_TP_DRIVE: return 1.f + 19.f * u * u;
        case MK_TP_LEVEL: return 1.2f * u * u;
        case MK_TP_PAN: return 2.f * u - 1.f;
        case MK_TP_CLAP: return u < 0.02f ? 0.f : float(2 + std::min(3, int(u * 4.f)));  // Stöße
        default: return u;
    }
}

extern "C" int32_t mk_machine_param_count(int32_t kind) {
    return validKind(kind) ? kMachineInfo[kind].count : 0;
}

extern "C" float mk_machine_param_default(int32_t kind, int32_t param) {
    if (!validKind(kind) || param < 0 || param >= MK_MAX_MACHINE_PARAMS) return 0.f;
    return kMachineInfo[kind].defaults[param];
}

extern "C" float mk_map_machine_param(int32_t kind, int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (kind) {
        case MK_MACHINE_STUTTER:
            if (param == 2) return kStutterLengths[tableIndex(u, kStutterLengthCount)];  // Rows
            return u;
        case MK_MACHINE_CRUSH:
            if (param == 0) return 16.f - 15.f * u;          // Bit
            if (param == 1) return std::pow(2.f, 6.f * u);   // Teiler 1...64
            return u;
        case MK_MACHINE_FILTER:
            if (param == 0) return 20.f * std::pow(1000.f, u);  // Hz
            if (param == 1) return 0.97f * u;
            return u;
        case MK_MACHINE_DELAY:
            if (param == 0) return kDelayRows[tableIndex(u, kDelayRowCount)];  // Rows
            if (param == 1) return 0.95f * u;
            return u;
        case MK_MACHINE_FUZZ:
            if (param == 0) return 2.f + 198.f * u * u;         // Faktor
            if (param == 1) return 0.1f * u * u;                // Gate-Schwelle
            if (param == 2) return 300.f * std::pow(40.f, u);   // Hz
            return u;
        case MK_MACHINE_FOLD:
            if (param == 0) return 1.f + 11.f * u;              // Falten (Vorverstärkung)
            if (param == 1) return (u - 0.5f) * 2.f;            // Symmetrie -1...1
            if (param == 2) return 300.f * std::pow(50.f, u);   // Hz
            return u;
        case MK_MACHINE_TUBE:
            if (param == 0) return 1.f + 39.f * u * u;          // Faktor
            if (param == 1) return 0.6f * u;                    // Wärme (Asymmetrie)
            if (param == 2) return 20.f * std::pow(20.f, u);    // Low-Cut Hz
            if (param == 3) return 1000.f * std::pow(12.f, u);  // Box-Tiefpass Hz
            return u;
        case MK_MACHINE_DRIVE:
            if (param == 0) return 1.f + 29.f * u * u;          // Faktor
            if (param == 1) return 200.f * std::pow(100.f, u);  // Hz
            return u;
        case MK_MACHINE_REVERB:
            if (param == 0) return 0.4f + 1.2f * u;                        // Größe (Faktor)
            if (param == 1) return u >= 0.99f ? 0.f : 0.2f * std::pow(100.f, u);  // s, 0 = Freeze
            if (param == 2) return 18000.f * std::pow(600.f / 18000.f, u); // Hz, Dämpfung
            if (param == 3) return 0.25f * u;                              // s, Pre-Delay
            if (param == 4) return 20.f * std::pow(25.f, u);               // Hz, Low-Cut
            return u;
        case MK_MACHINE_RESONATOR:
            if (param == 0) return 40.f * std::pow(50.f, u);    // Hz, 40...2000
            if (param == 2) return 0.05f * std::pow(60.f, u);   // s, 0.05...3
            return u;
        case MK_MACHINE_RINGMOD:
            if (param == 0) return 20.f * std::pow(250.f, u);   // Hz, 20...5000
            return u;
        case MK_MACHINE_VOICE:
            if (param == 1) return std::exp2((u - 0.5f) * 2.f);  // Formant-Faktor 0.5...2
            if (param == 2) return 3.f * std::pow(8.f, u);       // Güte 3...24
            if (param == 3) return 1.f + 15.f * u * u;           // Drive
            return u;
        case MK_MACHINE_PITCH:
            if (param == 0) return float(tableIndex(u, 49) - 24);  // Halbtöne
            if (param == 1) return std::round((u - 0.5f) * 200.f); // Cent
            if (param == 2) return 0.02f * std::pow(12.5f, u);     // s, Korngröße 20...250 ms
            if (param == 4) return 0.9f * u;
            return u;
        case MK_MACHINE_GRAIN:
            if (param == 0) return 0.005f * std::pow(80.f, u);     // s, 5...400 ms
            if (param == 1) return std::pow(80.f, u);              // Körner/s, 1...80
            if (param == 2) return 2.f * u;                        // s zurück in den Puffer
            if (param == 3) return float(tableIndex(u, 49) - 24);  // Halbtöne
            if (param == 4) return 12.f * u;                       // ± Halbtöne Zufall
            return u;
        case MK_MACHINE_TAPE:
            if (param == 2) return 1.f + 9.f * u * u;              // Sättigung
            if (param == 3) return 1500.f * std::pow(12.f, u);     // Hz, 1.5...18 kHz
            return u;
        case MK_MACHINE_PUMP: {
            static constexpr float rows[5] = {1.f, 2.f, 4.f, 8.f, 16.f};
            if (param == 1) return rows[tableIndex(u, 5)];         // Rows je Pumpen
            if (param == 2) return 0.1f + 0.9f * u;                // Anteil bis wieder voll
            return u;
        }
        case MK_MACHINE_VOCODER: {
            static constexpr float bands[5] = {8.f, 12.f, 16.f, 24.f, 32.f};
            if (param == 0) return float(tableIndex(u, MK_VOCODER_CARRIER_COUNT));  // 0 Säge, 1 Puls, 2 Rauschen, 3+ Spur
            if (param == 1) return float(tableIndex(u, 49) + 24);  // MIDI-Note C1...C5
            if (param == 2) return bands[tableIndex(u, 5)];
            if (param == 3) return 0.005f * std::pow(40.f, u);     // s, Abklingen 5...200 ms
            if (param == 4) return std::exp2((u - 0.5f) * 2.f);    // Formant-Faktor 0.5...2
            return u;
        }
        default:
            return u;
    }
}

constexpr int kSliceCounts[] = {1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64};
constexpr int kSliceCountCount = 12;

extern "C" int32_t mk_slicer_slice_count(float u) {
    return kSliceCounts[tableIndex(clampf(u, 0.f, 1.f), kSliceCountCount)];
}

extern "C" float mk_map_slicer_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_SP_SLICES: return float(mk_slicer_slice_count(u));
        case MK_SP_MODE: return float(tableIndex(u, 3));
        case MK_SP_TUNE: return std::round(48.f * u - 24.f);           // Halbtöne
        case MK_SP_LENGTH: return 0.05f * std::pow(80.f, u);           // Scheiben, 0.05...4
        case MK_SP_DECAY: return u >= 0.99f ? 0.f : 0.005f * std::pow(400.f, u);  // s, 0 = aus
        case MK_SP_SYNC: return u >= 0.5f ? 1.f : 0.f;
        default: return u;
    }
}

extern "C" float mk_slicer_param_default(int32_t param) {
    switch (param) {
        case MK_SP_SLICES: return (7.f + 0.5f) / float(kSliceCountCount);  // 16
        case MK_SP_MODE: return 0.f;
        case MK_SP_TUNE: return 0.5f;
        case MK_SP_LENGTH: return std::log(20.f) / std::log(80.f);        // 1 Scheibe
        case MK_SP_DECAY: return 1.f;
        case MK_SP_SYNC: return 1.f;
        default: return 0.f;
    }
}

static const float kWaveRows[] = {32.f, 16.f, 12.f, 8.f, 6.f, 4.f, 3.f, 2.f, 1.f};
static const int kWaveRowCount = 9;

extern "C" float mk_map_bass_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_BP_DETUNE: return 40.f * u * u;                                  // Cent
        case MK_BP_CUTOFF: return 30.f * std::pow(400.f, u);                     // Hz, 30...12000
        case MK_BP_ENV_AMOUNT: return 6.f * u;                                   // Oktaven
        case MK_BP_ENV_DECAY: return 0.01f * std::pow(200.f, u);                 // s, 10 ms...2 s
        case MK_BP_ATTACK: return 0.001f * std::pow(1000.f, u);                  // s, 1 ms...1 s
        case MK_BP_DECAY: return 0.01f * std::pow(300.f, u);                     // s, 10 ms...3 s
        case MK_BP_RELEASE: return 0.005f * std::pow(400.f, u);                  // s, 5 ms...2 s
        case MK_BP_LENGTH: return u >= 0.99f ? 0.f : 0.25f * std::pow(64.f, u);  // Rows, 0 = halten
        case MK_BP_GLIDE: return u < 0.01f ? 0.f : 0.005f * std::pow(100.f, u);  // s, 0 = aus
        case MK_BP_OCTAVE: return float(tableIndex(u, 5) - 2);
        case MK_BP_VIB_RATE: return 0.5f * std::pow(24.f, u);                    // Hz, 0.5...12
        case MK_BP_VIB_DEPTH: return 2.f * u * u;                                // Halbtöne, 0...2
        case MK_BP_VIB_DELAY: return 2.f * u;                                    // s
        case MK_BP_WAVES: return 4.f * u;                                        // Oktaven
        case MK_BP_WAVES_RATE: return kWaveRows[tableIndex(u, kWaveRowCount)];   // Rows je Schwingung
        default: return u;
    }
}

extern "C" float mk_map_poly_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_PP_SAWS: return float(1 + tableIndex(u, 7));                       // 1…7
        case MK_PP_DETUNE: return 60.f * u * u;                                   // ± Cent
        case MK_PP_CUTOFF: return 40.f * std::pow(400.f, u);                      // Hz, 40…16000
        case MK_PP_ENV_AMOUNT: return 6.f * u;                                    // Oktaven
        case MK_PP_ENV_DECAY: return 0.01f * std::pow(400.f, u);                  // s, 10 ms…4 s
        case MK_PP_ATTACK: return 0.001f * std::pow(3000.f, u);                   // s, 1 ms…3 s
        case MK_PP_DECAY: return 0.01f * std::pow(500.f, u);                      // s, 10 ms…5 s
        case MK_PP_RELEASE: return 0.01f * std::pow(600.f, u);                    // s, 10 ms…6 s
        case MK_PP_CHORD: return float(tableIndex(u, MK_POLY_CHORD_COUNT));
        case MK_PP_VOICING: return float(tableIndex(u, 3));
        case MK_PP_LENGTH: return u >= 0.99f ? 0.f : 0.25f * std::pow(256.f, u);  // Rows, 0 = halten
        case MK_PP_OCTAVE: return float(tableIndex(u, 5) - 2);
        case MK_PP_STRUM: return 0.12f * u * u;                                   // s je Ton
        default: return u;
    }
}

extern "C" float mk_poly_param_default(int32_t param) {
    switch (param) {
        case MK_PP_SAWS: return (4.f + 0.5f) / 7.f;                             // 5 Oszillatoren
        case MK_PP_DETUNE: return std::sqrt(18.f / 60.f);                      // ±18 Cent
        case MK_PP_WIDTH: return 0.7f;
        case MK_PP_CUTOFF: return std::log(3000.f / 40.f) / std::log(400.f);   // 3 kHz
        case MK_PP_RESO: return 0.15f;
        case MK_PP_ENV_AMOUNT: return 0.25f;
        case MK_PP_ENV_DECAY: return std::log(40.f) / std::log(400.f);         // 400 ms
        case MK_PP_ATTACK: return std::log(10.f) / std::log(3000.f);           // 10 ms
        case MK_PP_DECAY: return std::log(50.f) / std::log(500.f);             // 500 ms
        case MK_PP_SUSTAIN: return 0.75f;
        case MK_PP_RELEASE: return std::log(40.f) / std::log(600.f);           // 400 ms
        case MK_PP_CHORD: return (3.f + 0.5f) / float(MK_POLY_CHORD_COUNT);    // Dur
        case MK_PP_VOICING: return 0.5f;                                        // offen
        case MK_PP_LENGTH: return 1.f;                                          // halten
        case MK_PP_OCTAVE: return 0.5f;
        default: return 0.f;
    }
}

extern "C" float mk_bass_param_default(int32_t param) {
    switch (param) {
        case MK_BP_WAVE: return 0.f;
        case MK_BP_SUB: return 0.3f;
        case MK_BP_DETUNE: return 0.f;
        case MK_BP_CUTOFF: return std::log(400.f / 30.f) / std::log(400.f);  // 400 Hz
        case MK_BP_RESO: return 0.55f;
        case MK_BP_ENV_AMOUNT: return 0.5f;                                 // 3 Oktaven
        case MK_BP_ENV_DECAY: return std::log(20.f) / std::log(200.f);      // 200 ms
        case MK_BP_ACCENT: return 0.5f;
        case MK_BP_ATTACK: return std::log(3.f) / std::log(1000.f);         // 3 ms
        case MK_BP_DECAY: return std::log(30.f) / std::log(300.f);          // 300 ms
        case MK_BP_SUSTAIN: return 0.6f;
        case MK_BP_RELEASE: return std::log(12.f) / std::log(400.f);        // 60 ms
        case MK_BP_LENGTH: return std::log(4.f) / std::log(64.f);           // 1 Row
        case MK_BP_GLIDE: return 0.f;
        case MK_BP_OCTAVE: return 0.5f;                                     // 0
        case MK_BP_VIB_RATE: return std::log(11.f) / std::log(24.f);        // 5.5 Hz
        case MK_BP_WAVES_RATE: return (3.f + 0.5f) / float(kWaveRowCount);  // 8 Rows = 1/2
        default: return 0.f;
    }
}

extern "C" float mk_map_speech_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_SK_MODE: return float(std::min(MK_SPEECH_MODE_COUNT - 1, int(u * MK_SPEECH_MODE_COUNT)));
        case MK_SK_TUNE: return std::round((u * 2.f - 1.f) * 24.f);
        case MK_SK_SPEED: return std::pow(2.f, (u * 2.f - 1.f) * 2.f);  // 0,25 … 4×, Mitte 1×
        case MK_SK_GRAIN: return 0.005f * std::pow(40.f, u);            // 5 … 200 ms
        case MK_SK_SCATTER: return u * u * 0.25f;                       // bis 250 ms
        case MK_SK_START: return u * 0.95f;
        case MK_SK_REVERSE: return u;
        case MK_SK_LENGTH: return std::round(u * 16.f);
        case MK_SK_ATTACK: return 0.001f + u * u * 0.3f;
        case MK_SK_RELEASE: return 0.005f + u * u * 1.5f;
        default: return u;
    }
}

extern "C" float mk_speech_param_default(int32_t param) {
    switch (param) {
        case MK_SK_MODE: return 0.125f;      // Satz
        case MK_SK_TUNE: return 0.5f;
        case MK_SK_SPEED: return 0.5f;
        case MK_SK_GRAIN: return 0.66f;      // ~57 ms
        case MK_SK_LENGTH: return 0.f;
        case MK_SK_ATTACK: return 0.05f;
        case MK_SK_RELEASE: return 0.12f;
        default: return 0.f;
    }
}

extern "C" float mk_map_brass_param(int32_t param, float u) {
    u = clampf(u, 0.f, 1.f);
    switch (param) {
        case MK_BR_INSTRUMENT: return float(tableIndex(u, MK_BRASS_INSTRUMENT_COUNT));
        case MK_BR_SWELL: return 0.005f * std::pow(600.f, u);                     // s, 5 ms…3 s
        case MK_BR_DECAY: return u >= 0.99f ? 0.f : 0.2f * std::pow(50.f, u);     // s, 0 = hält
        case MK_BR_RELEASE: return 0.02f * std::pow(200.f, u);                    // s, 20 ms…4 s
        case MK_BR_LIP: return 6.f * u;                                           // Halbtöne
        case MK_BR_VIBRATO: return 50.f * u;                                      // Cent
        case MK_BR_PLAYERS: return float(1 + tableIndex(u, 8));
        case MK_BR_SPREAD: return 25.f * u;                                       // ± Cent
        case MK_BR_CHORD: return float(tableIndex(u, MK_POLY_CHORD_COUNT));
        case MK_BR_OCTAVE: return float(tableIndex(u, 5) - 2);
        case MK_BR_LENGTH: return u >= 0.99f ? 0.f : 0.25f * std::pow(256.f, u);  // Rows, 0 = halten
        case MK_BR_DIRT: return 1.f + 19.f * u * u;                               // Verzerrung (Faktor)
        case MK_BR_OPEN: return 4.f * u;                                          // Oktaven
        default: return u;
    }
}

extern "C" float mk_brass_param_default(int32_t param) {
    switch (param) {
        case MK_BR_INSTRUMENT: return 0.125f;                                   // Trompete
        case MK_BR_BRIGHT: return 0.55f;
        case MK_BR_DYNAMIC: return 0.6f;
        case MK_BR_SWELL: return std::log(12.f) / std::log(600.f);              // 60 ms
        case MK_BR_DECAY: return 1.f;                                           // hält
        case MK_BR_RELEASE: return std::log(12.5f) / std::log(200.f);           // 250 ms
        case MK_BR_BREATH: return 0.15f;
        case MK_BR_LIP: return 0.3f;
        case MK_BR_VIBRATO: return 0.25f;
        case MK_BR_PLAYERS: return 0.5f / 8.f;                                  // 1 Spieler
        case MK_BR_SPREAD: return 0.3f;
        case MK_BR_CHORD: return 0.5f / float(MK_POLY_CHORD_COUNT);             // Einzelton
        case MK_BR_OCTAVE: return 0.5f;
        case MK_BR_LENGTH: return 1.f;                                          // halten
        default: return 0.f;
    }
}

extern "C" float mk_map_channel_volume(float u) {
    u = clampf(u, 0.f, 1.f);
    return 2.f * u * u;
}

extern "C" float mk_map_master_volume(float u) {
    u = clampf(u, 0.f, 1.f);
    return 1.5f * u * u;
}

// MARK: - Engine

struct MKEngine {
    float sampleRate;
    Rng rng;
    SpscQueue<Command, 16384> queue;
    SpscQueue<Garbage, 4096> trash;
    Track tracks[MK_MAX_TRACKS];

    bool playing = false;
    bool stopFade = false;
    float stopGain = 1.f;
    float bpm = 120.f, swing = 0.f;
    float barTempo[MK_MAX_BARS] = {};  // Song: Tempo je Takt, 0 = Grundtempo
    double samplePos = 0, nextRowTime = 0;
    int64_t nextRow = 0;
    int playMode = MK_MODE_LOOP;
    int loopStart = 0, loopEnd = 16, startBar = 0;
    int64_t songRow = 0;  // nächste zu planende Song-Zeile

    Event events[kMaxEvents];
    int eventCount = 0;

    Machine *effects[MK_MAX_EFFECTS] = {};
    Routing *routing = nullptr;
    float masterVolume = 0.8f, masterGain = 0.96f;

    float bufL[MK_NODE_COUNT][kBlock];
    float bufR[MK_NODE_COUNT][kBlock];
    float tmpL[kBlock], tmpR[kBlock];
    bool silent[MK_NODE_COUNT];

    float peakCoef = 0.9999f;
    float peakHold[MK_NODE_COUNT] = {};
    std::atomic<float> peaks[MK_NODE_COUNT];
    std::atomic<int32_t> effectActive[MK_MAX_EFFECTS];
    std::atomic<int32_t> positions[MK_MAX_TRACKS];
    std::atomic<int32_t> playingSlice[MK_MAX_TRACKS];
    std::atomic<int32_t> playingPattern[MK_MAX_TRACKS];
    EffectAuto autos[MK_MAX_EFFECTS];
    std::atomic<int32_t> effectPosition[MK_MAX_EFFECTS];
    bool auditioning = false;
    // Stumm / Umgehen je Effekt: Zielzustand und weich nachgeführte Pegel (gegen Knackser)
    bool fxMuted[MK_MAX_EFFECTS] = {}, fxBypass[MK_MAX_EFFECTS] = {};
    float fxOut[MK_MAX_EFFECTS], fxWet[MK_MAX_EFFECTS];
    std::atomic<int32_t> effectPlaying[MK_MAX_EFFECTS];
    std::atomic<float> effectLive[MK_MAX_EFFECTS][MK_MAX_MACHINE_PARAMS];  // vom Pattern gesetzte Werte
    std::atomic<uint32_t> effectAutoMask[MK_MAX_EFFECTS];                  // welche davon gerade gelten
    // LFOs: Versatz je Regler (normiert), in jedem Steuerblock neu berechnet
    LfoState lfos[MK_MAX_LFOS];
    bool anyLfo = false;
    float modTrack[MK_MAX_TRACKS][kModSpaces][MK_MOD_SPACE_MAX_PARAMS] = {};
    uint32_t modMaskTrack[MK_MAX_TRACKS][kModSpaces] = {};
    float modFx[MK_MAX_EFFECTS][MK_MAX_MACHINE_PARAMS] = {};
    uint32_t modMaskFx[MK_MAX_EFFECTS] = {};
    bool modTouched = false;  // letzter Block hat etwas bewegt → beim Wegfall zurücksetzen
    std::atomic<float> lfoValue[MK_MAX_LFOS];
    std::atomic<float> trackModLive[MK_MAX_TRACKS][kModSpaces][MK_MOD_SPACE_MAX_PARAMS];
    std::atomic<uint32_t> trackModMask[MK_MAX_TRACKS][kModSpaces];
    std::atomic<uint32_t> fxModMask[MK_MAX_EFFECTS];
    std::atomic<int64_t> songRowAtomic{-1};
    std::atomic<int64_t> rowCounter{-1};

    MKEngine(double sr, uint32_t seed) : sampleRate(float(sr)), rng(seed) {
        for (auto &p : positions) p.store(-1);
        for (auto &p : playingSlice) p.store(-1);
        for (auto &p : playingPattern) p.store(-1);
        for (auto &p : peaks) p.store(0.f);
        for (auto &a : effectActive) a.store(0);
        for (auto &a : effectPosition) a.store(-1);
        for (auto &a : effectPlaying) a.store(-1);
        for (auto &a : effectAutoMask) a.store(0);
        for (float &v : fxOut) v = 1.f;
        for (float &v : fxWet) v = 1.f;
        for (auto &row : effectLive) for (auto &v : row) v.store(0.f);
        for (auto &v : lfoValue) v.store(0.f);
        for (auto &tr : trackModLive) for (auto &sp : tr) for (auto &v : sp) v.store(0.f);
        for (auto &tr : trackModMask) for (auto &m : tr) m.store(0);
        for (auto &m : fxModMask) m.store(0);
        for (bool &s : silent) s = true;
        for (Track &t : tracks) {
            t.voice.update(sampleRate);
            t.slicer.update(sampleRate);
            t.bass.update(sampleRate);
            t.poly.update(sampleRate);
            t.speech.update(sampleRate);
            t.brass.update(sampleRate);
            for (int g = MK_GEN_WAVE; g < MK_GEN_COUNT; ++g)
                t.visitGen(g, [&](auto &s, int, int) { s.update(sampleRate); });
        }
        masterGain = mk_map_master_volume(masterVolume);
        peakCoef = std::exp(-1.f / (0.3f * sampleRate));
    }

    ~MKEngine() {
        // Noch nicht verarbeitete Kommandos können Zeiger tragen.
        Command c;
        while (queue.pop(c)) {
            delete c.machine;
            delete c.routing;
            delete c.sample;
            delete c.pattern;
            delete c.song;
            delete c.lfo;
            delete c.speech;
        }
        collectGarbage();
        for (Track &t : tracks) {
            delete t.slicer.sample;
            t.slicer.sample = nullptr;
            delete t.speech.data;
            t.speech.data = nullptr;
            delete t.robo.data;
            t.robo.data = nullptr;
        }
        for (Machine *&m : effects) {
            delete m;
            m = nullptr;
        }
        delete routing;
    }

    void collectGarbage() {
        Garbage g;
        while (trash.pop(g)) {
            delete g.machine;
            delete g.routing;
            delete g.sample;
            delete g.pattern;
            delete g.song;
            delete g.effectPattern;
            delete g.lfo;
            delete g.speech;
            delete g.phonemes;
        }
    }

    void discard(Machine *m, Routing *r, SampleData *s = nullptr, PatternBlock *p = nullptr, SongBlock *so = nullptr,
                 EffectPatternBlock *ep = nullptr) {
        if (!m && !r && !s && !p && !so && !ep) return;
        trash.push(Garbage{m, r, s, p, so, ep});  // Wenn voll: lieber Leck als Löschen im Audio-Thread
    }

    /// Tempo der Row, die als nächste geplant wird (Song-Modus: Tempo-Verlauf je Takt)
    float rowBpm() const {
        if (playMode == MK_MODE_SONG) {
            const int64_t bar = songRow / MK_ROWS_PER_BAR;
            if (bar >= 0 && bar < MK_MAX_BARS && barTempo[bar] > 0.f) return barTempo[bar];
        }
        return bpm;
    }
    double samplesPerRow() const { return double(sampleRate) * 60.0 / (double(rowBpm()) * MK_ROWS_PER_BEAT); }
    Context context() {
        Context c{sampleRate, samplesPerRow(), &rng};
        for (int t = 0; t < MK_MAX_TRACKS; ++t) {
            c.trackL[t] = bufL[t];
            c.trackR[t] = bufR[t];
        }
        c.silent = silent;
        return c;
    }

    static bool validTrack(int t) { return t >= 0 && t < MK_MAX_TRACKS; }
    static bool validSlot(int s) { return s >= 0 && s < MK_MAX_EFFECTS; }
    static bool validPattern(int p) { return p >= 0 && p < MK_MAX_PATTERNS; }

    void setPlaying(bool on) {
        if (on == playing) return;
        playing = on;
        eventCount = 0;
        if (on) {
            nextRow = 0;
            songRow = int64_t(startBar) * MK_ROWS_PER_BAR;
            nextRowTime = samplePos + 64.0;
            restartLfos();
            for (Track &t : tracks) t.speech.nextWord = 0;  // „Wörter der Reihe nach“ beginnt vorn
        } else {
            for (auto &p : positions) p.store(-1, std::memory_order_relaxed);
            for (auto &p : playingPattern) p.store(-1, std::memory_order_relaxed);
            rowCounter.store(-1, std::memory_order_relaxed);
            songRowAtomic.store(-1, std::memory_order_relaxed);
            for (Machine *m : effects)
                if (m) m->onStop();
            restoreAutomation();
            stopFade = true;  // ausblenden, dann alles leeren (processChunk)
        }
        if (on) stopFade = false;
    }

    void swapRouting(Routing *next) {
        if (routing && next) {  // Lautstärke-Glättung bestehender Verbindungen übernehmen
            for (int i = 0; i < next->count; ++i)
                for (int j = 0; j < routing->count; ++j)
                    if (next->conns[i].from == routing->conns[j].from && next->conns[i].to == routing->conns[j].to) {
                        next->current[i] = routing->current[j];
                        break;
                    }
        }
        discard(nullptr, routing);
        routing = next;
    }

    void handle(const Command &c) {
        switch (c.type) {
            case CmdType::Playing: setPlaying(c.a != 0); break;
            case CmdType::Bpm: bpm = clampf(c.f, 20.f, 400.f); break;
            case CmdType::Swing: swing = clampf(c.f, 0.f, 1.f); break;
            case CmdType::Cell:
                if (validTrack(c.a) && validPattern(c.c) && c.b >= 0 && c.b < MK_MAX_ROWS) {
                    MKCell cell = c.cell;
                    cell.velocity = clampf(cell.velocity, 0.f, 1.f);
                    cell.probability = clampf(cell.probability, 0.f, 1.f);
                    cell.ratchet = std::min(8, std::max(1, int(cell.ratchet)));
                    cell.offset = clampf(cell.offset, -0.5f, 0.5f);
                    cell.lockCount = std::min(MK_MAX_LOCKS, std::max(0, int(cell.lockCount)));
                    cell.glitch = std::min(4, std::max(0, int(cell.glitch)));
                    tracks[c.a].patterns[c.c].cells[c.b] = cell;
                }
                break;
            case CmdType::Length:
                if (validTrack(c.a) && validPattern(c.c))
                    tracks[c.a].patterns[c.c].length = std::min(MK_MAX_ROWS, std::max(1, int(c.b)));
                break;
            case CmdType::SetPattern:
                if (validTrack(c.a) && validPattern(c.c) && c.pattern) {
                    PatternSlot &slot = tracks[c.a].patterns[c.c];
                    std::memcpy(slot.cells, c.pattern->cells, sizeof(slot.cells));
                    slot.length = std::min(MK_MAX_ROWS, std::max(1, int(c.pattern->length)));
                }
                discard(nullptr, nullptr, nullptr, c.pattern);
                break;
            case CmdType::EditPattern:
                if (validTrack(c.a) && validPattern(c.b)) tracks[c.a].editPattern = c.b;
                break;
            case CmdType::SongTrack:
                if (validTrack(c.a) && c.song) {
                    Track &tr = tracks[c.a];
                    for (int b = 0; b < MK_MAX_BARS; ++b) {
                        const int p = c.song->patterns[b];
                        tr.seqPattern[b] = int16_t(validPattern(p) ? p : -1);
                        tr.seqStart[b] = int16_t(std::min(b, std::max(0, int(c.song->starts[b]))));
                    }
                }
                discard(nullptr, nullptr, nullptr, nullptr, c.song);
                break;
            case CmdType::PlayMode: playMode = c.a == MK_MODE_SONG ? MK_MODE_SONG : MK_MODE_LOOP; break;
            case CmdType::Loop:
                loopStart = std::min(MK_MAX_BARS - 1, std::max(0, int(c.a)));
                loopEnd = std::min(MK_MAX_BARS, std::max(loopStart + 1, int(c.b)));
                break;
            case CmdType::StartBar: startBar = std::min(MK_MAX_BARS - 1, std::max(0, int(c.a))); break;
            case CmdType::Active:
                if (validTrack(c.a)) tracks[c.a].active = c.b != 0;
                break;
            case CmdType::TrackVolume:
                if (validTrack(c.a)) tracks[c.a].volume = mk_map_channel_volume(c.f);
                break;
            case CmdType::BarTempo:
                if (c.a >= 0 && c.a < MK_MAX_BARS) barTempo[c.a] = c.f > 0.f ? clampf(c.f, 20.f, 400.f) : 0.f;
                break;
            case CmdType::TrackParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_TP_COUNT) {
                    tracks[c.a].voice.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].voice.update(sampleRate);
                }
                break;
            case CmdType::Trigger:
                if (validTrack(c.a)) {
                    auditioning = !playing;  // Vorhören: gehaltene Töne nicht endlos klingen lassen
                    triggerTrack(c.a, c.f, c.g, 0, c.b);
                    auditioning = false;
                }
                break;
            case CmdType::Generator:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_GEN_COUNT) tracks[c.a].generator = c.b;
                break;
            case CmdType::SlicerParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_SP_COUNT) {
                    tracks[c.a].slicer.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].slicer.update(sampleRate);
                }
                break;
            case CmdType::Variation:
                if (validTrack(c.a)) tracks[c.a].variation = clampf(c.f, 0.f, 1.f);
                break;
            case CmdType::PolyParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_PP_COUNT) {
                    tracks[c.a].poly.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].poly.update(sampleRate);
                }
                break;
            case CmdType::BassParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_BP_COUNT) {
                    tracks[c.a].bass.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].bass.update(sampleRate);
                }
                break;
            case CmdType::SetSample:
                if (validTrack(c.a)) {
                    Slicer &sl = tracks[c.a].slicer;
                    discard(nullptr, nullptr, const_cast<SampleData *>(sl.sample));
                    sl.setSample(c.sample);
                    playingSlice[c.a].store(-1, std::memory_order_relaxed);
                } else {
                    discard(nullptr, nullptr, c.sample);
                }
                break;
            case CmdType::MasterVolume: masterVolume = clampf(c.f, 0.f, 1.f); break;
            case CmdType::SetEffect:
                if (validSlot(c.a)) {
                    discard(effects[c.a], nullptr);
                    effects[c.a] = c.machine;
                    autos[c.a].automated = 0; effectAutoMask[c.a].store(0, std::memory_order_relaxed);
                } else {
                    discard(c.machine, nullptr);
                }
                break;
            case CmdType::EffectState:
                if (c.a >= 0 && c.a < MK_MAX_EFFECTS) {
                    fxMuted[c.a] = (c.b & 1) != 0;
                    fxBypass[c.a] = (c.b & 2) != 0;
                }
                break;
            case CmdType::EffectParam:
                if (validSlot(c.a) && c.b >= 0 && c.b < MK_MAX_MACHINE_PARAMS) {
                    autos[c.a].base[c.b] = clampf(c.f, 0.f, 1.f);
                    // Läuft gerade ein Pattern auf diesem Regler, gewinnt das Pattern bis zum Stopp
                    if (effects[c.a] && !(autos[c.a].automated & (1u << c.b)))
                        effects[c.a]->setParam(c.b, clampf(autos[c.a].base[c.b] + modOffsetFx(c.a, c.b), 0.f, 1.f),
                                               context());
                }
                break;
            case CmdType::EffectPattern:
                if (validSlot(c.a) && c.c >= 0 && c.c < MK_MAX_EFFECT_PATTERNS) {
                    EffectAuto &a = autos[c.a];
                    if (c.effectPattern) {
                        std::memcpy(a.values[c.c], c.effectPattern->values, sizeof(a.values[c.c]));
                        a.length[c.c] = std::min(MK_MAX_ROWS, std::max(1, int(c.effectPattern->length)));
                        a.used[c.c] = true;
                    } else {
                        a.used[c.c] = false;
                    }
                }
                discard(nullptr, nullptr, nullptr, nullptr, nullptr, c.effectPattern);
                break;
            case CmdType::EffectEdit:
                if (validSlot(c.a)) autos[c.a].editPattern = c.b;
                break;
            case CmdType::EffectSong:
                if (validSlot(c.a) && c.song) {
                    EffectAuto &a = autos[c.a];
                    for (int b = 0; b < MK_MAX_BARS; ++b) {
                        const int p = c.song->patterns[b];
                        a.seqPattern[b] = int16_t(p >= 0 && p < MK_MAX_EFFECT_PATTERNS ? p : -1);
                        a.seqStart[b] = int16_t(std::min(b, std::max(0, int(c.song->starts[b]))));
                    }
                }
                discard(nullptr, nullptr, nullptr, nullptr, c.song);
                break;
            case CmdType::GenParam:
                if (validTrack(c.a))
                    tracks[c.a].visitGen(c.c, [&](auto &s, int count, int) {
                        if (c.b >= 0 && c.b < count) {
                            s.param[c.b] = clampf(c.f, 0.f, 1.f);
                            s.update(sampleRate);
                        }
                    });
                break;
            case CmdType::BrassParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_BR_COUNT) {
                    tracks[c.a].brass.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].brass.update(sampleRate);
                }
                break;
            case CmdType::SpeechParam:
                if (validTrack(c.a) && c.b >= 0 && c.b < MK_SK_COUNT) {
                    tracks[c.a].speech.param[c.b] = clampf(c.f, 0.f, 1.f);
                    tracks[c.a].speech.update(sampleRate);
                }
                break;
            case CmdType::SetSpeech:
                if (validTrack(c.a)) {
                    SpeechPlayer &sp = tracks[c.a].speech;
                    sp.kill();
                    SpeechData *old = const_cast<SpeechData *>(sp.data);
                    sp.data = c.speech;
                    sp.nextWord = 0;
                    if (old) trash.push(Garbage{nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, old});
                    playingSlice[c.a].store(-1, std::memory_order_relaxed);
                } else if (c.speech) {
                    trash.push(Garbage{nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, c.speech});
                }
                break;
            case CmdType::SetPhonemes:
                if (validTrack(c.a)) {
                    RoboSynth &rb = tracks[c.a].robo;
                    rb.kill();
                    PhonemeData *old = const_cast<PhonemeData *>(rb.data);
                    rb.data = c.phonemes;
                    if (old) {
                        Garbage g{};
                        g.phonemes = old;
                        trash.push(g);
                    }
                } else if (c.phonemes) {
                    Garbage g{};
                    g.phonemes = c.phonemes;
                    trash.push(g);
                }
                break;
            case CmdType::SetLfo:
                if (c.a >= 0 && c.a < MK_MAX_LFOS) {
                    LfoState &L = lfos[c.a];
                    const bool fresh = !L.used;
                    if (c.lfo) {
                        L.cfg = *c.lfo;
                        L.cfg.targetCount = std::min(MK_MAX_LFO_TARGETS, std::max(0, int(L.cfg.targetCount)));
                        L.cfg.shape = std::min(MK_LFO_SHAPE_COUNT - 1, std::max(0, int(L.cfg.shape)));
                        L.cfg.rate = clampf(L.cfg.rate, 0.f, 1.f);
                        L.cfg.phase = clampf(L.cfg.phase, 0.f, 1.f);
                        L.used = true;
                        if (fresh) L.restart(c.a, 0.0);
                    } else {
                        L.used = false;
                        lfoValue[c.a].store(0.f, std::memory_order_relaxed);
                    }
                    anyLfo = false;
                    for (const LfoState &l : lfos) anyLfo = anyLfo || l.used;
                }
                if (c.lfo) trash.push(Garbage{nullptr, nullptr, nullptr, nullptr, nullptr, nullptr, c.lfo});
                break;
            case CmdType::SetRouting: swapRouting(c.routing); break;
            case CmdType::ConnectionGain:
                if (routing && c.a >= 0 && c.a < routing->count) routing->conns[c.a].gain = clampf(c.f, 0.f, 1.5f);
                break;
        }
    }

    // MARK: Sequencer

    void pushEvent(const Event &e) {
        if (eventCount >= kMaxEvents) return;
        int i = eventCount;
        while (i > 0 && events[i - 1].time > e.time) {
            events[i] = events[i - 1];
            --i;
        }
        events[i] = e;
        ++eventCount;
    }

    void popFront() {
        if (eventCount <= 0) return;
        std::memmove(&events[0], &events[1], sizeof(Event) * size_t(eventCount - 1));
        --eventCount;
    }

    /// Welches Pattern und welche Zeile spielt Spur t in dieser Row? false = still.
    bool resolve(int t, int64_t row, int64_t sRow, int &pattern, int &local) const {
        const Track &tr = tracks[t];
        int64_t phase = row;
        if (playMode == MK_MODE_SONG) {
            const int bar = int(sRow / MK_ROWS_PER_BAR);
            if (bar < 0 || bar >= MK_MAX_BARS) return false;
            pattern = tr.seqPattern[bar];
            if (pattern < 0) return false;
            phase = sRow - int64_t(tr.seqStart[bar]) * MK_ROWS_PER_BAR;
        } else {
            pattern = tr.editPattern;
        }
        local = int(phase % tr.patterns[pattern].length);
        return true;
    }

    void scheduleRow(int64_t row, double start) {
        const double spr = samplesPerRow();
        const bool song = playMode == MK_MODE_SONG;
        if (song) {  // Loop-Ende → zurück zum Loop-Start
            const int64_t endRow = int64_t(loopEnd) * MK_ROWS_PER_BAR;
            if (songRow == endRow || songRow >= int64_t(MK_MAX_BARS) * MK_ROWS_PER_BAR)
                songRow = int64_t(loopStart) * MK_ROWS_PER_BAR;
        }
        const int64_t sRow = songRow;
        if ((song ? sRow : row) & 1) start += double(swing) * 0.5 * spr;
        pushEvent(Event{start, row, sRow, -1, 0, 0, 0.f, 0.f});
        for (int t = 0; t < MK_MAX_TRACKS; ++t) {
            int p, local;
            if (!resolve(t, row, sRow, p, local)) continue;
            const MKCell &cell = tracks[t].patterns[p].cells[local];
            if (cell.velocity <= 0.f) continue;
            if (cell.probability < 1.f && rng.uniform() >= cell.probability) continue;
            const double t0 = start + double(cell.offset) * spr;
            const int n = std::min(8, std::max(1, int(cell.ratchet)));
            for (int k = 0; k < n; ++k) {
                const float vel = cell.velocity * std::max(0.3f, 1.f - 0.1f * float(k));
                pushEvent(Event{t0 + double(k) * spr / double(n), row, sRow, t, local, p, vel, cell.pitch});
            }
        }
    }

    void scheduleAhead(double blockEnd) {
        // Eine Row Vorlauf, damit negative Micro-Offsets (bis -0.5 Row) rechtzeitig feuern.
        while (nextRowTime - samplesPerRow() < blockEnd) {
            scheduleRow(nextRow, nextRowTime);
            nextRowTime += samplesPerRow();
            ++nextRow;
            ++songRow;
        }
    }

    void fire(const Event &e) {
        if (e.track < 0) {
            rowCounter.store(e.row, std::memory_order_relaxed);
            songRowAtomic.store(playMode == MK_MODE_SONG ? e.songRow : -1, std::memory_order_relaxed);
            for (int t = 0; t < MK_MAX_TRACKS; ++t) {
                int p = -1, local = -1;
                if (!resolve(t, e.row, e.songRow, p, local)) p = local = -1;
                positions[t].store(local, std::memory_order_relaxed);
                playingPattern[t].store(p, std::memory_order_relaxed);
            }
            const Context ctx = context();
            for (Machine *m : effects)
                if (m) m->onRow(ctx);
            applyAutomation(e.row, e.songRow, ctx);
            return;
        }
        Track &tr = tracks[e.track];
        if (!tr.active) return;
        const MKCell *cell = validPattern(e.pattern) ? &tr.patterns[e.pattern].cells[e.local] : nullptr;
        triggerTrack(e.track, e.velocity, e.pitch, e.local, -1, cell);
        if (cell && cell->glitch > 0)
            tr.glitch.trigger(cell->glitch, int(samplesPerRow() / double(std::max(1, int(cell->ratchet)))), sampleRate);
    }

    /// Effekt-Patterns: am Anfang jeder Row die gesetzten Schritte auf die Maschinen schreiben.
    void applyAutomation(int64_t row, int64_t sRow, const Context &ctx) {
        for (int s = 0; s < MK_MAX_EFFECTS; ++s) {
            Machine *m = effects[s];
            EffectAuto &a = autos[s];
            int p = -1;
            int64_t phase = row;
            if (m) {
                if (playMode == MK_MODE_SONG) {
                    const int bar = int(sRow / MK_ROWS_PER_BAR);
                    if (bar >= 0 && bar < MK_MAX_BARS) {
                        p = a.seqPattern[bar];
                        phase = sRow - int64_t(a.seqStart[bar]) * MK_ROWS_PER_BAR;
                    }
                } else {
                    p = a.editPattern;
                }
            }
            if (p < 0 || p >= MK_MAX_EFFECT_PATTERNS || !a.used[p]) {
                effectAutoMask[s].store(m ? a.automated : 0u, std::memory_order_relaxed);
                effectPosition[s].store(-1, std::memory_order_relaxed);
                effectPlaying[s].store(-1, std::memory_order_relaxed);
                continue;
            }
            const int local = int(phase % a.length[p]);
            for (int k = 0; k < MK_MAX_MACHINE_PARAMS; ++k) {
                const float v = a.values[p][k][local];
                if (v < 0.f) continue;
                a.autoVal[k] = clampf(v, 0.f, 1.f);
                const float out = clampf(a.autoVal[k] + modOffsetFx(s, k), 0.f, 1.f);
                m->setParam(k, out, ctx);
                a.automated |= 1u << k;
                effectLive[s][k].store(out, std::memory_order_relaxed);
            }
            effectAutoMask[s].store(a.automated, std::memory_order_relaxed);
            effectPosition[s].store(local, std::memory_order_relaxed);
            effectPlaying[s].store(p, std::memory_order_relaxed);
        }
    }

    /// Stopp: Effekt-Regler zurück auf die Grundwerte
    void restoreAutomation() {
        const Context ctx = context();
        for (int s = 0; s < MK_MAX_EFFECTS; ++s) {
            EffectAuto &a = autos[s];
            if (effects[s] && a.automated)
                for (int k = 0; k < MK_MAX_MACHINE_PARAMS; ++k)
                    if (a.automated & (1u << k))
                        effects[s]->setParam(k, clampf(a.base[k] + modOffsetFx(s, k), 0.f, 1.f), ctx);
            a.automated = 0;
            effectAutoMask[s].store(0, std::memory_order_relaxed);
            effectPosition[s].store(-1, std::memory_order_relaxed);
            effectPlaying[s].store(-1, std::memory_order_relaxed);
        }
    }

    /// Klangwerte nur für diesen Schlag: Schritt-Werte der Zelle, dann Variation.
    /// Die Grundwerte der Spur bleiben unverändert; die Schlag-Werte merkt sich die Spur (hitParam),
    /// damit LFOs auf ihnen aufsetzen, statt sie zu überschreiben.
    template <class G>
    void applyHit(int t, G &g, int count, int space, uint32_t varyMask, float varyScale, const MKCell *cell) {
        Track &tr = tracks[t];
        const bool locks = cell && cell->lockCount > 0;
        const bool vary = tr.variation > 0.f;
        const bool was = tr.hitOverride && tr.hitSpace == space;
        if (locks || vary) {
            std::copy(g.param, g.param + count, tr.hitParam);
            if (locks)
                for (int i = 0; i < std::min(int(cell->lockCount), MK_MAX_LOCKS); ++i) {
                    const int p = cell->lockParam[i];
                    if (p >= 0 && p < count) tr.hitParam[p] = clampf(cell->lockValue[i], 0.f, 1.f);
                }
            if (vary)
                for (int p = 0; p < count; ++p)
                    if (varyMask & (1u << p))
                        tr.hitParam[p] = clampf(tr.hitParam[p] + rng.bipolar() * tr.variation * varyScale, 0.f, 1.f);
            tr.hitOverride = true;
            tr.hitSpace = space;
        } else {
            tr.hitOverride = false;
        }
        if (locks || vary || was || modMaskTrack[t][space]) refreshGen(t, g, count, space);
    }

    /// Abgeleitete Werte eines Generators neu berechnen: Grundwerte (oder Schlag-Werte) + LFO-Versatz.
    template <class G>
    void refreshGen(int t, G &g, int count, int space) {
        Track &tr = tracks[t];
        const uint32_t mask = modMaskTrack[t][space];
        const bool hit = tr.hitOverride && tr.hitSpace == space;
        float base[MK_MOD_SPACE_MAX_PARAMS];
        std::copy(g.param, g.param + count, base);
        if (hit) std::copy(tr.hitParam, tr.hitParam + count, g.param);
        for (int p = 0; p < count; ++p)
            if (mask & (1u << p)) {
                g.param[p] = clampf(g.param[p] + modTrack[t][space][p], 0.f, 1.f);
                trackModLive[t][space][p].store(g.param[p], std::memory_order_relaxed);
            }
        trackModMask[t][space].store(mask, std::memory_order_relaxed);
        g.update(sampleRate);
        std::copy(base, base + count, g.param);
    }

    void refreshSpace(int t, int space) {
        Track &tr = tracks[t];
        switch (space) {
            case MK_SPACE_VOICE: refreshGen(t, tr.voice, MK_TP_COUNT, space); break;
            case MK_SPACE_SLICER: refreshGen(t, tr.slicer, MK_SP_COUNT, space); break;
            case MK_SPACE_BASS: refreshGen(t, tr.bass, MK_BP_COUNT, space); break;
            case MK_SPACE_POLY: refreshGen(t, tr.poly, MK_PP_COUNT, space); break;
            case MK_SPACE_SPEECH: refreshGen(t, tr.speech, MK_SK_COUNT, space); break;
            case MK_SPACE_BRASS: refreshGen(t, tr.brass, MK_BR_COUNT, space); break;
            default:
                if (space >= MK_SPACE_WAVE && space <= MK_SPACE_ROBO)
                    tr.visitGen(MK_GEN_WAVE + (space - MK_SPACE_WAVE),
                                [&](auto &s, int count, int sp) { refreshGen(t, s, count, sp); });
                break;
        }
    }

    float modOffsetFx(int slot, int param) const {
        return (modMaskFx[slot] & (1u << param)) ? modFx[slot][param] : 0.f;
    }

    // MARK: LFO

    void restartLfos() {
        const int64_t startRow = playMode == MK_MODE_SONG ? int64_t(startBar) * MK_ROWS_PER_BAR : 0;
        for (int l = 0; l < MK_MAX_LFOS; ++l) {
            LfoState &L = lfos[l];
            if (!L.used) continue;
            const double start = L.cfg.sync ? double(startRow) / double(mk_lfo_sync_rows(L.cfg.rate)) : 0.0;
            L.restart(l, start);
        }
    }

    /// Einmal je Steuerblock: LFOs weiterdrehen und ihre Ziele setzen. Ziele, die nicht mehr
    /// moduliert werden, kehren auf ihren Grund- bzw. Pattern-Wert zurück.
    void updateModulation(int n) {
        if (!anyLfo && !modTouched) return;
        uint32_t newTrack[MK_MAX_TRACKS][kModSpaces] = {};
        uint32_t newFx[MK_MAX_EFFECTS] = {};
        std::memset(modTrack, 0, sizeof(modTrack));
        std::memset(modFx, 0, sizeof(modFx));
        const double spr = samplesPerRow();
        for (int l = 0; l < MK_MAX_LFOS; ++l) {
            LfoState &L = lfos[l];
            if (!L.used) continue;
            const float v = L.eval();
            L.value = v;
            lfoValue[l].store(L.cfg.on ? v : 0.f, std::memory_order_relaxed);
            const double period = L.cfg.sync ? double(mk_lfo_sync_rows(L.cfg.rate)) * spr
                                             : double(sampleRate) / double(mk_lfo_rate_hz(L.cfg.rate));
            L.phase += double(n) / std::max(1.0, period);
            if (!L.cfg.on) continue;
            for (int k = 0; k < L.cfg.targetCount; ++k) {
                const MKLfoTarget &tg = L.cfg.targets[k];
                const float off = 0.5f * clampf(tg.depth, -1.f, 1.f) * v;
                if (tg.space == MK_SPACE_EFFECT) {
                    if (!validSlot(tg.index) || tg.param < 0 || tg.param >= MK_MAX_MACHINE_PARAMS) continue;
                    modFx[tg.index][tg.param] += off;
                    newFx[tg.index] |= 1u << tg.param;
                } else if (tg.space >= 0 && tg.space < kModSpaces && validTrack(tg.index) && tg.param >= 0 &&
                           tg.param < MK_MOD_SPACE_MAX_PARAMS) {
                    modTrack[tg.index][tg.space][tg.param] += off;
                    newTrack[tg.index][tg.space] |= 1u << tg.param;
                }
            }
        }
        bool touched = false;
        const Context ctx = context();
        for (int s = 0; s < MK_MAX_EFFECTS; ++s) {
            const uint32_t all = newFx[s] | modMaskFx[s];
            modMaskFx[s] = newFx[s];
            fxModMask[s].store(newFx[s], std::memory_order_relaxed);
            if (!all || !effects[s]) continue;
            touched = touched || newFx[s];
            const EffectAuto &a = autos[s];
            for (int k = 0; k < MK_MAX_MACHINE_PARAMS; ++k) {
                if (!(all & (1u << k))) continue;
                const bool automated = a.automated & (1u << k);
                const float cur = automated ? a.autoVal[k] : a.base[k];
                const float out = clampf(cur + modOffsetFx(s, k), 0.f, 1.f);
                effects[s]->setParam(k, out, ctx);
                if ((newFx[s] & (1u << k)) || automated) effectLive[s][k].store(out, std::memory_order_relaxed);
            }
        }
        for (int t = 0; t < MK_MAX_TRACKS; ++t)
            for (int sp = 0; sp < kModSpaces; ++sp) {
                if (sp == MK_SPACE_EFFECT) continue;
                const uint32_t all = newTrack[t][sp] | modMaskTrack[t][sp];
                modMaskTrack[t][sp] = newTrack[t][sp];
                if (!all) continue;
                touched = touched || newTrack[t][sp];
                refreshSpace(t, sp);
            }
        modTouched = touched;
    }

    void triggerTrack(int t, float velocity, float pitch, int row, int forcedSlice, const MKCell *cell = nullptr) {
        Track &tr = tracks[t];
        // Welche Klangwerte die Variation verändert (Pegel, Panorama, Modus usw. bleiben)
        // Grundtonhöhe und FM-Verhältnis bleiben fest (sonst eiert eine Kick), variiert werden Sweep … Rausch-Zeit
        constexpr uint32_t fmMask = ((1u << (MK_TP_NOISE_DECAY + 1)) - 1) & ~((1u << MK_TP_TUNE) | (1u << MK_TP_FM_RATIO));
        constexpr uint32_t bassMask = (1u << MK_BP_WAVE) | (1u << MK_BP_DETUNE) | (1u << MK_BP_CUTOFF) |
                                      (1u << MK_BP_RESO) | (1u << MK_BP_ENV_AMOUNT) | (1u << MK_BP_ENV_DECAY);
        constexpr uint32_t slicerMask = (1u << MK_SP_TUNE) | (1u << MK_SP_DECAY);
        constexpr uint32_t polyMask = (1u << MK_PP_DETUNE) | (1u << MK_PP_CUTOFF) | (1u << MK_PP_ENV_AMOUNT) |
                                      (1u << MK_PP_WIDTH);
        constexpr uint32_t brassMask = (1u << MK_BR_BRIGHT) | (1u << MK_BR_LIP) | (1u << MK_BR_BREATH) |
                                       (1u << MK_BR_GROWL) | (1u << MK_BR_SPREAD);
        constexpr uint32_t speechMask = (1u << MK_SK_TUNE) | (1u << MK_SK_SPEED) | (1u << MK_SK_START);
        if (tr.generator == MK_GEN_SLICER) applyHit(t, tr.slicer, MK_SP_COUNT, MK_SPACE_SLICER, slicerMask, 0.12f, cell);
        else if (tr.generator == MK_GEN_BASS) applyHit(t, tr.bass, MK_BP_COUNT, MK_SPACE_BASS, bassMask, 0.3f, cell);
        else if (tr.generator == MK_GEN_POLY) applyHit(t, tr.poly, MK_PP_COUNT, MK_SPACE_POLY, polyMask, 0.25f, cell);
        else if (tr.generator == MK_GEN_BRASS) applyHit(t, tr.brass, MK_BR_COUNT, MK_SPACE_BRASS, brassMask, 0.2f, cell);
        else if (tr.generator == MK_GEN_SPEECH) applyHit(t, tr.speech, MK_SK_COUNT, MK_SPACE_SPEECH, speechMask, 0.15f, cell);
        else if (tr.visitGen(tr.generator, [&](auto &s, int count, int space) {
                     applyHit(t, s, count, space, std::decay_t<decltype(s)>::varyMask, 0.25f, cell);
                 })) {}
        else applyHit(t, tr.voice, MK_TP_COUNT, MK_SPACE_VOICE, fmMask, 0.35f, cell);

        if (tr.generator == MK_GEN_SLICER) {
            tr.slicer.trigger(velocity, pitch, row, forcedSlice, rng, sampleRate, samplesPerRow());
            playingSlice[t].store(tr.slicer.lastSlice, std::memory_order_relaxed);
        } else if (tr.generator == MK_GEN_BASS) {
            tr.bass.trigger(velocity, pitch, samplesPerRow(), auditioning ? 1.5 * sampleRate : 1e18);
        } else if (tr.generator == MK_GEN_POLY) {
            tr.poly.trigger(velocity, pitch, samplesPerRow(), auditioning ? 1.5 * sampleRate : 1e18);
        } else if (tr.generator == MK_GEN_BRASS) {
            tr.brass.trigger(velocity, pitch, samplesPerRow(), auditioning ? 1.5 * sampleRate : 1e18);
        } else if (tr.visitGen(tr.generator, [&](auto &s, int, int) {
                       s.source(tr.slicer.sample);
                       s.trigger(velocity, pitch, samplesPerRow(), auditioning ? 1.5 * sampleRate : 1e18);
                   })) {
        } else if (tr.generator == MK_GEN_SPEECH) {
            tr.speech.trigger(velocity, pitch, forcedSlice, rng, samplesPerRow());
            playingSlice[t].store(tr.speech.lastWord, std::memory_order_relaxed);
        } else {
            tr.voice.trigger(velocity, pitch);
        }
    }

    // MARK: Signalgraph

    /// Summiert alle Eingänge eines Knotens in tmpL/tmpR (mit geglätteter Lautstärke).
    void gather(int node, int n) {
        std::fill(tmpL, tmpL + n, 0.f);
        std::fill(tmpR, tmpR + n, 0.f);
        Routing *rt = routing;
        if (!rt) return;
        for (int k = rt->inStart[node]; k < rt->inStart[node + 1]; ++k) {
            const int ci = rt->inList[k];
            const MKConnection &c = rt->conns[ci];
            const float g0 = rt->current[ci], g1 = c.gain;
            rt->current[ci] = g1;
            if (silent[c.from] || (g0 <= 0.f && g1 <= 0.f)) continue;
            const float step = (g1 - g0) / float(n);
            const float *sl = bufL[c.from], *sr = bufR[c.from];
            float g = g0;
            for (int i = 0; i < n; ++i) {
                g += step;
                tmpL[i] += sl[i] * g;
                tmpR[i] += sr[i] * g;
            }
        }
    }

    void updatePeak(int node, const float *l, const float *r, int n, float decay) {
        float mx = 0.f;
        if (l)
            for (int i = 0; i < n; ++i) mx = std::max(mx, std::max(std::fabs(l[i]), std::fabs(r[i])));
        peakHold[node] = std::max(mx, peakHold[node] * decay);
        peaks[node].store(peakHold[node], std::memory_order_relaxed);
    }

    void renderSlicer(int t, int n, float decay) {
        Slicer &sl = tracks[t].slicer;
        const Voice &v = tracks[t].voice;  // Pegel, Panorama, Drive
        if (!sl.active()) {
            silent[t] = true;
            if (sl.lastSlice >= 0) {
                sl.lastSlice = -1;
                playingSlice[t].store(-1, std::memory_order_relaxed);
            }
            updatePeak(t, nullptr, nullptr, n, decay);
            return;
        }
        silent[t] = false;
        float *l = bufL[t], *r = bufR[t];
        const float gl = v.level * v.panL * 1.41421356f, gr = v.level * v.panR * 1.41421356f;
        const bool drive = v.drive > 1.01f;
        for (int i = 0; i < n; ++i) {
            float a, b;
            sl.tick(a, b);
            if (drive) {
                a = std::tanh(a * v.drive) / v.driveNorm;
                b = std::tanh(b * v.drive) / v.driveNorm;
            }
            l[i] = a * gl;
            r[i] = b * gr;
        }
        updatePeak(t, l, r, n, decay);
    }

    void renderBass(int t, int n, float decay) {
        BassSynth &bs = tracks[t].bass;
        const Voice &v = tracks[t].voice;  // Pegel, Panorama, Drive
        if (!bs.active()) {
            silent[t] = true;
            updatePeak(t, nullptr, nullptr, n, decay);
            return;
        }
        silent[t] = false;
        float *l = bufL[t], *r = bufR[t];
        const float gl = v.level * v.panL * 1.41421356f, gr = v.level * v.panR * 1.41421356f;
        const bool drive = v.drive > 1.01f;
        for (int i = 0; i < n; ++i) {
            float s = bs.tick();
            if (drive) s = std::tanh(s * v.drive) / v.driveNorm;
            l[i] = s * gl;
            r[i] = s * gr;
        }
        updatePeak(t, l, r, n, decay);
    }

    void renderPoly(int t, int n, float decay) { renderSynth(t, tracks[t].poly, n, decay); }
    void renderBrass(int t, int n, float decay) { renderSynth(t, tracks[t].brass, n, decay); }

    template <class S>
    void renderSynth(int t, S &ps, int n, float decay) {
        const Voice &v = tracks[t].voice;  // Pegel, Panorama, Drive
        if (!ps.active()) {
            silent[t] = true;
            updatePeak(t, nullptr, nullptr, n, decay);
            return;
        }
        silent[t] = false;
        float *l = bufL[t], *r = bufR[t];
        const float gl = v.level * v.panL * 1.41421356f, gr = v.level * v.panR * 1.41421356f;
        const bool drive = v.drive > 1.01f;
        for (int i = 0; i < n; ++i) {
            float a, b;
            ps.tick(a, b);
            if (drive) {
                a = std::tanh(a * v.drive) / v.driveNorm;
                b = std::tanh(b * v.drive) / v.driveNorm;
            }
            l[i] = a * gl;
            r[i] = b * gr;
        }
        updatePeak(t, l, r, n, decay);
    }

    void renderSpeech(int t, int n, float decay) {
        SpeechPlayer &sp = tracks[t].speech;
        const Voice &v = tracks[t].voice;  // Pegel, Panorama, Drive
        if (!sp.active()) {
            silent[t] = true;
            if (sp.lastWord != -1 || playingSlice[t].load(std::memory_order_relaxed) != -1) {
                sp.lastWord = -1;
                playingSlice[t].store(-1, std::memory_order_relaxed);
            }
            updatePeak(t, nullptr, nullptr, n, decay);
            return;
        }
        silent[t] = false;
        float *l = bufL[t], *r = bufR[t];
        const float gl = v.level * v.panL * 1.41421356f, gr = v.level * v.panR * 1.41421356f;
        const bool drive = v.drive > 1.01f;
        for (int i = 0; i < n; ++i) {
            float s = sp.tick(rng);
            if (drive) s = std::tanh(s * v.drive) / v.driveNorm;
            l[i] = s * gl;
            r[i] = s * gr;
        }
        updatePeak(t, l, r, n, decay);
    }

    /// Stumm/Solo: Spur in 5 ms aus- bzw. einblenden; ganz aus = alle Töne der Spur beenden.
    /// Stumm/Umgehen: Ausgang = (bearbeitet·wet + Eingang·(1−wet))·out, beides in ~5 ms nachgeführt.
    /// tmpL/tmpR enthalten noch den Eingang der Maschine.
    void applyEffectState(int slot, int node, int n) {
        const float outT = fxMuted[slot] ? 0.f : 1.f, wetT = fxBypass[slot] ? 0.f : 1.f;
        float &o = fxOut[slot], &w = fxWet[slot];
        if (o == 1.f && w == 1.f && outT == 1.f && wetT == 1.f) return;
        const float inc = 1.f / (0.005f * sampleRate);
        float *l = bufL[node], *r = bufR[node];
        for (int i = 0; i < n; ++i) {
            o = outT > o ? std::min(outT, o + inc) : std::max(outT, o - inc);
            w = wetT > w ? std::min(wetT, w + inc) : std::max(wetT, w - inc);
            l[i] = (l[i] * w + tmpL[i] * (1.f - w)) * o;
            r[i] = (r[i] * w + tmpR[i] * (1.f - w)) * o;
        }
    }

    void applyTrackGain(int t, int n) {
        Track &tr = tracks[t];
        // Glitch pro Schritt sitzt direkt hinter dem Generator
        if (tr.glitch.type) {
            if (silent[t]) {
                std::fill(bufL[t], bufL[t] + n, 0.f);
                std::fill(bufR[t], bufR[t] + n, 0.f);
                silent[t] = false;
            }
            tr.glitch.quiet = 0;
            tr.glitch.process(bufL[t], bufR[t], n, rng);
        } else if (silent[t]) {
            tr.glitch.silence(n);
        } else {
            tr.glitch.quiet = 0;
            tr.glitch.process(bufL[t], bufR[t], n, rng);
        }
        const float target = tr.active ? tr.volume : 0.f;
        if (silent[t]) {
            tr.gain = target;
            return;
        }
        if (tr.gain == target && target == 1.f) return;
        const float inc = 1.f / (0.005f * sampleRate);
        float g = tr.gain;
        float *l = bufL[t], *r = bufR[t];
        for (int i = 0; i < n; ++i) {
            g = target > g ? std::min(target, g + inc) : std::max(target, g - inc);
            l[i] *= g;
            r[i] *= g;
        }
        tr.gain = g;
        if (g <= 0.f) tr.kill();
    }

    void processChunk(float *outL, float *outR, int n) {
        const Context ctx = context();
        const float decay = std::pow(peakCoef, float(n));

        for (int t = 0; t < MK_MAX_TRACKS; ++t) {
            Voice &v = tracks[t].voice;
            if (tracks[t].generator == MK_GEN_SLICER) {
                renderSlicer(t, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            if (tracks[t].generator == MK_GEN_BASS) {
                renderBass(t, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            if (tracks[t].generator == MK_GEN_POLY) {
                renderPoly(t, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            if (tracks[t].generator == MK_GEN_BRASS) {
                renderBrass(t, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            if (tracks[t].visitGen(tracks[t].generator, [&](auto &s, int, int) {
                    s.source(tracks[t].slicer.sample);
                    renderSynth(t, s, n, decay);
                })) {
                applyTrackGain(t, n);
                continue;
            }
            if (tracks[t].generator == MK_GEN_SPEECH) {
                renderSpeech(t, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            if (!v.active) {
                silent[t] = true;
                updatePeak(t, nullptr, nullptr, n, decay);
                applyTrackGain(t, n);
                continue;
            }
            silent[t] = false;
            float *l = bufL[t], *r = bufR[t];
            for (int i = 0; i < n; ++i) {
                const float s = v.tick(rng, sampleRate);
                l[i] = s * v.panL;
                r[i] = s * v.panR;
            }
            updatePeak(t, l, r, n, decay);
            applyTrackGain(t, n);
        }

        for (int s = 0; s < MK_MAX_EFFECTS; ++s) silent[MK_NODE_FIRST_EFFECT + s] = true;
        if (Routing *rt = routing) {
            for (int k = 0; k < rt->orderCount; ++k) {
                const int slot = rt->order[k];
                const int node = MK_NODE_FIRST_EFFECT + slot;
                Machine *m = effects[slot];
                if (!m) {
                    updatePeak(node, nullptr, nullptr, n, decay);
                    effectActive[slot].store(0, std::memory_order_relaxed);
                    continue;
                }
                gather(node, n);
                m->process(tmpL, tmpR, bufL[node], bufR[node], n, ctx);
                applyEffectState(slot, node, n);
                silent[node] = false;
                updatePeak(node, bufL[node], bufR[node], n, decay);
                effectActive[slot].store(m->active() ? 1 : 0, std::memory_order_relaxed);
            }
        }

        gather(MK_NODE_MASTER, n);
        const float target = mk_map_master_volume(masterVolume);
        const float step = (target - masterGain) / float(n);
        // Stopp: in ~10 ms ausblenden, dann alle Töne und Effekt-Fahnen leeren und wieder aufblenden
        const float stopTarget = stopFade ? 0.f : 1.f;
        const float stopInc = 1.f / (0.01f * sampleRate);
        for (int i = 0; i < n; ++i) {
            masterGain += step;
            stopGain = stopTarget > stopGain ? std::min(stopTarget, stopGain + stopInc)
                                             : std::max(stopTarget, stopGain - stopInc);
            const float g = masterGain * stopGain;
            outL[i] = std::tanh(tmpL[i] * g);
            outR[i] = std::tanh(tmpR[i] * g);
        }
        masterGain = target;
        if (stopFade && stopGain <= 0.f) {
            for (Track &tr : tracks) tr.kill();
            for (Machine *m : effects)
                if (m) m->reset();
            stopFade = false;
        }
        updatePeak(MK_NODE_MASTER, outL, outR, n, decay);
    }

    void render(float *L, float *R, int frames) {
        Command c;
        while (queue.pop(c)) handle(c);
        if (playing) scheduleAhead(samplePos + frames);

        int i = 0;
        while (i < frames) {
            while (eventCount > 0 && events[0].time < samplePos + double(i) + 1.0) {
                fire(events[0]);
                popFront();
            }
            int end = std::min(frames, i + (anyLfo || modTouched ? kControlBlock : kBlock));
            if (eventCount > 0) {
                const double rel = events[0].time - samplePos;
                end = std::min(end, std::max(i + 1, int(std::floor(rel))));
            }
            updateModulation(end - i);
            processChunk(L + i, R + i, end - i);
            i = end;
        }
        samplePos += frames;
    }
};

// MARK: - C-Schnittstelle

namespace {
inline void push(MKEngine *e, const Command &c) {
    if (e) e->queue.push(c);
}
inline Command make(CmdType type, int32_t a = 0, int32_t b = 0, float f = 0.f, float g = 0.f) {
    Command c{};
    c.type = type;
    c.a = a;
    c.b = b;
    c.f = f;
    c.g = g;
    return c;
}
}  // namespace

extern "C" {

MKEngine *mk_engine_create(double sampleRate, uint32_t seed) {
    if (sampleRate <= 0) sampleRate = 48000;
    return new (std::nothrow) MKEngine(sampleRate, seed);
}

void mk_engine_destroy(MKEngine *engine) { delete engine; }

void mk_engine_render(MKEngine *engine, float *left, float *right, int32_t frames) {
    if (!engine || !left || !right || frames <= 0) return;
    engine->render(left, right, frames);
}

void mk_set_playing(MKEngine *e, int32_t playing) { push(e, make(CmdType::Playing, playing)); }
void mk_set_bpm(MKEngine *e, float bpm) { push(e, make(CmdType::Bpm, 0, 0, bpm)); }
void mk_set_swing(MKEngine *e, float swing) { push(e, make(CmdType::Swing, 0, 0, swing)); }

void mk_set_cell(MKEngine *e, int32_t track, int32_t pattern, int32_t row, MKCell cell) {
    Command c = make(CmdType::Cell, track, row);
    c.c = pattern;
    c.cell = cell;
    push(e, c);
}

void mk_set_track_length(MKEngine *e, int32_t track, int32_t pattern, int32_t length) {
    Command c = make(CmdType::Length, track, length);
    c.c = pattern;
    push(e, c);
}

void mk_set_pattern(MKEngine *e, int32_t track, int32_t pattern, const MKCell *cells, int32_t length) {
    if (!e) return;
    PatternBlock *block = new (std::nothrow) PatternBlock();
    if (!block) return;
    for (int r = 0; r < MK_MAX_ROWS; ++r) block->cells[r] = cells ? cells[r] : kEmptyCell;
    block->length = length;
    Command c = make(CmdType::SetPattern, track);
    c.c = pattern;
    c.pattern = block;
    if (!e->queue.push(c)) delete block;
}

void mk_set_edit_pattern(MKEngine *e, int32_t track, int32_t pattern) {
    push(e, make(CmdType::EditPattern, track, pattern));
}

void mk_set_song_track(MKEngine *e, int32_t track, const int16_t *patterns, const int16_t *startBars) {
    if (!e || !patterns || !startBars) return;
    SongBlock *block = new (std::nothrow) SongBlock();
    if (!block) return;
    std::memcpy(block->patterns, patterns, sizeof(block->patterns));
    std::memcpy(block->starts, startBars, sizeof(block->starts));
    Command c = make(CmdType::SongTrack, track);
    c.song = block;
    if (!e->queue.push(c)) delete block;
}

void mk_set_play_mode(MKEngine *e, int32_t mode) { push(e, make(CmdType::PlayMode, mode)); }
void mk_set_loop(MKEngine *e, int32_t startBar, int32_t endBar) { push(e, make(CmdType::Loop, startBar, endBar)); }
void mk_set_start_bar(MKEngine *e, int32_t bar) { push(e, make(CmdType::StartBar, bar)); }
void mk_set_track_active(MKEngine *e, int32_t track, int32_t active) { push(e, make(CmdType::Active, track, active)); }
void mk_set_track_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::TrackParam, track, param, value));
}
void mk_trigger(MKEngine *e, int32_t track, float velocity, float pitch) {
    push(e, make(CmdType::Trigger, track, -1, velocity, pitch));
}

void mk_audition_slice(MKEngine *e, int32_t track, int32_t slice, float velocity) {
    push(e, make(CmdType::Trigger, track, std::max(0, int(slice)), velocity, 0.f));
}

void mk_set_track_generator(MKEngine *e, int32_t track, int32_t generator) {
    push(e, make(CmdType::Generator, track, generator));
}

void mk_set_slicer_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::SlicerParam, track, param, value));
}

void mk_set_poly_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::PolyParam, track, param, value));
}

void mk_set_bass_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::BassParam, track, param, value));
}

void mk_set_track_variation(MKEngine *e, int32_t track, float amount) {
    push(e, make(CmdType::Variation, track, 0, amount));
}

void mk_set_track_sample(MKEngine *e, int32_t track, const float *left, const float *right, int32_t frames,
                         double sampleRate) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return;
    SampleData *data = nullptr;
    if (left && frames > 1) {
        data = new (std::nothrow) SampleData();
        if (!data) return;
        data->frames = frames;
        data->sampleRate = float(sampleRate > 0 ? sampleRate : 44100.0);
        data->l.assign(left, left + frames);
        if (right) data->r.assign(right, right + frames);
    }
    Command c = make(CmdType::SetSample, track);
    c.sample = data;
    if (!e->queue.push(c)) delete data;
}

void mk_set_gen_param(MKEngine *e, int32_t track, int32_t generator, int32_t param, float value) {
    Command c = make(CmdType::GenParam, track, param, value);
    c.c = generator;
    push(e, c);
}

void mk_set_brass_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::BrassParam, track, param, value));
}

void mk_set_speech_param(MKEngine *e, int32_t track, int32_t param, float value) {
    push(e, make(CmdType::SpeechParam, track, param, value));
}

void mk_set_track_phonemes(MKEngine *e, int32_t track, const uint8_t *codes, const uint8_t *flags, int32_t count) {
    mk_set_track_phonemes_ipa(e, track, codes, flags, nullptr, count);
}

int32_t mk_english_known(const char *word) {
#if MK_CHIMERA
    return word ? ch_english_known(word) : 0;
#else
    (void)word;
    return 0;
#endif
}

int32_t mk_english_ipa(const char *word, char *out, int32_t cap) {
#if MK_CHIMERA
    if (!word || !out || cap <= 0) return 0;
    return int32_t(ch_english_ipa(word, out, size_t(cap)));
#else
    (void)word;
    if (out && cap > 0) out[0] = 0;
    return 0;
#endif
}

void mk_set_track_phonemes_ipa(MKEngine *e, int32_t track, const uint8_t *codes, const uint8_t *flags,
                               const char *const *ipa, int32_t count) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return;
    PhonemeData *data = nullptr;
    if (codes && count > 0) {
        data = new (std::nothrow) PhonemeData();
        if (!data) return;
        for (int i = 0; i < count; ++i) {
            data->code.push_back(uint8_t(std::min(int(MK_PHON_COUNT) - 1, int(codes[i]))));
            data->flag.push_back(flags ? flags[i] : 0);
            data->ipa.emplace_back(ipa && ipa[i] ? ipa[i] : "");
        }
        data->index();
        data->buildChimera();
    }
    Command c = make(CmdType::SetPhonemes, track);
    c.phonemes = data;
    if (!e->queue.push(c)) delete data;
}

void mk_set_track_speech(MKEngine *e, int32_t track, const float *samples, int32_t frames, double sampleRate,
                         const int32_t *wordStarts, int32_t wordCount) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return;
    SpeechData *data = nullptr;
    if (samples && frames > 1) {
        data = new (std::nothrow) SpeechData();
        if (!data) return;
        data->frames = frames;
        data->sampleRate = float(sampleRate > 0 ? sampleRate : 22050.0);
        data->s.assign(samples, samples + frames);
        for (int i = 0; i < wordCount && wordStarts; ++i) {
            const int st = std::min(frames - 1, std::max(0, int(wordStarts[i])));
            if (data->starts.empty() || st > data->starts.back()) data->starts.push_back(st);
        }
    }
    Command c = make(CmdType::SetSpeech, track);
    c.speech = data;
    if (!e->queue.push(c)) delete data;
}

void mk_set_master_volume(MKEngine *e, float v) { push(e, make(CmdType::MasterVolume, 0, 0, v)); }
void mk_set_track_volume(MKEngine *e, int32_t t, float v) { push(e, make(CmdType::TrackVolume, t, 0, v)); }
void mk_set_bar_tempo(MKEngine *e, int32_t bar, float bpm) { push(e, make(CmdType::BarTempo, bar, 0, bpm)); }

void mk_set_effect(MKEngine *e, int32_t slot, int32_t kind) {
    if (!e || slot < 0 || slot >= MK_MAX_EFFECTS) return;
    Command c = make(CmdType::SetEffect, slot);
    c.machine = validKind(kind) ? createMachine(kind, e->sampleRate) : nullptr;
    if (!e->queue.push(c)) delete c.machine;
}

void mk_set_effect_state(MKEngine *e, int32_t slot, int32_t muted, int32_t bypassed) {
    push(e, make(CmdType::EffectState, slot, (muted ? 1 : 0) | (bypassed ? 2 : 0)));
}

void mk_set_effect_param(MKEngine *e, int32_t slot, int32_t param, float value) {
    push(e, make(CmdType::EffectParam, slot, param, value));
}

int32_t mk_set_routing(MKEngine *e, const MKConnection *connections, int32_t count) {
    if (!e) return 0;
    Routing *r = buildRouting(connections, count);
    if (!r) return 0;
    Command c = make(CmdType::SetRouting);
    c.routing = r;
    if (!e->queue.push(c)) {
        delete r;
        return 0;
    }
    return 1;
}

void mk_set_connection_gain(MKEngine *e, int32_t index, float gain) {
    push(e, make(CmdType::ConnectionGain, index, 0, gain));
}

void mk_set_effect_pattern(MKEngine *e, int32_t slot, int32_t pattern, const float *values, int32_t length) {
    if (!e) return;
    EffectPatternBlock *block = nullptr;
    if (values) {
        block = new (std::nothrow) EffectPatternBlock();
        if (!block) return;
        std::memcpy(block->values, values, sizeof(block->values));
        block->length = length;
    }
    Command c = make(CmdType::EffectPattern, slot);
    c.c = pattern;
    c.effectPattern = block;
    if (!e->queue.push(c)) delete block;
}

void mk_set_effect_edit_pattern(MKEngine *e, int32_t slot, int32_t pattern) {
    push(e, make(CmdType::EffectEdit, slot, pattern));
}

void mk_set_effect_song(MKEngine *e, int32_t slot, const int16_t *patterns, const int16_t *startBars) {
    if (!e || !patterns || !startBars) return;
    SongBlock *block = new (std::nothrow) SongBlock();
    if (!block) return;
    std::memcpy(block->patterns, patterns, sizeof(block->patterns));
    std::memcpy(block->starts, startBars, sizeof(block->starts));
    Command c = make(CmdType::EffectSong, slot);
    c.song = block;
    if (!e->queue.push(c)) delete block;
}

int32_t mk_get_effect_position(const MKEngine *e, int32_t slot) {
    if (!e || slot < 0 || slot >= MK_MAX_EFFECTS) return -1;
    return e->effectPosition[slot].load(std::memory_order_relaxed);
}

int32_t mk_get_effect_playing_pattern(const MKEngine *e, int32_t slot) {
    if (!e || slot < 0 || slot >= MK_MAX_EFFECTS) return -1;
    return e->effectPlaying[slot].load(std::memory_order_relaxed);
}

uint32_t mk_get_effect_live(const MKEngine *e, int32_t slot, float *values) {
    if (!e || slot < 0 || slot >= MK_MAX_EFFECTS) return 0;
    const uint32_t mask = e->effectAutoMask[slot].load(std::memory_order_relaxed) |
                          e->fxModMask[slot].load(std::memory_order_relaxed);
    if (values)
        for (int k = 0; k < MK_MAX_MACHINE_PARAMS; ++k)
            values[k] = e->effectLive[slot][k].load(std::memory_order_relaxed);
    return mask;
}

void mk_set_lfo(MKEngine *e, int32_t slot, const MKLfo *lfo) {
    if (!e || slot < 0 || slot >= MK_MAX_LFOS) return;
    Command c = make(CmdType::SetLfo, slot);
    c.lfo = lfo ? new MKLfo(*lfo) : nullptr;
    push(e, c);
}

int32_t mk_lfo_sync_option_count(void) { return kLfoSyncCount; }

int32_t mk_lfo_sync_rows(float u) {
    const int i = int(std::lround(clampf(u, 0.f, 1.f) * float(kLfoSyncCount - 1)));
    return kLfoSyncRows[std::min(kLfoSyncCount - 1, std::max(0, i))];
}

float mk_lfo_rate_hz(float u) { return 0.02f * std::pow(1500.f, clampf(u, 0.f, 1.f)); }  // 0,02 … 30 Hz

float mk_get_lfo_value(const MKEngine *e, int32_t slot) {
    if (!e || slot < 0 || slot >= MK_MAX_LFOS) return 0.f;
    return e->lfoValue[slot].load(std::memory_order_relaxed);
}

uint32_t mk_get_track_mod(const MKEngine *e, int32_t track, int32_t space, float *values) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS || space < 0 || space >= kModSpaces) return 0;
    const uint32_t mask = e->trackModMask[track][space].load(std::memory_order_relaxed);
    if (values)
        for (int p = 0; p < MK_MOD_SPACE_MAX_PARAMS; ++p)
            values[p] = e->trackModLive[track][space][p].load(std::memory_order_relaxed);
    return mask;
}

void mk_collect_garbage(MKEngine *e) {
    if (e) e->collectGarbage();
}

int32_t mk_get_track_position(const MKEngine *e, int32_t track) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return -1;
    return e->positions[track].load(std::memory_order_relaxed);
}
int32_t mk_get_playing_pattern(const MKEngine *e, int32_t track) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return -1;
    return e->playingPattern[track].load(std::memory_order_relaxed);
}
int64_t mk_get_song_row(const MKEngine *e) { return e ? e->songRowAtomic.load(std::memory_order_relaxed) : -1; }
int64_t mk_get_row_counter(const MKEngine *e) { return e ? e->rowCounter.load(std::memory_order_relaxed) : -1; }
float mk_get_peak(const MKEngine *e) { return mk_get_node_peak(e, MK_NODE_MASTER); }
float mk_get_node_peak(const MKEngine *e, int32_t node) {
    if (!e || node < 0 || node >= MK_NODE_COUNT) return 0.f;
    return e->peaks[node].load(std::memory_order_relaxed);
}
int32_t mk_get_slicer_slice(const MKEngine *e, int32_t track) {
    if (!e || track < 0 || track >= MK_MAX_TRACKS) return -1;
    return e->playingSlice[track].load(std::memory_order_relaxed);
}

int32_t mk_get_effect_active(const MKEngine *e, int32_t slot) {
    if (!e || slot < 0 || slot >= MK_MAX_EFFECTS) return 0;
    return e->effectActive[slot].load(std::memory_order_relaxed);
}

}  // extern "C"
