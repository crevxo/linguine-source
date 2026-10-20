#!/bin/bash
# Exercises TopUpRules without building the app.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
cat > "$T/main.swift" <<'SWIFT'
import Foundation
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
func at(_ h: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + h * 3600) }
func check(_ name: String, _ got: String?, _ want: Bool) {
    if (got != nil) != want { print("FAIL \(name): \(got ?? "nil")"); exit(1) }
}
let start = at(0)
func r(now: Double, unplugged: Double? = nil, scheduled: Bool = false, hours: Int = 12,
       stop: (Int, Int)? = nil) -> String? {
    TopUpRules.expiryReason(now: at(now), startedAt: start, unpluggedSince: unplugged.map(at),
                            scheduled: scheduled, timeoutHours: hours,
                            stopAt: stop.map { (hour: $0.0, minute: $0.1) }, calendar: cal)
}
// Unplugged long before a scheduled top up starts: must not cancel at once.
check("scheduled on battery, just started", r(now: 0.01, unplugged: -5, scheduled: true), false)
check("manual on battery, just started", r(now: 0.01, unplugged: -5), false)
check("manual cancels after 10 minutes", r(now: 0.2, unplugged: 0), true)
check("scheduled waits hours", r(now: 6, unplugged: 0, scheduled: true), false)
check("scheduled gives up after 12 hours", r(now: 12.5, unplugged: 0, scheduled: true, hours: 0), true)
check("timeout while plugged in", r(now: 5, hours: 4), true)
check("under timeout", r(now: 3, hours: 4), false)
check("timeout off", r(now: 40, hours: 0), false)
let startHour = cal.component(.hour, from: start)
let stopHour = (startHour + 2) % 24
check("before stop time", r(now: 1, hours: 0, stop: (stopHour, 0)), false)
check("past stop time", r(now: 3, hours: 0, stop: (stopHour, 0)), true)
print("topup ok")
SWIFT
swiftc -O app/Sources/TopUpRules.swift "$T/main.swift" -o "$T/check" 2>&1 | grep error: && exit 1
"$T/check"
