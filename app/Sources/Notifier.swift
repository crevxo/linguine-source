import AppKit

/// Local notifications for things worth knowing away from the menu bar —
/// top up and discharge starting and stopping.
///
/// This deliberately uses the deprecated NSUserNotification API rather than
/// UserNotifications.framework: UNUserNotificationCenter refuses outright for
/// an app that isn't notarized — no permission prompt, no error, just a
/// silent denial, confirmed against this exact build. NSUserNotification
/// still delivers for an ad-hoc-signed app like this one.
enum Notifier {
    private static let delegate = AlwaysPresent()

    /// Call once before the first `post`. Without a delegate that always says
    /// yes, a banner can be swallowed while Linguine's own menu is frontmost.
    static func configure() {
        NSUserNotificationCenter.default.delegate = delegate
    }

    static func post(_ title: String, _ body: String) {
        let note = NSUserNotification()
        note.title = title
        note.informativeText = body
        NSUserNotificationCenter.default.deliver(note)
    }

    /// Alias — call sites have used both names while this was being written
    /// from two directions at once; keeping both means neither name is a trap.
    static func send(_ title: String, _ body: String) { post(title, body) }

    private final class AlwaysPresent: NSObject, NSUserNotificationCenterDelegate {
        func userNotificationCenter(_ center: NSUserNotificationCenter,
                                    shouldPresent notification: NSUserNotification) -> Bool { true }
    }
}
