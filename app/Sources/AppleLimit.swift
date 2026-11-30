import Foundation
import ObjectiveC

/// Apple's own charge limit, the one in Settings > Battery.
///
/// macOS 27 firmware locks the chip keys that paused charging behind a private
/// entitlement, so no third-party app can stop charging on demand any more.
/// PowerUIAgent holds that entitlement and applies whatever limit a
/// PowerUISmartChargeClient asks for. That is the same path the Settings slider
/// uses, and the one AlDente uses on macOS 27.
///
/// Apple only offers 80, 85, 90, 95 and 100. The limit keeps working while the
/// Mac sleeps and after Linguine quits, because macOS itself enforces it.
enum AppleLimit {
    static let steps = [80, 85, 90, 95, 100]

    /// Created once; PowerUI is a private framework, so everything below is
    /// looked up at runtime and fails soft to nil if Apple renames it.
    private static let client: NSObject? = {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              let alloc = (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let made = alloc.perform(NSSelectorFromString("initWithClientName:"), with: "Linguine")?
                .takeUnretainedValue() as? NSObject
        else { return nil }
        return made
    }()

    private static func imp<T>(_ name: String, as type: T.Type) -> (NSObject, Selector, T)? {
        guard let c = client else { return nil }
        let sel = NSSelectorFromString(name)
        guard let m = class_getInstanceMethod(object_getClass(c), sel) else { return nil }
        return (c, sel, unsafeBitCast(method_getImplementation(m), to: type))
    }

    /// Asked once. Whether this Mac has Apple's limit can't change while
    /// Linguine runs, and the call goes out to PowerUI like any other.
    static let isSupported: Bool = {
        typealias F = @convention(c) (AnyObject, Selector) -> Bool
        guard let (c, sel, f) = imp("isMCLSupported", as: F.self) else { return false }
        return f(c, sel)
    }()

    /// The limit macOS is enforcing right now, or nil if PowerUI won't say.
    static var current: Int? {
        typealias F = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt8
        guard let (c, sel, f) = imp("getMCLLimitWithError:", as: F.self) else { return nil }
        var error: NSError?
        let value = f(c, sel, &error)
        return error == nil && steps.contains(Int(value)) ? Int(value) : nil
    }

    @discardableResult
    static func set(_ limit: Int) -> Bool {
        typealias Enabled = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt64
        typealias Enable = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        typealias Set = @convention(c) (AnyObject, Selector, UInt8, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        let value = snap(limit)

        // A limit only applies while Apple's charge limit is switched on.
        if let (c, sel, enabled) = imp("isMCLCurrentlyEnabled:", as: Enabled.self) {
            var error: NSError?
            if enabled(c, sel, &error) == 0, let (c2, sel2, enable) = imp("enableMCL:", as: Enable.self) {
                var enableError: NSError?
                _ = enable(c2, sel2, &enableError)
            }
        }
        guard let (c, sel, f) = imp("setMCLLimit:error:", as: Set.self) else { return false }
        var error: NSError?
        return f(c, sel, UInt8(value), &error) && error == nil
    }

    /// Switches Apple's limit off, for handing control back on quit. Setting
    /// 100 would leave the feature enabled in System Settings instead.
    @discardableResult
    static func disable() -> Bool {
        typealias F = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        guard let (c, sel, f) = imp("disableMCL:", as: F.self) else { return false }
        var error: NSError?
        return f(c, sel, &error) && error == nil
    }

    /// Whether Apple's "Charge to Full Now" is on: the item in the battery
    /// menu, or one Linguine started. While it is, the limit reads 100 and
    /// `isMCLCurrentlyEnabled:` reads 3 instead of 1. Setting a limit ends it.
    static var chargingToFull: Bool {
        typealias F = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> UInt64
        guard let (c, sel, f) = imp("isMCLCurrentlyEnabled:", as: F.self) else { return false }
        var error: NSError?
        return f(c, sel, &error) == 3 && error == nil
    }

    /// Apple's "Charge to Full Now": lifts the limit to 100 for now and keeps
    /// the saved limit underneath. The same call the battery menu makes.
    @discardableResult
    static func chargeToFullNow() -> Bool {
        typealias F = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>?) -> Bool
        guard let (c, sel, f) = imp("temporarilyDisableMCL:", as: F.self) else { return false }
        var error: NSError?
        return f(c, sel, &error) && error == nil
    }

    /// Nearest limit Apple accepts.
    static func snap(_ limit: Int) -> Int {
        steps.min(by: { abs($0 - limit) < abs($1 - limit) }) ?? 80
    }
}
