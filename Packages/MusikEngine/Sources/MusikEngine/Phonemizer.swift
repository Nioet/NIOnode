import DSPCore
import Foundation

/// Ein Laut des Sprachcomputers
public struct Phoneme: Equatable, Sendable {
    public enum Code: UInt8, CaseIterable, Sendable {
        case pause = 0, a, e, eh, i, o, oe, u, ue, schwa
        case m, n, ng, l, r, j
        case v, z, f, s, sch, ch, x, h
        case b, d, g, p, t, k

        public var isVowel: Bool { rawValue >= Code.a.rawValue && rawValue <= Code.schwa.rawValue }

        /// Lesbares Zeichen für die Anzeige
        public var symbol: String {
            switch self {
            case .pause: " "
            case .a: "a"
            case .e: "e"
            case .eh: "ä"
            case .i: "i"
            case .o: "o"
            case .oe: "ö"
            case .u: "u"
            case .ue: "ü"
            case .schwa: "ə"
            case .m: "m"
            case .n: "n"
            case .ng: "ŋ"
            case .l: "l"
            case .r: "r"
            case .j: "j"
            case .v: "w"
            case .z: "z"
            case .f: "f"
            case .s: "s"
            case .sch: "sch"
            case .ch: "ch"
            case .x: "x"
            case .h: "h"
            case .b: "b"
            case .d: "d"
            case .g: "g"
            case .p: "p"
            case .t: "t"
            case .k: "k"
            }
        }
    }

    public struct Flags: OptionSet, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }
        public static let word = Flags(rawValue: UInt8(MK_PHON_WORD))
        public static let stress = Flags(rawValue: UInt8(MK_PHON_STRESS))
        public static let long = Flags(rawValue: UInt8(MK_PHON_LONG))
        public static let comma = Flags(rawValue: UInt8(MK_PHON_COMMA))
        public static let end = Flags(rawValue: UInt8(MK_PHON_END))
        public static let question = Flags(rawValue: UInt8(MK_PHON_QUESTION))
        public static let glide = Flags(rawValue: UInt8(MK_PHON_GLIDE))
    }

    public var code: Code
    public var flags: Flags
    /// Lautschrift (IPA) für die menschliche Stimme, wenn das Wort englisch ist; leer: deutsche Regeln,
    /// "-": gehört zum Laut davor (Doppellaut, tʃ)
    public var ipa: String

    public init(_ code: Code, _ flags: Flags = [], ipa: String = "") {
        self.code = code
        self.flags = flags
        self.ipa = ipa
    }
}

/// Ausspracheregeln: Text → Laute. Deutsch nach eigenen Regeln; englische Wörter werden erkannt und mit dem
/// englischen Aussprachewörterbuch der menschlichen Stimme (CMUdict) gesprochen.
public enum Phonemizer {
    public static let defaultText = "Ich bin ein Sprachcomputer"

    private enum Token {
        case word(String)
        case mark(Character)
    }

    public static func phonemes(_ text: String) -> [Phoneme] {
        // in Wörter und Satzzeichen zerlegen (Apostroph bleibt im Wort: don't, I'm)
        var tokens: [Token] = []
        var word = ""
        for ch in text {
            if ch.isLetter || ch.isNumber || ((ch == "'" || ch == "’") && !word.isEmpty) {
                word.append(ch == "’" ? "'" : ch)
                continue
            }
            if !word.isEmpty { tokens.append(.word(word)); word = "" }
            tokens.append(.mark(ch))
        }
        if !word.isEmpty { tokens.append(.word(word)) }
        // Satzzeichen trennen Sätze (nil), Leerzeichen nicht ("")
        let english = Language.englishWords(tokens.map {
            switch $0 {
            case .word(let w): w.lowercased()
            case .mark(let ch): ".!?\n,;:".contains(ch) ? nil : ""
            }
        })

        var out: [Phoneme] = []
        func pause(_ flags: Phoneme.Flags) {
            if let last = out.last, last.code == .pause {
                out[out.count - 1].flags.formUnion(flags)
            } else if !out.isEmpty {
                out.append(Phoneme(.pause, flags))
            }
        }
        for (k, token) in tokens.enumerated() {
            switch token {
            case .word(let w):
                let lower = w.lowercased()
                if english[k], let sounds = English.convert(lower), !sounds.isEmpty {
                    out += sounds
                } else {
                    let clean = lower.replacingOccurrences(of: "'", with: "")
                    out += Number.words(clean).map(convert).flatMap { $0 }
                }
            case .mark(let ch):
                switch ch {
                case ",", ";", ":", "-", "–": pause(.comma)
                case ".", "!", "\n": pause(.end)
                case "?": pause([.end, .question])
                default: pause([])
                }
            }
        }
        if out.last?.code != .pause { out.append(Phoneme(.pause, .end)) }
        return out
    }

    /// Welche Wörter englisch sind: sichere Fälle (Wortlisten, Schreibweise, Wörterbuch) entscheiden selbst,
    /// unsichere folgen der Mehrheit im Satz.
    enum Language {
        static let german: Set<String> = [
            "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "einem", "einer", "eines", "und", "oder",
            "aber", "ist", "bin", "bist", "sind", "seid", "war", "waren", "hat", "habe", "haben", "hast", "ich", "du",
            "er", "sie", "es", "wir", "ihr", "mich", "mir", "dich", "dir", "sich", "uns", "euch", "nicht", "kein",
            "keine", "mit", "von", "zu", "zum", "zur", "im", "ins", "am", "auf", "aus", "bei", "nach", "für", "über",
            "unter", "was", "wie", "wo", "wer", "warum", "wann", "wenn", "dann", "denn", "doch", "so", "ja", "nein",
            "nur", "noch", "schon", "auch", "sehr", "hier", "da", "dort", "jetzt", "heute", "mal", "mein", "meine",
            "dein", "deine", "sein", "seine", "unser", "gut", "guten", "tag", "abend", "morgen", "nacht", "danke",
            "bitte", "hallo", "liebe", "herz", "zeit", "welt", "immer", "nie", "alles", "nichts", "man", "kann",
            "will", "muss", "soll", "darf", "wird", "werden", "geht", "gehen", "komm", "komme", "kommt", "spreche",
            "sprechen", "klingt", "mensch", "stimme", "musik", "maschine", "computer", "sprachcomputer", "also", "weil",
            "dass", "als", "um", "durch", "gegen", "ohne", "bis", "seit", "wieder", "viel", "mehr", "eins", "zwei",
            "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn", "hand", "bald", "rot", "kind", "arm",
            "fast", "hell", "gift", "bad", "rat", "wand", "brand", "hut", "rest", "plan", "gehe", "theater", "thema",
        ]
        static let english: Set<String> = [
            "the", "a", "an", "and", "or", "but", "is", "are", "was", "were", "be", "been", "am", "i", "you", "he",
            "she", "it", "we", "they", "me", "him", "her", "us", "them", "my", "your", "his", "its", "our", "their",
            "this", "that", "these", "those", "what", "who", "why", "how", "when", "where", "which", "not", "no",
            "yes", "yeah", "oh", "to", "of", "in", "on", "at", "for", "with", "from", "by", "about", "up", "down",
            "out", "over", "into", "just", "only", "all", "every", "some", "any", "love", "baby", "night", "day",
            "time", "life", "world", "heart", "girl", "boy", "dance", "music", "beat", "party", "tonight", "forever",
            "never", "ever", "always", "alone", "together", "feel", "want", "need", "get", "got", "go", "going",
            "come", "can", "can't", "don't", "won't", "i'm", "you're", "it's", "let", "let's", "make", "take", "give",
            "know", "think", "say", "said", "see", "look", "hear", "listen", "talk", "speak", "sound", "voice",
            "human", "machine", "robot", "computer", "hello", "goodbye", "please", "thank", "thanks", "sorry", "good",
            "bad", "new", "old", "right", "left", "here", "there", "now", "then", "again", "more", "much", "very",
            "like", "back", "home", "away", "light", "dark", "dream", "fire", "move", "body", "mind", "soul", "free",
            "tell", "call", "turn", "stop", "start", "play", "run", "walk", "fly", "high", "low", "one", "two",
            "three", "four", "five", "six", "seven", "eight", "nine", "ten", "would", "could", "should", "will",
            "have", "has", "had", "do", "does", "did", "if", "so", "because", "evening", "morning", "everybody",
            // gängige Anglizismen, auch mitten im deutschen Satz englisch
            "cool", "okay", "ok", "sorry", "happy", "sexy", "party", "team", "job", "beat", "sound", "remix", "techno",
            "baby", "weekend", "meeting", "feeling", "style", "groove", "bass", "drop",
        ]

        /// englisch auch mitten im deutschen Satz
        static let always: Set<String> = ["cool", "okay", "ok", "sorry", "happy", "sexy", "party", "team", "baby",
                                          "weekend", "meeting", "feeling", "style", "groove", "remix", "yeah"]

        /// +: englisch, −: deutsch
        static func score(_ w: String) -> Int {
            if w.contains(where: { "äöüß".contains($0) }) { return -3 }
            if german.contains(w) { return -2 }
            if always.contains(w) { return 3 }
            if english.contains(w) { return 2 }
            let known = mk_english_known(w) != 0
            var marks = 0
            for m in ["th", "ee", "oo", "ea", "ow", "aw", "igh", "wh", "ght", "ould", "'"] where w.contains(m) { marks += 1 }
            if w.contains("sh") && !w.contains("sch") { marks += 1 }
            if w.hasSuffix("ing") && w.count > 4 { marks += 1 }
            if w.dropFirst().dropLast().contains("y") { marks += 1 }
            if w.hasSuffix("y") && w.count > 2 { marks += 1 }
            if !known { return marks >= 2 ? 0 : -1 }  // ohne Wörterbuch-Eintrag nur mit deutlichen Zeichen
            return min(2, marks)
        }

        static func englishWords(_ words: [String?]) -> [Bool] {
            var result = Array(repeating: false, count: words.count)
            let scores = words.map { w in w.flatMap { $0.isEmpty ? nil : score($0) } }
            // Sätze an Satzzeichen trennen
            var start = 0
            func decide(_ a: Int, _ b: Int) {
                var en = 0, de = 0
                for k in a..<b { if let s = scores[k] { if s >= 2 { en += 1 } else if s <= -1 { de += 1 } } }
                for k in a..<b {
                    guard let s = scores[k] else { continue }
                    if s >= 2 { result[k] = true }
                    else if s <= -1 { result[k] = false }
                    else { result[k] = en > de || (s == 1 && de == 0) }
                }
            }
            for k in 0..<words.count where words[k] == nil {
                decide(start, k)
                start = k + 1
            }
            decide(start, words.count)
            return result
        }
    }

    /// Englische Wörter: Aussprache aus dem Wörterbuch der menschlichen Stimme, für die Formant-Stimmen angenähert
    enum English {
        static func convert(_ word: String) -> [Phoneme]? {
            var buf = [CChar](repeating: 0, count: 256)
            let n = word.withCString { mk_english_ipa($0, &buf, 256) }
            guard n > 0 else { return nil }
            let text = String(cString: buf)
            var out: [Phoneme] = []
            for raw in text.split(separator: " ") {
                var sym = String(raw)
                var stress: Int? = nil
                if let last = sym.last, let d = last.wholeNumberValue { stress = d; sym.removeLast() }
                var flags: Phoneme.Flags = stress == 1 ? [.stress] : []
                if out.isEmpty { flags.insert(.word) }
                for (k, code) in approximate(sym).enumerated() {
                    var f = k == 0 ? flags : flags.subtracting([.word, .stress])
                    if k == 0 && isDiphthong(sym) { f.insert(.glide) }
                    out.append(Phoneme(code, f, ipa: k == 0 ? sym : "-"))
                }
            }
            if out.isEmpty { return nil }
            if !out.contains(where: { $0.flags.contains(.stress) }), let v = out.firstIndex(where: { $0.code.isVowel }) {
                out[v].flags.insert(.stress)
            }
            return out
        }

        static func isDiphthong(_ s: String) -> Bool { ["aɪ", "aʊ", "ɔɪ", "eɪ", "oʊ"].contains(s) }

        /// Nächste deutsche Laute (für Säge, Puls, Flüstern und die Silben-Zählung)
        static func approximate(_ s: String) -> [Phoneme.Code] {
            switch s {
            case "i": [.i]
            case "ɪ": [.i]
            case "eɪ": [.e, .i]
            case "ɛ", "æ": [.eh]
            case "ɑ", "ʌ", "a": [.a]
            case "aɪ": [.a, .i]
            case "aʊ": [.a, .u]
            case "ɔɪ": [.o, .ue]
            case "oʊ": [.o, .u]
            case "ɔ", "o": [.o]
            case "ʊ", "u": [.u]
            case "ə", "ɚ", "ɝ": [.schwa]
            case "b": [.b]
            case "d", "ð", "ɾ": [.d]
            case "g": [.g]
            case "p": [.p]
            case "t": [.t]
            case "k": [.k]
            case "m": [.m]
            case "n": [.n]
            case "ŋ": [.ng]
            case "l", "ɫ": [.l]
            case "ɹ", "r": [.r]
            case "j": [.j]
            case "w", "v": [.v]
            case "f", "θ": [.f]
            case "s": [.s]
            case "z": [.z]
            case "ʃ", "ʒ": [.sch]
            case "h": [.h]
            case "tʃ": [.t, .sch]
            case "dʒ": [.d, .sch]
            default: [.t]
            }
        }
    }

    /// Anzeige der Laute, Wörter durch Leerzeichen getrennt
    public static func display(_ list: [Phoneme]) -> String {
        var s = ""
        for p in list {
            if p.code == .pause {
                s += p.flags.contains(.end) ? (p.flags.contains(.question) ? "? " : ". ") : (p.flags.contains(.comma) ? ", " : " ")
                continue
            }
            if p.flags.contains(.word), !s.isEmpty, s.last != " " { s += " " }
            var sym = p.code.symbol
            if p.flags.contains(.long) { sym += "ː" }
            if p.flags.contains(.stress) { sym = sym.uppercased() }
            s += sym
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Regeln

    private static let vowelLetters: Set<Character> = ["a", "e", "i", "o", "u", "ä", "ö", "ü", "y"]

    /// Ein Wort (klein geschrieben) in Laute
    static func convert(_ word: String) -> [Phoneme] {
        let c = Array(word)
        let n = c.count
        var out: [Phoneme] = []
        var i = 0
        func at(_ k: Int) -> Character? { k >= 0 && k < n ? c[k] : nil }
        func isVowel(_ k: Int) -> Bool { at(k).map { vowelLetters.contains($0) } ?? false }
        func matches(_ s: String, _ k: Int) -> Bool {
            let a = Array(s)
            guard k + a.count <= n else { return false }
            return Array(c[k..<(k + a.count)]) == a
        }
        /// Folgt ein Doppelkonsonant oder eine Gruppe → Vokal kurz; folgt h oder ein einzelner Konsonant + Vokal → lang
        func vowelIsLong(after k: Int) -> Bool {
            guard let next = at(k) else { return true }  // Wortende: offen, lang (du, so)
            if k == n - 1 && "bdg".contains(next) { return true }  // Tag, Rad, Lob
            if next == "h" && !isVowel(k + 1) { return true }
            if vowelLetters.contains(next) { return true }
            if let second = at(k + 1), second == next { return false }  // Doppelkonsonant
            if matches("ck", k) || matches("sch", k) || matches("ng", k) || matches("tz", k) { return false }
            return isVowel(k + 1)  // ein Konsonant, dann Vokal
        }
        func add(_ code: Phoneme.Code, _ flags: Phoneme.Flags = []) { out.append(Phoneme(code, flags)) }
        func addVowel(_ code: Phoneme.Code, long: Bool) { add(code, long ? .long : []) }
        let end = n

        while i < n {
            let ch = c[i]
            // Doppellaute
            if matches("ei", i) || matches("ai", i) || matches("ey", i) || matches("ay", i) {
                add(.a, .glide); add(.i); i += 2; continue
            }
            if matches("au", i) { add(.a, .glide); add(.u); i += 2; continue }
            if matches("eu", i) || matches("äu", i) { add(.o, .glide); add(.ue); i += 2; continue }
            if matches("ie", i) { addVowel(.i, long: true); i += 2; if at(i) == "h" { i += 1 }; continue }
            // Vokale
            if vowelLetters.contains(ch) {
                let doubled = at(i + 1) == ch && ch != "i"
                // unbetontes Endungs-e: -e, -en, -el, -em, -es, -et, -end · -er wird zu einem dunklen a
                if ch == "e", i > 0, !doubled {
                    let rest = String(c[(i + 1)...])
                    if rest == "r" || rest == "rn" || rest == "rs" {
                        add(.a)
                        i += 2
                        continue
                    }
                    if ["", "n", "l", "m", "s", "nd", "ns", "st", "t"].contains(rest) {
                        add(.schwa)
                        i += 1
                        continue
                    }
                }
                let code: Phoneme.Code
                switch ch {
                case "a": code = .a
                case "e": code = vowelIsLong(after: i + 1) || doubled ? .e : .eh
                case "i": code = .i
                case "o": code = .o
                case "u": code = .u
                case "ä": code = .eh
                case "ö": code = .oe
                default: code = .ue  // ü, y
                }
                let long = doubled || vowelIsLong(after: i + 1)
                addVowel(code, long: long)
                i += doubled ? 2 : 1
                if at(i) == "h" && !isVowel(i + 1) { i += 1 }  // Dehnungs-h
                continue
            }
            // Konsonanten
            if matches("tsch", i) { add(.t); add(.sch); i += 4; continue }
            if matches("sch", i) { add(.sch); i += 3; continue }
            if matches("chs", i) { add(.k); add(.s); i += 3; continue }
            if matches("ch", i) {
                let prev = at(i - 1)
                if i == 0 { add(.k) }  // Chor, Chaos
                else if prev == "a" || prev == "o" || prev == "u" { add(.x) }
                else { add(.ch) }
                i += 2; continue
            }
            if matches("ck", i) { add(.k); i += 2; continue }
            if matches("ng", i) { add(.ng); i += 2; continue }
            if matches("nk", i) { add(.ng); add(.k); i += 2; continue }
            if matches("qu", i) { add(.k); add(.v); i += 2; continue }
            if matches("ph", i) { add(.f); i += 2; continue }
            if matches("th", i) { add(.t); i += 2; continue }
            if matches("tz", i) || matches("ts", i) { add(.t); add(.s); i += 2; continue }
            if matches("pf", i) { add(.p); add(.f); i += 2; continue }
            if i == 0 && (matches("sp", i) || matches("st", i)) { add(.sch); i += 1; continue }
            if matches("ig", i) && i + 2 == end && i > 0 { add(.i); add(.ch); i += 2; continue }
            // doppelte Konsonanten nur einmal
            if let next = at(i + 1), next == ch, !vowelLetters.contains(ch) { i += 1; continue }
            // Auslautverhärtung: b d g am Wortende oder vor einem Konsonanten (außer l, r, j) klingen hart
            let final = i == end - 1 || (!isVowel(i + 1) && !"lrj".contains(at(i + 1) ?? "x"))
            switch ch {
            case "b": add(final ? .p : .b)
            case "d": add(final ? .t : .d)
            case "g": add(final ? .k : .g)
            case "p": add(.p)
            case "t": add(.t)
            case "k": add(.k)
            case "c": if let next = at(i + 1), "eiäy".contains(next) { add(.t); add(.s) } else { add(.k) }
            case "x": add(.k); add(.s)
            case "z": add(.t); add(.s)
            case "f", "v": add(.f)
            case "w": add(.v)
            case "j": add(.j)
            case "l": add(.l)
            case "m": add(.m)
            case "n": add(.n)
            case "r": add(.r)
            case "h": if isVowel(i + 1) && i == 0 || isVowel(i + 1) && !isVowel(i - 1) { add(.h) }
            case "s": add(isVowel(i + 1) && (i == 0 || isVowel(i - 1) || "lnrm".contains(at(i - 1)!)) ? .z : .s)
            case "ß": add(.s)
            default: break  // Satzzeichen, unbekannte Zeichen
            }
            i += 1
        }
        // Wortanfang und Betonung: erster Vollvokal (nicht Schwa) ist betont; bei „be-, ge-, ver-, zer-, er-“ der zweite
        guard !out.isEmpty else { return [] }
        out[0].flags.insert(.word)
        let unstressedPrefix = ["be", "ge", "ver", "zer", "er", "ent", "emp"].contains { word.hasPrefix($0) && word.count > $0.count + 2 }
        var vowels = out.indices.filter { out[$0].code.isVowel && out[$0].code != .schwa && !(($0 > 0) && out[$0 - 1].flags.contains(.glide)) }
        if unstressedPrefix && vowels.count > 1 { vowels.removeFirst() }
        if let s = vowels.first { out[s].flags.insert(.stress) }
        return out
    }

    /// Zahlen als Wörter (bis 9999), damit „303“ gesprochen wird
    enum Number {
        static let ones = ["null", "eins", "zwei", "drei", "vier", "fünf", "sechs", "sieben", "acht", "neun", "zehn",
                           "elf", "zwölf", "dreizehn", "vierzehn", "fünfzehn", "sechzehn", "siebzehn", "achtzehn", "neunzehn"]
        static let tens = ["", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig"]

        static func words(_ token: String) -> [String] {
            guard let value = Int(token) else {
                // Ziffern im Wort einzeln sprechen (z. B. „tb303“ → t b drei null drei)
                if token.contains(where: \.isNumber) {
                    var parts: [String] = []
                    var letters = ""
                    for ch in token {
                        if let d = ch.wholeNumberValue {
                            if !letters.isEmpty { parts.append(letters); letters = "" }
                            parts.append(ones[d])
                        } else {
                            letters.append(ch)
                        }
                    }
                    if !letters.isEmpty { parts.append(letters) }
                    return parts
                }
                return [token]
            }
            if token.count > 4 { return token.compactMap(\.wholeNumberValue).map { ones[$0] } }
            return [spell(value)]
        }

        static func spell(_ v: Int) -> String {
            if v < 20 { return v == 1 ? "eins" : ones[v] }
            if v < 100 {
                let o = v % 10, t = v / 10
                return o == 0 ? tens[t] : (o == 1 ? "ein" : ones[o]) + "und" + tens[t]
            }
            if v < 1000 {
                let h = v / 100, r = v % 100
                return (h == 1 ? "ein" : ones[h]) + "hundert" + (r == 0 ? "" : spell(r))
            }
            let th = v / 1000, r = v % 1000
            return (th == 1 ? "ein" : ones[th]) + "tausend" + (r == 0 ? "" : spell(r))
        }
    }
}
