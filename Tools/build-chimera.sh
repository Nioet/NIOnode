#!/bin/sh
# Baut die CHIMERA-Stimme (Rust, MIT) als universelle statische Bibliothek für macOS:
# Packages/MusikEngine/Rust/ChimeraFFI.xcframework. Braucht rustup (Ziele aarch64/x86_64-apple-darwin).
set -e
cd "$(dirname "$0")/../Packages/MusikEngine/Rust"
. "$HOME/.cargo/env"
export CARGO_TARGET_DIR="$HOME/Library/Caches/NIOnode-chimera"
export MACOSX_DEPLOYMENT_TARGET=14.0
for t in aarch64-apple-darwin x86_64-apple-darwin; do
    cargo build --release -p chimera-ffi --target "$t"
done
OUT="$CARGO_TARGET_DIR/universal"
mkdir -p "$OUT"
lipo -create "$CARGO_TARGET_DIR/aarch64-apple-darwin/release/libchimera_ffi.a" \
             "$CARGO_TARGET_DIR/x86_64-apple-darwin/release/libchimera_ffi.a" -output "$OUT/libchimera_ffi.a"
rm -rf ChimeraFFI.xcframework
xcodebuild -create-xcframework -library "$OUT/libchimera_ffi.a" -output ChimeraFFI.xcframework
ls -la ChimeraFFI.xcframework/*/
