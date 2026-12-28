#!/bin/bash
# Runs the tests. The Command Line Tools keep the Testing framework outside the default search path,
# and ship its Foundation overlay without a Swift module, so the overlay has to be disabled.
set -euo pipefail
cd "$(dirname "$0")/.."

developer=$(xcode-select -p)/Library/Developer
flags=()
if [[ -d "$developer/Frameworks/Testing.framework" ]]; then
    flags=(-Xswiftc -F -Xswiftc "$developer/Frameworks"
           -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays
           -Xlinker -F -Xlinker "$developer/Frameworks"
           -Xlinker -rpath -Xlinker "$developer/Frameworks"
           -Xlinker -rpath -Xlinker "$developer/usr/lib")
fi
swift test ${flags[@]+"${flags[@]}"} "$@"
