import Foundation

/// When an armed top up gives up. Pure, so tests/check_topup.sh can run it.
enum TopUpRules {
    static let manualGrace: TimeInterval = 10 * 60
    static let scheduledWait: TimeInterval = 12 * 3600

    /// nil while the top up should keep going, otherwise why it ends.
    /// `unpluggedSince` is nil while plugged in.
    static func expiryReason(now: Date, startedAt: Date, unpluggedSince: Date?,
                             scheduled: Bool, timeoutHours: Int,
                             stopAt: (hour: Int, minute: Int)?,
                             calendar: Calendar = .current) -> String? {
        if timeoutHours > 0, now.timeIntervalSince(startedAt) > Double(timeoutHours) * 3600 {
            return "It ran for \(timeoutHours) \(timeoutHours == 1 ? "hour" : "hours") without finishing."
        }
        if let stop = stopAt,
           let at = calendar.nextDate(after: startedAt,
                                      matching: DateComponents(hour: stop.hour, minute: stop.minute),
                                      matchingPolicy: .nextTime),
           now >= at {
            return "It reached its stop time."
        }
        if let since = unpluggedSince {
            let wait = scheduled ? scheduledWait : manualGrace
            if now.timeIntervalSince(max(since, startedAt)) > wait {
                return scheduled ? "The charger wasn't connected within 12 hours."
                                 : "The charger was disconnected for 10 minutes."
            }
        }
        return nil
    }
}
