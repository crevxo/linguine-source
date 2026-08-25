import Foundation

final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private func reg() {
        d.register(defaults: [
            "chargeLimit": 80,
            "sailingEnabled": true,
            "sailingDelta": 5,
            "heatProtection": true,
            "heatThresholdC": 40.0,
            "useHardwarePercent": false,
            "pauseChargingOnSleep": true,
            "autoDischarge": true,
            "keepLimitAfterQuit": false
        ])
    }
    private init() { reg() }

    private func bump() { DispatchQueue.main.async { self.objectWillChange.send() } }

    var chargeLimit: Int {
        get { d.integer(forKey: "chargeLimit") }
        set { d.set(min(100, max(20, newValue)), forKey: "chargeLimit"); bump() }
    }
    /// Sailing mode: let the battery drift down before topping back up, instead of
    /// trickling at the ceiling. Fewer micro-cycles.
    var sailingEnabled: Bool {
        get { d.bool(forKey: "sailingEnabled") } set { d.set(newValue, forKey: "sailingEnabled"); bump() }
    }
    var sailingDelta: Int {
        get { d.integer(forKey: "sailingDelta") } set { d.set(min(20, max(1, newValue)), forKey: "sailingDelta"); bump() }
    }
    var heatProtection: Bool {
        get { d.bool(forKey: "heatProtection") } set { d.set(newValue, forKey: "heatProtection"); bump() }
    }
    var heatThresholdC: Double {
        get { d.double(forKey: "heatThresholdC") } set { d.set(newValue, forKey: "heatThresholdC"); bump() }
    }
    /// Shut the gate before the mac sleeps, since nothing can watch the level
    /// while it's asleep.
    var pauseChargingOnSleep: Bool {
        get { d.bool(forKey: "pauseChargingOnSleep") } set { d.set(newValue, forKey: "pauseChargingOnSleep"); bump() }
    }
    var autoDischarge: Bool {
        get { d.bool(forKey: "autoDischarge") } set { d.set(newValue, forKey: "autoDischarge"); bump() }
    }
    var keepLimitAfterQuit: Bool {
        get { d.bool(forKey: "keepLimitAfterQuit") } set { d.set(newValue, forKey: "keepLimitAfterQuit"); bump() }
    }
    var useHardwarePercent: Bool {
        get { d.bool(forKey: "useHardwarePercent") } set { d.set(newValue, forKey: "useHardwarePercent"); bump() }
    }
}
