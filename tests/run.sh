#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/blind-mix-ab-tests.XXXXXX")"
cache_dir="${TMPDIR:-/tmp}/blind-mix-ab-build/module-cache"
mkdir -p "$cache_dir"
architecture="$(uname -m)"
xcrun clang -O2 -target "${architecture}-apple-macosx12.0" -c "$project_dir/vendor/libebur128/ebur128.c" -o "$test_dir/ebur128.o"
xcrun clang -O2 -target "${architecture}-apple-macosx12.0" -c "$project_dir/macos/MP3Decoder.c" -o "$test_dir/mp3decoder.o"
xcrun swiftc -swift-version 5 -O -target "${architecture}-apple-macosx12.0" -module-cache-path "$cache_dir" \
 -import-objc-header "$project_dir/macos/Bridging.h" \
 "$project_dir/macos/AudioInspector.swift" "$project_dir/macos/AudioDecoder.swift" "$project_dir/macos/AudioAnalysis.swift" \
 "$project_dir/macos/PreparedTrack.swift" "$project_dir/macos/MixCore.swift" "$project_dir/tests/CoreTests.swift" \
 "$test_dir/ebur128.o" "$test_dir/mp3decoder.o" -o "$test_dir/core-tests"
"$test_dir/core-tests"
python3 "$project_dir/tests/integration.py"
