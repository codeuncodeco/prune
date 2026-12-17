#!/bin/zsh
# Run scripted steps against a test build of the app. See app/Sources/Prune/Rehearsal.swift.
# Usage: scripts/rehearse.sh "open /tmp/photos; idle; shot /tmp/after"
set -e -o pipefail
cd "${0:A:h}/../app"
swift build -c release --product Prune --scratch-path .build/rehearsal -Xswiftc -DREHEARSAL 2>&1 | { grep -E 'error' | grep -v xcrun || true }
bundle=.build/rehearsal/Rehearsal.app
mkdir -p $bundle/Contents/MacOS
cp .build/rehearsal/release/Prune $bundle/Contents/MacOS/Prune
sed 's/local.prune.mac/local.prune.rehearsal/' ../scripts/Info.plist > $bundle/Contents/Info.plist
PRUNE_STEPS="$1" exec $bundle/Contents/MacOS/Prune
