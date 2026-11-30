#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
build_dir=$(mktemp -d)
trap 'rm -rf "$build_dir"' EXIT

xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    Azayaka/RecordingAttempt.swift Azayaka/RecordingDestination.swift Azayaka/RecordingEngine.swift \
    Azayaka/ClassicAssetWriterEngine.swift Azayaka/Types.swift Tests/*.swift \
    -o "$build_dir/recording-tests"
"$build_dir/recording-tests"
