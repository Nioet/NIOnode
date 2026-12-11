//! C-Schnittstelle der CHIMERA-Stimme für den Sprachcomputer von NIOnode.
//!
//! Zwei Sorten Aufrufe:
//! - Hauptthread (allozieren): `ch_voice_new`, `ch_plan_new`, `ch_lyrics_new`, `ch_english_*`, alle `*_free`.
//! - Audio-Thread (allozieren nichts): `ch_voice_render`, `ch_voice_set_source`, `ch_voice_schedule`,
//!   `ch_voice_note_on/off`, `ch_voice_stop`, `ch_voice_clock`, `ch_voice_busy`.
//! Fehler in der Planung werden aufgefangen (Null-Zeiger), nie bis in die App durchgereicht.

use chimera::anatomy::human::BodyMix;
use chimera::control::score::{ControlKey, Gesture};
use chimera::control::singer::Singer;
use chimera::engine::{Engine, default_f0};
use chimera::phonetics::Syllable;
use chimera::phonetics::english::EnglishG2P;
use chimera::phonetics::planner::{PhraseInput, PlanOptions, plan_phrases};
use chimera::phonetics::sing::LiveSyllable;
use chimera::voice::human_voice::SourcePatch;
use std::ffi::{CStr, c_char};
use std::io::Read;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::OnceLock;

const MAX_LYRICS: usize = 2048;
const MAX_PLAN: usize = 4000;

/// Eine Stimme: Engine (Atemwege) plus Sänger für gehaltene Silben
pub struct ChVoice {
    engine: Engine,
    singer: Singer,
    /// Silben, die der Sänger gerade nicht hält (getauscht, damit nichts alloziert wird)
    spare: Vec<LiveSyllable>,
    lyrics: *const ChLyrics,
    scratch: Vec<Gesture>,
}

/// Vorgeplante Gesten (Zeiten relativ zu 0) und die Grundtonhöhe, mit der geplant wurde
pub struct ChPlan {
    gestures: Vec<Gesture>,
    f0: f64,
    end: f64,
}

pub struct ChLyrics {
    syllables: Vec<LiveSyllable>,
}

fn g2p() -> &'static EnglishG2P {
    static G2P: OnceLock<EnglishG2P> = OnceLock::new();
    G2P.get_or_init(|| {
        static GZ: &[u8] = include_bytes!("../data/cmudict.txt.gz");
        let mut text = String::new();
        let mut g = EnglishG2P::new();
        if flate2::read::GzDecoder::new(GZ).read_to_string(&mut text).is_ok() {
            g.load_dict(&text);
        }
        g
    })
}

fn body(female: f64, child: f64) -> BodyMix {
    BodyMix::new(female.clamp(0.0, 1.0), child.clamp(0.0, 1.0))
}

unsafe fn text<'a>(p: *const c_char) -> Option<&'a str> {
    if p.is_null() {
        return None;
    }
    unsafe { CStr::from_ptr(p) }.to_str().ok()
}

/// Tabellen und Wörterbuch laden (einmal, nicht auf dem Audio-Thread)
#[unsafe(no_mangle)]
pub extern "C" fn ch_init() {
    let _ = catch_unwind(|| {
        chimera::init();
        g2p();
    });
}

// ---------------------------------------------------------------- Stimme

#[unsafe(no_mangle)]
pub extern "C" fn ch_voice_new(sample_rate: f64, female: f64, child: f64) -> *mut ChVoice {
    catch_unwind(|| {
        let b = body(female, child);
        let mut engine = Engine::new(sample_rate);
        engine.set_body(b);
        let mut singer = Singer::new();
        singer.body = b;
        let mut syl = Vec::with_capacity(MAX_LYRICS);
        syl.push(LiveSyllable::ah());
        let old = singer.set_syllables(syl);
        let mut spare = old;
        spare.reserve(MAX_LYRICS);
        // einmal Stille rechnen: der erste Steuerschritt legt Puffer an
        let mut buf = [0.0f32; 256];
        engine.render(&mut buf);
        Box::into_raw(Box::new(ChVoice { engine, singer, spare, lyrics: std::ptr::null(), scratch: Vec::with_capacity(MAX_PLAN) }))
    })
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `v` aus `ch_voice_new` (oder null)
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_free(v: *mut ChVoice) {
    if !v.is_null() {
        drop(unsafe { Box::from_raw(v) });
    }
}

/// # Safety
/// `v` gültig, `out` hat `n` Plätze
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_render(v: *mut ChVoice, out: *mut f32, n: usize) {
    let (Some(v), false) = (unsafe { v.as_mut() }, out.is_null()) else { return };
    let out = unsafe { std::slice::from_raw_parts_mut(out, n) };
    v.engine.render(out);
}

/// Stimmquelle: Tonhöhe (Hz), Hauch 0…1, Rauheit 0…1, Vibrato (Cent), Druck (cmH2O), Gleiten (s)
///
/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_set_source(v: *mut ChVoice, f0: f64, breathiness: f64, roughness: f64, vibrato: f64, pressure: f64, glide: f64) {
    let Some(v) = (unsafe { v.as_mut() }) else { return };
    let p = SourcePatch {
        f0: Some(f0.clamp(30.0, 1500.0)),
        glide: Some(glide.max(0.002)),
        pressure: Some(pressure),
        breathiness: Some(breathiness.clamp(0.0, 1.0)),
        roughness: Some(roughness.clamp(0.0, 1.0)),
        ..Default::default()
    };
    v.engine.set_source(&p);
    v.singer.vibrato = vibrato.max(0.0);
}

/// Vorgeplante Sprache abspielen (ersetzt, was gerade läuft). Die Tonhöhe wird auf `f0` verschoben, die
/// Sprachmelodie mit `melody` gestreckt (1 = wie geplant, 0 = monoton), die Zeit mit `time` (2 = halb so schnell),
/// der Atem mit `breath`. Gibt das Ende auf der Stimm-Uhr zurück.
///
/// # Safety
/// `v` und `plan` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_schedule(v: *mut ChVoice, plan: *const ChPlan, f0: f64, melody: f64, time: f64, breath: f64) -> f64 {
    let (Some(v), Some(plan)) = (unsafe { v.as_mut() }, unsafe { plan.as_ref() }) else { return 0.0 };
    v.singer.stop_all(&mut v.engine);
    v.scratch.clear();
    let ts = time.clamp(0.1, 10.0);
    for g in plan.gestures.iter().take(MAX_PLAN) {
        let mut g = *g;
        g.t0 *= ts;
        g.t1 *= ts;
        // schnelles Sprechen: Rampen schrumpfen mit (wie Chimeras eigenes Sprechtempo); langsames lässt sie
        if ts < 1.0 && g.targets.get(ControlKey::F0).is_none() && g.targets.get(ControlKey::BREATH).is_none() {
            g.ramp_in *= ts;
            g.ramp_out *= ts;
        }
        if let (Some(h), true) = (g.release_hold.as_mut(), ts < 1.0) {
            *h *= ts;
        }
        if let Some(x) = g.targets.get(ControlKey::F0) {
            g.targets.set(ControlKey::F0, f0 * (x / plan.f0).powf(melody));
        }
        if let Some(b) = g.targets.get(ControlKey::BREATH) {
            g.targets.set(ControlKey::BREATH, b * breath);
        }
        v.scratch.push(g);
    }
    let off = v.engine.schedule(&v.scratch, 0.006, true);
    off + plan.end * ts
}

/// Gehaltene Silbe singen: Silbe `index` der Liedzeile bei MIDI-Note `midi`, Anschlag 0…127
///
/// # Safety
/// `v` gültig, `lyrics` gültig oder null
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_note_on(v: *mut ChVoice, lyrics: *const ChLyrics, index: usize, midi: f64, velocity: f64) {
    let Some(v) = (unsafe { v.as_mut() }) else { return };
    if !lyrics.is_null() && lyrics != v.lyrics {
        if let Some(l) = unsafe { lyrics.as_ref() } {
            let mut next = std::mem::take(&mut v.spare);
            next.clear();
            let n = l.syllables.len().min(next.capacity()).max(1);
            next.extend_from_slice(&l.syllables[..n.min(l.syllables.len())]);
            if next.is_empty() {
                next.push(LiveSyllable::ah());
            }
            v.singer.stop_all(&mut v.engine);
            v.spare = v.singer.set_syllables(next);
            v.lyrics = lyrics;
        }
    }
    v.singer.set_cursor(index);
    v.singer.note_on(&mut v.engine, midi.round().clamp(0.0, 127.0) as u8, velocity);
}

/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_note_off(v: *mut ChVoice, midi: f64) {
    let Some(v) = (unsafe { v.as_mut() }) else { return };
    v.singer.note_off(&mut v.engine, midi.round().clamp(0.0, 127.0) as u8);
}

/// Alles verstummen lassen (Stopp)
///
/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_stop(v: *mut ChVoice) {
    let Some(v) = (unsafe { v.as_mut() }) else { return };
    v.singer.stop_all(&mut v.engine);
    v.engine.stop_speech();
}

/// Die Liedzeile vergessen, die die Stimme hält (vor dem Freigeben einer Liedzeile aufrufen)
///
/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_forget_lyrics(v: *mut ChVoice) {
    if let Some(v) = unsafe { v.as_mut() } {
        v.lyrics = std::ptr::null();
    }
}

/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_clock(v: *const ChVoice) -> f64 {
    unsafe { v.as_ref() }.map_or(0.0, |v| v.engine.clock())
}

/// Ende der Partitur auf der Stimm-Uhr (gehaltene Noten: weit in der Zukunft)
///
/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_score_end(v: *const ChVoice) -> f64 {
    unsafe { v.as_ref() }.map_or(0.0, |v| v.engine.score().end)
}

/// # Safety
/// `v` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_voice_singing(v: *const ChVoice) -> i32 {
    unsafe { v.as_ref() }.map_or(0, |v| v.singer.sounding_note().is_some() as i32)
}

// ---------------------------------------------------------------- Planung (Hauptthread)

/// Sprache planen. `json`: `[{"segments":[{"ipa":"a","stress":1,"wordEnd":true},…],"intonation":"statement","pause":0.3},…]`
///
/// # Safety
/// `json` nullterminiert
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_plan_new(json: *const c_char, female: f64, child: f64, english: i32) -> *mut ChPlan {
    let Some(src) = (unsafe { text(json) }) else { return std::ptr::null_mut() };
    catch_unwind(AssertUnwindSafe(|| {
        let phrases: Vec<PhraseInput> = serde_json::from_str(src).ok()?;
        if phrases.is_empty() {
            return None;
        }
        let b = body(female, child);
        let f0 = default_f0(b);
        let plan = plan_phrases(&phrases, &PlanOptions { body: b, t0: 0.0, f0: Some(f0), english_speech: english != 0, ..Default::default() });
        Some(Box::into_raw(Box::new(ChPlan { gestures: plan.gestures, f0, end: plan.end })))
    }))
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `p` aus `ch_plan_new` oder null
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_plan_free(p: *mut ChPlan) {
    if !p.is_null() {
        drop(unsafe { Box::from_raw(p) });
    }
}

/// # Safety
/// `p` gültig
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_plan_end(p: *const ChPlan) -> f64 {
    unsafe { p.as_ref() }.map_or(0.0, |p| p.end)
}

/// Liedzeile aus Silben. `json`: `[{"text":"","onset":[{"ipa":"b"}],"nucleus":{"ipa":"a"},"coda":[],"wordEnd":true},…]`
///
/// # Safety
/// `json` nullterminiert
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_lyrics_new(json: *const c_char) -> *mut ChLyrics {
    let Some(src) = (unsafe { text(json) }) else { return std::ptr::null_mut() };
    catch_unwind(AssertUnwindSafe(|| {
        let syl: Vec<Syllable> = serde_json::from_str(src).ok()?;
        let mut syllables: Vec<LiveSyllable> = syl.iter().map(LiveSyllable::from).collect();
        syllables.truncate(MAX_LYRICS);
        if syllables.is_empty() {
            syllables.push(LiveSyllable::ah());
        }
        Some(Box::into_raw(Box::new(ChLyrics { syllables })))
    }))
    .ok()
    .flatten()
    .unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `l` aus `ch_lyrics_new` oder null
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_lyrics_free(l: *mut ChLyrics) {
    if !l.is_null() {
        drop(unsafe { Box::from_raw(l) });
    }
}

// ---------------------------------------------------------------- Englisch

/// 1, wenn das Wort im englischen Aussprachewörterbuch (CMUdict) steht
///
/// # Safety
/// `word` nullterminiert
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_english_known(word: *const c_char) -> i32 {
    let Some(w) = (unsafe { text(word) }) else { return 0 };
    catch_unwind(|| g2p().has(&w.to_lowercase()) as i32).unwrap_or(0)
}

/// Englische Aussprache eines Wortes als Laute, getrennt durch Leerzeichen, Betonung als Ziffer hinter dem
/// Vokal ("h ɛ0 l oʊ1"). Gibt die Länge zurück (0: nichts); schreibt höchstens `cap - 1` Bytes und eine Null.
///
/// # Safety
/// `word` nullterminiert, `out` hat `cap` Plätze
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ch_english_ipa(word: *const c_char, out: *mut c_char, cap: usize) -> usize {
    let Some(w) = (unsafe { text(word) }) else { return 0 };
    if out.is_null() || cap == 0 {
        return 0;
    }
    let s = catch_unwind(|| {
        let segs = g2p().word(w, true);
        let mut s = String::new();
        for seg in &segs {
            if !s.is_empty() {
                s.push(' ');
            }
            s.push_str(&seg.ipa);
            if let Some(st) = seg.stress {
                s.push(char::from(b'0' + st.min(2)));
            }
        }
        s
    })
    .unwrap_or_default();
    let bytes = s.as_bytes();
    // nur an Zeichengrenzen abschneiden
    let mut n = bytes.len().min(cap - 1);
    while n > 0 && !s.is_char_boundary(n) {
        n -= 1;
    }
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), out as *mut u8, n);
        *out.add(n) = 0;
    }
    n
}
