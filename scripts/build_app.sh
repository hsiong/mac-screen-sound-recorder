#!/bin/sh
# Builds the app for this Mac. Usage: sh scripts/build_app.sh [--install]
# ARCHS="arm64 x86_64" builds one app for both processor types.
set -e
cd "$(dirname "$0")/.."
APP="build/Screen Sound Recorder.app"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

mkdir -p build/bin
BINARIES=""
for arch in ${ARCHS:-$(uname -m)}; do
  swiftc -swift-version 5 -O -target "${arch}-apple-macos13.0" \
    Sources/Core/*.swift Sources/UI/*.swift Sources/App/*.swift \
    -o "build/bin/${arch}"
  BINARIES="${BINARIES} build/bin/${arch}"
done
lipo -create ${BINARIES} -output "${APP}/Contents/MacOS/ScreenSoundRecorder"
cp Resources/Info.plist "${APP}/Contents/Info.plist"

rm -rf build/AppIcon.iconset
mkdir -p build/AppIcon.iconset
swift scripts/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "${APP}/Contents/Resources/AppIcon.icns"

# Signed without a developer identity. macOS ties permissions to this exact build,
# so screen recording has to be allowed again after every rebuild.
codesign --force --sign - "${APP}"
echo "[built] ${APP}"

if [ "$1" = "--install" ]; then
  # Quitting normally lets a running recording be saved first.
  if pgrep -x ScreenSoundRecorder >/dev/null; then
    osascript -e 'tell application id "local.mac-screen-sound-recorder" to quit' >/dev/null 2>&1 &
    for _ in $(seq 1 30); do pgrep -x ScreenSoundRecorder >/dev/null || break; sleep 0.5; done
    if pgrep -x ScreenSoundRecorder >/dev/null; then echo "[failed] Screen Sound Recorder is still open. Quit it and try again."; exit 1; fi
  fi
  rm -rf "/Applications/Screen Sound Recorder.app"
  cp -R "${APP}" /Applications/
  # A leftover permission of the previous build looks switched on but does not work.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Screen Sound Recorder.app"
  tccutil reset ScreenCapture local.mac-screen-sound-recorder >/dev/null || true
  tccutil reset Microphone local.mac-screen-sound-recorder >/dev/null || true
  tccutil reset SystemPolicyDesktopFolder local.mac-screen-sound-recorder >/dev/null || true
  echo "[installed] /Applications/Screen Sound Recorder.app"
fi
