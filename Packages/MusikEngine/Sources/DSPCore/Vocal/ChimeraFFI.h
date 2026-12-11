// C-Schnittstelle der CHIMERA-Stimme (Rust, Packages/MusikEngine/Rust/chimera-ffi/src/lib.rs).
// Hauptthread: ch_init, ch_voice_new/free, ch_plan_*, ch_lyrics_*, ch_english_*.
// Audio-Thread (alloziert nichts): ch_voice_render/set_source/schedule/note_on/note_off/stop/clock/singing.
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ChVoice ChVoice;
typedef struct ChPlan ChPlan;
typedef struct ChLyrics ChLyrics;

void ch_init(void);
ChVoice *ch_voice_new(double sampleRate, double female, double child);
void ch_voice_free(ChVoice *v);
void ch_voice_render(ChVoice *v, float *out, size_t n);
void ch_voice_set_source(ChVoice *v, double f0, double breathiness, double roughness, double vibratoCents, double pressure, double glide);
double ch_voice_schedule(ChVoice *v, const ChPlan *plan, double f0, double melody, double time, double breath);
void ch_voice_note_on(ChVoice *v, const ChLyrics *lyrics, size_t index, double midi, double velocity);
void ch_voice_note_off(ChVoice *v, double midi);
void ch_voice_stop(ChVoice *v);
void ch_voice_forget_lyrics(ChVoice *v);
double ch_voice_clock(const ChVoice *v);
double ch_voice_score_end(const ChVoice *v);
int32_t ch_voice_singing(const ChVoice *v);

ChPlan *ch_plan_new(const char *json, double female, double child, int32_t english);
void ch_plan_free(ChPlan *p);
double ch_plan_end(const ChPlan *p);
ChLyrics *ch_lyrics_new(const char *json);
void ch_lyrics_free(ChLyrics *l);

int32_t ch_english_known(const char *word);
size_t ch_english_ipa(const char *word, char *out, size_t cap);

#ifdef __cplusplus
}
#endif
