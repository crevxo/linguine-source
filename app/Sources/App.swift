import SwiftUI
import AppKit

enum AppVersion {
    static let current = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "—"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        // Only ever one Linguine. Two copies would fight over the same switch.
        let mine = Bundle.main.bundleIdentifier ?? "com.linguine.app"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: mine)
            .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
        // A copy that just moved itself into Applications starts this one, then quits.
        let deadline = Date().addingTimeInterval(5)
        while CommandLine.arguments.contains("--moved"), others.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        if others.contains(where: { !$0.isTerminated }) {
            NSApp.terminate(nil)
            return
        }
        Setup.moveToApplicationsIfNeeded {
            Setup.installHelperIfNeeded()
            Controller.shared.start()
            Updater.shared.checkOnLaunch()
            Notifier.configure()
        }
    }
    // Never leave the hardware switches flipped after we exit.
    func applicationWillTerminate(_ n: Notification) { Controller.shared.stop() }

    /// Shortcuts drives these through its "Open URL" action:
    ///   linguine://topup      linguine://discharge   linguine://calibrate
    ///   linguine://pause      linguine://resume      linguine://cancel
    ///   linguine://limit?value=75
    func application(_ application: NSApplication, open urls: [URL]) {
        let c = Controller.shared
        for url in urls {
            switch url.host ?? url.path.replacingOccurrences(of: "/", with: "") {
            case "topup":     c.topUp()
            case "discharge": if !c.isDischarging { c.toggleDischarge() }
            case "calibrate": c.startCalibration()
            case "pause":     c.pauseCharging(true)
            case "resume":    c.pauseCharging(false)
            case "cancel":    c.cancelJobs()
            case "limit":
                let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                if let v = items?.first(where: { $0.name == "value" })?.value, let n = Int(v) {
                    Settings.shared.chargeLimit = n
                    c.tick()
                }
            default: break
            }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

@main
struct LinguineApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra {
            RootView()
        } label: {
            // The app's own mark, not a second battery meter.
            Image(nsImage: Self.barImage)
        }
        .menuBarExtraStyle(.window)
    }

    private static let barImage: NSImage = {
        let img: NSImage
        if let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
           let loaded = NSImage(contentsOf: url) {
            img = loaded
        } else {
            img = NSImage(systemSymbolName: "circle.dashed", accessibilityDescription: "Linguine")!
        }
        img.size = NSSize(width: 21, height: 21)
        img.isTemplate = true
        return img
    }()
}
