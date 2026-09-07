import Foundation

struct Sample {
    let at: Date
    let level: Double
    let tempF: Double
}

/// A rolling hour of readings, so the graphs have something to draw.
final class History: ObservableObject {
    static let shared = History()
    private(set) var samples: [Sample] = []
    private let cap = 720   // 5s apart -> one hour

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
        return mins < 60 ? "last \(mins) min" : "last hour"
    }
}

enum Temp {
    static func f(_ celsius: Double) -> Double { celsius * 9 / 5 + 32 }
    static func c(_ fahrenheit: Double) -> Double { (fahrenheit - 32) * 5 / 9 }
}
