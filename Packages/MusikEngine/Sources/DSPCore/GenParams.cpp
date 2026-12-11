// Parameter-Beschreibung der neuen Generatoren (Wavetable, Physik, Granular, Sampler, Drone, Chip):
// normierte Reglerwerte 0…1 → echte Einheiten. Alle Abbildungen steigen mit dem Reglerwert,
// nur „Notenlänge“ springt ganz rechts auf 0 (= halten).

#include "DSPCore.h"

#include <algorithm>
#include <cmath>

namespace {

float clamp01(float u) { return std::min(1.f, std::max(0.f, u)); }
float step(float u, int count) { return float(std::min(count - 1, std::max(0, int(u * float(count))))); }
float center(int index, int count) { return (float(index) + 0.5f) / float(count); }
/// Exponentiell von lo bis hi
float expo(float u, float lo, float hi) { return lo * std::pow(hi / lo, u); }
float inverseExpo(float v, float lo, float hi) { return std::log(v / lo) / std::log(hi / lo); }

float length(float u) { return u >= 0.99f ? 0.f : 0.25f * std::pow(256.f, u); }  // Rows, 0 = halten
float attack(float u) { return expo(u, 0.001f, 3.f); }
float decay(float u) { return expo(u, 0.01f, 5.f); }
float release(float u) { return expo(u, 0.01f, 6.f); }
float cutoff(float u) { return expo(u, 30.f, 18000.f); }
float octave(float u) { return step(u, 5) - 2.f; }
float chord(float u) { return step(u, MK_POLY_CHORD_COUNT); }
float semis24(float u) { return std::round((u * 2.f - 1.f) * 24.f); }

float mapWave(int p, float u) {
    switch (p) {
        case MK_WT_TABLE: return step(u, MK_WAVE_TABLE_COUNT);
        case MK_WT_ENV_AMOUNT: return u * 2.f - 1.f;
        case MK_WT_ENV_DECAY: return expo(u, 0.02f, 4.f);
        case MK_WT_LFO_RATE: return expo(u, 0.05f, 20.f);
        case MK_WT_UNISON: return 1.f + step(u, 7);
        case MK_WT_DETUNE: return 50.f * u * u;
        case MK_WT_CUTOFF: return cutoff(u);
        case MK_WT_FILTER_ENV: return 6.f * u;
        case MK_WT_ATTACK: return attack(u);
        case MK_WT_DECAY: return decay(u);
        case MK_WT_RELEASE: return release(u);
        case MK_WT_CHORD: return chord(u);
        case MK_WT_OCTAVE: return octave(u);
        case MK_WT_LENGTH: return length(u);
        case MK_WT_GLIDE: return u < 0.01f ? 0.f : expo(u, 0.005f, 0.5f);
        default: return u;
    }
}

float defaultWave(int p) {
    switch (p) {
        case MK_WT_TABLE: return center(0, MK_WAVE_TABLE_COUNT);
        case MK_WT_POSITION: return 0.3f;
        case MK_WT_ENV_AMOUNT: return 0.5f;
        case MK_WT_ENV_DECAY: return inverseExpo(0.4f, 0.02f, 4.f);
        case MK_WT_LFO_RATE: return inverseExpo(0.5f, 0.05f, 20.f);
        case MK_WT_UNISON: return center(2, 7);
        case MK_WT_DETUNE: return 0.4f;
        case MK_WT_CUTOFF: return inverseExpo(6000.f, 30.f, 18000.f);
        case MK_WT_RESO: return 0.15f;
        case MK_WT_FILTER_ENV: return 0.15f;
        case MK_WT_ATTACK: return inverseExpo(0.005f, 0.001f, 3.f);
        case MK_WT_DECAY: return inverseExpo(0.6f, 0.01f, 5.f);
        case MK_WT_SUSTAIN: return 0.7f;
        case MK_WT_RELEASE: return inverseExpo(0.3f, 0.01f, 6.f);
        case MK_WT_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_WT_OCTAVE: return 0.5f;
        case MK_WT_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapPhys(int p, float u) {
    switch (p) {
        case MK_PH_MODEL: return step(u, MK_PHYS_MODEL_COUNT);
        case MK_PH_DECAY: return expo(u, 0.05f, 20.f);
        case MK_PH_POSITION: return 0.02f + 0.48f * u;
        case MK_PH_DETUNE: return 30.f * u * u;
        case MK_PH_RELEASE: return expo(u, 0.01f, 3.f);
        case MK_PH_CHORD: return chord(u);
        case MK_PH_OCTAVE: return octave(u);
        case MK_PH_LENGTH: return length(u);
        case MK_PH_STRUM: return 120.f * u * u;
        default: return u;
    }
}

float defaultPhys(int p) {
    switch (p) {
        case MK_PH_MODEL: return center(0, MK_PHYS_MODEL_COUNT);
        case MK_PH_HARDNESS: return 0.6f;
        case MK_PH_DECAY: return inverseExpo(2.f, 0.05f, 20.f);
        case MK_PH_TONE: return 0.55f;
        case MK_PH_POSITION: return (0.13f - 0.02f) / 0.48f;
        case MK_PH_BODY: return 0.3f;
        case MK_PH_DETUNE: return 0.2f;
        case MK_PH_WIDTH: return 0.5f;
        case MK_PH_RELEASE: return inverseExpo(0.25f, 0.01f, 3.f);
        case MK_PH_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_PH_OCTAVE: return 0.5f;
        case MK_PH_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapGrain(int p, float u) {
    switch (p) {
        case MK_GR_SOURCE: return step(u, MK_SOURCE_COUNT);
        case MK_GR_SCAN: return u * 2.f - 1.f;
        case MK_GR_SPRAY: return u * u;
        case MK_GR_SIZE: return expo(u, 0.01f, 0.5f);
        case MK_GR_DENSITY: return expo(u, 2.f, 120.f);
        case MK_GR_PITCH_RAND: return 1200.f * u * u;
        case MK_GR_ATTACK: return expo(u, 0.002f, 6.f);
        case MK_GR_RELEASE: return release(u);
        case MK_GR_CHORD: return chord(u);
        case MK_GR_OCTAVE: return octave(u);
        case MK_GR_LENGTH: return length(u);
        case MK_GR_TUNE: return semis24(u);
        default: return u;
    }
}

float defaultGrain(int p) {
    switch (p) {
        case MK_GR_SOURCE: return center(0, MK_SOURCE_COUNT);
        case MK_GR_POSITION: return 0.3f;
        case MK_GR_SCAN: return 0.55f;
        case MK_GR_SPRAY: return 0.3f;
        case MK_GR_SIZE: return inverseExpo(0.08f, 0.01f, 0.5f);
        case MK_GR_DENSITY: return inverseExpo(30.f, 2.f, 120.f);
        case MK_GR_PITCH_RAND: return 0.1f;
        case MK_GR_SHAPE: return 0.2f;
        case MK_GR_WIDTH: return 0.6f;
        case MK_GR_ATTACK: return inverseExpo(0.05f, 0.002f, 6.f);
        case MK_GR_RELEASE: return inverseExpo(0.6f, 0.01f, 6.f);
        case MK_GR_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_GR_OCTAVE: return 0.5f;
        case MK_GR_LENGTH: return 1.f;
        case MK_GR_TUNE: return 0.5f;
        default: return 0.f;
    }
}

float mapSampler(int p, float u) {
    switch (p) {
        case MK_SA_SOURCE: return step(u, MK_SOURCE_COUNT);
        case MK_SA_TUNE: return semis24(u);
        case MK_SA_START: return 0.95f * u;
        case MK_SA_END: return 0.05f + 0.95f * u;
        case MK_SA_LOOP: return step(u, 3);
        case MK_SA_REVERSE: return step(u, 2);
        case MK_SA_ATTACK: return attack(u);
        case MK_SA_DECAY: return decay(u);
        case MK_SA_RELEASE: return release(u);
        case MK_SA_CUTOFF: return cutoff(u);
        case MK_SA_CHORD: return chord(u);
        case MK_SA_OCTAVE: return octave(u);
        case MK_SA_LENGTH: return length(u);
        default: return u;
    }
}

float defaultSampler(int p) {
    switch (p) {
        case MK_SA_SOURCE: return center(0, MK_SOURCE_COUNT);
        case MK_SA_TUNE: return 0.5f;
        case MK_SA_END: return 1.f;
        case MK_SA_LOOP: return center(0, 3);
        case MK_SA_REVERSE: return center(0, 2);
        case MK_SA_ATTACK: return inverseExpo(0.002f, 0.001f, 3.f);
        case MK_SA_DECAY: return inverseExpo(1.f, 0.01f, 5.f);
        case MK_SA_SUSTAIN: return 1.f;
        case MK_SA_RELEASE: return inverseExpo(0.2f, 0.01f, 6.f);
        case MK_SA_CUTOFF: return 1.f;
        case MK_SA_RESO: return 0.1f;
        case MK_SA_VEL_FILTER: return 0.3f;
        case MK_SA_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_SA_OCTAVE: return 0.5f;
        case MK_SA_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapDrone(int p, float u) {
    switch (p) {
        case MK_DR_FOCUS: return expo(u, 2.f, 200.f);
        case MK_DR_PARTIALS: return 1.f + step(u, 8);
        case MK_DR_MOTION: return expo(u, 0.02f, 5.f);
        case MK_DR_CUTOFF: return cutoff(u);
        case MK_DR_ATTACK: return expo(u, 0.005f, 10.f);
        case MK_DR_RELEASE: return expo(u, 0.01f, 10.f);
        case MK_DR_CHORD: return chord(u);
        case MK_DR_OCTAVE: return octave(u);
        case MK_DR_LENGTH: return length(u);
        default: return u;
    }
}

float defaultDrone(int p) {
    switch (p) {
        case MK_DR_TONE: return 0.4f;
        case MK_DR_COLOR: return 0.45f;
        case MK_DR_FOCUS: return 0.6f;
        case MK_DR_PARTIALS: return center(4, 8);
        case MK_DR_STRETCH: return 0.f;
        case MK_DR_DRIFT: return 0.4f;
        case MK_DR_MOTION: return inverseExpo(0.15f, 0.02f, 5.f);
        case MK_DR_SWEEP: return 0.2f;
        case MK_DR_CUTOFF: return inverseExpo(3000.f, 30.f, 18000.f);
        case MK_DR_WIDTH: return 0.7f;
        case MK_DR_ATTACK: return inverseExpo(1.5f, 0.005f, 10.f);
        case MK_DR_RELEASE: return inverseExpo(2.5f, 0.01f, 10.f);
        case MK_DR_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_DR_OCTAVE: return 0.5f;
        case MK_DR_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapChip(int p, float u) {
    switch (p) {
        case MK_CH_WAVE: return step(u, MK_CHIP_WAVE_COUNT);
        case MK_CH_ARP: return step(u, MK_CHIP_ARP_COUNT);
        case MK_CH_ARP_SPEED: return step(u, MK_CHIP_ARP_SPEED_COUNT);
        case MK_CH_VIBRATO: return u;
        case MK_CH_VIB_RATE: return 1.f + 11.f * u;
        case MK_CH_SWEEP: return std::round((u * 2.f - 1.f) * 24.f);
        case MK_CH_SWEEP_TIME: return expo(u, 0.01f, 1.f);
        case MK_CH_ATTACK: return attack(u);
        case MK_CH_DECAY: return decay(u);
        case MK_CH_RELEASE: return release(u);
        case MK_CH_DETUNE: return 25.f * u;
        case MK_CH_OCTAVE: return octave(u);
        case MK_CH_LENGTH: return length(u);
        case MK_CH_GLIDE: return u < 0.01f ? 0.f : expo(u, 0.005f, 0.5f);
        default: return u;
    }
}

float defaultChip(int p) {
    switch (p) {
        case MK_CH_WAVE: return center(1, MK_CHIP_WAVE_COUNT);
        case MK_CH_ARP: return center(0, MK_CHIP_ARP_COUNT);
        case MK_CH_ARP_SPEED: return center(1, MK_CHIP_ARP_SPEED_COUNT);
        case MK_CH_VIB_RATE: return 5.f / 11.f;
        case MK_CH_SWEEP: return 0.5f;
        case MK_CH_SWEEP_TIME: return 0.5f;
        case MK_CH_ATTACK: return 0.f;
        case MK_CH_DECAY: return inverseExpo(0.3f, 0.01f, 5.f);
        case MK_CH_SUSTAIN: return 0.6f;
        case MK_CH_RELEASE: return inverseExpo(0.05f, 0.01f, 6.f);
        case MK_CH_OCTAVE: return 0.5f;
        case MK_CH_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapStrings(int p, float u) {
    switch (p) {
        case MK_ST_SECTION: return step(u, MK_STRING_SECTION_COUNT);
        case MK_ST_BODY: return step(u, MK_STRING_BODY_COUNT);
        case MK_ST_ARTIC: return step(u, MK_STRING_ARTIC_COUNT);
        case MK_ST_DETUNE: return 30.f * u * u;
        case MK_ST_VIB_RATE: return expo(u, 2.f, 9.f);
        case MK_ST_VIB_DELAY: return 1.5f * u;
        case MK_ST_TREM_RATE: return expo(u, 4.f, 24.f);
        case MK_ST_CUTOFF: return cutoff(u);
        case MK_ST_ATTACK: return attack(u);
        case MK_ST_RELEASE: return release(u);
        case MK_ST_CHORD: return chord(u);
        case MK_ST_OCTAVE: return octave(u);
        case MK_ST_LENGTH: return length(u);
        case MK_ST_GLIDE: return u < 0.01f ? 0.f : expo(u, 0.005f, 0.5f);
        default: return u;
    }
}

float defaultStrings(int p) {
    switch (p) {
        case MK_ST_SECTION: return center(2, MK_STRING_SECTION_COUNT);
        case MK_ST_BODY: return center(0, MK_STRING_BODY_COUNT);
        case MK_ST_ARTIC: return center(0, MK_STRING_ARTIC_COUNT);
        case MK_ST_PRESSURE: return 0.45f;
        case MK_ST_POSITION: return 0.45f;
        case MK_ST_AIR: return 0.25f;
        case MK_ST_DETUNE: return std::sqrt(9.f / 30.f);
        case MK_ST_VIBRATO: return 0.35f;
        case MK_ST_VIB_RATE: return inverseExpo(5.5f, 2.f, 9.f);
        case MK_ST_VIB_DELAY: return 0.25f / 1.5f;
        case MK_ST_TREM_RATE: return inverseExpo(12.f, 4.f, 24.f);
        case MK_ST_CUTOFF: return inverseExpo(7000.f, 30.f, 18000.f);
        case MK_ST_WIDTH: return 0.7f;
        case MK_ST_ATTACK: return inverseExpo(0.25f, 0.001f, 3.f);
        case MK_ST_RELEASE: return inverseExpo(0.6f, 0.01f, 6.f);
        case MK_ST_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_ST_OCTAVE: return 0.5f;
        case MK_ST_LENGTH: return 1.f;
        default: return 0.f;
    }
}

float mapRobo(int p, float u) {
    switch (p) {
        case MK_RB_MODE: return step(u, MK_ROBO_MODE_COUNT);
        case MK_RB_SPEED: return expo(u, 0.4f, 2.5f);
        case MK_RB_FORMANT: return u * 2.f - 1.f;
        case MK_RB_SOURCE: return step(u, MK_ROBO_SOURCE_COUNT);
        case MK_RB_BRIGHT: return cutoff(u);
        case MK_RB_RELEASE: return release(u);
        case MK_RB_CHORD: return chord(u);
        case MK_RB_OCTAVE: return octave(u);
        case MK_RB_LENGTH: return length(u);
        case MK_RB_GLIDE: return u < 0.01f ? 0.f : expo(u, 0.005f, 0.5f);
        default: return u;
    }
}

float defaultRobo(int p) {
    switch (p) {
        case MK_RB_MODE: return center(0, MK_ROBO_MODE_COUNT);
        case MK_RB_SPEED: return inverseExpo(1.f, 0.4f, 2.5f);
        case MK_RB_FORMANT: return 0.5f;
        case MK_RB_SOURCE: return center(2, MK_ROBO_SOURCE_COUNT);
        case MK_RB_INTONATION: return 0.5f;
        case MK_RB_SMOOTH: return 0.5f;
        case MK_RB_BREATH: return 0.1f;
        case MK_RB_BRIGHT: return inverseExpo(9000.f, 30.f, 18000.f);
        case MK_RB_RELEASE: return inverseExpo(0.05f, 0.01f, 6.f);
        case MK_RB_CHORD: return center(0, MK_POLY_CHORD_COUNT);
        case MK_RB_OCTAVE: return 0.5f;
        case MK_RB_LENGTH: return 1.f;
        default: return 0.f;
    }
}

}  // namespace

extern "C" int32_t mk_gen_param_count(int32_t generator) {
    switch (generator) {
        case MK_GEN_WAVE: return MK_WT_COUNT;
        case MK_GEN_PHYS: return MK_PH_COUNT;
        case MK_GEN_GRAIN: return MK_GR_COUNT;
        case MK_GEN_SAMPLER: return MK_SA_COUNT;
        case MK_GEN_DRONE: return MK_DR_COUNT;
        case MK_GEN_CHIP: return MK_CH_COUNT;
        case MK_GEN_STRINGS: return MK_ST_COUNT;
        case MK_GEN_ROBO: return MK_RB_COUNT;
        default: return 0;
    }
}

extern "C" float mk_map_gen_param(int32_t generator, int32_t param, float u) {
    u = clamp01(u);
    switch (generator) {
        case MK_GEN_WAVE: return mapWave(param, u);
        case MK_GEN_PHYS: return mapPhys(param, u);
        case MK_GEN_GRAIN: return mapGrain(param, u);
        case MK_GEN_SAMPLER: return mapSampler(param, u);
        case MK_GEN_DRONE: return mapDrone(param, u);
        case MK_GEN_CHIP: return mapChip(param, u);
        case MK_GEN_STRINGS: return mapStrings(param, u);
        case MK_GEN_ROBO: return mapRobo(param, u);
        default: return u;
    }
}

extern "C" float mk_gen_param_default(int32_t generator, int32_t param) {
    switch (generator) {
        case MK_GEN_WAVE: return defaultWave(param);
        case MK_GEN_PHYS: return defaultPhys(param);
        case MK_GEN_GRAIN: return defaultGrain(param);
        case MK_GEN_SAMPLER: return defaultSampler(param);
        case MK_GEN_DRONE: return defaultDrone(param);
        case MK_GEN_CHIP: return defaultChip(param);
        case MK_GEN_STRINGS: return defaultStrings(param);
        case MK_GEN_ROBO: return defaultRobo(param);
        default: return 0.f;
    }
}
