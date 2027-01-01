#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TEST_BUILD=$(mktemp -d "${TMPDIR:-/tmp}/WisperPaste-checks.XXXXXX")
trap 'rm -rf "$TEST_BUILD"' EXIT
xcrun swiftc -swift-version 5 -D TESTING -parse-as-library -target arm64-apple-macosx13.0 Sources/*.swift Tests/CoreTests.swift -o "$TEST_BUILD/CoreTests" -framework AppKit -framework SwiftUI -framework AVFoundation -framework Security -framework ServiceManagement -lsqlite3
"$TEST_BUILD/CoreTests"
