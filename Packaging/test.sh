#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
developer="$(xcode-select -p)"
frameworks="$developer/Library/Developer/Frameworks"
if [[ -d "$frameworks/Testing.framework" && ! -d "$frameworks/XCTest.framework" ]]; then
    exec swift test --disable-xctest --enable-swift-testing \
        -Xswiftc "-F$frameworks" -Xlinker "-F$frameworks" \
        -Xlinker -rpath -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib" "$@"
fi
exec swift test "$@"
