import Foundation

/// Blinks the MagSafe light while a job is running (Top Up, Discharge,
/// calibration), so you can tell from across the room that Linguine is busy.
/// Green at 80% or more, amber below. Otherwise the light
/// belongs to macOS.
final class MagSafeLight {
    static let shared = MagSafeLight()

    enum Colour: String { case system = "00", off = "01", green = "03", amber = "04" }

    private var timer: Timer?
    private var lit = false
    private var colour: Colour = .green
    /// Set when a write fails: no MagSafe port, or a helper too old to allow it.
    /// Retried after `retryAfter` in case the helper was just updated.
    private var unavailableSince: Date?
    private let retryAfter: TimeInterval = 10 * 60

    var isBlinking: Bool { timer != nil }

    /// Called every tick. `colour` nil means no job is running.
    func update(blinking want: Colour?) {
        guard let want else { if isBlinking { release() }; return }
        if isBlinking {
            // The level crossed the limit mid-job: switch on the next lit beat.
            colour = want
            return
        }
        if let since = unavailableSince, Date().timeIntervalSince(since) < retryAfter { return }
        colour = want
        guard set(colour) else { return }
        lit = true
        let t = Timer(timeInterval: 0.8, repeats: true) { [weak self] _ in self?.flip() }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Hands the light back to macOS. Safe to call at any time.
    func release() {
        timer?.invalidate()
        timer = nil
        lit = false
        if unavailableSince == nil { set(.system) }
    }

    private func flip() {
        // A per-app power sample holds the helper for about a second; skip a
        // beat rather than block the main thread behind it.
        if PowerMonitor.shared.sampling { return }
        lit.toggle()
        if !set(lit ? colour : .off) { release() }
    }

    @discardableResult
    private func set(_ c: Colour) -> Bool {
        let ok = Daemon.writeKey("ACLC", hex: c.rawValue)
        unavailableSince = ok ? nil : (unavailableSince ?? Date())
        return ok
    }
}
