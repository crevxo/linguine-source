import AppKit

/// Local notifications for things worth knowing away from the menu bar —
/// top up and discharge starting and stopping.
///
/// Uses the deprecated NSUserNotification API: UNUserNotificationCenter refuses
/// outright for an app that isn't notarized.
///
/// The notification is posted by a small helper bundled inside the app, not by
/// the app itself. macOS keeps a notification record per bundle identifier,
/// and a record can get stuck refusing every banner with no setting that
/// resets it. That happened to com.linguine.app. Changing the app's own
/// identifier would fix it but strand every installed copy, since the updater
/// only accepts com.linguine.app. The helper gets a fresh record instead.
enum Notifier {
    private static let delegate = AlwaysPresent()

    private static var helper: URL {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/LinguineNotifier.app/Contents/MacOS/LinguineNotifier")
    }

    /// Call once before the first `post`. Only matters for the in-process
    /// fallback: without a delegate that always says yes, a banner can be
    /// swallowed while Linguine's own menu is frontmost.
    static func configure() {
        NSUserNotificationCenter.default.delegate = delegate
    }

    static func post(_ title: String, _ body: String) {
        if FileManager.default.isExecutableFile(atPath: helper.path) {
            let p = Process()
            p.executableURL = helper
            p.arguments = [title, body]
            if (try? p.run()) != nil { return }
        }
        // A build without the helper, such as a bare compile during development.
        let note = NSUserNotification()
        note.title = title
        note.informativeText = body
        NSUserNotificationCenter.default.deliver(note)
    }

    private final class AlwaysPresent: NSObject, NSUserNotificationCenterDelegate {
        func userNotificationCenter(_ center: NSUserNotificationCenter,
                                    shouldPresent notification: NSUserNotification) -> Bool { true }
    }
}
