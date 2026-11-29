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
            "keepLimitAfterQuit": false,
            "blinkMagSafe": true,
            "topUpTimeoutHours": 12,
            "topUpStopAtEnabled": false,
            "topUpStopHour": 7,
            "topUpStopMinute": 0
        ])
    }
    private init() { reg() }

    private var notificationPending = false

    private func store<T: Equatable>(_ value: T, current: T, key: String) {
        guard value != current else { return }
        d.set(value, forKey: key)
        guard !notificationPending else { return }
        notificationPending = true
        DispatchQueue.main.async {
            self.notificationPending = false
            self.objectWillChange.send()
        }
    }

    var chargeLimit: Int {
        get { d.integer(forKey: "chargeLimit") }
        set { store(min(100, max(20, newValue)), current: chargeLimit, key: "chargeLimit") }
    }
    /// Sailing mode: let the battery drift down before topping back up, instead of
    /// trickling at the ceiling. Fewer micro-cycles.
    var sailingEnabled: Bool {
        get { d.bool(forKey: "sailingEnabled") } set { store(newValue, current: sailingEnabled, key: "sailingEnabled") }
    }
    var sailingDelta: Int {
        get { d.integer(forKey: "sailingDelta") } set { store(min(20, max(1, newValue)), current: sailingDelta, key: "sailingDelta") }
    }
    var heatProtection: Bool {
        get { d.bool(forKey: "heatProtection") } set { store(newValue, current: heatProtection, key: "heatProtection") }
    }
    var heatThresholdC: Double {
        get { d.double(forKey: "heatThresholdC") } set { store(newValue, current: heatThresholdC, key: "heatThresholdC") }
    }
    /// Shut the gate before the mac sleeps, since nothing can watch the level
    /// while it's asleep.
    var pauseChargingOnSleep: Bool {
        get { d.bool(forKey: "pauseChargingOnSleep") } set { store(newValue, current: pauseChargingOnSleep, key: "pauseChargingOnSleep") }
    }
    /// 0 means a top up never times out.
    var topUpTimeoutHours: Int {
        get { d.integer(forKey: "topUpTimeoutHours") } set { store(newValue, current: topUpTimeoutHours, key: "topUpTimeoutHours") }
    }
    var topUpStopAtEnabled: Bool {
        get { d.bool(forKey: "topUpStopAtEnabled") } set { store(newValue, current: topUpStopAtEnabled, key: "topUpStopAtEnabled") }
    }
    var topUpStopHour: Int {
        get { d.integer(forKey: "topUpStopHour") } set { store(newValue, current: topUpStopHour, key: "topUpStopHour") }
    }
    var topUpStopMinute: Int {
        get { d.integer(forKey: "topUpStopMinute") } set { store(newValue, current: topUpStopMinute, key: "topUpStopMinute") }
    }
    var autoDischarge: Bool {
        get { d.bool(forKey: "autoDischarge") } set { store(newValue, current: autoDischarge, key: "autoDischarge") }
    }
    var keepLimitAfterQuit: Bool {
        get { d.bool(forKey: "keepLimitAfterQuit") } set { store(newValue, current: keepLimitAfterQuit, key: "keepLimitAfterQuit") }
    }
    /// Blink the MagSafe light while a Top Up, Discharge or calibration runs.
    var blinkMagSafe: Bool {
        get { d.bool(forKey: "blinkMagSafe") } set { store(newValue, current: blinkMagSafe, key: "blinkMagSafe") }
    }
    var useHardwarePercent: Bool {
        get { d.bool(forKey: "useHardwarePercent") } set { store(newValue, current: useHardwarePercent, key: "useHardwarePercent") }
    }
}
