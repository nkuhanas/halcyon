#!/bin/bash
# Exercise the command-line workflow in a new, private directory. Never install or launch the bundle.
set -euo pipefail
umask 077
: "${1:?supply the absolute path of the lab scratch directory}"
[[ "$1" = /* && -d "$1" ]] || exit 64
w=$(mktemp -d "$1/build-smoke.XXXXXXXX")
cd "$w"
export MACOSX_DEPLOYMENT_TARGET=26.0
export SDKROOT
SDKROOT=$(xcrun --sdk macosx --show-sdk-path)
mkdir -p Sources/TestValue Sources/Fixture Sources/FixtureChecks
cat > Package.swift <<'SWIFT'
// swift-tools-version: 6.3
import PackageDescription
let package = Package(name:"Disposable", platforms:[.macOS(.v26)],
    targets:[.target(name:"TestValue"),.executableTarget(name:"Fixture",dependencies:["TestValue"]),
             .executableTarget(name:"FixtureChecks",dependencies:["TestValue"])],
    swiftLanguageModes:[.v6])
SWIFT
cat > Sources/TestValue/Example.swift <<'SWIFT'
import Foundation
public func matches(_ a: UInt64,_ b: UInt64) -> Bool { a != 0 && a == b }
SWIFT
cat > Sources/Fixture/main.swift <<'SWIFT'
import TestValue
import AppKit
import SQLite3
precondition(matches(1,1) && !matches(1,2) && !matches(0,0))
print("fixture", sqlite3_libversion_number())
SWIFT
cat > Sources/FixtureChecks/main.swift <<'SWIFT'
import TestValue
import Darwin
let checks=[matches(9,9),!matches(9,10),!matches(0,0)]
print("1..\(checks.count)")
for (i,ok) in checks.enumerated() {
    print(ok ? "ok \(i+1)" : "not ok \(i+1)")
}
if checks.contains(false) {exit(1)}
SWIFT
for mod in Testing XCTest; do
    if echo "import $mod" | xcrun swiftc -typecheck -swift-version 6 - > /dev/null 2>&1; then
        echo "$mod available"
    else
        echo "$mod unavailable"
    fi
done
flags=(--scratch-path "$w/work" --cache-path "$w/cache" --config-path "$w/config" --security-path "$w/security"
       --disable-automatic-resolution --disable-dependency-cache --disable-build-manifest-caching
       -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete)
for config in debug release; do
    xcrun swift build "${flags[@]}" -c "$config" --product FixtureChecks
    bin=$(xcrun swift build "${flags[@]}" -c "$config" --show-bin-path)
    "$bin/FixtureChecks"
done
xcrun swift build "${flags[@]}" -c release --product Fixture
bin=$(xcrun swift build "${flags[@]}" -c release --show-bin-path)
"$bin/Fixture"
app=TestOnly.app/Contents
mkdir -p "$app/MacOS"
cp "$bin/Fixture" "$app/MacOS/Fixture"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.qualification.fixture</string>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
</dict></plist>
PLIST
plutil -lint "$app/Info.plist"
codesign --force --sign - --options runtime --timestamp=none TestOnly.app
codesign --verify --strict --verbose=2 TestOnly.app
echo "Completed in a disposable directory. Ad hoc only."
