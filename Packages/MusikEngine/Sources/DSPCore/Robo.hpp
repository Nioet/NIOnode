// Sprachcomputer: eigene Formant-Sprachsynthese (keine Systemstimmen).
// Eine Stimmquelle (Säge, Puls, Mensch oder Flüstern) läuft durch Formant-Filter in Reihe; Reibelaute und
// Verschlusslaute kommen aus gefiltertem Rauschen. Die Laute kommen fertig zerlegt aus Swift (mk_set_track_phonemes).
#pragma once

#include "Synths.hpp"
#include "Vocal/HumanVoice.hpp"
#include "Vocal/Planner.hpp"
#include <memory>
#include <string>
#if MK_CHIMERA
#include "Vocal/ChimeraFFI.h"
#endif

namespace mk {

/// Lautfolge einer Spur mit Wort- und Silbenanfängen
struct PhonemeData {
    std::vector<uint8_t> code, flag;
    std::vector<int> words, syllables, syllableVowel;  // Anfang je Wort/Silbe, Vokal je Silbe (-1 = keiner)
    /// Lautschrift je Laut, wenn Swift sie vorgibt (englische Wörter); leer: deutsche Regeln
    std::vector<std::string> ipa;

    int count() const { return int(code.size()); }

    static bool vowel(int c) { return c >= MK_PHON_A && c <= MK_PHON_SCHWA; }

    void index() {
        words.clear();
        syllables.clear();
        syllableVowel.clear();
        const int n = count();
        for (int i = 0; i < n; ++i)
            if ((flag[size_t(i)] & MK_PHON_WORD) || (i == 0 && code[0] != MK_PHON_PAUSE)) words.push_back(i);
        if (words.empty() && n > 0) words.push_back(0);
        // Silben: ein Konsonant zwischen zwei Vokalen gehört zur nächsten Silbe, bei mehreren bleibt der erste
        // hinten; ein Wortanfang beginnt immer eine neue Silbe; Doppellaute bleiben eine Silbe
        int prev = -1;
        for (int i = 0; i < n; ++i) {
            if (!vowel(code[size_t(i)])) continue;
            if (prev >= 0 && prev == i - 1 && (flag[size_t(prev)] & MK_PHON_GLIDE)) {
                prev = i;
                continue;
            }
            int start;
            if (prev < 0) {
                start = 0;
            } else {
                start = -1;
                for (int k = prev + 1; k <= i; ++k)
                    if ((flag[size_t(k)] & MK_PHON_WORD) || code[size_t(k)] == MK_PHON_PAUSE) start = k;
                if (start >= 0 && code[size_t(start)] == MK_PHON_PAUSE) start += 1;
                if (start < 0) start = i - prev - 1 <= 1 ? prev + 1 : prev + 2;
            }
            syllables.push_back(start);
            syllableVowel.push_back(i);
            prev = i;
        }
        if (syllables.empty() && n > 0) {
            syllables.push_back(0);
            syllableVowel.push_back(-1);
        }
        prosody();
        vocalTract();
    }

    // Sprechapparat (Quelle Mensch): Laute als Artikulationsziele mit Dauern nach Klatt – hier vorberechnet,
    // damit der Audio-Thread nur noch Gesten legt. vtId -1: Pause, -2: in den Vokal davor aufgegangen (vokalisches r).
    std::vector<int8_t> vtId;
    std::vector<uint8_t> vtGlide, vtStop;  // zweiter Teil eines Doppellautes · Knacklaut davor (Vokal am Wortanfang)
    std::vector<float> vtDur, vtStopDur;

    static int vtVowel(int c, bool lng, bool second) {
        switch (c) {
            case MK_PHON_A: return mk::vt::V_A;
            case MK_PHON_E: return mk::vt::V_E;
            case MK_PHON_EH: return mk::vt::V_EH;
            case MK_PHON_I: return second || !lng ? mk::vt::V_IH : mk::vt::V_I;
            case MK_PHON_O: return lng ? mk::vt::V_O : mk::vt::V_OH;
            case MK_PHON_OE: return lng ? mk::vt::V_OE : mk::vt::V_OEH;
            case MK_PHON_U: return second || !lng ? mk::vt::V_UH : mk::vt::V_U;
            case MK_PHON_UE: return second ? mk::vt::V_IH : mk::vt::V_Y;
            default: return mk::vt::V_SCHWA;
        }
    }
    static int vtConsonant(int c) {
        using namespace mk::vt;
        switch (c) {
            case MK_PHON_M: return C_M;
            case MK_PHON_N: return C_N;
            case MK_PHON_NG: return C_NG;
            case MK_PHON_L: return C_L;
            case MK_PHON_R: return C_R;
            case MK_PHON_J: return C_J;
            case MK_PHON_V: return C_V;
            case MK_PHON_Z: return C_Z;
            case MK_PHON_F: return C_F;
            case MK_PHON_S: return C_S;
            case MK_PHON_SCH: return C_SH;
            case MK_PHON_CH: return C_CH;
            case MK_PHON_X: return C_X;
            case MK_PHON_H: return C_H;
            case MK_PHON_B: return C_B;
            case MK_PHON_D: return C_D;
            case MK_PHON_G: return C_G;
            case MK_PHON_P: return C_P;
            case MK_PHON_T: return C_T;
            default: return C_K;
        }
    }

    void vocalTract() {
        const int n = count();
        vtId.assign(size_t(n), int8_t(-1));
        vtGlide.assign(size_t(n), 0);
        vtStop.assign(size_t(n), 0);
        vtDur.assign(size_t(n), 0.f);
        vtStopDur.assign(size_t(n), 0.f);
        for (int i = 0; i < n; ++i) {
            const int c = code[size_t(i)];
            const uint8_t f = flag[size_t(i)];
            if (c == MK_PHON_PAUSE) continue;
            const bool prevGlide = i > 0 && vowel(code[size_t(i - 1)]) && (flag[size_t(i - 1)] & MK_PHON_GLIDE);
            if (vowel(c)) {
                vtId[size_t(i)] = int8_t(vtVowel(c, f & MK_PHON_LONG, prevGlide));
                vtGlide[size_t(i)] = prevGlide;
                const bool wordStart = (f & MK_PHON_WORD) || i == 0 || code[size_t(i - 1)] == MK_PHON_PAUSE;
                vtStop[size_t(i)] = wordStart && !prevGlide;
                continue;
            }
            vtId[size_t(i)] = int8_t(vtConsonant(c));
            // r nach einem Vokal, vor einem Konsonanten oder am Wortende: vokalisiert zu [ɐ]
            if (c == MK_PHON_R && i > 0 && vowel(code[size_t(i - 1)]) && !(f & MK_PHON_WORD)) {
                const bool nextVowel = i + 1 < n && vowel(code[size_t(i + 1)]) && !(flag[size_t(i + 1)] & MK_PHON_WORD);
                if (!nextVowel) {
                    if (code[size_t(i - 1)] == MK_PHON_SCHWA) {
                        vtId[size_t(i - 1)] = int8_t(mk::vt::V_ER);
                        vtId[size_t(i)] = -2;
                    } else {
                        vtId[size_t(i)] = int8_t(mk::vt::V_ER);
                        vtGlide[size_t(i)] = 1;
                    }
                }
            }
        }
        // Dauern je Phrase (Komma, Punkt) nach Klatt
        std::vector<mk::vt::PlanSeg> segs;
        std::vector<int> src;  // Laut-Index je Eintrag (−1−i: Knacklaut vor Laut i)
        std::vector<uint8_t> wordEnd, longV;
        segs.reserve(size_t(n) * 2);
        auto flush = [&]() {
            if (segs.empty()) return;
            const int m = int(segs.size());
            std::unique_ptr<bool[]> weA(new bool[size_t(m)]), lvA(new bool[size_t(m)]);
            for (int k = 0; k < m; ++k) {
                weA[size_t(k)] = wordEnd[size_t(k)];
                lvA[size_t(k)] = longV[size_t(k)];
            }
            for (int k0 = 0; k0 < m; k0 += 256) mk::vt::klattDurations(&segs[size_t(k0)], std::min(256, m - k0), &weA[size_t(k0)], &lvA[size_t(k0)]);
            for (int k = 0; k < m; ++k) {
                const int s = src[size_t(k)];
                if (s >= 0) vtDur[size_t(s)] = float(segs[size_t(k)].dur);
                else vtStopDur[size_t(-1 - s)] = float(segs[size_t(k)].dur);
            }
            segs.clear();
            src.clear();
            wordEnd.clear();
            longV.clear();
        };
        for (int i = 0; i < n; ++i) {
            const int c = code[size_t(i)];
            const uint8_t f = flag[size_t(i)];
            if (c == MK_PHON_PAUSE) {
                if (!wordEnd.empty()) wordEnd.back() = 1;
                if (f & (MK_PHON_COMMA | MK_PHON_END)) flush();
                continue;
            }
            if ((f & MK_PHON_WORD) && !wordEnd.empty()) wordEnd.back() = 1;
            const int id = vtId[size_t(i)];
            if (id < 0) continue;
            if (vtStop[size_t(i)]) {
                mk::vt::PlanSeg q;
                q.id = mk::vt::C_Q;
                segs.push_back(q);
                src.push_back(-1 - i);
                wordEnd.push_back(0);
                longV.push_back(0);
            }
            mk::vt::PlanSeg s;
            s.id = id;
            s.stress = (f & MK_PHON_STRESS) ? 1 : 0;
            s.glideFrom = vtGlide[size_t(i)];
            segs.push_back(s);
            src.push_back(i);
            wordEnd.push_back(0);
            longV.push_back((f & MK_PHON_LONG) ? 1 : 0);
        }
        flush();
    }

    bool english(int i) const { return size_t(i) < ipa.size() && !ipa[size_t(i)].empty(); }

#if MK_CHIMERA
    // CHIMERA-Stimme: Pläne je Körper (Mann, Frau, Kind) für den ganzen Text und jedes Wort, dazu die
    // Silben fürs Singen. Gebaut im Hauptthread (mk_set_track_phonemes), freigegeben mit den Lautdaten.
    static constexpr int kBodies = 3;
    ChPlan *textPlan[kBodies] = {};
    std::vector<ChPlan *> wordPlan;  // words.size() × kBodies
    ChLyrics *lyrics = nullptr;

    PhonemeData() = default;
    PhonemeData(const PhonemeData &) = delete;
    PhonemeData &operator=(const PhonemeData &) = delete;
    ~PhonemeData() {
        for (ChPlan *p : textPlan) ch_plan_free(p);
        for (ChPlan *p : wordPlan) ch_plan_free(p);
        ch_lyrics_free(lyrics);
    }
    static void bodyMix(int b, double &female, double &child) {
        female = b == 1 ? 1.0 : 0.0;
        child = b == 2 ? 1.0 : 0.0;
    }
#endif

    /// Lautschrift eines deutschen Lautes (für CHIMERA); Doppellaute und ts/pf fasst der Aufrufer zusammen
    std::string germanIpa(int i) const {
        const int id = vtId[size_t(i)];
        if (id < 0) return std::string();
        return mk::vt::phoneDef(id).ipa;
    }

    struct Seg {
        std::string ipa;
        int stress = -1;  // −1: kein Vokal
        bool wordEnd = false;
        double length = 0;  // 0: wie berechnet
        bool unaspirated = false;
        bool vowel = false;
    };

    /// Laute i…b als CHIMERA-Segmente; `next` bekommt den Index nach dem verbrauchten Laut
    bool segAt(int i, int b, Seg &out, int &next) const {
        next = i + 1;
        const int c = code[size_t(i)];
        const uint8_t f = flag[size_t(i)];
        if (c == MK_PHON_PAUSE) return false;
        out = Seg();
        if (english(i)) {
            if (ipa[size_t(i)] == "-") return false;  // gehört zum Laut davor (Doppellaut, tʃ)
            out.ipa = ipa[size_t(i)];
            out.vowel = vowel(c);
            if (out.vowel) out.stress = (f & MK_PHON_STRESS) ? 1 : 0;
            return true;
        }
        const int id = vtId[size_t(i)];
        if (id < 0) return false;
        out.ipa = germanIpa(i);
        out.vowel = mk::vt::isVowelPhone(id);
        if (out.vowel) {
            out.stress = (f & MK_PHON_STRESS) ? 1 : 0;
            if ((f & MK_PHON_GLIDE) && i + 1 < b && vowel(code[size_t(i + 1)]) && !english(i + 1)) {
                const int c2 = code[size_t(i + 1)];
                if (c == MK_PHON_A && c2 == MK_PHON_I) out.ipa = "aɪ";
                else if (c == MK_PHON_A && c2 == MK_PHON_U) out.ipa = "aʊ";
                else if (c == MK_PHON_O && c2 == MK_PHON_UE) out.ipa = "ɔɪ";
                else return true;
                next = i + 2;
                return true;
            }
            if ((f & MK_PHON_LONG) && id != mk::vt::V_SCHWA && id != mk::vt::V_ER) out.length = 1.3;
            return true;
        }
        // Affrikaten zusammenfassen: ts (z, tz), pf
        const bool sameWord = i + 1 < b && !(flag[size_t(i + 1)] & MK_PHON_WORD) && !english(i + 1);
        if (sameWord && c == MK_PHON_T && code[size_t(i + 1)] == MK_PHON_S) {
            out.ipa = "ts";
            next = i + 2;
        } else if (sameWord && c == MK_PHON_P && code[size_t(i + 1)] == MK_PHON_F) {
            out.ipa = "pf";
            next = i + 2;
        }
        return true;
    }

    static void jsonStr(std::string &j, const std::string &s) {
        j += '"';
        for (char ch : s) {
            if (ch == '"' || ch == '\\') j += '\\';
            j += ch;
        }
        j += '"';
    }
    static void jsonSeg(std::string &j, const Seg &s) {
        j += "{\"ipa\":";
        jsonStr(j, s.ipa);
        if (s.stress >= 0) j += ",\"stress\":" + std::to_string(s.stress);
        if (s.wordEnd) j += ",\"wordEnd\":true";
        if (s.length > 0) j += ",\"length\":" + std::to_string(s.length);
        if (s.unaspirated) j += ",\"aspirated\":false";
        j += "}";
    }

    /// Phrasen der Laute a…b als JSON für ch_plan_new; zählt englische und deutsche Wörter
    std::string phrasesJson(int a, int b, bool flat, int &englishWords, int &germanWords) const {
        std::string j = "[";
        std::vector<Seg> segs;
        bool firstPhrase = true;
        auto flush = [&](const char *intonation, double pause) {
            if (segs.empty()) return;
            segs.back().wordEnd = true;
            if (!firstPhrase) j += ",";
            firstPhrase = false;
            j += "{\"segments\":[";
            for (size_t k = 0; k < segs.size(); ++k) {
                if (k) j += ",";
                jsonSeg(j, segs[k]);
            }
            j += "],\"intonation\":\"";
            j += flat ? "flat" : intonation;
            j += "\",\"pause\":" + std::to_string(pause) + "}";
            segs.clear();
        };
        for (int i = a; i < b;) {
            const int c = code[size_t(i)];
            const uint8_t f = flag[size_t(i)];
            if (c == MK_PHON_PAUSE) {
                if (!segs.empty()) segs.back().wordEnd = true;
                if (f & MK_PHON_QUESTION) flush("question", 0.35);
                else if (f & MK_PHON_END) flush("statement", 0.35);
                else if (f & MK_PHON_COMMA) flush("flat", 0.2);
                ++i;
                continue;
            }
            if ((f & MK_PHON_WORD) || i == a) {
                if (!segs.empty()) segs.back().wordEnd = true;
                if (english(i)) ++englishWords;
                else ++germanWords;
            }
            // Vokal am deutschen Wortanfang: Knacklaut davor
            if (!english(i) && size_t(i) < vtStop.size() && vtStop[size_t(i)]) {
                Seg q;
                q.ipa = "ʔ";
                segs.push_back(q);
            }
            Seg s;
            int next;
            if (segAt(i, b, s, next)) {
                if (!segs.empty() && segs.back().ipa == "ʃ" && (s.ipa == "p" || s.ipa == "t" || s.ipa == "k")) s.unaspirated = true;
                segs.push_back(s);
            }
            i = next;
        }
        flush("statement", 0.35);
        j += "]";
        return j;
    }

    /// Silben fürs Singen als JSON für ch_lyrics_new (eine je Eintrag in `syllables`)
    std::string lyricsJson() const {
        const int n = count();
        std::string j = "[";
        for (size_t s = 0; s < syllables.size(); ++s) {
            const int a = syllables[s], b = s + 1 < syllables.size() ? syllables[s + 1] : n, v = syllableVowel[s];
            std::vector<Seg> onset, coda;
            Seg nucleus;
            nucleus.ipa = "ə";
            bool phraseEnd = false;
            int i = a;
            while (i < b) {
                if (code[size_t(i)] == MK_PHON_PAUSE) {
                    if (flag[size_t(i)] & (MK_PHON_COMMA | MK_PHON_END)) phraseEnd = true;
                    ++i;
                    continue;
                }
                Seg g;
                int next;
                const bool ok = segAt(i, b, g, next);
                if (ok && i == v) {
                    nucleus = g;
                } else if (ok && !g.vowel) {
                    (v >= 0 && i > v ? coda : onset).push_back(g);
                }  // vokalisches r im Auslaut fällt beim Singen weg
                i = next;
            }
            if (b < n && code[size_t(b)] == MK_PHON_PAUSE && (flag[size_t(b)] & (MK_PHON_COMMA | MK_PHON_END))) phraseEnd = true;
            const bool wordEnd = b >= n || (flag[size_t(b)] & MK_PHON_WORD) || code[size_t(b)] == MK_PHON_PAUSE || phraseEnd;
            if (s) j += ",";
            j += "{\"text\":\"\",\"onset\":[";
            for (size_t k = 0; k < onset.size(); ++k) {
                if (k) j += ",";
                jsonSeg(j, onset[k]);
            }
            j += "],\"nucleus\":{\"ipa\":";
            jsonStr(j, nucleus.ipa);
            j += "},\"coda\":[";
            for (size_t k = 0; k < coda.size(); ++k) {
                if (k) j += ",";
                jsonSeg(j, coda[k]);
            }
            j += "],\"wordEnd\":";
            j += wordEnd ? "true" : "false";
            j += ",\"phraseEnd\":";
            j += phraseEnd ? "true" : "false";
            j += "}";
        }
        j += "]";
        return j;
    }

    /// CHIMERA-Pläne bauen (Hauptthread, nach index())
    void buildChimera() {
#if MK_CHIMERA
        ch_init();
        int en = 0, de = 0;
        const std::string all = phrasesJson(0, count(), false, en, de);
        const int english = en > de ? 1 : 0;
        for (int b = 0; b < kBodies; ++b) {
            double fe, ch;
            bodyMix(b, fe, ch);
            textPlan[b] = ch_plan_new(all.c_str(), fe, ch, english);
        }
        wordPlan.assign(words.size() * kBodies, nullptr);
        for (size_t w = 0; w < words.size(); ++w) {
            const int a = words[w], e = w + 1 < words.size() ? words[w + 1] : count();
            int we = 0, wd = 0;
            const std::string js = phrasesJson(a, e, true, we, wd);
            for (int b = 0; b < kBodies; ++b) {
                double fe, ch;
                bodyMix(b, fe, ch);
                wordPlan[w * kBodies + size_t(b)] = ch_plan_new(js.c_str(), fe, ch, we > wd ? 1 : 0);
            }
        }
        lyrics = ch_lyrics_new(lyricsJson().c_str());
#endif
    }

    // Sprachmelodie je Laut in Halbtönen (Anfang und Ende des Lautes, bei voller Sprachmelodie) und Dehnung am
    // Phrasenende. Eine Phrase endet an Komma, Punkt oder Fragezeichen.
    std::vector<float> pitchA, pitchB;
    std::vector<uint8_t> phraseFinal;

    void prosody() {
        const int n = count();
        pitchA.assign(size_t(n), 0.f);
        pitchB.assign(size_t(n), 0.f);
        phraseFinal.assign(size_t(n), 0);
        int start = 0;
        for (int i = 0; i <= n; ++i) {
            if (i < n && !(code[size_t(i)] == MK_PHON_PAUSE && (flag[size_t(i)] & (MK_PHON_COMMA | MK_PHON_END)))) continue;
            phrase(start, i, i < n ? flag[size_t(i)] : uint8_t(MK_PHON_END));
            start = i + 1;
        }
    }

    void phrase(int a, int b, uint8_t endFlag) {
        std::vector<int> vs;
        for (int k = a; k < b; ++k)
            if (vowel(code[size_t(k)])) vs.push_back(k);
        if (vs.empty()) return;
        // Vokale je Wort (Doppellaut = einer), für die Stärke der Betonung
        std::vector<int> wordOf(size_t(b - a), 0), vowelsInWord;
        int w = -1;
        for (int k = a; k < b; ++k) {
            if (k == a || (flag[size_t(k)] & MK_PHON_WORD)) {
                ++w;
                vowelsInWord.push_back(0);
            }
            wordOf[size_t(k - a)] = w;
            const bool glided = k > a && vowel(code[size_t(k - 1)]) && (flag[size_t(k - 1)] & MK_PHON_GLIDE);
            if (vowel(code[size_t(k)]) && !glided) ++vowelsInWord[size_t(w)];
        }
        // Hauptakzent: letzte betonte Silbe der Phrase
        int nucleus = vs.back();
        for (int k : vs)
            if (flag[size_t(k)] & MK_PHON_STRESS) nucleus = k;
        const bool question = endFlag & MK_PHON_QUESTION, end = endFlag & MK_PHON_END;
        const int last = vs.back();
        for (size_t j = 0; j < vs.size(); ++j) {
            const int k = vs[j];
            const float progress = vs.size() > 1 ? float(j) / float(vs.size() - 1) : 0.f;
            float v = -2.f * progress;  // die Stimme sinkt im Lauf der Phrase
            float fall = 0.f;
            if (flag[size_t(k)] & MK_PHON_STRESS) {
                if (k == nucleus) v += 3.5f;
                else v += vowelsInWord[size_t(wordOf[size_t(k - a)])] >= 2 ? 2.2f : 1.f;
                fall = -0.8f;
            }
            pitchA[size_t(k)] = v;
            pitchB[size_t(k)] = v + fall;
        }
        // Phrasenende: fallen beim Punkt, steigen bei der Frage, leicht steigen beim Komma
        float &endB = pitchB[size_t(last)];
        if (question) endB = pitchA[size_t(last)] + 6.f;
        else if (end) endB = pitchA[size_t(last)] - (last == nucleus ? 5.5f : 2.5f);
        else endB = pitchA[size_t(last)] + 1.5f;
        if (last > a && vowel(code[size_t(last - 1)]) && (flag[size_t(last - 1)] & MK_PHON_GLIDE)) {
            // Doppellaut am Ende: der Verlauf beginnt im ersten Teil
            pitchB[size_t(last - 1)] = 0.5f * (pitchA[size_t(last - 1)] + endB);
            pitchA[size_t(last)] = pitchB[size_t(last - 1)];
        }
        // Konsonanten fahren auf der Höhe des folgenden Vokals, die letzten auf dem Ende des letzten
        float carry = pitchB[size_t(last)];
        for (int k = b - 1; k >= a; --k) {
            if (vowel(code[size_t(k)])) {
                carry = pitchA[size_t(k)];
                continue;
            }
            pitchA[size_t(k)] = pitchB[size_t(k)] = carry;
        }
        // letzte Silbe wird gedehnt
        int from = last;
        while (from > a && !vowel(code[size_t(from - 1)]) && code[size_t(from - 1)] != MK_PHON_PAUSE && last - from < 1) --from;
        for (int k = from; k < b; ++k) phraseFinal[size_t(k)] = 1;
    }
};

struct RoboSynth {
    static constexpr int kOsc = 4;
    enum Type : uint8_t { Pause, Vowel, Sonorant, Fric, VFric, Stop, VStop, Aspirate };
    struct Phon {
        Type type;
        float f1, f2, f3;   // Formanten (Hz)
        float voice;        // Stimm-Anteil
        float noise;        // Reibe-Rauschen
        float nf;           // Mitte des Rauschens (Hz)
        float nq;           // Breite (k des Bandpasses)
        float ms;           // Grunddauer
    };
    static const Phon &table(int code) {
        static const Phon t[MK_PHON_COUNT] = {
            {Pause, 500, 1500, 2500, 0, 0, 1000, 1, 40},
            {Vowel, 730, 1250, 2500, 1, 0, 1000, 1, 95},     // A
            {Vowel, 400, 2050, 2700, 1, 0, 1000, 1, 95},     // E
            {Vowel, 580, 1800, 2550, 1, 0, 1000, 1, 90},     // Ä
            {Vowel, 280, 2250, 2950, 1, 0, 1000, 1, 85},     // I
            {Vowel, 460, 820, 2500, 1, 0, 1000, 1, 95},      // O
            {Vowel, 400, 1500, 2300, 1, 0, 1000, 1, 95},     // Ö
            {Vowel, 320, 780, 2300, 1, 0, 1000, 1, 90},      // U
            {Vowel, 280, 1650, 2200, 1, 0, 1000, 1, 90},     // Ü
            {Vowel, 500, 1450, 2500, 0.8f, 0, 1000, 1, 55},  // Schwa
            {Sonorant, 270, 1000, 2200, 0.55f, 0, 1000, 1, 70},  // M
            {Sonorant, 270, 1550, 2550, 0.55f, 0, 1000, 1, 65},  // N
            {Sonorant, 270, 2000, 2600, 0.55f, 0, 1000, 1, 75},  // NG
            {Sonorant, 360, 1150, 2750, 0.75f, 0, 1000, 1, 60},  // L
            {Sonorant, 480, 1300, 2300, 0.65f, 0.12f, 1100, 0.9f, 55},  // R
            {Sonorant, 280, 2200, 3000, 0.75f, 0, 1000, 1, 55},  // J
            {VFric, 300, 1300, 2400, 0.55f, 0.3f, 4000, 0.9f, 65},     // W
            {VFric, 300, 1600, 2600, 0.45f, 0.45f, 6200, 0.35f, 80},   // stimmhaftes S
            {Fric, 400, 1300, 2500, 0, 0.45f, 5000, 1.2f, 90},         // F
            {Fric, 400, 1600, 2600, 0, 0.75f, 6800, 0.3f, 105},        // S
            {Fric, 400, 1800, 2400, 0, 0.8f, 2900, 0.45f, 105},        // Sch
            {Fric, 300, 2200, 2900, 0, 0.6f, 4400, 0.4f, 90},          // ch (ich)
            {Fric, 450, 1000, 2400, 0, 0.55f, 1300, 0.5f, 90},         // ch (ach)
            {Aspirate, 500, 1500, 2500, 0, 0.45f, 1500, 1.5f, 60},     // H
            {VStop, 300, 900, 2200, 0.3f, 0.5f, 900, 1.2f, 70},        // B
            {VStop, 300, 1700, 2600, 0.3f, 0.5f, 3500, 0.8f, 70},      // D
            {VStop, 300, 2000, 2500, 0.3f, 0.5f, 1900, 0.7f, 75},      // G
            {Stop, 400, 900, 2200, 0, 0.6f, 900, 1.2f, 90},            // P
            {Stop, 400, 1700, 2600, 0, 0.7f, 4000, 0.8f, 85},          // T
            {Stop, 400, 2000, 2500, 0, 0.65f, 2000, 0.7f, 95},         // K
        };
        return t[std::min(MK_PHON_COUNT - 1, std::max(0, code))];
    }

    // Lautstärke der Vokale (offene Vokale sind lauter)
    static float vowelAmp(int c) {
        switch (c) {
            case MK_PHON_A: return 1.f;
            case MK_PHON_E: return 0.88f;
            case MK_PHON_EH: return 0.95f;
            case MK_PHON_I: return 0.78f;
            case MK_PHON_O: return 0.95f;
            case MK_PHON_OE: return 0.85f;
            case MK_PHON_U: return 0.8f;
            case MK_PHON_UE: return 0.78f;
            default: return 0.7f;  // Schwa
        }
    }
    static bool nasal(int c) { return c == MK_PHON_M || c == MK_PHON_N || c == MK_PHON_NG; }

    float param[MK_RB_COUNT];
    const PhonemeData *data = nullptr;

    int mode = 0, voiceSource = 0, chord = 0, octave = 0;
    float speed = 1.f, formant = 1.f, intonation = 0.5f, smooth = 0.5f, lofi = 0.f, ring = 0.f, vibrato = 0.f;
    float jitter = 0.f, breath = 0.1f, bright = 9000.f, rCoef = 0.999f, gateRows = 0.f, glideCoef = 0.f;
    float sr = 48000.f;

    // Sprechen
    bool speaking = false;
    int pos = 0, segEnd = 0, holdVowel = -1, nextWord = 0, nextSyllable = 0;
    double t = 0, dur = 1, gate = 0;
    float fade = 0.f, vel = 1.f, note = 48.f, f0 = 130.f, f0Cur = 130.f;

    // Formanten wandern in einer festen Übergangszeit von Laut zu Laut und bleiben dann stehen –
    // so verschwimmen die Laute nicht ineinander. 0–2: F1–F3, 3: Rauschmitte, 4: Rauschbreite, 5: Bandbreite
    static constexpr int kTr = 6;
    float cur[kTr] = {500.f, 1500.f, 2500.f, 3000.f, 1.f, 1.f}, from[kTr] = {}, goal[kTr] = {500.f, 1500.f, 2500.f, 3000.f, 1.f, 1.f};
    float ramp = 1.f, rampInc = 1.f;
    float V = 0.f, N = 0.f, ASP = 0.f, pitchCur = 0.f;
    double ph[kOsc] = {};
    float ratios[kOsc] = {1.f, 1.f, 1.f, 1.f};
    int oscCount = 1;
    float lastVoiced = 0.f;
    float vibPh = 0.f, ringPh = 0.f, jit = 0.f, jitTarget = 0.f, glottLp = 0.f;
    float periodJit = 1.f, shimmer = 1.f;  // Mensch: jede Schwingung etwas anders
    Svf fl1, fl2, fl3, fl4, fl5;  // Formanten in Reihe (wie ein Vokaltrakt)
    BandPass fn;
    Svf lp;
    Crusher crusher;
    MiniRng rng;
    int ctl = 0;
    float g1 = 0.1f, g2 = 0.2f, g3 = 0.3f, g4 = 0.4f, g5 = 0.5f, gn = 0.3f, k1 = 0.3f, k2 = 0.1f, k3 = 0.06f;
    float vCoef = 0.99f, nCoef = 0.99f, pitchCoef = 0.999f;

    static constexpr uint32_t varyMask = (1u << MK_RB_FORMANT) | (1u << MK_RB_INTONATION) | (1u << MK_RB_JITTER);

    // Quelle Mensch: physikalischer Sprechapparat (Lunge, Stimmlippen, Vokaltrakt), erst angelegt, wenn gewählt
    std::unique_ptr<mk::vt::HumanVoice> hv;
    int hvBody = -1;
    float hvSr = 0.f, glideTime = 0.f;
    double hvUntil = 0, hvCut = 0;
    bool human = false;
    std::vector<mk::vt::PlanSeg> planBuf;

    RoboSynth() {
        for (int p = 0; p < MK_RB_COUNT; ++p) param[p] = mk_gen_param_default(MK_GEN_ROBO, p);
        planBuf.reserve(512);
    }
    void source(const SampleData *) {}
#if MK_CHIMERA
    ~RoboSynth() {
        if (cv) ch_voice_free(cv);
    }
    RoboSynth(const RoboSynth &) = delete;
    RoboSynth &operator=(const RoboSynth &) = delete;
#endif

    bool active() const {
#if MK_CHIMERA
        if (human && cv && (ch_voice_clock(cv) < cvUntil || cvPos < 64)) return true;
#endif
        return speaking || fade > 0.0001f || (human && hv && hv->clock < hvUntil);
    }
    void kill() {
#if MK_CHIMERA
        if (cv) {
            ch_voice_stop(cv);
            ch_voice_forget_lyrics(cv);
        }
        cvUntil = cvCut = 0;
        cvMidi = -1;
        cvPos = 64;
#endif
        if (hv) {
            hv->score.clear();
            hv->setGate(0);
            hv->gate = 0;
            hv->reset();
        }
        hvUntil = hvCut = 0;
        speaking = false;
        fade = 0.f;
        nextWord = nextSyllable = 0;
        fl1.clear();
        fl2.clear();
        fl3.clear();
        fl4.clear();
        fl5.clear();
        fn.clear();
        lp.clear();
    }

    void update(float sampleRate) {
        sr = sampleRate;
        auto m = [this](int p) { return mk_map_gen_param(MK_GEN_ROBO, p, param[p]); };
        mode = int(m(MK_RB_MODE));
        speed = m(MK_RB_SPEED);
        formant = std::exp2(m(MK_RB_FORMANT) * 0.6f);
        voiceSource = int(m(MK_RB_SOURCE));
        intonation = param[MK_RB_INTONATION];
        smooth = param[MK_RB_SMOOTH];
        lofi = param[MK_RB_LOFI];
        ring = param[MK_RB_RING];
        vibrato = param[MK_RB_VIBRATO];
        jitter = param[MK_RB_JITTER];
        breath = param[MK_RB_BREATH];
        bright = m(MK_RB_BRIGHT);
        rCoef = decayCoef(m(MK_RB_RELEASE), sr);
        chord = int(m(MK_RB_CHORD));
        octave = int(m(MK_RB_OCTAVE));
        gateRows = m(MK_RB_LENGTH);
        const float glide = m(MK_RB_GLIDE);
        glideTime = glide;
        glideCoef = glide > 0.f ? std::exp(-1.f / (glide * 0.3f * sr)) : 0.f;
        vCoef = std::exp(-1.f / (0.006f * sr));
        nCoef = std::exp(-1.f / (0.0025f * sr));
        pitchCoef = std::exp(-1.f / (0.04f / speed * sr));
        int idx[6];
        oscCount = std::min(kOsc, PolySynth::chordNotes(chord, 0, idx));
        for (int i = 0; i < oscCount; ++i) ratios[i] = std::exp2(float(idx[i]) / 12.f);
        human = voiceSource == 2;
#if MK_CHIMERA
        if (human) updateChimera();
        if (false) {
#else
        if (human) {
#endif
            // Formant wählt den Körper: Mann, Frau, Kind (eigene Atemwege, darum neu anlegen)
            const int body = formant < 1.1f ? 0 : (formant < 1.32f ? 1 : 2);
            if (!hv || body != hvBody || hvSr != sr) {
                hv = std::make_unique<mk::vt::HumanVoice>(double(sr), body == 0   ? mk::vt::BODY_MALE
                                                                      : body == 1 ? mk::vt::BODY_FEMALE
                                                                                  : mk::vt::BODY_CHILD);
                hvBody = body;
                hvSr = sr;
                hvUntil = hvCut = 0;
            }
            mk::vt::VoiceSource &s = hv->source;
            s.breathiness = std::clamp(0.05 + double(breath) * 0.9, 0.0, 1.0);
            s.roughness = 0.08 + double(jitter) * 0.8;
            s.vibratoDepth = double(vibrato) * 60.0;  // Cent
            s.glide = glideTime > 0.f ? double(glideTime) * 0.3 : 0.02;
            hv->applySource();
        }
    }

#if MK_CHIMERA
    // Quelle Mensch über die CHIMERA-Stimme (Rust): Sprache aus vorgeplanten Gesten, Silben über den Sänger
    ChVoice *cv = nullptr;
    int cvBody = -1;
    float cvSr = 0.f;
    double cvUntil = 0, cvCut = 0, cvMidi = -1;
    float cvBuf[64] = {};
    int cvPos = 64;

    void updateChimera() {
        const int body = formant < 1.1f ? 0 : (formant < 1.32f ? 1 : 2);
        if (!cv || body != cvBody || cvSr != sr) {
            // neuer Körper = neue Atemwege (alloziert; nur beim Umschalten)
            if (cv) ch_voice_free(cv);
            double fe, ch;
            PhonemeData::bodyMix(body, fe, ch);
            cv = ch_voice_new(double(sr), fe, ch);
            cvBody = body;
            cvSr = sr;
            cvUntil = cvCut = 0;
            cvMidi = -1;
            cvPos = 64;
        }
        if (cv)
            ch_voice_set_source(cv, f0, 0.05 + double(breath) * 0.9, 0.08 + double(jitter) * 0.8, double(vibrato) * 70.0,
                                7.2 * (0.6 + 0.4 * double(vel)), glideTime > 0.f ? double(glideTime) * 0.3 : 0.03);
    }

    void triggerChimera(float pitch) {
        const double midi = 48.0 + double(pitch) + 12.0 * octave;
        updateChimera();
        if (!cv) return;
        const double now = ch_voice_clock(cv);
        if (mode == 2) {  // Silbe: der Vokal hält, bis die Note endet
            if (!data->lyrics) return;
            ch_voice_note_on(cv, data->lyrics, size_t(std::max(0, curUnit)), midi, double(vel) * 127.0);
            cvMidi = midi;
            cvUntil = 1e18;
            cvCut = gateRows > 0.f ? now + gate / double(sr) : 0.0;
            return;
        }
        const ChPlan *plan = nullptr;
        if (mode == 0) plan = data->textPlan[cvBody];
        else if (size_t(curUnit) * PhonemeData::kBodies < data->wordPlan.size())
            plan = data->wordPlan[size_t(curUnit) * PhonemeData::kBodies + size_t(cvBody)];
        if (!plan) return;
        // Sprachmelodie: 0,5 = wie CHIMERA sie plant
        const double end = ch_voice_schedule(cv, plan, f0, double(intonation) * 2.0, 1.0 / std::max(0.25, double(speed)),
                                             0.62 + 0.4 * double(vel));
        cvMidi = -1;
        cvUntil = end + 0.5;
        cvCut = gateRows > 0.f ? now + gate / double(sr) : 0.0;
    }

    inline void tickChimera(float &outL, float &outR) {
        const double now = ch_voice_clock(cv);
        if (cvCut > 0 && now >= cvCut) {
            cvCut = 0;
            if (cvMidi >= 0) ch_voice_note_off(cv, cvMidi);
            else ch_voice_stop(cv);
            cvMidi = -1;
            cvUntil = now + 0.5;
        }
        if (now >= cvUntil && cvPos >= 64) {
            outL = outR = 0.f;
            return;
        }
        if (cvPos >= 64) {
            ch_voice_render(cv, cvBuf, 64);
            cvPos = 0;
        }
        // tiefe Stimmen schwingen seltener und sind physikalisch leiser: angleichen
        const float comp = clampf(std::pow(140.f / std::max(40.f, f0), 0.8f), 0.6f, 3.f);
        float out = cvBuf[cvPos++] * 1.25f * comp;
        if (ring > 0.f) {
            ringPh += 50.f / sr;
            if (ringPh >= 1.f) ringPh -= 1.f;
            out *= 1.f - ring + ring * 1.6f * std::sin(kTwoPi * ringPh);
        }
        out = lp.lp(out, svfG(bright, sr), svfK(0.1f));
        float r = out;
        crusher.process(out, r, lofi);
        outL = out;
        outR = r;
    }
#endif
    int curUnit = 0;

    /// Quelle Mensch: Laute pos…segEnd als Gesten in die Partitur legen
    void planHuman() {
        using namespace mk::vt;
        HumanVoice &v = *hv;
        v.score.clear();
        v.source.f0 = f0;
        v.source.pressure = 7.2 * (0.55 + 0.45 * double(vel));
        v.applySource();
        const double rate = std::max(0.25, double(speed));
        double t0 = v.clock - 0.045, lastEnd = v.clock;
        planBuf.clear();
        int holdIdx = -1;
        const double gateSec = std::min(3.0, gate / double(sr));
        auto flushPhrase = [&]() {
            if (planBuf.empty()) return;
            PlanOptions o;
            o.t0 = t0;
            o.rate = rate;
            o.f0 = f0;
            o.pitchGestures = mode != 2 && intonation > 0.f;
            o.intonation = double(intonation) * 1.4;
            if (holdIdx >= 0) {  // Silbe: der Vokal hält, solange die Note klingt
                double sum = 0;
                for (const PlanSeg &p : planBuf) sum += p.dur;
                const double extra = gateSec - sum / rate - 0.06;
                if (extra > 0) planBuf[size_t(holdIdx)].dur += extra * rate;
            }
            lastEnd = planPhrase(planBuf.data(), int(planBuf.size()), o, v.score);
            t0 = lastEnd;
            planBuf.clear();
            holdIdx = -1;
        };
        for (int i = pos; i < segEnd; ++i) {
            const int c = data->code[size_t(i)];
            const uint8_t f = data->flag[size_t(i)];
            if (c == MK_PHON_PAUSE) {
                if (f & (MK_PHON_COMMA | MK_PHON_END)) {
                    flushPhrase();
                    t0 = lastEnd + ((f & MK_PHON_END) ? 0.32 : 0.19) / rate - 0.04;
                }
                continue;
            }
            const int id = data->vtId[size_t(i)];
            if (id < 0 || planBuf.size() >= 250) continue;
            const double pa = data->pitchA[size_t(i)], pb = data->pitchB[size_t(i)];
            if (data->vtStop[size_t(i)]) {
                PlanSeg q;
                q.id = C_Q;
                q.dur = data->vtStopDur[size_t(i)];
                q.pitchA = q.pitchB = pa;
                planBuf.push_back(q);
            }
            PlanSeg s;
            s.id = id;
            s.dur = data->vtDur[size_t(i)];
            s.stress = (f & MK_PHON_STRESS) ? 1 : 0;
            s.glideFrom = data->vtGlide[size_t(i)];
            s.pitchA = pa;
            s.pitchB = pb;
            if (id == V_ER && s.glideFrom && i > 0) s.pitchA = s.pitchB = data->pitchB[size_t(i - 1)];
            if (i == holdVowel) holdIdx = int(planBuf.size());
            planBuf.push_back(s);
        }
        flushPhrase();
        hvUntil = lastEnd + 0.4;
        // Notenlänge schneidet ab (außer beim gehaltenen Silben-Vokal)
        hvCut = holdVowel < 0 && gateRows > 0.f ? v.clock + gate / double(sr) : 0.0;
    }

    inline void tickHuman(float &outL, float &outR) {
        mk::vt::HumanVoice &v = *hv;
        if (hvCut > 0 && v.clock >= hvCut) {
            hvCut = 0;
            v.score.clear();
            v.setGate(0);
            hvUntil = std::min(hvUntil, v.clock + 0.3);
        }
        if (v.clock >= hvUntil && std::fabs(v.out) < 1e-5) {
            outL = outR = 0.f;
            return;
        }
        // tiefe Stimmen schwingen seltener und sind physikalisch leiser: angleichen
        const float comp = clampf(std::pow(140.f / float(v.f0), 0.8f), 0.6f, 3.f);
        float out = float(v.tick()) * 1.25f * comp;
        if (ring > 0.f) {
            ringPh += 50.f / sr;
            if (ringPh >= 1.f) ringPh -= 1.f;
            out *= 1.f - ring + ring * 1.6f * std::sin(kTwoPi * ringPh);
        }
        out = lp.lp(out, svfG(bright, sr), svfK(0.1f));
        float r = out;
        crusher.process(out, r, lofi);
        outL = out;
        outR = r;
    }

    static bool consonant(int c) { return c != MK_PHON_PAUSE && !PhonemeData::vowel(c); }

    double phonemeLength(int i) const {
        const int c = data->code[size_t(i)];
        const uint8_t f = data->flag[size_t(i)];
        float ms = table(c).ms;
        if (c == MK_PHON_PAUSE) ms = (f & MK_PHON_END) ? 320.f : ((f & MK_PHON_COMMA) ? 190.f : 35.f);
        const bool final = size_t(i) < data->phraseFinal.size() && data->phraseFinal[size_t(i)];
        if (PhonemeData::vowel(c)) {
            if (f & MK_PHON_LONG) ms *= 1.6f;
            if (f & MK_PHON_STRESS) ms *= 1.15f;
            else if (c != MK_PHON_SCHWA && !(f & MK_PHON_LONG)) ms *= 0.85f;
            if (f & MK_PHON_GLIDE) ms *= 0.6f;
            if (final) ms *= 1.35f;
        } else if (consonant(c)) {
            // Konsonanten in Häufungen werden kürzer
            const bool before = i > 0 && consonant(data->code[size_t(i - 1)]) && !(f & MK_PHON_WORD);
            const bool after = i + 1 < data->count() && consonant(data->code[size_t(i + 1)]) &&
                               !(data->flag[size_t(i + 1)] & MK_PHON_WORD);
            if (before || after) ms *= 0.78f;
            if (final) ms *= 1.15f;
        }
        return std::max(1.0, double(ms) * 0.001 * double(sr) / double(speed));
    }

    void startPhoneme() {
        t = 0;
        dur = phonemeLength(pos);
    }

    void trigger(float velocity, float pitch, double samplesPerRow, double maxHold = 1e18) {
        if (!data || data->count() == 0) return;
        const bool legato = speaking && glideCoef > 0.f;
        note = 48.f + pitch + 12.f * float(octave);
        f0 = mtof(note);
        if (!legato) f0Cur = f0;
        vel = 0.35f + 0.65f * clampf(velocity, 0.f, 1.f);
        gate = NoteSetup::gate(gateRows, samplesPerRow, maxHold);
        const int n = data->count();
        holdVowel = -1;
        switch (mode) {
            case 1: {  // Wort für Wort
                const int w = nextWord % int(data->words.size());
                nextWord = (w + 1) % int(data->words.size());
                curUnit = w;
                pos = data->words[size_t(w)];
                segEnd = size_t(w + 1) < data->words.size() ? data->words[size_t(w + 1)] : n;
                break;
            }
            case 2: {  // Silbe für Silbe: der Vokal hält, solange die Note klingt
                const int s = nextSyllable % int(data->syllables.size());
                nextSyllable = (s + 1) % int(data->syllables.size());
                curUnit = s;
                pos = data->syllables[size_t(s)];
                segEnd = size_t(s + 1) < data->syllables.size() ? data->syllables[size_t(s + 1)] : n;
                holdVowel = data->syllableVowel[size_t(s)];
                // bei Doppellauten hält der zweite Teil
                if (holdVowel >= 0 && holdVowel + 1 < segEnd && (data->flag[size_t(holdVowel)] & MK_PHON_GLIDE)) ++holdVowel;
                break;
            }
            case 3: {  // Zufallswort
                const int w = std::min(int(data->words.size()) - 1, int(rng.uniform() * float(data->words.size())));
                curUnit = w;
                pos = data->words[size_t(w)];
                segEnd = size_t(w + 1) < data->words.size() ? data->words[size_t(w + 1)] : n;
                break;
            }
            default:
                pos = 0;
                segEnd = n;
                break;
        }
        // Pausen am Anfang überspringen
        while (pos < segEnd - 1 && data->code[size_t(pos)] == MK_PHON_PAUSE) ++pos;
#if MK_CHIMERA
        if (human && cv) {
            speaking = false;
            fade = 0.f;
            triggerChimera(pitch);
            return;
        }
#endif
        if (human && hv && data->vtId.size() == size_t(n)) {
            speaking = false;
            fade = 0.f;
            planHuman();
            return;
        }
        if (!speaking && fade <= 0.0001f) {
            // aus der Stille: gleich am ersten Laut beginnen
            const Phon &p = table(data->code[size_t(pos)]);
            const Phon &q = table(data->code[size_t(following(pos))]);
            const bool stop = p.type == Stop || p.type == VStop || p.type == Aspirate;
            cur[0] = (stop ? q.f1 : p.f1) * formant;
            cur[1] = (stop ? q.f2 : p.f2) * formant;
            cur[2] = (stop ? q.f3 : p.f3) * formant;
            cur[3] = p.nf;
            cur[4] = p.nq;
            cur[5] = 1.f;
            for (int k = 0; k < kTr; ++k) goal[k] = cur[k];
            ramp = 1.f;
            pitchCur = prosodyAt(pos, 0.f);
        }
        speaking = true;
        startPhoneme();
    }

    /// Nächster hörbarer Laut (für Mitbewegen der Formanten bei Verschlusslauten und H)
    int following(int i) const {
        for (int k = i + 1; k < std::min(segEnd + 1, data->count()); ++k)
            if (table(data->code[size_t(k)]).type == Vowel || table(data->code[size_t(k)]).type == Sonorant) return k;
        return i;
    }

    /// Sprachmelodie in Halbtönen; beim Singen (Silbe) folgt die Stimme nur den Noten
    float prosodyAt(int i, float frac) const {
        if (mode == 2 || intonation <= 0.f || size_t(i) >= data->pitchA.size()) return 0.f;
        const float a = data->pitchA[size_t(i)], b = data->pitchB[size_t(i)];
        return (a + (b - a) * clampf(frac, 0.f, 1.f)) * intonation * 1.4f;
    }

    /// Neues Ziel für die Formanten: in der Übergangszeit dorthin wandern
    void retarget(const float *g, float seconds) {
        bool changed = false;
        for (int k = 0; k < kTr; ++k)
            if (std::fabs(g[k] - goal[k]) > 0.01f * std::fabs(goal[k]) + 1e-4f) changed = true;
        if (!changed) return;
        for (int k = 0; k < kTr; ++k) {
            from[k] = cur[k];
            goal[k] = g[k];
        }
        ramp = 0.f;
        rampInc = 1.f / std::max(1.f, seconds / speed * sr);
    }

    inline void tick(float &outL, float &outR) {
#if MK_CHIMERA
        if (human && cv && !speaking && fade <= 0.0001f) {
            tickChimera(outL, outR);
            return;
        }
#endif
        if (human && hv && !speaking && fade <= 0.0001f) {
            tickHuman(outL, outR);
            return;
        }
        if (!data || (!speaking && fade <= 0.0001f)) {
            outL = outR = 0.f;
            return;
        }
        // Übergangszeit: abgehackt 6 ms, fließend 80 ms
        const float trans = 0.006f + 0.074f * smooth;
        float tV = 0.f, tN = 0.f, tAsp = 0.f;
        float pitchTarget = pitchCur;
        if (speaking) {
            const int c = data->code[size_t(pos)];
            const uint8_t fl = data->flag[size_t(pos)];
            const Phon &p = table(c);
            const float frac = float(t / dur);
            const Phon &next = table(data->code[size_t(following(pos))]);
            float g[kTr] = {p.f1, p.f2, p.f3, p.nf, p.nq, nasal(c) ? 2.4f : 1.f};
            float tt = trans;
            switch (p.type) {
                case Pause: tt = trans * 2.f; break;
                case Vowel: {
                    tV = p.voice * vowelAmp(c);
                    if (fl & MK_PHON_STRESS) tV *= 1.12f;
                    // zweiter Teil eines Doppellautes: langsam hinübergleiten
                    if (pos > 0 && (data->flag[size_t(pos - 1)] & MK_PHON_GLIDE) && PhonemeData::vowel(data->code[size_t(pos - 1)]))
                        tt = std::max(trans, float(dur / sr) * speed * 0.8f);
                    break;
                }
                case Sonorant:
                    tV = p.voice;
                    tN = p.noise;
                    g[1] = 0.75f * p.f2 + 0.25f * next.f2;  // Mitbewegen zum nächsten Vokal
                    tt = trans * 0.6f;
                    break;
                case Fric:
                    tN = p.noise;
                    g[1] = 0.7f * p.f2 + 0.3f * next.f2;
                    tt = trans * 0.6f;
                    break;
                case VFric:
                    tV = p.voice;
                    tN = p.noise;
                    g[1] = 0.7f * p.f2 + 0.3f * next.f2;
                    tt = trans * 0.6f;
                    break;
                case Aspirate:
                    g[0] = next.f1;
                    g[1] = next.f2;
                    g[2] = next.f3;
                    tAsp = p.noise;
                    tt = trans * 0.5f;
                    break;
                case Stop:
                case VStop: {
                    if (frac < 0.55f) {  // Verschluss: Formanten zum Ort des Verschlusses
                        tV = p.type == VStop ? p.voice : 0.f;
                        g[0] = 250.f;
                        tt = trans * 0.5f;
                    } else if (frac < 0.68f) {  // Knall, dann wandern die Formanten in den Vokal
                        tN = p.noise * 1.4f;
                        g[0] = next.f1;
                        g[1] = next.f2;
                        g[2] = next.f3;
                        tt = trans * 0.9f;
                    } else {  // Behauchung bzw. Stimmeinsatz
                        g[0] = next.f1;
                        g[1] = next.f2;
                        g[2] = next.f3;
                        tt = trans * 0.9f;
                        if (p.type == Stop) tAsp = 0.35f;
                        else tV = 0.6f;
                    }
                    break;
                }
            }
            for (int k = 0; k < 3; ++k) g[k] *= formant;
            retarget(g, tt);
            pitchTarget = prosodyAt(pos, frac);
            // weiter
            const bool hold = pos == holdVowel && gate > 0 && frac >= 0.5f;
            if (!hold) t += 1.0;
            if (t >= dur) {
                ++pos;
                if (pos >= segEnd) speaking = false;
                else startPhoneme();
            }
            if (--gate <= 0 && holdVowel < 0 && gateRows > 0.f) speaking = false;  // Notenlänge schneidet ab
        }
        // Lautstärke: weich ein, nach dem Sprechen ausklingen
        if (speaking) fade = std::min(1.f, fade + 1.f / (0.004f * sr));
        else fade *= rCoef;

        // Formanten: weicher Übergang (S-Kurve), danach stehen sie
        if (ramp < 1.f) {
            ramp = std::min(1.f, ramp + rampInc);
            const float e = ramp * ramp * (3.f - 2.f * ramp);
            for (int k = 0; k < kTr; ++k) cur[k] = from[k] + (goal[k] - from[k]) * e;
        }
        V = V * vCoef + tV * (1.f - vCoef);
        N = N * nCoef + tN * (1.f - nCoef);
        ASP = ASP * vCoef + tAsp * (1.f - vCoef);
        pitchCur = pitchCur * pitchCoef + pitchTarget * (1.f - pitchCoef);

        // Filterkoeffizienten alle 16 Samples
        if (ctl == 0) {
            const float nyq = 0.45f * sr;
            g1 = std::tan(kPi * std::min(cur[0], nyq) / sr);
            g2 = std::tan(kPi * std::min(cur[1], nyq) / sr);
            g3 = std::tan(kPi * std::min(cur[2], nyq) / sr);
            g4 = std::tan(kPi * std::min(3500.f * formant, nyq) / sr);
            g5 = std::tan(kPi * std::min(4500.f * formant, nyq) / sr);
            gn = std::tan(kPi * std::min(cur[3], nyq) / sr);
            // Bandbreiten wie beim Menschen (60–90, 90–120, 120–180 Hz); bei Nasenlauten breiter und dumpfer
            k1 = clampf((50.f + 0.05f * cur[0]) / cur[0], 0.05f, 1.f);
            k2 = clampf(cur[5] * (70.f + 0.025f * cur[1]) / cur[1], 0.03f, 1.f);
            k3 = clampf(cur[5] * (110.f + 0.02f * cur[2]) / cur[2], 0.03f, 1.f);
            if (rng.uniform() < 0.05f) jitTarget = rng.bipolar();
        }
        ctl = (ctl + 1) & 15;

        // Tonhöhe
        const bool human = voiceSource == 2;
        f0Cur = glideCoef > 0.f ? f0 + (f0Cur - f0) * glideCoef : f0;
        vibPh += 5.5f / sr;
        if (vibPh >= 1.f) vibPh -= 1.f;
        jit += 0.0005f * (jitTarget - jit);
        const float drift = jitter * 1.2f + (human ? 0.15f : 0.f);
        const float semis = pitchCur + vibrato * 0.6f * std::sin(kTwoPi * vibPh) + drift * jit;
        const float f = f0Cur * std::exp2(semis / 12.f) * periodJit;

        // Stimmquelle
        float src = 0.f, flowSum = 0.f;
        const float noise = rng.bipolar();
        // Öffnungszeit der Stimmlippen: leise Stimmen sind offener und weicher
        const float oq = 0.72f - 0.2f * vel, tp = oq * 0.68f;
        const float flowMean = 0.5f * tp + (oq - tp) * 0.6366f;
        // hohe Stimmen haben mehr Schwingungen je Sekunde – ohne Ausgleich wären sie viel lauter
        const float pitchComp = std::sqrt(clampf(130.f / f, 0.25f, 4.f));
        for (int o = 0; o < oscCount; ++o) {
            const double dt = std::min(0.45, double(f * ratios[o]) / double(sr));
            ph[o] += dt;
            if (ph[o] >= 1.0) {
                ph[o] -= 1.0;
                if (o == 0 && human) {  // jede Schwingung leicht anders: Jitter und Shimmer
                    periodJit = 1.f + 0.006f * rng.bipolar();
                    shimmer = 1.f + 0.06f * rng.bipolar();
                }
            }
            float x;
            switch (voiceSource) {
                case 1: {  // Puls 25 %
                    const double q = ph[o] + 0.75 >= 1.0 ? ph[o] - 0.25 : ph[o] + 0.75;
                    x = (ph[o] < 0.25 ? 1.f : -1.f) + PolySynth::blep(ph[o], dt) - PolySynth::blep(q, dt);
                    x *= 0.8f;
                    break;
                }
                case 2: {  // Mensch: Luftstrom durch die Stimmlippen (Rosenberg-Puls)
                    const float u = float(ph[o]);
                    float flow;
                    if (u < tp) flow = 0.5f * (1.f - std::cos(kPi * u / tp));
                    else if (u < oq) flow = std::cos(0.5f * kPi * (u - tp) / (oq - tp));
                    else flow = 0.f;
                    flowSum += flow;
                    x = (flow - flowMean) * 3.6f * shimmer * pitchComp;
                    break;
                }
                case 3: x = 0.f; break;  // Flüstern
                default: x = float(2.0 * ph[o] - 1.0) - PolySynth::blep(ph[o], dt); break;
            }
            src += x;
        }
        src /= std::sqrt(float(oscCount));
        float whisper;
        if (voiceSource == 3) whisper = 2.f;
        else if (human) whisper = (0.04f + breath * 0.5f) * (0.3f + flowSum / float(oscCount)) * V * 1.2f;  // Luft im Takt der Stimme
        else whisper = breath * 0.35f * V * 1.2f;
        const float excite = src * V * (voiceSource == 3 ? 0.f : 1.f) + noise * (ASP * (voiceSource == 3 ? 2.f : 1.2f) + whisper);

        // Formanten in Reihe: jeder Resonator lässt Tiefen durch und hebt seine Frequenz an – so ergeben sich
        // die Vokalfarben von selbst; die festen oberen geben Präsenz
        float voiced = fl1.lp(excite, g1, k1);
        voiced = fl2.lp(voiced, g2, k2);
        voiced = fl3.lp(voiced, g3, k3);
        voiced = fl4.lp(voiced, g4, 0.22f);
        if (human) voiced = fl5.lp(voiced, g5, 0.2f);
        // Abstrahlung am Mund: hebt die Höhen um 6 dB je Oktave (macht Sprache verständlich)
        const float radiated = voiced - lastVoiced;
        lastVoiced = voiced;
        voiced = radiated * 2.2f / formant;  // große Köpfe nicht leiser, kleine nicht lauter
        const float fric = cur[4] * fn.process(noise, gn, cur[4]) * N * 0.9f;
        float out = (voiced + fric) * fade * vel;

        if (ring > 0.f) {
            ringPh += 50.f / sr;
            if (ringPh >= 1.f) ringPh -= 1.f;
            out *= 1.f - ring + ring * 1.6f * std::sin(kTwoPi * ringPh);
        }
        out = lp.lp(out, svfG(bright, sr), svfK(0.1f));
        float r = out;
        crusher.process(out, r, lofi);
        outL = out;
        outR = r;
    }
};

}  // namespace mk
