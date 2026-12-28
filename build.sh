#!/bin/bash
# Usage: ./build.sh          build "Movie Duo.app"
#        ./build.sh install  build it and put it in /Applications
#        ./build.sh dmg      build it and pack it into build/Movie-Duo.dmg
#        ./build.sh test     run the tests
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
if [ "${1:-}" = "test" ]; then
  say -o build/speech.wav --data-format=LEF32@48000 "Wait, why did he go back into the house? I think she already knows about the letter."
  xcrun swiftc -O Sources/Logic.swift Sources/Loudness.swift Sources/VoiceIsolator.swift Sources/Devices.swift Sources/HighStereo.swift Sources/AccessoryLink.swift Sources/MSBCDecoder.swift Sources/OpusVoice.swift Sources/AssistantMic.swift Tests/main.swift -o build/tests
  exec build/tests build/speech.wav
fi
APP="build/Movie Duo.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
if [ ! -f Icon/AppIcon.icns ] || [ Icon/src/main.swift -nt Icon/AppIcon.icns ] || [ Sources/Logo.swift -nt Icon/AppIcon.icns ]; then
  xcrun swiftc Sources/Logo.swift Icon/src/main.swift -o build/draw-icon
  build/draw-icon Icon/AppIcon.png build/menubar-preview.png
  SET=build/AppIcon.iconset; rm -rf "$SET"; mkdir "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Icon/AppIcon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s*2)) $((s*2)) Icon/AppIcon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o Icon/AppIcon.icns
fi
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
PIDS=()
for arch in arm64 x86_64; do
  xcrun swiftc -O -parse-as-library -target "$arch-apple-macosx15.0" Sources/*.swift -o "build/MovieDuo-$arch" & PIDS+=($!)
done
for pid in "${PIDS[@]}"; do wait "$pid"; done
lipo -create build/MovieDuo-arm64 build/MovieDuo-x86_64 -output "$APP/Contents/MacOS/MovieDuo"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>uz.rasulov.movieduo</string>
<key>CFBundleName</key><string>Movie Duo</string>
<key>CFBundleExecutable</key><string>MovieDuo</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3</string>
<key>CFBundleVersion</key><string>5</string>
<key>LSApplicationCategoryType</key><string>public.app-category.entertainment</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Movie Duo lists your paired headphones and connects them for you.</string>
<key>NSAudioCaptureUsageDescription</key><string>Movie Duo makes the movie quieter while you talk, or louder than the normal maximum. Nothing is recorded.</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSMicrophoneUsageDescription</key><string>Movie Duo plays your voices into both headphones so you can talk during the movie. Nothing is recorded.</string>
</dict></plist>
PLIST
# Ad-hoc signing ties granted permissions to this exact build, so macOS asks again after an update.
# Don't loosen that with a custom requirement: any app using the same identifier would inherit them.
codesign --force --sign - "$APP"
echo "Built $APP"
if [ "${1:-}" = "install" ]; then
  osascript -e 'if application id "uz.rasulov.movieduo" is running then quit application id "uz.rasulov.movieduo"' 2>/dev/null || true
  for _ in 1 2 3 4 5; do pgrep -x MovieDuo >/dev/null || break; sleep 1; done
  rm -rf "/Applications/Movie Duo.app"
  mv "$APP" /Applications/
  echo "Installed /Applications/Movie Duo.app"
fi
if [ "${1:-}" = "dmg" ]; then
  STAGE=build/dmg; rm -rf "$STAGE"; mkdir "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "Movie Duo" -srcfolder "$STAGE" -format UDZO -ov build/Movie-Duo.dmg >/dev/null
  rm -rf "$STAGE"
  echo "Packed build/Movie-Duo.dmg"
fi
