// Sprechapparat: Lautfolge → Gesten-Partitur (Nachbau von CHIMERA phonetics/planner.rs, inventory.rs und
// durations.rs, auf deutsche Laute zugeschnitten). Behauchung ist eine Öffnungsgeste der Stimmlippen, Nasalität
// ein Senken des Gaumensegels, Koartikulation entsteht aus überlappenden Vokalgesten unter den Konsonanten.
#pragma once

#include "Score.hpp"
#include "VowelData.hpp"
#include <cstring>

namespace mk::vt {

enum class Manner : uint8_t { Vowel, Stop, Nasal, Fricative, Approximant, Lateral, Glottal };
enum class Place : uint8_t { None, Bilabial, Labiodental, Alveolar, Postalveolar, Palatal, Velar, Uvular, Glottal };
enum class GlottalKind : uint8_t { None, Open, Stop };

/// Laut-Nummern: zuerst die Vokale (Reihenfolge wie vowelTable), dann die Konsonanten
enum VtPhone : int8_t {
    V_I, V_IH, V_E, V_EH, V_A, V_AA, V_OH, V_O, V_UH, V_U, V_SCHWA, V_ER, V_Y, V_OE, V_OEH, V_RR, N_VOWELS,
    C_P = N_VOWELS, C_B, C_T, C_D, C_K, C_G, C_Q, C_M, C_N, C_NG, C_F, C_V, C_S, C_Z, C_SH, C_CH, C_X, C_R, C_H, C_L, C_J,
    N_PHONES,
    V_NONE = -1
};

struct PhoneDef {
    const char *ipa;
    Manner manner;
    bool voiced;
    Place place;
    ArticPatch targets;
    uint32_t dominant;  // Bitmaske der Artikulatoren, die der Laut fest führt
    bool nasal;
    GlottalKind glottal;
    double dur;
    double klattInh, klattMin;  // ms
};

constexpr uint32_t bit(int k) { return 1u << k; }

inline const PhoneDef &phoneDef(int id) {
    static PhoneDef table[N_PHONES];
    static const bool ready = [] {
        int vn = 0;
        const VowelEntry *vt = vowelTable(vn);
        const double vowelKlatt[N_VOWELS][2] = {{155, 55}, {135, 40}, {190, 70}, {150, 70}, {230, 80}, {240, 100},
                                                {240, 100}, {220, 80}, {160, 60}, {210, 70}, {120, 60}, {120, 60},
                                                {155, 55}, {190, 70}, {150, 70}, {180, 80}};
        for (int i = 0; i < N_VOWELS && i < vn; ++i) {
            PhoneDef &d = table[i];
            d.ipa = vt[i].ipa;
            d.manner = Manner::Vowel;
            d.voiced = true;
            d.place = Place::None;
            d.targets = ArticPatch();
            for (int k = 0; k < N_ARTIC; ++k)
                if (!std::isnan(vt[i].v[0][k])) d.targets.set(k, vt[i].v[0][k]);
            d.dominant = 0;
            d.nasal = false;
            d.glottal = GlottalKind::None;
            d.dur = 0.1;
            d.klattInh = vowelKlatt[i][0];
            d.klattMin = vowelKlatt[i][1];
        }
        auto P = [](std::initializer_list<std::pair<int, double>> l) {
            ArticPatch p;
            for (auto &kv : l) p.set(kv.first, kv.second);
            return p;
        };
        const uint32_t LIPS = bit(A_LIPAP), TIP = bit(A_TTX) | bit(A_TTY), BODY = bit(A_TBX) | bit(A_TBY);
        auto C = [&](int id, const char *ipa, Manner m, bool vd, Place pl, ArticPatch tg, uint32_t dom, double dur, double inh,
                     double mn) {
            table[id] = PhoneDef{ipa, m, vd, pl, tg, dom, m == Manner::Nasal, GlottalKind::None, dur, inh, mn};
        };
        const auto BILAB = P({{A_LIPAP, -0.25}});
        const auto ALV = P({{A_TTX, 6.25}, {A_TTY, 9.68}});
        const auto VEL = P({{A_TBX, 2.3}, {A_TBY, 8.35}, {A_JAW, 0.7}});
        C(C_P, "p", Manner::Stop, false, Place::Bilabial, BILAB, LIPS, 0.085, 85, 50);
        C(C_B, "b", Manner::Stop, true, Place::Bilabial, BILAB, LIPS, 0.07, 85, 60);
        C(C_T, "t", Manner::Stop, false, Place::Alveolar, ALV, TIP, 0.075, 75, 50);
        C(C_D, "d", Manner::Stop, true, Place::Alveolar, ALV, TIP, 0.06, 75, 50);
        C(C_K, "k", Manner::Stop, false, Place::Velar, VEL, bit(A_TBY), 0.08, 80, 60);
        C(C_G, "g", Manner::Stop, true, Place::Velar, VEL, bit(A_TBY), 0.07, 80, 60);
        C(C_Q, "ʔ", Manner::Glottal, false, Place::Glottal, ArticPatch(), 0, 0.06, 40, 30);
        table[C_Q].glottal = GlottalKind::Stop;
        C(C_M, "m", Manner::Nasal, true, Place::Bilabial, BILAB, LIPS, 0.075, 70, 60);
        C(C_N, "n", Manner::Nasal, true, Place::Alveolar, ALV, TIP, 0.07, 60, 50);
        C(C_NG, "ŋ", Manner::Nasal, true, Place::Velar, VEL, bit(A_TBY), 0.08, 95, 45);
        // Reibelaute: Engstellen wie in consonantTargets.generated.json (Mann) kalibriert
        C(C_F, "f", Manner::Fricative, false, Place::Labiodental, P({{A_LABIODENTAL, 1.0}, {A_LIPAP, 0.016}}),
          bit(A_LABIODENTAL) | LIPS, 0.11, 100, 80);
        C(C_V, "v", Manner::Fricative, true, Place::Labiodental, P({{A_LABIODENTAL, 1.0}, {A_LIPAP, 0.031}}),
          bit(A_LABIODENTAL) | LIPS, 0.08, 60, 40);
        C(C_S, "s", Manner::Fricative, false, Place::Alveolar, P({{A_TTX, 6.6}, {A_TTY, 8.788}, {A_JAW, 0.3}}),
          TIP | bit(A_JAW), 0.12, 105, 60);
        C(C_Z, "z", Manner::Fricative, true, Place::Alveolar, P({{A_TTX, 6.6}, {A_TTY, 8.769}, {A_JAW, 0.3}}),
          TIP | bit(A_JAW), 0.09, 75, 40);
        C(C_SH, "ʃ", Manner::Fricative, false, Place::Postalveolar,
          P({{A_TTX, 5.7}, {A_TTY, 9.512}, {A_JAW, 0.35}, {A_LIPPROT, 0.75}, {A_LIPWIDTH, 0.2}}),
          TIP | bit(A_JAW) | bit(A_LIPPROT) | bit(A_LIPWIDTH), 0.12, 105, 80);
        C(C_CH, "ç", Manner::Fricative, false, Place::Palatal, P({{A_TBX, 3.75}, {A_TBY, 7.93}}), BODY, 0.12, 105, 70);
        C(C_X, "x", Manner::Fricative, false, Place::Velar, P({{A_TBX, 2.3}, {A_TBY, 7.365}}), bit(A_TBY), 0.12, 100, 70);
        C(C_R, "ʁ", Manner::Fricative, true, Place::Uvular, P({{A_TBX, 1.55}, {A_TBY, 7.049}}), BODY, 0.09, 70, 35);
        C(C_H, "h", Manner::Glottal, false, Place::Glottal, ArticPatch(), 0, 0.09, 80, 20);
        table[C_H].glottal = GlottalKind::Open;
        C(C_L, "l", Manner::Lateral, true, Place::Alveolar, P({{A_TTX, 6.25}, {A_TTY, 9.68}, {A_LATERAL, 1.0}}),
          TIP | bit(A_LATERAL), 0.065, 80, 40);
        C(C_J, "j", Manner::Approximant, true, Place::Palatal, P({{A_TBX, 3.8}, {A_TBY, 7.95}, {A_JAW, 0.25}}), BODY, 0.055,
          80, 40);
        return true;
    }();
    (void)ready;
    return table[std::clamp(id, 0, N_PHONES - 1)];
}

inline bool isVowelPhone(int id) { return id >= 0 && id < N_VOWELS; }

/// Ein Laut, wie ihn der Planer bekommt (Dauer vor dem Sprechtempo)
struct PlanSeg {
    int id = V_NONE;
    double dur = 0.08;
    int stress = 0;
    bool glideFrom = false;  // zweiter Teil eines Doppellautes
    double pitchA = 0, pitchB = 0;  // Sprachmelodie (Halbtöne) am Anfang/Ende
};

/// Dauern nach Klatt (1979) für eine Phrase. wordEnd[i]: nach Laut i endet ein Wort; longV: langer Vokal.
inline void klattDurations(PlanSeg *s, int n, const bool *wordEnd, const bool *longV) {
    if (n <= 0) return;
    int lastVowel = -1;
    for (int i = 0; i < n; ++i)
        if (isVowelPhone(s[i].id)) lastVowel = i;
    // Wörter
    int word[256];
    int wstart[256];
    const int nn = std::min(n, 256);
    int w = 0;
    for (int i = 0; i < nn; ++i) {
        if (i > 0 && wordEnd[i - 1]) ++w;
        word[i] = w;
        if (i == 0 || wordEnd[i - 1]) wstart[w] = i;
    }
    int vowelsInWord[256] = {};
    for (int i = 0; i < nn; ++i)
        if (isVowelPhone(s[i].id) && !s[i].glideFrom) ++vowelsInWord[word[i]];
    for (int i = 0; i < nn; ++i) {
        const PhoneDef &d = phoneDef(s[i].id);
        double inh = d.klattInh, mn = d.klattMin, p = 1.0;
        if (isVowelPhone(s[i].id)) {
            // Doppellaute teilen sich eine Dauer (aɪ 250/150), 55 % zu 45 %
            const bool firstOfPair = i + 1 < nn && s[i + 1].glideFrom;
            if (firstOfPair || s[i].glideFrom) {
                inh = 250;
                mn = 150;
            }
            const bool finalSyl = i == lastVowel || (firstOfPair && i + 1 == lastVowel);
            bool wordFinalSyl = true;
            for (int k = i + 1; k < nn && word[k] == word[i]; ++k)
                if (isVowelPhone(s[k].id) && !s[k].glideFrom) wordFinalSyl = false;
            p *= finalSyl ? 1.4 : 0.6;
            if (!wordFinalSyl) p *= 0.85;
            if (vowelsInWord[word[i]] > 1) p *= 0.8;
            if (s[i].stress == 0 && s[i].id != V_ER) {
                mn *= 0.5;
                p *= 0.7;
            }
            // deutsche Vokallänge
            if (!firstOfPair && !s[i].glideFrom && s[i].id != V_SCHWA && s[i].id != V_ER) p *= longV[i] ? 1.3 : 0.75;
            int nx = i + 1;
            while (nx < nn && s[nx].glideFrom) ++nx;
            if (nx < nn && word[nx] == word[i] && !isVowelPhone(s[nx].id)) {
                const PhoneDef &q = phoneDef(s[nx].id);
                double f = 1.0;
                if (q.manner == Manner::Fricative) f = q.voiced ? 1.6 : 1.0;
                else if (q.manner == Manner::Stop) f = q.voiced ? 1.2 : 0.7;
                else if (q.manner == Manner::Nasal) f = 0.85;
                p *= finalSyl ? f : 0.7 + 0.3 * f;
            }
            double dd = mn + (inh - mn) * p;
            if (s[i].stress > 0 && i > 0 && phoneDef(s[i - 1].id).manner == Manner::Stop && !phoneDef(s[i - 1].id).voiced) dd += 20;
            if (firstOfPair) dd *= 0.55;
            else if (s[i].glideFrom) {
                // die Gesamtdauer steht beim ersten Teil: dessen 55 % → 45 %
                dd = s[i - 1].dur * 1000.0 / 0.55 * 0.45;
            }
            s[i].dur = dd / 1000.0;
            continue;
        }
        const bool wordInitial = i == wstart[word[i]];
        if (i > lastVowel && (d.manner == Manner::Nasal || d.manner == Manner::Lateral || d.manner == Manner::Approximant)) p *= 1.4;
        if (!wordInitial) p *= 0.85;
        const bool prevC = i > 0 && !isVowelPhone(s[i - 1].id), nextC = i + 1 < nn && !isVowelPhone(s[i + 1].id);
        if (prevC && nextC) p *= 0.5;
        else if (prevC || nextC) p *= 0.7;
        s[i].dur = (mn + (inh - mn) * p) / 1000.0;
    }
}

struct PlanOptions {
    double t0 = 0, rate = 1, f0 = 110, intonation = 1;
    bool pitchGestures = true;  // aus: die Tonhöhe folgt nur source.f0 (Noten)
    bool openEnd = false;       // letzter Laut wird gehalten (kein Ausatmen)
};

/// Plant eine Phrase in die Partitur; gibt das Ende (s) zurück
inline double planPhrase(const PlanSeg *segs, int n, const PlanOptions &o, GestureScore &score) {
    if (n <= 0) return o.t0;
    const size_t first = score.gestures.size();
    const double rate = o.rate;
    double t0s[256], t1s[256];
    n = std::min(n, 256);
    double t = o.t0 + 0.06;
    for (int i = 0; i < n; ++i) {
        t0s[i] = t;
        t += segs[i].dur / rate;
        t1s[i] = t;
    }
    const double end = t;
    // Vokale: Nachbarn überlappen, die Zunge fährt von Vokal zu Vokal
    int vIdx[256], nv = 0;
    for (int i = 0; i < n; ++i)
        if (isVowelPhone(segs[i].id)) vIdx[nv++] = i;
    for (int k = 0; k < nv; ++k) {
        const int i = vIdx[k];
        const double prev = k > 0 ? t1s[vIdx[k - 1]] : t0s[i] - 0.08;
        const double next = k < nv - 1 ? t0s[vIdx[k + 1]] : t1s[i] + 0.08;
        const double rIn = jmax(0.03, 0.75 * (t0s[i] - prev)) + 0.01;
        const double rOut = jmax(0.03, 0.4 * (next - t1s[i])) + 0.01;
        Gesture g(t0s[i], t1s[i], rIn, rOut, 1.0);
        const ArticPatch &tg = phoneDef(segs[i].id).targets;
        for (int a = 0; a < N_ARTIC; ++a)
            if (tg.has[a]) g.set(a, tg.v[a]);
        score.add(g);
    }
    auto addOral = [&](const PhoneDef &def, double a, double b, double speed) {
        Gesture dom(0, 0, 0, 0, 40), sec(0, 0, 0, 0, 2.2);
        bool hasDom = false, hasSec = false;
        for (int k = 0; k < N_ARTIC; ++k) {
            if (!def.targets.has[k]) continue;
            if (def.dominant & bit(k)) {
                dom.set(k, def.targets.v[k]);
                hasDom = true;
            } else {
                sec.set(k, def.targets.v[k]);
                hasSec = true;
            }
        }
        const uint32_t bodyMask = bit(A_TBX) | bit(A_TBY) | bit(A_ROOT), lipMask = bit(A_LIPAP) | bit(A_LABIODENTAL);
        const bool bodyOnly = def.dominant && !(def.dominant & ~bodyMask);
        const bool lipsOnly = def.dominant && !(def.dominant & ~lipMask);
        const double sp = bodyOnly ? 1.0 + (speed - 1.0) * 0.35 : speed;
        const bool closing = def.manner == Manner::Stop || def.manner == Manner::Nasal;
        const double lead = closing ? (bodyOnly ? 0.034 : (lipsOnly ? 0.019 : 0.02)) : 0.0;
        const double early = closing ? (bodyOnly ? 0.024 : (lipsOnly ? 0.022 : 0.031)) : 0.008;
        if (hasDom) {
            dom.t0 = a - early;
            dom.t1 = jmax(a + 0.01, b - lead);
            dom.rampIn = 0.03;
            dom.rampOut = bodyOnly ? 0.03 : 0.018;
            dom.withSpeed(sp).withReleaseHold(0.045);
            score.add(dom);
        }
        // Alveolare schieben den Zungenkörper nach vorn (F2-Locus ~1,8 kHz)
        if (def.place == Place::Alveolar && !def.targets.has[A_TBX] && def.manner != Manner::Lateral)
            score.add(Gesture(a, b, 0.05, 0.05, 1.2).set(A_TBX, 3.2).set(A_TBY, 7.4));
        if (hasSec) {
            // die Vorne-hinten-Lage eines Velars folgt dem Vokal (nur schwach eigenes tbX)
            double place = NAN;
            if (bodyOnly && sec.has(A_TBX)) {
                place = sec.targets[A_TBX];
                sec.targets[A_TBX] = NAN;
            }
            bool any = false;
            for (int k = 0; k < N_ARTIC; ++k) any = any || sec.has(k);
            if (any) {
                sec.t0 = a;
                sec.t1 = b;
                sec.rampIn = sec.rampOut = 0.05;
                score.add(sec);
            }
            if (!std::isnan(place)) score.add(Gesture(a, b, 0.05, 0.05, 0.25).set(A_TBX, place));
        }
    };
    auto closureDelay = [&](const PhoneDef &def, int i) {
        if (def.manner == Manner::Nasal) {
            return def.place == Place::Bilabial || def.place == Place::Labiodental ? 0.01
                   : (def.place == Place::Velar || def.place == Place::Uvular || def.place == Place::Palatal) ? 0.02
                                                                                                              : 0.015;
        }
        if (i == 0) return 0.0;
        double lips, tip, dorsum;
        const int p = segs[i - 1].id;
        if (isVowelPhone(p)) {
            lips = 0.005;
            tip = 0.019;
            dorsum = 0.015;
        } else if (p == C_S || p == C_Z || p == C_SH) {
            lips = 0.02;
            tip = 0.03;
            dorsum = 0.02;
        } else return 0.0;
        if (def.place == Place::Bilabial || def.place == Place::Labiodental) return lips;
        if (def.place == Place::Velar || def.place == Place::Uvular || def.place == Place::Palatal) return dorsum;
        return tip;
    };
    for (int i = 0; i < n; ++i) {
        const double a = t0s[i], b = t1s[i], dur = b - a;
        if (isVowelPhone(segs[i].id)) continue;
        const PhoneDef &def = phoneDef(segs[i].id);
        const bool nextVowel = i + 1 < n && isVowelPhone(segs[i + 1].id);
        switch (def.manner) {
            case Manner::Stop:
            case Manner::Nasal: addOral(def, a + jmin(closureDelay(def, i), jmax(0.0, dur - 0.03)), b, 1.55); break;
            case Manner::Fricative:
            case Manner::Approximant:
            case Manner::Lateral: addOral(def, a, b, 1.3); break;
            default: break;
        }
        if (def.nasal) {
            const bool beforeVoicedStop = i + 1 < n && phoneDef(segs[i + 1].id).manner == Manner::Stop && phoneDef(segs[i + 1].id).voiced;
            score.add(Gesture(a - 0.02, beforeVoicedStop ? b - 0.005 : b - 0.02, 0.05, 0.03, 4.0).set(A_VELUM, 0.45));
        }
        // Stimmlippen
        if (def.glottal == GlottalKind::Open) {
            score.add(Gesture(a - 0.01, b - 0.01, 0.03, 0.035, 5.0).set(S_ABDUCTION, 0.33));
        } else if (def.glottal == GlottalKind::Stop) {
            score.add(Gesture(a, b, 0.012, 0.015, 8.0).set(S_CLOSURE, 1.0));
        } else if (!def.voiced) {
            if (def.manner == Manner::Stop) {
                const bool aspirated = nextVowel && !(i > 0 && segs[i - 1].id == C_S) && !(i > 0 && segs[i - 1].id == C_SH);
                const double past = aspirated ? 0.05 / rate * 0.4 : 0.012 * 0.4;
                score.add(Gesture(a + 0.25 * dur, b + past, 0.035, aspirated ? 0.045 : 0.02, 6.0).set(S_ABDUCTION, aspirated ? 0.36 : 0.22));
            } else {
                score.add(Gesture(a - 0.015, b + 0.005, 0.03, 0.03, 6.0).set(S_ABDUCTION, 0.3));
            }
        } else if (def.manner == Manner::Fricative) {
            score.add(Gesture(a - 0.015, b, 0.03, 0.03, 3.0).set(S_ABDUCTION, 0.09));
        }
    }
    // Atem durch die ganze Phrase
    const int lastId = segs[n - 1].id;
    const Manner lm = phoneDef(lastId).manner;
    const bool sonorant = isVowelPhone(lastId) || lm == Manner::Nasal || lm == Manner::Approximant || lm == Manner::Lateral;
    score.add(Gesture(o.t0 + 0.04, end, 0.04, o.openEnd ? 0.07 : 0.05, 1.0).set(S_BREATH, 1.0));
    // Ende der Atemgruppe: die Stimmlippen gehen auseinander, ein Schlusskonsonant wird ins Leere gelöst
    if (!o.openEnd) {
        const double at = end + (sonorant ? 0.045 : 0.015);
        score.add(Gesture(at, end + 0.1, 0.03, 0.06, 6.0).set(S_ABDUCTION, 0.22));
    }
    // Sprachmelodie: Tonhöhen-Ziele auf den Vokalen, gehalten bis kurz vor den nächsten
    if (o.pitchGestures) {
        auto hz = [&](double semis) { return o.f0 * std::exp2(semis * o.intonation / 12.0); };
        for (int k = 0; k < nv; ++k) {
            const int i = vIdx[k];
            const double a = t0s[i], b = t1s[i];
            const double hold = k < nv - 1 ? jmax(b, t0s[vIdx[k + 1]] - 0.03) : b;
            const double pa = segs[i].pitchA, pb = segs[i].pitchB;
            if (std::fabs(pb - pa) > 0.3) {
                score.add(Gesture(a, a + 0.4 * (b - a), 0.05, 0.05, 1.0).set(S_F0, hz(pa)));
                score.add(Gesture(a + 0.6 * (b - a), hold, 0.06, 0.06, 1.0).set(S_F0, hz(pb)));
            } else {
                score.add(Gesture(a, hold, 0.06, 0.06, 1.0).set(S_F0, hz(pa)));
            }
        }
    }
    // schnelles Sprechen: Rampen schrumpfen mit (außer Tonhöhe und Atem)
    if (rate > 1.0)
        for (size_t g = first; g < score.gestures.size(); ++g) {
            Gesture &G = score.gestures[g];
            if (G.has(S_F0) || G.has(S_BREATH)) continue;
            G.rampIn /= rate;
            G.rampOut /= rate;
            G.releaseHold /= rate;
        }
    return end;
}

}  // namespace mk::vt
