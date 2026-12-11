#ifndef DSPCORE_H
#define DSPCORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MK_MAX_TRACKS 32      ///< Generator-Maschinen (Spuren)
#define MK_MAX_ROWS 64
#define MK_ROWS_PER_BEAT 4
#define MK_MAX_EFFECTS 32
#define MK_MAX_CONNECTIONS 256
#define MK_MAX_MACHINE_PARAMS 8
#define MK_MAX_PATTERNS 64      ///< Patterns je Spur (00...3F)
#define MK_MAX_BARS 256         ///< Takte im Song
#define MK_ROWS_PER_BAR 16
#define MK_MAX_EFFECT_PATTERNS 16  ///< Effekt-Patterns je Maschine

/// Loop: jede Spur wiederholt ihr Bearbeitungs-Pattern. Song: die Sequenz bestimmt, was wann spielt.
typedef enum { MK_MODE_LOOP = 0, MK_MODE_SONG = 1 } MKPlayMode;

/// Knoten im Signalgraphen: 0...31 = Spuren, 32 = Master, danach Effekt-Slots.
#define MK_NODE_MASTER MK_MAX_TRACKS
#define MK_NODE_FIRST_EFFECT (MK_MAX_TRACKS + 1)
#define MK_NODE_COUNT (MK_NODE_FIRST_EFFECT + MK_MAX_EFFECTS)

/// Undurchsichtiger Engine-Zeiger. Alle mk_set_*-Funktionen und mk_collect_garbage
/// gehören zu genau einem Steuer-Thread (lock-freie Queue), mk_engine_render zum Audio-Thread.
typedef struct MKEngine MKEngine;

#define MK_MAX_LOCKS 4          ///< Schritt-Werte je Zelle

typedef struct {
    float velocity;     ///< 0 = kein Trigger, sonst 0...1
    float pitch;        ///< Halbtöne relativ zur Grundstimmung
    float probability;  ///< 0...1
    int32_t ratchet;    ///< Wiederholungen innerhalb der Row, 1...8
    float offset;       ///< Micro-Timing in Rows, -0.5...0.5
    int32_t lockCount;  ///< Schritt-Werte: gelten nur für diesen Schlag (0...MK_MAX_LOCKS)
    int32_t lockParam[MK_MAX_LOCKS];  ///< Parameter des Generators der Spur (MK_TP_* / MK_SP_* / MK_BP_*)
    float lockValue[MK_MAX_LOCKS];    ///< 0...1
    int32_t glitch;     ///< Glitch auf diesem Schritt: 0 = keiner, 1 Stutter, 2 Körner, 3 Rückwärts, 4 Bremse
} MKCell;

typedef enum {
    MK_TP_TUNE = 0,
    MK_TP_PITCH_ENV,
    MK_TP_PITCH_DECAY,
    MK_TP_DECAY,
    MK_TP_FM_RATIO,
    MK_TP_FM_AMOUNT,
    MK_TP_FM_DECAY,
    MK_TP_FEEDBACK,
    MK_TP_NOISE,
    MK_TP_NOISE_COLOR,
    MK_TP_NOISE_DECAY,
    MK_TP_DRIVE,
    MK_TP_LEVEL,
    MK_TP_PAN,
    MK_TP_CLAP,         ///< Klatschen: Rauschen in 2–5 schnellen Stößen (0 = aus)
    MK_TP_METAL,        ///< Metall: sechs Rechteck-Oszillatoren in unharmonischen Abständen (Becken, Hats)
    MK_TP_COUNT
} MKTrackParam;

/// Klangquelle einer Spur
typedef enum {
    MK_GEN_FM = 0,      ///< FM-Drum (Parameter MK_TP_*)
    MK_GEN_SLICER,      ///< Sample in Scheiben (Parameter MK_SP_*); Pegel/Pan/Drive kommen aus MK_TP_*
    MK_GEN_BASS,        ///< Monophoner Synth für Bass/Leads (Parameter MK_BP_*); Pegel/Pan/Drive aus MK_TP_*
    MK_GEN_POLY,        ///< Polyphoner Supersaw/Flächen-Synth mit Akkorden (Parameter MK_PP_*)
    MK_GEN_SPEECH,      ///< Sprache: gesprochener Text als Aufnahme mit Wortmarken (Parameter MK_SK_*)
    MK_GEN_BRASS,       ///< Blech: Trompete, Horn, Posaune, Tuba, Satz und Braaam (Parameter MK_BR_*)
    MK_GEN_WAVE,        ///< Wavetable: Morph durch Wellenformen (Parameter MK_WT_*)
    MK_GEN_PHYS,        ///< Physik: Saiten, Glocken, Marimba, Holz, Spieluhr, Glas (Parameter MK_PH_*)
    MK_GEN_GRAIN,       ///< Granular: Körner aus Sample oder eingebauter Quelle (Parameter MK_GR_*)
    MK_GEN_SAMPLER,     ///< Sampler: Sample chromatisch spielen, mit Loop (Parameter MK_SA_*)
    MK_GEN_DRONE,       ///< Drone: Rauschen durch Resonatoren und schwebende Teiltöne (Parameter MK_DR_*)
    MK_GEN_CHIP,        ///< Chip: Puls, Dreieck, Rauschen mit Arpeggio wie alte Spielkonsolen (Parameter MK_CH_*)
    MK_GEN_STRINGS,     ///< Streicher: Violine bis Kontrabass, Solo bis Orchester, sechs Spielweisen (Parameter MK_ST_*)
    MK_GEN_ROBO,        ///< Sprachcomputer: eigene Formant-Sprachsynthese aus Lauten (Parameter MK_RB_*, Laute per mk_set_track_phonemes)
    MK_GEN_COUNT
} MKGenerator;

typedef enum {
    MK_SP_SLICES = 0,   ///< Anzahl gleich großer Scheiben
    MK_SP_MODE,         ///< 0 Schritt: Scheibe = Row + Tonhöhe · 1 Scheibe: Tonhöhe wählt Scheibe · 2 Tonhöhe: Row wählt, Tonhöhe stimmt
    MK_SP_TUNE,         ///< Halbtöne
    MK_SP_LENGTH,       ///< Spieldauer in Scheiben
    MK_SP_DECAY,        ///< Ausklang (1 = aus)
    MK_SP_REVERSE,      ///< Wahrscheinlichkeit rückwärts
    MK_SP_JUMBLE,       ///< Wahrscheinlichkeit zufällige Scheibe
    MK_SP_SYNC,         ///< Tempo-Sync: eine Scheibe dauert eine Row
    MK_SP_COUNT
} MKSlicerParam;

/// Bass-Synth: Note = C-2 (MIDI 36) + Tonhöhe der Zelle + 12 · Oktave
typedef enum {
    MK_BP_WAVE = 0,     ///< Wellenform: Sägezahn → Rechteck
    MK_BP_SUB,          ///< Sub-Oszillator (Rechteck, eine Oktave tiefer)
    MK_BP_DETUNE,       ///< Zweiter Oszillator verstimmt (Cent)
    MK_BP_CUTOFF,       ///< Filter-Grenzfrequenz (Hz)
    MK_BP_RESO,         ///< Resonanz
    MK_BP_ENV_AMOUNT,   ///< Filter-Hüllkurve (Oktaven)
    MK_BP_ENV_DECAY,    ///< Abklingzeit der Filter-Hüllkurve (s)
    MK_BP_ACCENT,       ///< Wie stark die Velocity Filter und Lautstärke betont
    MK_BP_ATTACK,       ///< Lautstärke-Hüllkurve (s)
    MK_BP_DECAY,
    MK_BP_SUSTAIN,
    MK_BP_RELEASE,
    MK_BP_LENGTH,       ///< Notenlänge in Rows (0 = bis zur nächsten Note)
    MK_BP_GLIDE,        ///< Portamento (s, 0 = aus)
    MK_BP_OCTAVE,       ///< -2...+2
    MK_BP_SHAPE,        ///< Weichheit: 0 = Säge/Rechteck (MK_BP_WAVE), 0.5 = Dreieck, 1 = Sinus
    MK_BP_VIB_RATE,     ///< Vibrato-Geschwindigkeit (Hz)
    MK_BP_VIB_DEPTH,    ///< Vibrato-Tiefe (Halbtöne)
    MK_BP_VIB_DELAY,    ///< Vibrato blendet nach dem Anschlag ein (s)
    MK_BP_WOBBLE,       ///< Band-Leiern: langsames Schwanken + Flattern der Tonhöhe
    MK_BP_WAVES,        ///< Wellen: Filter-LFO im Takt (Oktaven, 0 = aus) – Wobble/Dubstep/DnB
    MK_BP_WAVES_RATE,   ///< Wellen-Tempo: Rows je Schwingung (32 … 1), startet mit jeder Note neu
    MK_BP_COUNT
} MKBassParam;

/// Poly-Synth: Grundton = C-3 (MIDI 48) + Tonhöhe der Zelle + 12 · Oktave; Akkord aus einer Note
typedef enum {
    MK_PP_SAWS = 0,     ///< Oszillatoren je Note (1…7, Supersaw)
    MK_PP_DETUNE,       ///< Verstimmung der Oszillatoren (Cent, ±)
    MK_PP_WIDTH,        ///< Stereo-Breite
    MK_PP_WAVE,         ///< Sägezahn → Rechteck
    MK_PP_CUTOFF,       ///< Tiefpass (Hz)
    MK_PP_RESO,
    MK_PP_ENV_AMOUNT,   ///< Filter-Hüllkurve (Oktaven)
    MK_PP_ENV_DECAY,    ///< (s)
    MK_PP_ATTACK,
    MK_PP_DECAY,
    MK_PP_SUSTAIN,
    MK_PP_RELEASE,
    MK_PP_CHORD,        ///< Akkord (Tabelle, MK_POLY_CHORD_COUNT Einträge)
    MK_PP_VOICING,      ///< Lage: eng, offen, weit
    MK_PP_LENGTH,       ///< Rows, 0 = bis zur nächsten Note
    MK_PP_OCTAVE,       ///< -2…+2
    MK_PP_STRUM,        ///< Töne nacheinander anschlagen (s je Ton)
    MK_PP_DRIFT,        ///< analoges Schwanken der Stimmung
    MK_PP_COUNT
} MKPolyParam;

#define MK_POLY_CHORD_COUNT 14

/// Sprach-Generator: spielt gesprochenen Text (Satz oder einzelne Wörter), Tonhöhe und Tempo getrennt
typedef enum {
    MK_SK_MODE = 0,     ///< 0 Satz · 1 Wörter der Reihe nach · 2 Wort per Note · 3 Zufallswort
    MK_SK_TUNE,         ///< Halbtöne ±24
    MK_SK_SPEED,        ///< Tempo 0,25…4× (Tonhöhe bleibt)
    MK_SK_GRAIN,        ///< Korngröße 5…200 ms (klein = roboterhaft summend)
    MK_SK_SCATTER,      ///< Körner streuen (s)
    MK_SK_START,        ///< Startpunkt im Satz bzw. Wort 0…1
    MK_SK_REVERSE,      ///< Wahrscheinlichkeit rückwärts
    MK_SK_LENGTH,       ///< Rows, 0 = bis zum Ende
    MK_SK_ATTACK,       ///< (s)
    MK_SK_RELEASE,      ///< (s)
    MK_SK_COUNT
} MKSpeechParam;

#define MK_SPEECH_MODE_COUNT 4

/// Blech: Grundton = C-3 (MIDI 48) + Tonhöhe der Zelle + 12 · Oktave. Je lauter, desto heller (wie echtes Anblasen).
typedef enum {
    MK_BR_INSTRUMENT = 0, ///< Trichter/Körper: Trompete, Horn, Posaune, Tuba
    MK_BR_BRIGHT,         ///< Helligkeit (Obertöne bei voller Lautstärke)
    MK_BR_DYNAMIC,        ///< wie stark die Helligkeit der Lautstärke folgt
    MK_BR_SWELL,          ///< Anblasen: Einschwingzeit (s)
    MK_BR_DECAY,          ///< Ausklingen beim Halten (s, 0 = hält)
    MK_BR_RELEASE,        ///< (s)
    MK_BR_BREATH,         ///< Atemgeräusch
    MK_BR_LIP,            ///< Lippen-Rutsch: Ton kommt von unten (Halbtöne)
    MK_BR_VIBRATO,        ///< verzögertes Vibrato (Cent)
    MK_BR_GROWL,          ///< Flatterzunge / Knurren
    MK_BR_MUTE,           ///< Dämpfer: offen → gestopft
    MK_BR_PLAYERS,        ///< Spieler je Ton (1…8)
    MK_BR_SPREAD,         ///< Verstimmung und Stereo-Breite der Spieler (Cent)
    MK_BR_CHORD,          ///< Akkord (Tabelle des Poly-Synths)
    MK_BR_OCTAVE,         ///< -2…+2
    MK_BR_LENGTH,         ///< Rows, 0 = bis zur nächsten Note
    MK_BR_DEPTH,          ///< Braaam-Tiefe: Sub-Oktave und zwei Oktaven tiefer dazu
    MK_BR_DIRT,           ///< Braaam-Dreck: Verzerrung je Ton
    MK_BR_OPEN,           ///< Braaam-Öffnen: Aufreißen der Helligkeit nach dem Anschlag (Oktaven)
    MK_BR_COUNT
} MKBrassParam;

#define MK_BRASS_INSTRUMENT_COUNT 4

/// Gemeinsam für die neuen Generatoren: Grundton = C-3 (MIDI 48) + Tonhöhe der Zelle + 12 · Oktave;
/// Notenlänge in Rows, ganz rechts = halten bis zur nächsten Note.

/// Wavetable
typedef enum {
    MK_WT_TABLE = 0,  ///< Tabelle: Analog, Vokal, Digital, Glas, Puls, Chaos
    MK_WT_POSITION,   ///< Stelle in der Tabelle 0…1
    MK_WT_ENV_AMOUNT, ///< Hüllkurve auf die Stelle (-1…1)
    MK_WT_ENV_DECAY,  ///< (s)
    MK_WT_LFO_RATE,   ///< (Hz)
    MK_WT_LFO_DEPTH,  ///< LFO auf die Stelle
    MK_WT_WARP,       ///< Phasen-Verbiegung
    MK_WT_CRUSH,      ///< Bit- und Ratenreduktion
    MK_WT_UNISON,     ///< Oszillatoren je Ton (1…7)
    MK_WT_DETUNE,     ///< (Cent)
    MK_WT_CUTOFF,     ///< (Hz)
    MK_WT_RESO,
    MK_WT_FILTER_ENV, ///< Hüllkurve auf das Filter (Oktaven)
    MK_WT_ATTACK, MK_WT_DECAY, MK_WT_SUSTAIN, MK_WT_RELEASE,
    MK_WT_CHORD, MK_WT_OCTAVE, MK_WT_LENGTH,
    MK_WT_GLIDE,      ///< (s)
    MK_WT_COUNT
} MKWaveParam;
#define MK_WAVE_TABLE_COUNT 6

/// Physik (Modelle: Saite per Karplus-Strong, sonst Resonatoren)
typedef enum {
    MK_PH_MODEL = 0,  ///< Saite, Glocke, Marimba, Holz, Spieluhr, Glas
    MK_PH_HARDNESS,   ///< Anschlag weich … hart
    MK_PH_DECAY,      ///< Ausklingen (s)
    MK_PH_TONE,       ///< Höhen bleiben (hell) oder verklingen schnell (dumpf)
    MK_PH_POSITION,   ///< Anschlagstelle
    MK_PH_INHARM,     ///< Saite: Schnarren · sonst: Teiltöne verstimmen
    MK_PH_BODY,       ///< Resonanzkörper
    MK_PH_DETUNE,     ///< zweite Saite/Klangkörper verstimmt (Cent)
    MK_PH_WIDTH,      ///< Stereo-Breite
    MK_PH_BOW,        ///< Streichen: Dauer-Anregung, solange die Note hält
    MK_PH_RELEASE,    ///< Abdämpfen nach dem Loslassen (s)
    MK_PH_CHORD, MK_PH_OCTAVE, MK_PH_LENGTH,
    MK_PH_STRUM,      ///< Akkord-Töne nacheinander (ms)
    MK_PH_COUNT
} MKPhysParam;
#define MK_PHYS_MODEL_COUNT 6

/// Granular (Quelle 0 = Sample der Spur, sonst eingebaute Klänge)
typedef enum {
    MK_GR_SOURCE = 0, ///< Sample, Fläche, Glocken, Rauschen, Vokal
    MK_GR_POSITION,   ///< Lesestelle 0…1
    MK_GR_SCAN,       ///< Wandern der Lesestelle (-1…1, 1 = Originaltempo)
    MK_GR_SPRAY,      ///< Zufall der Lesestelle
    MK_GR_SIZE,       ///< Kornlänge (s)
    MK_GR_DENSITY,    ///< Körner je Sekunde
    MK_GR_PITCH_RAND, ///< Tonhöhen-Zufall (Cent)
    MK_GR_REVERSE,    ///< Wahrscheinlichkeit rückwärts
    MK_GR_SHAPE,      ///< Fenster weich … kantig
    MK_GR_WIDTH,
    MK_GR_ATTACK, MK_GR_RELEASE, MK_GR_CHORD, MK_GR_OCTAVE, MK_GR_LENGTH,
    MK_GR_TUNE,       ///< Halbtöne
    MK_GR_COUNT
} MKGrainParam;
#define MK_SOURCE_COUNT 5

/// Sampler
typedef enum {
    MK_SA_SOURCE = 0, ///< Sample, Fläche, Glocken, Rauschen, Vokal
    MK_SA_TUNE,       ///< Halbtöne
    MK_SA_START,      ///< 0…0,95
    MK_SA_END,        ///< 0,05…1
    MK_SA_LOOP,       ///< aus, vorwärts, pendeln
    MK_SA_REVERSE,    ///< aus, an
    MK_SA_ATTACK, MK_SA_DECAY, MK_SA_SUSTAIN, MK_SA_RELEASE,
    MK_SA_CUTOFF, MK_SA_RESO,
    MK_SA_VEL_FILTER, ///< leise Noten dumpfer
    MK_SA_CRUSH,      ///< Lo-Fi
    MK_SA_CHORD, MK_SA_OCTAVE, MK_SA_LENGTH,
    MK_SA_COUNT
} MKSamplerParam;

/// Drone
typedef enum {
    MK_DR_TONE = 0,   ///< Rauschen durch Resonatoren (links) … reine Teiltöne (rechts)
    MK_DR_COLOR,      ///< dunkel … hell
    MK_DR_FOCUS,      ///< Resonatoren breit … gebündelt (Güte)
    MK_DR_PARTIALS,   ///< Teiltöne (1…8)
    MK_DR_STRETCH,    ///< Teiltöne unharmonisch strecken
    MK_DR_DRIFT,      ///< Schweben der Teiltöne
    MK_DR_MOTION,     ///< Tempo der Bewegung (Hz)
    MK_DR_SWEEP,      ///< Filterfahrt
    MK_DR_CUTOFF,     ///< (Hz)
    MK_DR_CRACKLE,    ///< Knistern
    MK_DR_WIDTH,
    MK_DR_ATTACK, MK_DR_RELEASE, MK_DR_CHORD, MK_DR_OCTAVE, MK_DR_LENGTH,
    MK_DR_COUNT
} MKDroneParam;

/// Chip
typedef enum {
    MK_CH_WAVE = 0,   ///< Puls 12,5 %, Puls 25 %, Puls 50 %, Dreieck, Rauschen
    MK_CH_PWM,        ///< Pulsbreiten-Bewegung
    MK_CH_ARP,        ///< aus, Dur, Moll, Oktave, Quinte, Dur 7, Moll 7
    MK_CH_ARP_SPEED,  ///< 1/16, 1/32, 1/64, 50 Hz
    MK_CH_VIBRATO,    ///< (Halbtöne)
    MK_CH_VIB_RATE,   ///< (Hz)
    MK_CH_SWEEP,      ///< Tonhöhen-Fahrt (Halbtöne, ±)
    MK_CH_SWEEP_TIME, ///< (s)
    MK_CH_ATTACK, MK_CH_DECAY, MK_CH_SUSTAIN, MK_CH_RELEASE,
    MK_CH_LOFI,       ///< Bits und Rate reduzieren
    MK_CH_DETUNE,     ///< zweiter Kanal verstimmt (Cent)
    MK_CH_OCTAVE, MK_CH_LENGTH,
    MK_CH_GLIDE,      ///< (s)
    MK_CH_COUNT
} MKChipParam;
#define MK_CHIP_WAVE_COUNT 5
#define MK_CHIP_ARP_COUNT 7
#define MK_CHIP_ARP_SPEED_COUNT 4

/// Streicher
typedef enum {
    MK_ST_SECTION = 0, ///< Besetzung: Solo, Kammer, Sektion, Orchester
    MK_ST_BODY,        ///< Instrument (Korpus): Violine, Bratsche, Cello, Kontrabass
    MK_ST_ARTIC,       ///< Spielweise: gestrichen, Marcato, Spiccato, Pizzicato, Tremolo, Flageolett
    MK_ST_PRESSURE,    ///< Bogendruck: weich … kratzig (beim Pizzicato: Härte des Zupfens)
    MK_ST_POSITION,    ///< Kontaktstelle: am Griffbrett (dunkel) … am Steg (glasig)
    MK_ST_AIR,         ///< Bogenrauschen
    MK_ST_DETUNE,      ///< Streuung der Spieler (Cent)
    MK_ST_VIBRATO,     ///< Vibrato-Tiefe
    MK_ST_VIB_RATE,    ///< (Hz)
    MK_ST_VIB_DELAY,   ///< Vibrato setzt verzögert ein (s)
    MK_ST_TREM_RATE,   ///< Tremolo-Tempo (Hz)
    MK_ST_CUTOFF,      ///< (Hz)
    MK_ST_WIDTH,
    MK_ST_ATTACK, MK_ST_RELEASE, MK_ST_CHORD, MK_ST_OCTAVE, MK_ST_LENGTH,
    MK_ST_GLIDE,       ///< Portamento (s)
    MK_ST_COUNT
} MKStringParam;
#define MK_STRING_SECTION_COUNT 4
#define MK_STRING_BODY_COUNT 4
#define MK_STRING_ARTIC_COUNT 6

/// Sprachcomputer
typedef enum {
    MK_RB_MODE = 0,    ///< Satz, Wort für Wort, Silbe für Silbe (singen), Zufallswort
    MK_RB_SPEED,       ///< Sprechtempo (×)
    MK_RB_FORMANT,     ///< Formante verschieben: groß/tief … klein/hell (−1…1)
    MK_RB_SOURCE,      ///< Stimmquelle: Säge, Puls, Kehle, Flüstern
    MK_RB_INTONATION,  ///< Sprachmelodie: monoton (Roboter) … lebendig
    MK_RB_SMOOTH,      ///< Laute abgehackt … fließend verschliffen
    MK_RB_LOFI,        ///< Bits und Abtastrate reduzieren (Sprachchip der 80er)
    MK_RB_RING,        ///< Ringmodulator (metallische Roboterstimme)
    MK_RB_VIBRATO,
    MK_RB_JITTER,      ///< Zittern der Stimme
    MK_RB_BREATH,      ///< Hauch in der Stimme
    MK_RB_BRIGHT,      ///< Tiefpass (Hz)
    MK_RB_RELEASE, MK_RB_CHORD, MK_RB_OCTAVE, MK_RB_LENGTH,
    MK_RB_GLIDE,       ///< (s)
    MK_RB_COUNT
} MKRoboParam;
#define MK_ROBO_MODE_COUNT 4
#define MK_ROBO_SOURCE_COUNT 4

/// Laute des Sprachcomputers
typedef enum {
    MK_PHON_PAUSE = 0,
    MK_PHON_A, MK_PHON_E, MK_PHON_EH, MK_PHON_I, MK_PHON_O, MK_PHON_OE, MK_PHON_U, MK_PHON_UE, MK_PHON_SCHWA,
    MK_PHON_M, MK_PHON_N, MK_PHON_NG, MK_PHON_L, MK_PHON_R, MK_PHON_J,
    MK_PHON_V, MK_PHON_Z, MK_PHON_F, MK_PHON_S, MK_PHON_SCH, MK_PHON_CH, MK_PHON_X, MK_PHON_H,
    MK_PHON_B, MK_PHON_D, MK_PHON_G, MK_PHON_P, MK_PHON_T, MK_PHON_K,
    MK_PHON_COUNT
} MKPhoneme;
/// Merkmale je Laut (Bitmaske)
#define MK_PHON_WORD 1u      ///< erster Laut eines Wortes
#define MK_PHON_STRESS 2u    ///< betonter Vokal
#define MK_PHON_LONG 4u      ///< langer Vokal
#define MK_PHON_COMMA 8u     ///< Pause: Komma
#define MK_PHON_END 16u      ///< Pause: Satzende
#define MK_PHON_QUESTION 32u ///< Pause: Fragesatz (Stimme geht davor hoch)
#define MK_PHON_GLIDE 64u    ///< erster Teil eines Doppellauts (kurz, gleitet in den nächsten)
/// Vocoder-Träger: Säge, Puls, Rauschen, dann Spur 1...8
#define MK_VOCODER_CARRIER_COUNT (3 + MK_MAX_TRACKS)

typedef enum {
    MK_MACHINE_NONE = 0,
    MK_MACHINE_STUTTER,   ///< hold, chance, length, pitch drop
    MK_MACHINE_CRUSH,     ///< bits, rate, mix
    MK_MACHINE_FILTER,    ///< cutoff, resonance, mode
    MK_MACHINE_DELAY,     ///< time, feedback, dry, wet
    MK_MACHINE_DRIVE,     ///< drive, tone, mix
    MK_MACHINE_RINGMOD,   ///< frequency, mix
    MK_MACHINE_REVERB,    ///< size, decay (max = Freeze), damping, pre-delay, low cut, modulation, dry, wet
    MK_MACHINE_RESONATOR, ///< pitch, structure (string → metal), decay, brightness, dry, wet
    MK_MACHINE_VOICE,     ///< vowel, formant shift, resonance, drive, mix
    MK_MACHINE_PITCH,     ///< semitones, cents, grain, scatter, feedback, dry, wet
    MK_MACHINE_GRAIN,     ///< size, density, scatter, pitch, pitch spread, reverse, freeze, mix
    MK_MACHINE_TAPE,      ///< wow, flutter, saturation, tone, hiss, mix
    MK_MACHINE_PUMP,      ///< depth, rate, recovery, curve
    MK_MACHINE_VOCODER,   ///< carrier, carrier pitch, bands, reaction, formant, sibilance, dry, wet
    MK_MACHINE_FUZZ,      ///< gain, gate, tone, mix
    MK_MACHINE_FOLD,      ///< folds, symmetry, tone, mix
    MK_MACHINE_TUBE,      ///< drive, warmth, low cut, cabinet, mix
    MK_MACHINE_KIND_COUNT
} MKMachineKind;

/// Verbindung im Graphen. gain 0...1.5
typedef struct {
    int32_t from;
    int32_t to;
    float gain;
} MKConnection;

MKEngine *mk_engine_create(double sampleRate, uint32_t seed);
void mk_engine_destroy(MKEngine *engine);
void mk_engine_render(MKEngine *engine, float *left, float *right, int32_t frames);

// Sequencer
void mk_set_playing(MKEngine *engine, int32_t playing);
void mk_set_bpm(MKEngine *engine, float bpm);
void mk_set_swing(MKEngine *engine, float swing);
void mk_set_cell(MKEngine *engine, int32_t track, int32_t pattern, int32_t row, MKCell cell);
void mk_set_track_length(MKEngine *engine, int32_t track, int32_t pattern, int32_t length);
/// Ersetzt ein ganzes Pattern (cells: MK_MAX_ROWS Einträge, NULL = leer).
void mk_set_pattern(MKEngine *engine, int32_t track, int32_t pattern, const MKCell *cells, int32_t length);
/// Welches Pattern die Spur im Loop-Modus spielt.
void mk_set_edit_pattern(MKEngine *engine, int32_t track, int32_t pattern);

// Song
/// Aufgelöste Sequenz einer Spur: je Takt das Pattern (-1 = still) und der Takt, an dem es begann
/// (bestimmt die Phase bei Polymetrik). Beide Arrays haben MK_MAX_BARS Einträge.
void mk_set_song_track(MKEngine *engine, int32_t track, const int16_t *patterns, const int16_t *startBars);
void mk_set_play_mode(MKEngine *engine, int32_t mode);
/// Song-Loop [startBar, endBar)
void mk_set_loop(MKEngine *engine, int32_t startBar, int32_t endBar);
/// Ab welchem Takt der Song beim nächsten Start spielt.
void mk_set_start_bar(MKEngine *engine, int32_t bar);
void mk_set_track_active(MKEngine *engine, int32_t track, int32_t active);
void mk_set_track_param(MKEngine *engine, int32_t track, int32_t param, float value);
void mk_trigger(MKEngine *engine, int32_t track, float velocity, float pitch);

// Klangquelle / Slicer
void mk_set_track_generator(MKEngine *engine, int32_t track, int32_t generator);
void mk_set_slicer_param(MKEngine *engine, int32_t track, int32_t param, float value);
/// Kopiert das Sample in den Kern (right = NULL → mono). frames = 0 entfernt es.
void mk_set_track_sample(MKEngine *engine, int32_t track, const float *left, const float *right,
                         int32_t frames, double sampleRate);
/// Spielt genau diese Scheibe (Vorhören), unabhängig vom Modus.
void mk_audition_slice(MKEngine *engine, int32_t track, int32_t slice, float velocity);
void mk_set_bass_param(MKEngine *engine, int32_t track, int32_t param, float value);
/// Variation 0...1: jeder Schlag weicht zufällig von den Klangwerten der Spur ab.
void mk_set_track_variation(MKEngine *engine, int32_t track, float amount);

// Signalgraph
void mk_set_master_volume(MKEngine *engine, float normalized);
/// Kanal-Lautstärke einer Spur (normiert 0...1; 0.7071 = unverändert, 1 = +6 dB)
void mk_set_track_volume(MKEngine *engine, int32_t track, float normalized);
float mk_map_channel_volume(float normalized);
/// Tempo im Song ab Takt `bar` (BPM); 0 = Grundtempo. Gilt nur im Song-Modus.
void mk_set_bar_tempo(MKEngine *engine, int32_t bar, float bpm);
/// Erzeugt (kind > 0) oder entfernt (kind = MK_MACHINE_NONE) die Maschine in einem Slot.
void mk_set_effect(MKEngine *engine, int32_t slot, int32_t kind);
void mk_set_effect_param(MKEngine *engine, int32_t slot, int32_t param, float value);
/// Effekt stumm (Ausgang still) oder umgangen (Eingang geht unbearbeitet durch); Übergang ~5 ms
void mk_set_effect_state(MKEngine *engine, int32_t slot, int32_t muted, int32_t bypassed);
/// Ersetzt alle Verbindungen. Gibt 0 zurück (und ändert nichts), wenn sie ungültig sind oder einen Kreis bilden.
int32_t mk_set_routing(MKEngine *engine, const MKConnection *connections, int32_t count);
/// Ändert die Lautstärke einer Verbindung (Index in der zuletzt gesetzten Liste).
void mk_set_connection_gain(MKEngine *engine, int32_t index, float gain);
/// Gibt Speicher entfernter Maschinen/Routings frei. Regelmäßig vom Steuer-Thread aufrufen.
/// Effekt-Pattern: `values` = MK_MAX_MACHINE_PARAMS × MK_MAX_ROWS (Parameter-major), < 0 = Schritt leer
/// (Wert bleibt). `values == NULL` löscht das Pattern.
void mk_set_effect_pattern(MKEngine *engine, int32_t slot, int32_t pattern, const float *values, int32_t length);
/// Pattern, das im Loop-Modus läuft (-1 = keins)
void mk_set_effect_edit_pattern(MKEngine *engine, int32_t slot, int32_t pattern);
/// Abfolge im Song (wie mk_set_song_track)
void mk_set_effect_song(MKEngine *engine, int32_t slot, const int16_t *patterns, const int16_t *startBars);
/// Aktuelle Zeile des Effekt-Patterns (-1 = steht)
int32_t mk_get_effect_position(const MKEngine *engine, int32_t slot);
/// Gerade gespieltes Effekt-Pattern (-1 = keins)
int32_t mk_get_effect_playing_pattern(const MKEngine *engine, int32_t slot);
/// Vom Effekt-Pattern oder LFO gerade gesetzte Reglerwerte (8 Werte); Rückgabe: Bitmaske der bewegten Regler
uint32_t mk_get_effect_live(const MKEngine *engine, int32_t slot, float *values);
void mk_collect_garbage(MKEngine *engine);

// Anzeige
int32_t mk_get_track_position(const MKEngine *engine, int32_t track);  ///< -1, wenn gestoppt oder still
int32_t mk_get_playing_pattern(const MKEngine *engine, int32_t track); ///< -1, wenn gestoppt oder still
int64_t mk_get_song_row(const MKEngine *engine);                       ///< Song-Zeile, -1 außerhalb des Song-Modus
int64_t mk_get_row_counter(const MKEngine *engine);                    ///< -1, wenn gestoppt
float mk_get_peak(const MKEngine *engine);                             ///< Master-Pegel
float mk_get_node_peak(const MKEngine *engine, int32_t node);
int32_t mk_get_effect_active(const MKEngine *engine, int32_t slot);    ///< z. B. Stutter läuft gerade
int32_t mk_get_slicer_slice(const MKEngine *engine, int32_t track);    ///< gerade klingende Scheibe, -1 = keine

// Parameter-Beschreibung (einzige Quelle der Wahrheit, auch für die UI)
float mk_map_track_param(int32_t param, float normalized);
int32_t mk_machine_param_count(int32_t kind);
float mk_machine_param_default(int32_t kind, int32_t param);
float mk_map_machine_param(int32_t kind, int32_t param, float normalized);
float mk_map_master_volume(float normalized);
float mk_map_slicer_param(int32_t param, float normalized);
float mk_slicer_param_default(int32_t param);
int32_t mk_slicer_slice_count(float normalized);
float mk_map_bass_param(int32_t param, float normalized);
float mk_bass_param_default(int32_t param);
float mk_map_poly_param(int32_t param, float normalized);
float mk_poly_param_default(int32_t param);
void mk_set_poly_param(MKEngine *engine, int32_t track, int32_t param, float value);
float mk_map_speech_param(int32_t param, float normalized);
float mk_speech_param_default(int32_t param);
void mk_set_speech_param(MKEngine *engine, int32_t track, int32_t param, float value);
float mk_map_brass_param(int32_t param, float normalized);
float mk_brass_param_default(int32_t param);
void mk_set_brass_param(MKEngine *engine, int32_t track, int32_t param, float value);
/// Neue Generatoren (MK_GEN_WAVE … MK_GEN_STRINGS): ein Satz Funktionen für alle
int32_t mk_gen_param_count(int32_t generator);
float mk_map_gen_param(int32_t generator, int32_t param, float normalized);
float mk_gen_param_default(int32_t generator, int32_t param);
void mk_set_gen_param(MKEngine *engine, int32_t track, int32_t generator, int32_t param, float value);
/// Gesprochener Text (mono) mit Wortanfängen in Frames (aufsteigend). frames = 0 entfernt ihn.
/// Laute für den Sprachcomputer (codes = MKPhoneme, flags = MK_PHON_*). count = 0 entfernt sie.
void mk_set_track_phonemes(MKEngine *engine, int32_t track, const uint8_t *codes, const uint8_t *flags, int32_t count);
/// Wie mk_set_track_phonemes, dazu Lautschrift je Laut (IPA, z. B. für englische Wörter; nullptr/"" = deutsche Regeln,
/// "-" = gehört zum Laut davor). ipa darf nullptr sein.
void mk_set_track_phonemes_ipa(MKEngine *engine, int32_t track, const uint8_t *codes, const uint8_t *flags,
                               const char *const *ipa, int32_t count);
/// Englisches Aussprachewörterbuch (CMUdict, in der CHIMERA-Stimme): 1, wenn das Wort (klein) bekannt ist
int32_t mk_english_known(const char *word);
/// Englische Aussprache als IPA-Laute mit Leerzeichen, Betonungsziffer hinter Vokalen ("h ɛ0 l oʊ1"); Länge oder 0
int32_t mk_english_ipa(const char *word, char *out, int32_t cap);
void mk_set_track_speech(MKEngine *engine, int32_t track, const float *samples, int32_t frames, double sampleRate,
                         const int32_t *wordStarts, int32_t wordCount);

// LFO (Modulatoren): bewegen Regler anderer Maschinen
#define MK_MAX_LFOS 16
#define MK_MAX_LFO_TARGETS 8
#define MK_MOD_SPACE_MAX_PARAMS 32

typedef enum {
    MK_LFO_SINE = 0,
    MK_LFO_TRIANGLE,
    MK_LFO_RAMP_UP,
    MK_LFO_RAMP_DOWN,
    MK_LFO_SQUARE,
    MK_LFO_RANDOM,   ///< Zufall in Stufen (Sample & Hold)
    MK_LFO_SMOOTH,   ///< Zufall, weich verbunden
    MK_LFO_SHAPE_COUNT
} MKLfoShape;

/// Welche Reglergruppe ein Ziel meint: Spur-Regler (FM bzw. Pegel/Pan/Drive), Slicer, Bass, Poly oder Effekt
typedef enum {
    MK_SPACE_VOICE = 0,
    MK_SPACE_SLICER,
    MK_SPACE_BASS,
    MK_SPACE_POLY,
    MK_SPACE_EFFECT,
    MK_SPACE_SPEECH,
    MK_SPACE_BRASS,
    MK_SPACE_WAVE,
    MK_SPACE_PHYS,
    MK_SPACE_GRAIN,
    MK_SPACE_SAMPLER,
    MK_SPACE_DRONE,
    MK_SPACE_CHIP,
    MK_SPACE_STRINGS,
    MK_SPACE_ROBO,
    MK_SPACE_COUNT
} MKModSpace;

typedef struct {
    int32_t space;  ///< MKModSpace
    int32_t index;  ///< Spur bzw. Effekt-Slot
    int32_t param;
    float depth;    ///< -1...1 (1 = Regler läuft über den ganzen Bereich)
} MKLfoTarget;

typedef struct {
    int32_t shape;
    int32_t sync;   ///< 1 = Rate in Rows (im Takt), 0 = frei in Hz
    float rate;     ///< normiert 0...1 (mk_lfo_sync_rows / mk_lfo_rate_hz)
    float phase;    ///< Startphase 0...1
    int32_t on;     ///< 0 = stumm (Ziele stehen auf ihren Grundwerten)
    int32_t targetCount;
    MKLfoTarget targets[MK_MAX_LFO_TARGETS];
} MKLfo;

/// Setzt (lfo != NULL) oder entfernt einen LFO
void mk_set_lfo(MKEngine *engine, int32_t slot, const MKLfo *lfo);
int32_t mk_lfo_sync_option_count(void);
/// Periode in Rows (Sechzehnteln) für eine normierte Rate im Takt-Modus
int32_t mk_lfo_sync_rows(float normalized);
/// Frequenz in Hz für eine normierte Rate im freien Modus
float mk_lfo_rate_hz(float normalized);
/// Aktueller Ausgang -1...1 (für die Anzeige)
float mk_get_lfo_value(const MKEngine *engine, int32_t slot);
/// Vom LFO gerade bewegte Regler einer Spur: Werte (MK_MOD_SPACE_MAX_PARAMS) und Bitmaske der modulierten
uint32_t mk_get_track_mod(const MKEngine *engine, int32_t track, int32_t space, float *values);

#ifdef __cplusplus
}
#endif

#endif
