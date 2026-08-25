import Foundation

struct AppPower: Identifiable {
    let id = UUID()
    let name: String
    let pid: Int
    let energyImpact: Double
    /// The app's share of the watts the mac is actually burning.
    var watts: Double = 0
}

/// Per-process energy, sampled through the root helper (same source Activity
/// Monitor's Energy tab uses).
final class PowerMonitor: ObservableObject {
    static let shared = PowerMonitor()
    @Published private(set) var apps: [AppPower] = []
    @Published private(set) var sampling = false
    @Published private(set) var lastSample: Date?

    private init() {}

    /// Splits the measured system power across processes by their share of the
    /// total energy impact. The split is an estimate; the total is measured.
    static func priced(_ rows: [AppPower], systemWatts: Double) -> [AppPower] {
        let total = rows.reduce(0) { $0 + $1.energyImpact }
        guard total > 0, systemWatts > 0 else { return rows }
        return rows.map { r in
            var c = r
            c.watts = systemWatts * (r.energyImpact / total)
            return c
        }
    }

    func refresh(systemWatts: Double = 0) {
        guard !sampling else { return }
        sampling = true
        DispatchQueue.global(qos: .utility).async {
            let raw = (try? Daemon.send("tasks", timeout: 20)) ?? ""
            let parsed = Self.priced(Self.parse(raw), systemWatts: systemWatts)
            DispatchQueue.main.async {
                if !parsed.isEmpty { self.apps = parsed; self.lastSample = Date() }
                self.sampling = false
            }
        }
    }

    static func parse(_ text: String) -> [AppPower] {
        var rows: [AppPower] = []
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
                  let pid = Int(fields[1]),
                  let energy = Double(fields[fields.count - 1]) else { continue }
            // powermetrics emits its own summary rows; they are not processes.
            if fields[0] == "ALL_TASKS" || fields[0] == "DEAD_TASKS" { continue }
            rows.append(AppPower(name: fields[0], pid: pid, energyImpact: energy))
        }
        return rows.sorted { $0.energyImpact > $1.energyImpact }
    }
}
