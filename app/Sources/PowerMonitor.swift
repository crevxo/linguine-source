import Foundation

struct AppPower: Identifiable {
    let id = UUID()
    let name: String
    let energyImpact: Double
    /// Share of everything measured in the same sample, 0...1. Adds up to 1
    /// across every app, shown or not.
    var share: Double = 0
    /// The app's share of the measured processor power (CPU, GPU and Neural
    /// Engine). The screen and the rest of the Mac aren't counted here.
    var watts: Double = 0
}

/// Per-app energy, sampled through the root helper (same source Activity
/// Monitor's Energy tab uses).
final class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()
    @Published private(set) var apps: [AppPower] = []
    @Published private(set) var sampling = false
    @Published private(set) var lastSample: Date?
    /// The measured processor power the list was split from, in watts.
    /// 0 when the helper is older and doesn't report it.
    @Published private(set) var processorWatts = 0.0

    private init() {}

    /// Splits measured power across apps by their share of the total energy
    /// impact in the same sample. Each app's figure is an estimate; the total
    /// is measured.
    static func priced(_ rows: [AppPower], watts: Double) -> [AppPower] {
        let total = rows.reduce(0) { $0 + $1.energyImpact }
        guard total > 0 else { return rows }
        return rows.map { r in
            var c = r
            c.share = r.energyImpact / total
            c.watts = watts * c.share
            return c
        }
    }

    /// An older helper doesn't report processor power. Then only the shares
    /// are shown: splitting the whole Mac's draw would blame the screen on apps.
    func refresh() {
        guard !sampling else { return }
        sampling = true
        DispatchQueue.global(qos: .utility).async {
            let raw = (try? Daemon.send("tasks", timeout: 20)) ?? ""
            let measured = Self.processorWatts(raw)
            let parsed = Self.priced(Self.group(Self.parse(raw)), watts: measured ?? 0)
            DispatchQueue.main.async {
                if !parsed.isEmpty {
                    self.apps = parsed
                    self.processorWatts = measured ?? 0
                    self.lastSample = Date()
                }
                self.sampling = false
            }
        }
    }

    /// "Combined Power (CPU + GPU + ANE): 1234 mW", from the cpu_power sampler.
    static func processorWatts(_ text: String) -> Double? {
        for line in text.components(separatedBy: .newlines) where line.hasPrefix("Combined Power") {
            let digits = line.split(separator: ":").last?
                .trimmingCharacters(in: .whitespaces)
                .split(separator: " ").first
            if let d = digits, let mW = Double(d) { return mW / 1000 }
        }
        return nil
    }

    static func parse(_ text: String) -> [(name: String, energy: Double)] {
        var rows: [(name: String, energy: Double)] = []
        var inTable = false
        for line in text.components(separatedBy: .newlines) {
            if line.contains("*** Running tasks ***") { inTable = true; continue }
            guard inTable else { continue }
            if line.hasPrefix("Name") || line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if line.hasPrefix("ok end") || line.hasPrefix("***") { break }

            // Columns are separated by runs of two or more spaces; process names
            // may contain single spaces, e.g. "Google Chrome Helper (Renderer)".
            let fields = line.components(separatedBy: "  ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard fields.count >= 4,
                  Int(fields[1]) != nil,
                  let energy = Double(fields[fields.count - 1]) else { continue }
            // powermetrics emits its own summary rows; they are not processes.
            if fields[0] == "ALL_TASKS" || fields[0] == "DEAD_TASKS" { continue }
            // The measuring itself. Counting it blamed Linguine's own sample
            // on whatever else was running.
            if fields[0] == "powermetrics" { continue }
            rows.append((fields[0], energy))
        }
        return rows
    }

    /// One row per app: "Claude Helper (Renderer)" counts toward Claude, and
    /// macOS's own processes get names a person would recognise.
    static func group(_ rows: [(name: String, energy: Double)]) -> [AppPower] {
        var totals: [String: Double] = [:]
        for r in rows { totals[friendlyName(r.name), default: 0] += r.energy }
        return totals.map { AppPower(name: $0.key, energyImpact: $0.value) }
            .sorted { $0.energyImpact > $1.energyImpact }
    }

    private static let system: [String: String] = [
        "WindowServer": "macOS: drawing the screen",
        "kernel_task": "macOS: core system",
        "launchd": "macOS: starting apps and services",
        "mds": "macOS: Spotlight indexing",
        "mds_stores": "macOS: Spotlight indexing",
        "mdworker_shared": "macOS: Spotlight indexing",
        "coreaudiod": "macOS: sound",
        "historicalaudiod": "macOS: sound",
        "siriactionsd": "macOS: Siri and Shortcuts",
        "PerfPowerServices": "macOS: power tracking",
        "powerd": "macOS: power management",
        "bluetoothd": "macOS: Bluetooth",
        "backupd": "macOS: Time Machine",
        "photoanalysisd": "macOS: Photos analysis",
        "softwareupdated": "macOS: software update",
        "linguined": "Linguine",
    ]

    static func friendlyName(_ raw: String) -> String {
        if let s = system[raw] { return s }
        // Safari and other apps' web pages run in WebKit's own processes.
        if raw.hasPrefix("com.apple.WebKit") || raw.hasPrefix("com.apple.Safari") { return "Safari and web pages" }
        // powermetrics cuts names short, so a closing bracket can be missing.
        for marker in [" Helper", " Web Content", " Networking", " Graphics and Media"] {
            if let r = raw.range(of: marker), r.lowerBound > raw.startIndex {
                return String(raw[..<r.lowerBound])
            }
        }
        return raw
    }
}
