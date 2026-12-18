#!/bin/zsh
# Build dist/Prune.app from source. Needs Rust and Xcode's Command Line Tools, not Xcode.
set -e -o pipefail
cd "${0:A:h}/.."
scripts/kit.sh

app=dist/Prune.app
rm -rf $app
mkdir -p $app/Contents/{MacOS,Resources}
cp app/.build/release/Prune $app/Contents/MacOS/Prune
strip -x $app/Contents/MacOS/Prune 2>/dev/null
cp scripts/Info.plist $app/Contents/Info.plist
# Releases stamp the version from the git tag (see .github/workflows/release.yml).
[[ -n $PRUNE_VERSION ]] && plutil -replace CFBundleShortVersionString -string $PRUNE_VERSION $app/Contents/Info.plist
cp LICENSE $app/Contents/Resources/LICENSE 2>/dev/null || true

work=$(mktemp -d)
swiftc -O -o $work/icon scripts/icon/main.swift
$work/icon $work/Prune.iconset
iconutil -c icns -o $app/Contents/Resources/Prune.icns $work/Prune.iconset
rm -rf $work

codesign --force --sign - $app
echo "Built $app ($(du -sh $app | cut -f1 | tr -d ' '))"
