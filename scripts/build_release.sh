#!/bin/sh
# Builds the zip for a GitHub release, for Apple silicon and Intel.
# Usage: sh scripts/build_release.sh
set -e
cd "$(dirname "$0")/.."
VERSION="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
NAME="Screen-Sound-Recorder-${VERSION}.zip"

ARCHS="arm64 x86_64" sh scripts/build_app.sh
codesign --verify --strict "build/Screen Sound Recorder.app"
rm -rf build/release
mkdir -p build/release
ditto -c -k --keepParent "build/Screen Sound Recorder.app" "build/release/${NAME}"
cd build/release
shasum -a 256 "${NAME}" > "${NAME}.sha256"
cat "${NAME}.sha256"
