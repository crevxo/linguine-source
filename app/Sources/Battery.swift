import Foundation
import IOKit

struct BatterySnapshot: Equatable {
    var percent = 0              // what macOS shows
    var rawPercent = 0.0         // true hardware charge
    var isCharging = false
    var isPluggedIn = false
    var temperatureC = 0.0
    var temperatureKnown = false
    var cycleCount = 0
    var healthPercent = 100      // what it holds now vs its rated size
    var designCapacity = 0
    var maxCapacity = 0
    var nominalCapacity = 0
    var timeToFullMinutes = -1
    var currentCapacity = 0      // mAh in the battery now
    var amperageMA = 0           // positive while charging, negative while draining
    var timeToEmptyMinutes = -1
    var adapterWatts = 0         // the rating printed on the charger
}

enum Battery {
    /// Held open across reads. Looking the service up every few seconds is a
    /// registry search we don't need to repeat.
    private static var service: io_service_t = {
        IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    }()

    /// One property at a time. Copying the whole property dictionary drags in
    /// AppleSmartBattery's big diagnostic blobs on every single read.
    private static func prop<T>(_ key: String) -> T? {
        guard service != 0,
              let v = IORegistryEntryCreateCFProperty(service, key as CFString,
                                                      kCFAllocatorDefault, 0)?.takeRetainedValue()
        else { return nil }
        return v as? T
    }

    /// Battery temperature from the power chip, in °C. TB0T is the pack
    /// sensor; TB1T is a second one on the same pack.
    /// A failed read keeps the last good value, so one dropped read cannot
    /// look like a cooled battery.
    private static var lastTemperatureC: Double?

    private static func smcTemperature() -> Double? {
        for key in ["TB0T", "TB1T"] {
            guard let b = Daemon.readKey(key), b.count == 4 else { continue }
            let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
            let t = Double(Float(bitPattern: bits))
            if t > 0, t < 100 { return t }
        }
        return nil
    }

    static func read() -> BatterySnapshot {
        var s = BatterySnapshot()
        guard service != 0 else { return s }

        // macOS 27 moved the mAh figures into the BatteryData dictionary.
        // Read at the top level first, for older macOS.
        // Fetched only if a key is missing up top: it's a whole dictionary.
        var data: [String: Any]?
        func mAh(_ key: String) -> Int? {
            if let v: Int = prop(key) { return v }
            if data == nil { data = prop("BatteryData") ?? [:] }
            return data?[key] as? Int
        }
        let current = mAh("AppleRawCurrentCapacity") ?? 0
        let maxCap  = mAh("AppleRawMaxCapacity") ?? 1
        let design  = mAh("DesignCapacity") ?? maxCap
        let nominal = mAh("NominalChargeCapacity") ?? maxCap

        s.maxCapacity = maxCap
        s.currentCapacity = current
        s.amperageMA = prop("Amperage") ?? 0
        s.designCapacity = design
        s.nominalCapacity = nominal
        s.rawPercent = maxCap > 0 ? Double(current) / Double(maxCap) * 100 : 0
        s.percent = prop("CurrentCapacity") ?? Int(s.rawPercent.rounded())
        s.isCharging = prop("IsCharging") ?? false
        s.isPluggedIn = prop("ExternalConnected") ?? false
        s.cycleCount = prop("CycleCount") ?? 0
        // 65535 means macOS is still estimating, not 1092 hours.
        func minutes(_ key: String) -> Int {
            guard let m: Int = prop(key), m >= 0, m < 65535 else { return -1 }
            return m
        }
        s.timeToFullMinutes = minutes("AvgTimeToFull")
        s.timeToEmptyMinutes = minutes("AvgTimeToEmpty")

        if design > 0 {
            // Can pass 100: batteries ship a little above their rating.
            s.healthPercent = Int((Double(maxCap) / Double(design) * 100).rounded())
        }

        // Reported in hundredths of a degree Celsius.
        if let t: Int = prop("Temperature") {
            lastTemperatureC = Double(t) / 100
        } else if let t = smcTemperature() {
            // macOS 27 dropped Temperature from AppleSmartBattery. Without this
            // it reads as 0°C and heat protection can never trigger.
            lastTemperatureC = t
        }
        if let t = lastTemperatureC { s.temperatureC = t; s.temperatureKnown = true }

        if let ad: [String: Any] = prop("AdapterDetails") {
            s.adapterWatts = ad["Watts"] as? Int ?? 0
        }
        return s
    }
}
