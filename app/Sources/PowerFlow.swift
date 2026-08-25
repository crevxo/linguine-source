import Foundation

/// Where the watts are actually going, read straight off the power chip.
struct PowerFlow {
    var adapterWatts: Double = 0    // measured, not the charger's rating
    var batteryWatts: Double = 0    // positive = filling, negative = draining
    var systemWatts: Double = 0     // what the mac itself is burning
    var adapterRating: Int = 0      // what's printed on the brick
    /// Taken from the battery's own "is a charger attached" flag. Inferring it
    /// from a wattage sensor invents a charger out of noise.
    var pluggedIn: Bool = false

    static func read(adapterRating: Int, pluggedIn: Bool) -> PowerFlow {
        var f = PowerFlow()
        f.adapterRating = adapterRating
        f.pluggedIn = pluggedIn
        let adapter = smcFloat("PDTR") ?? 0
        let battery = smcFloat("SBAP") ?? 0     // negative while charging

        f.adapterWatts = max(0, adapter)
        f.batteryWatts = -battery               // flip so positive means filling

        if f.pluggedIn {
            // Derived so the flow adds up; the gap versus the raw system
            // reading is loss in the charging circuit, which belongs to the
            // battery side of the split.
            f.systemWatts = max(0, f.adapterWatts - max(0, f.batteryWatts))
        } else {
            // Only worth a round trip when there's no adapter to subtract from.
            let system = smcFloat("PSTR") ?? 0
            f.systemWatts = system > 0 ? system : abs(f.batteryWatts)
        }
        return f
    }

    private static func smcFloat(_ key: String) -> Double? {
        guard let b = Daemon.readKey(key), b.count == 4 else { return nil }
        let bits = UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24
        return Double(Float(bitPattern: bits))
    }
}
