# Musikapp – Konzept

Eine Mac-App (später iPad/iPhone) für IDM/Glitch im Geist von Autechre und Funkstörung.
Leitbild: **ein modernes Jeskola Buzz** – Maschinen frei verkabeln, Patterns im Tracker schreiben –
erweitert um generative Werkzeuge, die Patterns von selbst weiterentwickeln.

## Drei Ansichten

1. **Maschinen** – Generatoren (Drums, Synths, Sampler) und Effekte als Kästen, frei verkabelt bis zum Master.
2. **Pattern** – Tracker-Editor pro Maschine. Zusätzliche Spalten für Wahrscheinlichkeit, Ratchet und Micro-Timing.
   Jede Spur hat ihre eigene Länge (Polymetrik).
3. **Sequenz** – Patterns im Song anordnen; optional „Mutate“-Automatik pro Spur.

Auf dem iPhone: dieselben Projekte, aber eine Touch-Ansicht (Grid, XY-Pad, Makros) statt des Trackers.

## Maschinen (erste Auswahl)

| Typ | Maschine | Zweck |
|---|---|---|
| Generator | FM-Drum | Kicks, metallische Clicks, Snares, Noise-Hits |
| Generator | FM/Wavetable-Synth | Flächen, Bässe, Leads |
| Generator | Slicer | Breaks laden, zerschneiden, neu anordnen (Funkstörung) |
| Generator | Sprache | Systemstimmen sprechen eigenen Text; Wörter per Note, dehnen, transponieren, zerhacken |
| Effekt | Stutter / Beat-Repeat | Wiederholungen, Ratchets im Audio |
| Effekt | Bitcrush / Samplerate | Digitale Zerstörung |
| Effekt | Granular | Klang in Körner zerlegen, einfrieren |
| Effekt | Delay / Reverb | Raum |
| Modulator | Random-LFO, Euklid, Mutate | Generative Steuerung beliebiger Parameter |

## Technik

- **Swift + SwiftUI** für die Oberfläche, ein Code-Stand für macOS und iOS.
- **DSP-Kern in C++** (echtzeitsicher, keine Allokationen im Audio-Thread), angebunden über AVAudioEngine.
- **Projekte als Dokumente in iCloud Drive** → auf dem iPhone weiterarbeiten.
- Später möglich: **AUv3-Plugin**, damit die Maschinen auch in Logic/AUM laufen.
- Benötigt **Xcode** (App Store, kostenlos). Der Engine-Kern lässt sich vorher schon als Swift-Package bauen.

## Erste spielbare Version (MVP)

- Audio-Engine mit Clock, Polymetrik, Wahrscheinlichkeit, Ratchets, Micro-Timing
- FM-Drum-Maschine, eine Effekt-Kette (Stutter + Bitcrush)
- Einfacher Pattern-Editor im Tracker-Stil, Play/Stop, Tempo
- Mutate-Knopf
- WAV-Export

## Wunschliste (Stand 6.12.2026, vom Nutzer)

Was die App einfach und intuitiv leisten soll – und welche Bausteine dafür nötig sind:

| Ziel | Was dafür fehlt |
|---|---|
| Effekt-Patterns: Effekte im Pattern/Arrangement steuern | ✅ Effekt-Tracker in der Pattern-Ansicht, Effekt-Spuren im Arrangement, Live-Werte im Panel |
| Verzerrte Stimmen wie in Aphex Twins „Windowlicker“ | ✅ Pitch, Stimme (Formant), Körner, Sprach-Generator (eigener Text, Systemstimmen), Vocoder (Träger intern oder Spur) · offen: Sample-Aufnahme direkt in der App |
| Das Instrument der Doctor-Who-Titelmelodie, Theremin | ✅ Bass-Synth: Weich (Dreieck/Sinus), Vibrato mit Einsatz, Band-Leiern; Presets Theremin, Sci-Fi-Melodie/-Bass; Band-Maschine |
| Klicks wie in Björks „Cocoon“, „It's in Our Hands“ | ✅ Presets Mikroklick, Knister, Tropfen, Zahnrad; Körner-Maschine für Klick-Wolken |
| Natur- und verzerrte Geräusche wie auf Björks „Utopia“ (Arca) | ✅ Slicer + Körner (Einfrieren) + Resonator · offen: Spektral-Verbiegen |
| Einstellbarer Braaam, Trompeten und Hörner | ✅ Generator Blech: Trompete/Horn/Posaune/Tuba, heller je lauter, Lippen-Rutsch, Growl, Dämpfer, Satz bis 8 Spieler; Braaam mit Tiefe/Dreck/Öffnen |
| Hyperpop, Flume, Richard Devine | ✅ Pumpe, Pitch für Vocal-Chops, Poly-Synth (Supersaw, Akkorde), LFOs auf alle Regler |
