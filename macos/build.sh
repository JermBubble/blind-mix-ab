#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="${TMPDIR:-/tmp}/blind-mix-ab-build"
mkdir -p "$build_dir/module-cache"
stage_dir="$(mktemp -d "$build_dir/package.XXXXXX")"
app_path="$stage_dir/Blind Mix AB.app"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
for architecture in arm64 x86_64; do
 xcrun clang -O2 -target "${architecture}-apple-macosx12.0" -c "$project_dir/vendor/libebur128/ebur128.c" -o "$build_dir/ebur128-$architecture.o"
 xcrun clang -O2 -target "${architecture}-apple-macosx12.0" -c "$project_dir/macos/MP3Decoder.c" -o "$build_dir/mp3decoder-$architecture.o"
 xcrun swiftc -swift-version 5 -O -target "${architecture}-apple-macosx12.0" -module-cache-path "$build_dir/module-cache" \
  -import-objc-header "$project_dir/macos/Bridging.h" \
  "$project_dir/macos/AudioInspector.swift" "$project_dir/macos/AudioDecoder.swift" "$project_dir/macos/AudioAnalysis.swift" \
  "$project_dir/macos/PreparedTrack.swift" "$project_dir/macos/MixCore.swift" "$project_dir/macos/AudioOutput.swift" \
  "$project_dir/macos/Diagnostics.swift" "$project_dir/macos/App.swift" \
  "$build_dir/ebur128-$architecture.o" "$build_dir/mp3decoder-$architecture.o" -o "$build_dir/BlindMixAB-$architecture"
done
lipo -create "$build_dir/BlindMixAB-arm64" "$build_dir/BlindMixAB-x86_64" -output "$app_path/Contents/MacOS/BlindMixAB"
cp "$project_dir/macos/Info.plist" "$app_path/Contents/Info.plist"
cp "$project_dir/examples/demo_mix_A.wav" "$project_dir/examples/demo_mix_B.wav" "$app_path/Contents/Resources/"
cp "$project_dir/vendor/libebur128/COPYING" "$app_path/Contents/Resources/libebur128-LICENSE.txt"
cp "$project_dir/vendor/minimp3/LICENSE" "$app_path/Contents/Resources/minimp3-LICENSE.txt"
xcrun swift -module-cache-path "$build_dir/module-cache" "$project_dir/macos/Icon.swift" "$build_dir/AppIcon.iconset"
cp "$build_dir/AppIcon.icns" "$app_path/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app_path"
codesign --verify --deep --strict "$app_path"
destination="$project_dir/Blind Mix AB.app"
if [ -d "$destination" ]; then mv "$destination" "$build_dir/previous-app-$$.app"; fi
mv "$app_path" "$destination"
rmdir "$stage_dir"
printf 'Built: %s\n' "$destination"
