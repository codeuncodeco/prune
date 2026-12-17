#!/bin/zsh
# Build the engine and every Swift target. Usage: scripts/kit.sh
set -e -o pipefail
cd "${0:A:h}/.."
(cd engine && cargo build --release --quiet)
cd app
# SwiftPM can't see changes inside the Rust library, so drop stale binaries ourselves.
for program in Prune prune-cli PruneChecks; do
  [[ ../engine/target/release/libprune_engine.a -nt .build/release/$program ]] && rm -f .build/release/$program
done
# Without full Xcode, SwiftPM grumbles about missing test tools. That's harmless here.
swift build -c release 2>&1 | { grep -vE 'XCTest|PlatformPath|xcrun|^ *$|^\[|^Build' || true }
