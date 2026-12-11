# NIOnode

IDM/Glitch-Groovebox im Geist von Jeskola Buzz – Tracker, Polymetrik, generative Werkzeuge, Slicer, Bass-Synth und Arrangement.
Konzept und Ausbauplan: [KONZEPT.md](KONZEPT.md).

## Starten

`Musikapp.xcodeproj` in Xcode öffnen, oben „My Mac“ wählen, **⌘R**. Die App heißt **NIOnode**.
Das Icon zeichnet `Tools/make_icon.swift` (`swift Tools/make_icon.swift icon.png`).

## Der Tracker

Jede Spalte ist eine Spur, jede Zeile eine 16tel-Note. Jede Spur hat ihre eigene Länge –
dadurch laufen Spuren gegeneinander (7 gegen 16 gegen 5 …) und es entstehen Polyrhythmen.

Eine Zeile pro Spur: `C0 +7 50 3 +2`

| Spalte | Bedeutung | Eingabe |
|---|---|---|
| `C0` | Velocity, Trigger an | Hex `01`–`FF` |
| `+7` | Tonhöhe in Halbtönen (Bass-Synth: Notenname `C-2`) | `0`–`24`, `−` für negativ · Buchstaben = Noten |
| `50` | Wahrscheinlichkeit in % | `01`–`99` (leer = immer) |
| `3` | Ratchet: so oft wird die Note in der Zeile wiederholt | `2`–`8` |
| `+2` | Micro-Timing: früher/später | `0`–`9`, `−` für früher |

### Tasten (Raster muss angeklickt sein)

| Taste | Funktion |
|---|---|
| Pfeile | Cursor bewegen |
| Tab / ⇧Tab | nächste / vorige Spur |
| ↩ | Trigger an/aus |
| Ziffern, `a`–`f` | Wert eingeben (Cursor springt danach weiter) |
| `−` | Vorzeichen umdrehen |
| ⌫ (Rückschritt) | ganze Zeile leeren (Trigger, Note, Chance, Ratchet, Timing, Schritt-Werte) |
| `.` oder Entf (⌦) | nur das Feld unter dem Cursor löschen |
| `<` `>` | Schrittweite des Cursors nach einer Eingabe |
| Leertaste | Play / Stop |
| ⌘Z / ⇧⌘Z | Rückgängig / Wiederholen |
| ⇧⌘M | alle Spuren mutieren |

Zweiter Klick auf die Velocity-Spalte schaltet den Trigger ebenfalls um.

## Rechts: die ausgewählte Spur

- **Preset** – Kick, Snare, Hat, Click, Metall, Zap, Blip, Noise, Sub, Glas, Knirsch, Tom
- **Klang / FM / Rauschen** – alles ist eine FM-Drum-Stimme; hohe FM-Ratio + Feedback = metallisch/kaputt
- **Euklid** – verteilt n Schläge gleichmäßig über die Spurlänge
- **Mutieren** – verändert das Pattern zufällig (Noten, Ratchets, Wahrscheinlichkeit, Timing, Tonhöhe)
- **Evolve** – mutiert die Spur automatisch bei jedem Takt, während sie läuft
- Doppelklick auf einen Regler-Namen setzt den Standardwert
- **Wert anklicken** öffnet ein Eingabefeld: Zahl tippen und ↩ drücken, Esc bricht ab. Ohne Einheit
  gilt die angezeigte (bei „80 ms“ heißt „120“ also 120 ms); mit Einheit geht auch „1.5 k“, „2 s“, „L 30“.
- Jede Reglerbewegung ist ein eigener Schritt für ⌘Z
- **Stumm / Solo** stehen oben neben dem Namen (auch im Tracker-Kopf, im Arrangement und auf den Maschinen)

### Snare-Paket: nie zweimal gleich

- **Variation** (Abschnitt „Lebendigkeit“): Jeder Schlag weicht zufällig von den Klangwerten ab –
  Tonhöhe, Sweep, FM, Rauschen. 20–40 % klingt lebendig, ab 70 % zerfällt die Snare in lauter verschiedene Geräusche.
  Wirkt auch beim Bass-Synth (Filter, Hüllkurve, Wellenform) und beim Slicer (Stimmung, Ausklang).
- **Schritt-Werte** (Knopf über den Klangreglern): eingeschaltet stellen die Regler nur den Schlag in
  der Zeile unter dem Tracker-Cursor ein – wie Parameter-Locks bei Elektron. Geänderte Regler werden
  orange, das × daneben nimmt den Wert wieder weg. Bis zu 4 Werte je Schlag; im Tracker zeigt ein
  orangener Balken am rechten Rand, welche Zeilen eigene Werte haben. Mit ↑↓ die Zeile wechseln.
- **Resonator** (Maschine): vier gestimmte Kammfilter. Struktur links = Saite, rechts = Metall/Fell.
  Snare → Resonator macht aus dem Rauschen einen seltsamen, gestimmten Ton.

**Rezept für verdrehte Snares:** FM-Ratio krumm (1,41 / 2,7), FM-Menge und Feedback hoch, kurzer
starker Pitch-Sweep, Rauschen 40–70 %, Variation 40 %; dann Snare → Resonator (Wet 50 %) → Ringmod →
kurzer Hall. Einzelne Schläge mit Schritt-Werten umstimmen oder lang rauschen lassen.

## Slicer (Samples zerschneiden)

Jede Spur kann statt der FM-Drum ein **Sample** spielen: oben im rechten Panel auf „Slicer“ umschalten,
dann eine Audiodatei (WAV, AIFF, MP3, M4A, CAF – bis 30 s) auf die Wellenform ziehen oder „Laden …“.
Das Sample wird in gleich große **Scheiben** geschnitten; ein Klick auf eine Scheibe spielt sie vor.
Das Sample wird in die Projektdatei eingebettet und reist so mit (auch aufs iPhone).

Welche Scheibe ein Trigger im Tracker spielt, bestimmt der **Modus**:

| Modus | Zeile | Tonhöhen-Spalte (`+7`) |
|---|---|---|
| Schritt | Zeile 5 spielt Scheibe 5 – ein Break läuft so original durch | verschiebt: `+3` spielt 3 Scheiben weiter |
| Scheibe | egal | wählt die Scheibe direkt (`+0` … `+24`, negativ zählt von hinten) |
| Tonhöhe | wählt die Scheibe | stimmt die Scheibe um |

- **Tempo-Sync** an: jede Scheibe dauert genau eine 16tel – ein Loop passt sich ans Tempo an (und klingt dabei höher/tiefer)
- **Länge** unter 1 hackt die Scheibe ab, über 1 läuft sie in die nächste hinein
- **Ausklang** macht jede Scheibe perkussiv kurz
- **Rückwärts** / **Durcheinander**: Wahrscheinlichkeit für rückwärts bzw. eine zufällige Scheibe – zusammen mit Ratchets, Wahrscheinlichkeit und Evolve entsteht der typische zerhackte Break

## Bass-Synth (Noten spielen)

Oben im rechten Panel auf **Bass-Synth** umschalten (oder ein Bass-**Preset** wählen: Acid, Sub-Bass,
Pluck, Reese, Pad, Lead, Theremin, Sci-Fi-Melodie, Sci-Fi-Bass). Monophon, mit zwei Oszillatoren (Sägezahn → Rechteck, verstimmbar), Sub-Oszillator,
4-Pol-Tiefpass mit Resonanz und eigener Hüllkurve, Akzent über die Velocity und Glide.

**Noten eingeben:** Cursor in die Tonhöhen-Spalte (zweite Spalte) setzen und auf der Tastatur spielen –
wie in jedem Tracker, nach der *Position* der Tasten (QWERTZ und QWERTY gleich):

| Reihe | Tasten | Noten |
|---|---|---|
| untere | `Y S X D C V G B H N J M` (QWERTY: `Z` statt `Y`) | C C# D D# E F F# G G# A A# H |
| obere | `Q 2 W 3 E R 5 T 6 Z 7 U` (QWERTY: `Y` statt `Z`) | eine Oktave höher |

- `*` / `/` – Oktave für die Eingabe hoch/runter (Anzeige unten in der Statuszeile)
- Eine Note ohne Velocity bekommt automatisch `C0`; die Velocity-Spalte steuert Lautstärke und – mit **Akzent** – wie weit das Filter aufgeht
- **Notenlänge** bestimmt, wie lange eine Note gehalten wird (ganz rechts: bis zur nächsten Note); mit **Glide** gleitet sie zur nächsten
- Die Klaviatur im Panel spielt Noten zum Ausprobieren
- **Weich** macht die Welle runder: Mitte = Dreieck, rechts = reiner Sinus (Theremin, Flöte)
- **Vibrato & Band:** Vibrato-Tempo und -Tiefe, **Vib.-Einsatz** (setzt erst nach dem Anschlag ein,
  wie bei einem Thereminspieler) und **Band-Leiern** (Tonhöhe schwankt wie ein altes Tonband)
- Bei Drum-Spuren tippen Buchstaben in der Tonhöhen-Spalte ebenfalls Noten (C-2 = Originalstimmung), Ziffern bleiben Halbtonzahlen

## Poly-Synth (Akkorde, Supersaw, Flächen)

Ein Generator für Akkorde: **eine Note im Tracker spielt den ganzen Akkord**.

- **Akkordtyp** als Tasten: Einzelton, Oktave, Quinte, Dur, Moll, Sus2/4, Dur 7, Moll 7, Maj 7, Moll 9,
  Add 9, Vermindert, Cluster. Mit **Schritt-Werte** bekommt jede Zeile ihren eigenen Akkord.
- **Lage** eng / offen / weit, **Anschlag** (Strum, Töne nacheinander), **Notenlänge** bis „halten“.
- **Supersaw:** 1–7 verstimmte Oszillatoren pro Ton, Breite im Stereofeld, Wellenform, Drift (leichtes Schwanken).
- **Filter** mit eigener Hüllkurve, dazu ADSR für die Lautstärke. Bis zu 16 Stimmen.
  Eine neue Note lässt die alten ausklingen.
- Presets: Supersaw, Breit-Akkord, Fläche, Stab, Glas, Hyperpop-Lead.

So kommt er ins Projekt: **Maschinen → Neue Maschine → Generator → Poly-Synth**. Alternativ
schaltest du eine bestehende Spur rechts oben auf „Poly-Synth“ um.

## Blech (Trompete, Horn, Posaune, Tuba – und Braaam)

**Neue Maschine → Generator → Blech** (oder eine Spur rechts oben auf „Blech“ umschalten). Wie echtes
Blech wird der Ton **heller, je lauter** er angeblasen wird – die Velocity im Tracker ist also Klangfarbe:
leise Noten weich, laute schmettern.

- **Instrument:** Trompete (hell), Horn (weich, rund), Posaune, Tuba – Trichter und Körper des Klangs.
- **Klang:** Helligkeit, Dynamik (wie stark die Helligkeit der Lautstärke folgt), Dämpfer (offen → gestopft).
- **Spielweise:** Anblasen (Stoß bis langsames Anschwellen), Ausklingen beim Halten, Release, Atem,
  Lippen-Rutsch (Ton kommt von unten), verzögertes Vibrato, Growl (Flatterzunge).
- **Satz & Akkord:** Akkordtyp wie beim Poly-Synth, Spieler je Ton (Solo bis 8 = ganzer Satz, leicht
  verstimmt und versetzt einsetzend), Verstimmung/Breite, Oktave, Notenlänge.
- **Braaam:** Tiefe (eine und zwei Oktaven darunter), Dreck (Verzerrung je Ton), Öffnen (reißt die Helligkeit
  nach dem Anschlag auf und schließt sie langsam). „Braaam laden“ holt das Preset, dann formen.
- **Presets:** Trompete, Gestopfte Trompete, Waldhorn, Posaune, Tuba, Blechsatz, Fanfare, Jazz-Growl ·
  Braaam, Tiefes Dröhnen, Sci-Fi-Horn, Riss.

## Sprache (Stimmen, die deinen Text sprechen)

Ein Generator, der **sagt, was du tippst** – mit den Systemstimmen des Macs/iPhones. Der **Vocoder**
macht daraus eine Roboterstimme (siehe Effekte).

- **Was gesagt wird:** Text oben rechts eintippen. Nach einer kurzen Tipp-Pause wird neu gesprochen.
  Auszeichnung: `*betont*`, `|` kurze Pause, `{abc}` buchstabieren.
- **Stimme:** deutsche Stimmen zuerst, dann eigene Stimme (Personal Voice), englische Stimmen,
  Effektstimmen (Zarvox, Whisper, Bubbles … – die sprechen nur Englisch) und andere Sprachen.
  **Sprechtempo** und **Stimmlage** ändern die Sprechweise selbst (mit natürlicher Satzmelodie).
  **Wort für Wort sprechen** nimmt jedes Wort einzeln auf: saubere Schnitte, aber roboterhaft.
- **Mehr und bessere Stimmen** (Premium-Qualität): Systemeinstellungen → Bedienungshilfen →
  Gesprochene Inhalte → Systemstimme → Stimmen verwalten. Danach im Stimmen-Menü „Liste aktualisieren“.
- **Wörter:** Die Aufnahme zeigt jedes Wort. Klick auf ein Wort spielt es.
- **Noten spielen:** *Satz* – jede Note spricht den ganzen Text. *Der Reihe nach* – jede Note das
  nächste Wort. *Wort per Note* – C-2 = 1. Wort, C#2 = 2. Wort … (so baust du Sätze im Tracker neu).
  *Zufall* – ein zufälliges Wort.
- **Tonhöhe** (±24 HT, dazu die Note) und **Tempo** (¼× bis 4×) wirken unabhängig voneinander.
  Kleine **Korngröße** (unter 15 ms) macht einen summenden Roboter, **Streuung** verschmiert zu einer Wolke.
  **Rückwärts** ist eine Wahrscheinlichkeit pro Note, **Länge** schneidet nach n Sechzehnteln ab.
- Alle Regler können **Schritt-Werte** haben und von **LFOs** bewegt werden.
- Presets: Natürlich, Wort für Wort, Wortsalat, Gedehnt, Roboter, Micky, Dämon, Stotterer, Wolke.
- Die Aufnahme wird im Projekt gespeichert – auf dem iPhone klingt sie gleich, auch wenn die Stimme
  dort fehlt.

So kommt sie ins Projekt: **Maschinen → Neue Maschine → Generator → Sprache**, oder eine Spur
rechts auf „Sprache“ umschalten.

## LFOs (Regler automatisch bewegen)

Ein **LFO** (Low Frequency Oscillator) ist ein langsamer Oszillator. Er macht selbst keinen Klang,
sondern dreht automatisch an Reglern anderer Maschinen. Mit ihm baust du Wah-Sweeps, Tremolo, Vibrato
und Zufallssprünge, ohne etwas einzutippen. LFOs sind die violetten Kästen in der Maschinen-Ansicht.

| Aktion | So geht's |
|---|---|
| LFO anlegen | Neue Maschine → Modulator → LFO |
| Ziel festlegen | vom violetten Punkt rechts am LFO auf eine Maschine ziehen (nimmt Cutoff bzw. Tonhöhe). Den Regler wechselst du rechts im Ziel-Menü |
| Direkt von der Maschine aus | Rechtsklick auf Generator oder Effekt → „Mit LFO bewegen“ → Neuer LFO → Regler |
| Tiefe | pro Ziel, −100 … +100 %. 100 % = der ganze Reglerbereich um den Grundwert, negativ = gegenläufig |
| Form | Sinus, Dreieck, Säge auf/ab, Rechteck, Zufall (Stufen), Zufall weich |
| Tempo | „Im Takt“ von 1/16 bis 16 Takte, auch krumme Längen wie 3/16, 5/16, 7/16. Oder „Frei“ von 0,02 bis 30 Hz |
| Stumm | M am Kasten: der LFO hält an, die Regler stehen auf ihren Grundwerten |

- Ein LFO bewegt bis zu 8 Regler, es gibt bis zu 16 LFOs.
- Bewegte Regler werden im Inspector violett und laufen sichtbar mit.
- Der LFO setzt auf Effekt-Patterns und Schritt-Werten auf, statt sie zu überschreiben.
- Beim Start beginnt jeder LFO an derselben Stelle. Auch „Zufall“ ist deshalb bei jedem Abspielen
  und im WAV-Export gleich.

**Ideen:**
- Zufall im 1/16-Takt auf den Filter-Cutoff klingt glitchig wie Autechre.
- Zufall weich über 4 Takte auf die Pitch-Streuung macht es lebendig.
- Drei LFOs mit 3/16, 5/16 und 7/16 auf verschiedenen Effekten ergeben Muster, die sich nie wiederholen.
- Ein Sinus mit 6 Hz auf der Bass-Tonhöhe ergibt Vibrato.

## Spuren umstellen und gruppieren

- **Reihenfolge:** Spurkopf im Tracker (nach links/rechts) oder im Arrangement (nach oben/unten) ziehen –
  die anderen Spuren rücken schon beim Ziehen zur Seite, Loslassen setzt die Spur dort ab.
- **Gruppen** (wie Track-Stapel in Logic): Rechtsklick auf einen Spurkopf → „Neue Gruppe mit dieser Spur“
  oder „Neue Gruppe mit …“. Eine Spur direkt unter den Gruppenkopf oder zwischen zwei Mitglieder ziehen =
  in die Gruppe (sie rückt schon beim Ziehen ein); aus der Gruppe heraus ziehen oder „Aus … entfernen“ nimmt
  sie heraus. Im Arrangement sind Mitglieder eingerückt, mit einer Linie in der Gruppenfarbe.
- Der **Gruppenkopf** steht im Tracker als farbiges Band über den Spalten, im Arrangement als eigene Zeile
  mit einer Übersicht aller Regionen. Pfeil = auf-/zuklappen (zugeklappt verschwinden die Spalten bzw.
  Zeilen; im Arrangement auch Doppelklick in die Zeile). **M**/**S** schalten die ganze Gruppe stumm/solo.
  **Umbenennen:** Doppelklick auf den Namen (oder Rechtsklick → „Umbenennen …“), ↩ übernimmt.
  Rechtsklick außerdem: Farbe, Gruppe auflösen.
- Den Gruppenkopf ziehen verschiebt die ganze Gruppe. Alles lässt sich mit ⌘Z rückgängig machen und wird
  im Projekt gespeichert. Am Klang ändert die Reihenfolge nichts.

## Patterns und Arrangement (⌘3)

**Pattern-Bank:** Jede Spur hat bis zu 64 eigene Patterns (00–3F). Im Spurkopf des Trackers
schaltet `◂ 00 ▸` um, `+` legt ein neues an; Rechtsklick oder rechtes Panel: Neu / Kopie / Löschen.
Jedes Pattern hat seine eigene Länge – die Polymetrik bleibt.

**Arrangement (⌘3)** – wie in Logic: Spuren als Zeilen, Zeit nach rechts, Patterns als farbige **Regionen**.
Eine Region spielt ihr Pattern in Schleife, so lange sie ist (die Kerben zeigen jede Wiederholung).

| Aktion | So geht's |
|---|---|
| Region anlegen | Pattern aus der Palette (rechts) ins Arrangement ziehen · auf leerer Fläche ziehen · Doppelklick auf leere Fläche |
| Verschieben | Region ziehen – auch auf eine andere Spur (das Pattern wird dorthin kopiert). Regionen im Weg rücken zur Seite statt überschrieben zu werden (wie „Shuffle“ in Logic); nur die rechte Kante ziehen kürzt den Nachbarn |
| Kopieren | mit ⌥ ziehen · ⌘D setzt eine Kopie direkt dahinter |
| Länge ändern | rechte Kante ziehen · ⇧← / ⇧→ |
| Löschen | Region anklicken, ⌫ · Rechtsklick → Löschen |
| Pattern bearbeiten | Doppelklick auf die Region oder ↩ (öffnet den Tracker) |
| Variation | „Eigenes Pattern“ – die Region bekommt eine Kopie, die man ändern kann, ohne die anderen zu verändern |
| Loop-Bereich | gelber Balken oben im Lineal: ziehen, Ränder verschieben oder neu aufziehen |
| Startposition | ins Lineal (unter dem gelben Balken) klicken |
| Zoom | Regler oben rechts oder Pinch auf dem Trackpad |

**Loop / Song** (Transportleiste oder Transport → Modus): *Loop* wiederholt je Spur das gerade
bearbeitete Pattern, *Song* spielt das Arrangement und springt am Loop-Ende zurück zum Loop-Anfang.
Leertaste im Arrangement schaltet automatisch auf Song. „WAV → Song“ rendert den Loop-Bereich als Datei.

Ansichten: ⌘1 Pattern · ⌘2 Maschinen · ⌘3 Song.

## Maschinen-Ansicht (⌘2)

Wie in Buzz: jede Spur, jeder Effekt und der Master ist ein Kasten, die Kabel bestimmen den Signalweg.
⌘1 / ⌘2 (oder der Schalter oben) wechselt zwischen Pattern und Maschinen.

**Generator, Effekt oder LFO?** (rechts: Einstellungsfenster, am linken Rand breiter ziehen)

- **Generator** (blau) **erzeugt** Klang: FM-Drum, Slicer, Bass-Synth, Poly-Synth, Sprache, Blech. Jeder Generator
  ist eine eigene Spur im Tracker und im Song. Es gibt bis zu 8 davon.
- **Effekt** (braun) **bearbeitet** den Klang, der per Kabel hineinläuft: Filter, Delay, Hall und so weiter.
  Effekte haben keine Noten, nur Effekt-Patterns.
- **Neue Maschine** (oben links oder Rechtsklick auf die freie Fläche) hat zwei getrennte Abschnitte.
  Ein neuer Generator braucht eine freie Spur. Sind alle 8 belegt, lösche vorher einen:
  auswählen + ⌫, oder Rechtsklick → „Generator löschen“.
- **M** = Stumm, **S** = Solo (Generatoren). Bei Effekten: **M** = Stumm (es kommt nichts mehr heraus),
  **B** = Bypass (das Signal läuft unbearbeitet durch).
- **LFO** (violett) **bewegt Regler** anderer Maschinen, siehe unten.

| Aktion | So geht's |
|---|---|
| Kasten verschieben | ziehen – beim Loslassen rastet er aufs Punkteraster ein |
| Aufräumen | Knopf „Aufräumen“ oben (oder Rechtsklick auf die freie Fläche): Signalfluss in Spalten von links nach rechts, alles auf dem Raster, LFOs darunter. ⌘Z macht es rückgängig |
| Verbinden | vom Punkt rechts am Kasten auf ein Ziel ziehen – oder ⇧ gedrückt halten und Kasten ziehen |
| Lautstärke einer Verbindung | Pfeil in der Kabelmitte anklicken, rechts einstellen (0–150 %) |
| Neue Effekt-Maschine | Rechtsklick auf freie Fläche → „Neue Maschine“ |
| Löschen | auswählen, ⌫ – oder Rechtsklick |
| Spur bearbeiten | Doppelklick auf eine Spur → Pattern-Editor |
| Play / Stop | Leertaste |

Kabel docken immer an der Seite an, die dem anderen Kasten zugewandt ist (meist rechts → links, bei
übereinander stehenden Kästen unten → oben). Mehrere Kabel an derselben Seite werden nebeneinander aufgefächert.

Eine Spur kann an mehrere Ziele gehen (z. B. trocken zum Master und parallel in den Delay).
Rückkopplungs-Schleifen werden abgelehnt. Bis zu 32 Effekt-Maschinen, jede Sorte beliebig oft.

Jede Spur-Maschine hat oben rechts **M** (stumm) und **S** (solo). Dieselben Schalter
stehen als „Stumm“/„Solo“ auch im Inspector der Spur.

**Effekt-Maschinen** (Regler im rechten Panel, wenn ausgewählt):

- **Stutter** – HOLD gedrückt halten wiederholt das gerade Gespielte; „Zufall“ macht das automatisch
- **Crush** – Bits und Samplerate reduzieren
- **Filter** – Cutoff, Resonanz, LP → BP → HP
- **Delay** – Ping-Pong im Tempo, mit Dry/Wet
- **Drive** – Sättigung bis Zerre
- **Ringmod** – metallische Seitenbänder
- **Resonator** – gestimmte Kammfilter: Tonhöhe, Struktur (Saite → Metall), Ausklang, Helligkeit, Dry/Wet
- **Stimme** – Formant-Filter: macht aus allem Vokale (A E I O U), Formant verschieben, Resonanz, Drive.
  Den Vokal per Effekt-Pattern bewegen, und die Maschine „spricht“
- **Pitch** – Tonhöhe verschieben ohne Tempo zu ändern (±24 Halbtöne, Fein in Cent). Körnung = Korngröße,
  Streuung macht es kaputt-körnig, Feedback stapelt Oktaven (Shimmer)
- **Körner** – Granular-Wolke aus dem, was hereinkommt: Größe, Dichte, Streuung (wie weit zurück),
  Tonhöhe, Ton-Zufall, Rückwärts-Chance, **Einfrieren** (hält den Puffer fest), Mix
- **Band** – altes Tonband: Leiern, Flattern, Sättigung, Ton (dumpfer), Rauschen
- **Pumpe** – Sidechain-Pumpen im Tempo ohne Kabel: Tiefe, Takt (1/16 bis 1 Takt), Erholung, Kurve
- **Vocoder** – Roboterstimme: was per Kabel hineinläuft (die **Stimme**, am besten der Sprach-Generator)
  formt einen **Träger**, der Tonhöhe und Klang liefert. Träger: eingebaute Säge, Puls oder Rauschen
  (Flüstern) – Tonhöhe per Regler oder als Melodie im Effekt-Pattern – oder **eine Spur**, z. B. der
  Poly-Synth für gesungene Akkorde. Regler: Bänder (8–32, mehr = verständlicher), Reaktion (wie schnell
  die Bänder abklingen), Formant (Mickymaus ↔ Riese), Zischlaute (S/T/F der Stimme direkt dazu), Dry/Wet.
  Im Inspektor oben: Stimme anschließen, Träger wählen und „Nur über den Vocoder hören“ – entfernt die
  Kabel der Träger-Spur, damit der Synth nicht zusätzlich pur zu hören ist.
- **Hall** – vom kleinen Raum bis zur Endlosfläche: Größe, Nachhall (0,2–20 s), Dämpfung (dunkler),
  Pre-Delay, Low-Cut (hält den Bass sauber), Modulation (Chorus-Schimmer im Nachhall), Dry/Wet.
  **Nachhall ganz nach rechts = Freeze**: Der Hall hält den Klang endlos fest, neue Klänge kommen
  nicht mehr dazu – zurückdrehen lässt ihn ausklingen. Tipp: als **Send** verwenden – Spuren
  zusätzlich zum Master auch in den Hall verbinden, dort **Dry auf 0** und Wet auf 100 %, Hall → Master.
  Mit der Lautstärke der Verbindung (Pfeil anklicken) bestimmst du pro Spur, wie viel Hall sie bekommt.

Neue Projekte starten mit: alle Spuren → Stutter → Crush → Filter → Master, dazu ein Delay
als Send, der in den Stutter zurückläuft. Alte Projekte (mit „Delay-Send“) werden automatisch
in dieses Netz übersetzt.

### Effekt-Patterns: Effekte bewegen sich mit

Wie in Buzz haben Effekt-Maschinen eigene Patterns im Tracker: In der **Pattern-Ansicht**
oben auf **Effekte** umschalten (oder Doppelklick auf einen Effekt-Kasten, oder im Inspector
„Effekt-Patterns“). Jede Maschine ist eine Spaltengruppe, jeder Regler eine Spalte mit
Hex-Werten **00–FF**; der feine Balken unter dem Wert zeigt die Stellung.

| Taste | Wirkung |
|---|---|
| 0–9, A–F | Wert tippen (zwei Ziffern; eine allein setzt schon ungefähr: 8 → 88) |
| ⌫ | ganze Zeile der Maschine leeren |
| . oder Entf | nur diesen Wert leeren |
| Pfeile, Tab | bewegen, Tab springt zur nächsten Maschine |
| < > | Schrittweite nach der Eingabe |

Leere Schritte (··) lassen den Regler, wo er ist. Beim Stoppen springt er auf den Grundwert
aus dem Inspector zurück. Im Kopf der Gruppe: ◂ 00 ▸ wechselt das Pattern, + legt ein neues an,
die Zahl darunter ist die Länge (anklicken), Rechtsklick dupliziert oder löscht.

**Live-Werte:** Während ein Effekt-Pattern spielt, bewegen sich die Regler im Inspector mit
und leuchten orange.

- **Loop-Modus:** das offene Effekt-Pattern läuft mit.
- **Song-Modus:** Effekte haben unter den Instrumenten eigene **Effekt-Spuren** im Arrangement.
  Regionen darauf spielen Effekt-Patterns. Zwischen Maschinen derselben Art (Delay → Delay 2)
  lassen sich Regionen und Patterns ziehen – das Pattern wird dort übernommen.
  Doppelklick auf eine Effekt-Region öffnet sie im Effekt-Tracker.
- Ideen: Delay-Zeit pro Schritt springen lassen (Glitch-Echos), Filter-Fahrten über 4 Takte,
  Stutter nur auf der letzten Zählzeit, Hall am Taktende kurz auf Freeze.

## Rezepte für die Wunschliste

Ausgangspunkte – danach nach Gehör drehen, Werte gern mit Effekt-Patterns bewegen.

**Verzerrte Stimmen (Windowlicker-Richtung):** Eine Stimme oder ein Vocal-Sample in den **Slicer**
(Modus Tonhöhe). Danach **Pitch** (−5 bis −12 HT oder +12, Streuung 20–40 %) → **Stimme** (Drive hoch,
Resonanz 70 %) → **Drive**. Im Effekt-Tracker den **Vokal** der Stimme-Maschine pro Schritt springen
lassen (z. B. 00 / 80 / FF / 40) und die Halbtöne der Pitch-Maschine in der letzten Zählzeit
umschalten. So entsteht das zerkaute, „sprechende“ Gefühl.

**Sprechende Maschine:** Generator **Sprache**, „Wort per Note“, im Tracker Wörter umstellen
(C-2, F-2, C-2, D#2 …), dazu Preset **Stotterer** oder Ratchets. Für Windowlicker-Richtung danach
**Pitch** und **Stimme** (Formant).

**Roboterstimme / Vocoder:** Sprache-Spur → **Vocoder** → Master. Träger = Poly-Synth-Spur
(Preset „Fläche“ o. ä.), im Inspektor „Nur über den Vocoder hören“. Jetzt singt die Stimme die Akkorde
des Poly-Synths. Für Daft-Punk-Härte Träger **Säge** und Bänder 32, für Geflüster Träger **Rauschen**.

**Braaam (Kino-Wucht):** Generator **Blech**, Preset **Braaam**, Notenlänge „halten“, eine Note mit voller
Velocity (FF) auf C-3, die nächste erst ein paar Takte später. Dahinter einen **Hall** als Send (Größe groß,
Nachhall 4–6 s). Mehr Wucht: Tiefe und Dreck hoch; dunkler und langsamer: Anblasen länger, Öffnen weniger.

**Fanfare / Bläsersatz:** Preset **Blechsatz** oder **Fanfare**, Velocity variieren (leise = weich, laut =
schmetternd), Akkordtyp mit Schritt-Werten pro Zeile wechseln.

**Theremin:** Bass-Preset **Theremin**, Notenlänge „halten“, Noten mit Abstand setzen – das Glide
verbindet sie. Hall dahinter (Größe 1.4, Nachhall 3 s).

**Sci-Fi-Titelmelodie (Radiophonic-Stil):** Spur 1 **Sci-Fi-Bass** im galoppierenden Achtelrhythmus
(Note, Vorschlag eine Oktave höher, Note), Spur 2 **Sci-Fi-Melodie** mit langen gehaltenen Noten.
Beide in eine **Band**-Maschine (Leiern 40 %, Flattern 30 %, Ton 60 %), danach Delay und Hall.

**Klicks (Cocoon / It's in Our Hands):** Drum-Presets **Mikroklick**, **Knister**, **Tropfen**,
**Zahnrad**. Leise Velocity (30–70), viele Ratchets (3–8), Chance 30–60 %, Micro-Timing ±.
Für Wolken: eine **Körner**-Maschine dahinter (Größe 10–20 ms, Dichte 40/s, Ton-Zufall ±7, Mix 40 %).

**Natur- und verzerrte Geräusche (Utopia / Arca):** Field-Recordings in den **Slicer**
(Durcheinander und Rückwärts hoch). Danach **Körner** (Größe 150 ms, Streuung 1 s, Tonhöhe −12,
Rückwärts 50 %), dann **Resonator** (Struktur Metall) oder **Drive**. Einfrieren per Effekt-Pattern
an- und ausschalten (00/FF) ergibt stehende Klangflächen, die plötzlich abreißen.

**Hyperpop / Flume / Richard Devine:** **Pumpe** auf Bass und Flächen (Viertel, Tiefe 70 %).
Vocal-Chops mit dem Slicer und **Pitch** +12 (Streuung 0). Für Devine-artige Mikro-Edits
**Stutter** + **Crush** im Effekt-Tracker pro Schritt umschalten. Akkorde: **Poly-Synth** mit
Preset „Hyperpop-Lead“ oder „Supersaw“, dahinter **Pumpe**.

## Speichern

Das Projekt wird automatisch gesichert und beim nächsten Start geladen.
Menü **Ablage**: Neues Projekt (⌘N), Öffnen … (⌘O), Sichern (⌘S – schreibt nach dem ersten Mal
ohne Nachfrage in dieselbe Datei), Sichern unter … (⇧⌘S). Der Dateiname steht dann im Fenstertitel.
Projekte sind JSON-Dateien – in iCloud Drive abgelegt, später auch auf dem iPhone nutzbar.

**Stopp** blendet alles in 10 ms aus und leert Hall-, Delay- und Stutter-Fahnen (auch einen eingefrorenen Hall).
**Stumm/Solo** blendet eine Spur in 5 ms aus und beendet dabei auch lang gehaltene Bass-Töne.
„WAV“ rendert 4–32 Takte als 24-Bit-WAV.

## Aufbau

- `Packages/MusikEngine/Sources/DSPCore` – Audio-Kern in C++ (Sequencer, FM-Drums, Slicer, Bass-Synth, Effekt-Maschinen, Signal-Graph), echtzeitsicher
- `Packages/MusikEngine/Sources/MusikEngine` – Swift: Modell, Session, Generatoren, Export
- `App/` – SwiftUI-Oberfläche (macOS, kompiliert auch für iOS)
- Tests: `cd Packages/MusikEngine && swift test`
