#!/bin/sh
# Checks sound, video writing and region maths. Needs no permission and records nothing real.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -suppress-warnings -swift-version 5 -O -target "$(uname -m)-apple-macos13.0" Sources/Core/*.swift Checks/main.swift -o build/checks
./build/checks
