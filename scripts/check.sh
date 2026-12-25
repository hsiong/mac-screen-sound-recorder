#!/bin/sh
# Checks sound, video writing and region maths. Needs no permission and records nothing real.
# ARCH=x86_64 checks the Intel version; on Apple silicon this needs Rosetta.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
ARCH="${ARCH:-$(uname -m)}"
swiftc -suppress-warnings -swift-version 5 -O -target "${ARCH}-apple-macos13.0" Sources/Core/*.swift Checks/main.swift -o "build/checks-${ARCH}"
"./build/checks-${ARCH}"
