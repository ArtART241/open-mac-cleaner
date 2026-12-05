#!/bin/zsh
# Runs the test suite. With only the Command Line Tools installed (no Xcode), SwiftPM doesn't
# load the swift-testing macro plugin by itself, so point it there explicitly.
set -e
cd "$(dirname "$0")/.."
PLUGIN="$(xcode-select -p)/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$PLUGIN" ]]; then
  exec swift test -Xswiftc -load-plugin-library -Xswiftc "$PLUGIN" "$@"
else
  exec swift test "$@"
fi
