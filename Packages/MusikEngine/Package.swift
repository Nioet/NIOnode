// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MusikEngine",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MusikEngine", targets: ["MusikEngine"]),
    ],
    targets: [
        // Echtzeit-DSP in C++ mit reiner C-Schnittstelle
        // auch im Debug-Build optimiert: der Sprechapparat (Atemwege-Simulation) wäre sonst zu langsam für Echtzeit
        // Sprachcomputer-Quelle „Mensch“: CHIMERA-Stimme (Rust, MIT) als statische Bibliothek, gebaut mit
        // Tools/build-chimera.sh. Nur macOS; iOS nimmt den C++-Nachbau in DSPCore/Vocal.
        .binaryTarget(name: "ChimeraFFI", path: "Rust/ChimeraFFI.xcframework"),
        .target(name: "DSPCore",
                dependencies: [.target(name: "ChimeraFFI", condition: .when(platforms: [.macOS]))],
                cxxSettings: [.unsafeFlags(["-O2"], .when(configuration: .debug)),
                              .define("MK_CHIMERA", to: "1", .when(platforms: [.macOS]))]),
        // Swift-Schicht: Modell, Audio-Anbindung, Generatoren, Export
        .target(name: "MusikEngine", dependencies: ["DSPCore"]),
        .testTarget(name: "MusikEngineTests", dependencies: ["MusikEngine"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
