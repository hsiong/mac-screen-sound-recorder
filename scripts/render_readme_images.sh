#!/bin/sh
# Updates the README images from the app's current interface.
set -e
cd "$(dirname "$0")/.."
mkdir -p build/readme docs/images/readme
# Only a file called main.swift may contain top-level code when several files are compiled.
cp scripts/render_readme_images.swift build/readme/main.swift
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  Sources/Core/*.swift Sources/UI/*.swift build/readme/main.swift -o build/readme/render
./build/readme/render docs/images/readme
