import Foundation

enum TaskAction: String, Codable, CaseIterable, Identifiable {
    case setLimit, topUp, calibrate, discharge, pause
    var id: String { rawValue }
    var label: String {
        switch self {
        case .setLimit:  return "Set limit to"
        case .topUp:     return "Charge to Full Now"
        case .calibrate: return "Calibrate"
        case .discharge: return "Discharge to limit"
        case .pause:     return "Pause charging"
        }
    }
}

enum RepeatRule: String, Codable, CaseIterable, Identifiable {
    case daily, weekdays, weekly, biweekly, monthly
    var id: String { rawValue }
    var label: String {
        switch self {
        case .daily:    return "Every day"
        case .weekdays: return "Weekdays"
        case .weekly:   return "Every week"
        case .biweekly: return "Every 2 weeks"
        case .monthly:  return "Every month"
        }
    }
}

struct ScheduledTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var action: TaskAction = .topUp
    var limitValue = 80          // only used by .setLimit
    var rule: RepeatRule = .daily
    var hour = 7
    var minute = 0
    var enabled = true
    var anchor = Date()          // what "every week" counts from
    /// Starts as 'already handled today', so creating a 7am task at 10pm
    /// waits for tomorrow instead of firing on the spot.
    var lastRun: Date? = Date()

    /// When this task should next have fired on the given day.
    private func fireTime(on day: Date, _ cal: Calendar) -> Date? {
        cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    private func fallsOnToday(_ now: Date, _ cal: Calendar) -> Bool {
        switch rule {
        case .daily:
            return true
        case .weekdays:
            let wd = cal.component(.weekday, from: now)
            return wd >= 2 && wd <= 6           // Monday through Friday
        case .weekly:
            return cal.component(.weekday, from: now) == cal.component(.weekday, from: anchor)
        case .biweekly:
            guard cal.component(.weekday, from: now) == cal.component(.weekday, from: anchor) else { return false }
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: anchor),
                                          to: cal.startOfDay(for: now)).day ?? 0
            return (days / 7) % 2 == 0
        case .monthly:
            let wanted = cal.component(.day, from: anchor)
            let lastDay = cal.range(of: .day, in: .month, for: now)?.count ?? 31
            return cal.component(.day, from: now) == min(wanted, lastDay)
        }
    }

    /// True once today's slot has passed and this task hasn't run in it yet.
    /// A task missed while the mac was asleep still runs on wake, same day.
    func isDue(_ now: Date, _ cal: Calendar = .current) -> Bool {
        guard enabled, fallsOnToday(now, cal), let fire = fireTime(on: now, cal), now >= fire else {
            return false
        }
        guard let last = lastRun else { return true }
        return last < fire
    }

    var timeLabel: String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        var c = DateComponents(); c.hour = hour; c.minute = minute
        return Calendar.current.date(from: c).map(f.string) ?? "\(hour):\(minute)"
    }
}

struct RunRecord: Codable, Identifiable {
    var id = UUID()
    var at = Date()
    var summary: String
}

final class ScheduleStore: ObservableObject {
    static let shared = ScheduleStore()
    private let d = UserDefaults.standard

    @Published var tasks: [ScheduledTask] = [] { didSet { save() } }
    @Published private(set) var history: [RunRecord] = []

    private init() {
        if let raw = d.data(forKey: "scheduleTasks"),
           let t = try? JSONDecoder().decode([ScheduledTask].self, from: raw) { tasks = t }
        if let raw = d.data(forKey: "scheduleHistory"),
           let h = try? JSONDecoder().decode([RunRecord].self, from: raw) { history = h }
    }

    private func save() {
        if let raw = try? JSONEncoder().encode(tasks) { d.set(raw, forKey: "scheduleTasks") }
    }

    func record(_ summary: String) {
        history.insert(RunRecord(summary: summary), at: 0)
        if history.count > 20 { history.removeLast(history.count - 20) }
        if let raw = try? JSONEncoder().encode(history) { d.set(raw, forKey: "scheduleHistory") }
    }

    func markRan(_ id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].lastRun = Date()
    }
}
