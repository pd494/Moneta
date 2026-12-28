#!/bin/sh
set -eux
[ "$CI_WORKFLOW" = "Pull requests" ] || exit 0
cd ../../core
swift test --filter MonetaTests
cd ../ui/HotReload
xcodebuild -scheme HotReload -destination 'generic/platform=iOS Simulator' build
cd ..
xcodebuild -project Moneta.xcodeproj -scheme MonetaApp -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
