#!/bin/bash
# Exercises the move-to-Applications rule in Setup without building the app.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'SWIFT'
import Foundation
func check(_ path: String, _ want: Bool) {
    if Setup.needsMove(path, home: "/Users/mom") != want { print("FAIL \(path)"); exit(1) }
}
check("/Users/mom/Downloads/Linguine.app", true)
check("/Volumes/Linguine/Linguine.app", true)
check("/ApplicationsOld/Linguine.app", true)
check("/Applications/Linguine.app", false)
check("/Applications/Utilities/Linguine.app", false)
check("/Users/mom/Applications/Linguine.app", false)
check("/Users/mom/Developer/Linguine/dist/Linguine.app", false)
print("setup ok")
SWIFT
swiftc -O app/Sources/Setup.swift "$T/main.swift" -o "$T/check" && "$T/check"
