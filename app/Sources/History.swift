import Foundation

struct Sample {
    let at: Date
    let level: Double
    let tempF: Double
}

/// The last 720 readings: an hour while plugged in, longer on battery, where
/// readings come every 30 seconds.
final class History: ObservableObject {
    static let shared = History()
    private(set) var samples: [Sample] = []
    private let cap = 720

    private init() { samples.reserveCapacity(cap) }

    func record(level: Double, tempF: Double) {
        objectWillChange.send()
        if samples.count == cap { samples.removeFirst() }
        samples.append(Sample(at: Date(), level: level, tempF: tempF))
    }

    var span: String {
        guard let first = samples.first, samples.count > 1 else { return "" }
        let mins = Int(Date().timeIntervalSince(first.at) / 60)
        if mins < 1 { return "last few seconds" }
        if mins < 60 { return "last \(mins) min" }
        return mins < 120 ? "last hour" : "last \(mins / 60) hours"
    }
}

enum Temp {
    static func f(_ celsius: Double) -> Double { celsius * 9 / 5 + 32 }
    static func c(_ fahrenheit: Double) -> Double { (fahrenheit - 32) * 5 / 9 }
}
