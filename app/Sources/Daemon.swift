import Foundation

/// Talks to the root helper daemon over its unix socket.
enum Daemon {
    static let path = "/var/run/linguine.sock"

    enum Err: Error { case noSocket, transport, refused(String) }

    @discardableResult
    static func send(_ command: String, timeout: Int32 = 3) throws -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Err.noSocket }
        defer { close(fd) }
        var noSignal: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
                         socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw Err.transport }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &addr.sun_path) { p in
            path.withCString { strncpy(UnsafeMutableRawPointer(p).assumingMemoryBound(to: CChar.self), $0, 103) }
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) }
        }
        guard ok == 0 else { throw Err.noSocket }

        // A wedged helper must never hang the app.
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let request = Data((command + "\n").utf8)
        let sent = request.withUnsafeBytes { raw -> Int in
            guard let base = raw.baseAddress else { return 0 }
            var total = 0
            while total < raw.count {
                let n = write(fd, base.advanced(by: total), raw.count - total)
                if n < 0, errno == EINTR { continue }
                if n <= 0 { return -1 }
                total += n
            }
            return total
        }
        guard sent == request.count else { throw Err.transport }

        var out = Data()
        var buf = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(fd, &buf, buf.count)
            if n < 0, errno == EINTR { continue }
            if n == 0 { break }
            if n < 0 { throw Err.transport }
            out.append(contentsOf: buf[0..<n])
        }
        let s = String(data: out, encoding: .utf8) ?? ""
        guard !s.isEmpty else { throw Err.transport }
        if s.hasPrefix("err") { throw Err.refused(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard s.hasPrefix("ok") else { throw Err.transport }
        return s
    }

    /// Reads a key and returns its bytes, little-endian order as stored.
    static func readKey(_ key: String) -> [UInt8]? {
        guard let r = try? send("read \(key)") else { return nil }
        let parts = r.split(separator: " ").map(String.init)
        guard parts.count == 4, let expected = Int(parts[2]), (1...32).contains(expected) else { return nil }
        let hex = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.count == expected * 2 else { return nil }
        var bytes: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex, let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) {
            guard let byte = UInt8(hex[i..<j], radix: 16) else { return nil }
            bytes.append(byte)
            i = j
        }
        return bytes
    }

    static func writeKey(_ key: String, hex: String) -> Bool {
        (try? send("write \(key) \(hex)")) == "ok\n"
    }

    /// Used only to tell "helper is down" apart from "this chip is unfamiliar".
    static var isReachable: Bool { ((try? send("ping")) ?? "").contains("pong") }
}

/// Which charge-control keys this mac exposes. Apple changed them between
/// generations, so the app asks rather than assumes — the alternative is
/// running normally on unfamiliar hardware while quietly doing nothing.
enum SMC {
    enum Generation: String {
        case modern       // CHTE / CHIE — M3 and later, Sequoia/Tahoe
        case legacy       // CH0B, CH0C / CH0I — M1 and M2
        /// macOS 27 firmware: the keys that paused charging are locked behind a
        /// private entitlement. Only CHIE, which takes the charger out of the
        /// circuit, still answers. The limit itself goes through AppleLimit.
        case chargerOnly
        case unsupported
    }

    private(set) static var generation: Generation = .unsupported

    @discardableResult
    static func detect() -> Generation {
        if Daemon.readKey("CHTE") != nil {
            generation = .modern
        } else if Daemon.readKey("CH0B") != nil {
            generation = .legacy
        } else if Daemon.readKey("CHIE") != nil {
            generation = .chargerOnly
        } else {
            generation = .unsupported
        }
        return generation
    }

    /// nil means the read failed — either the helper is down or this chip has
    /// no key we recognise. The caller separates those two.
    static func chargingHeld() -> Bool? {
        switch generation {
        case .modern:
            guard let b = Daemon.readKey("CHTE")?.first else { return nil }
            return b != 0
        case .legacy:
            guard let b = Daemon.readKey("CH0B")?.first else { return nil }
            return b != 0
        case .chargerOnly:
            // Nothing to hold; reading CHIE still proves the helper answers.
            return Daemon.readKey("CHIE") == nil ? nil : false
        case .unsupported:
            return nil
        }
    }

    @discardableResult
    static func holdCharging(_ on: Bool) -> Bool {
        switch generation {
        case .modern:
            return Daemon.writeKey("CHTE", hex: on ? "01000000" : "00000000")
        case .legacy:
            // Both halves of the pair have to agree or the SMC ignores it.
            let a = Daemon.writeKey("CH0B", hex: on ? "02" : "00")
            let b = Daemon.writeKey("CH0C", hex: on ? "02" : "00")
            return a && b
        case .chargerOnly, .unsupported:
            return false
        }
    }

    static var isDischargeEngaged: Bool {
        switch generation {
        case .modern, .chargerOnly: return (Daemon.readKey("CHIE")?.first ?? 0) != 0
        case .legacy:      return (Daemon.readKey("CH0I")?.first ?? 0) != 0
        case .unsupported: return false
        }
    }

    @discardableResult
    static func forceDischarge(_ on: Bool) -> Bool {
        switch generation {
        case .modern, .chargerOnly: return Daemon.writeKey("CHIE", hex: on ? "08" : "00")
        case .legacy:      return Daemon.writeKey("CH0I", hex: on ? "01" : "00")
        case .unsupported: return false
        }
    }
}
