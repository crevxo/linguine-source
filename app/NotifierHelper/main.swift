import AppKit

// Posts one notification and exits. It lives in its own bundle, with its own
// identifier, so macOS keeps a separate notification record for it. See
// Notifier.swift for why the main app can't post these itself.
let args = CommandLine.arguments
guard args.count >= 2 else { exit(1) }

let note = NSUserNotification()
note.title = args[1]
note.informativeText = args.count > 2 ? args[2] : ""
NSUserNotificationCenter.default.deliver(note)

// Delivery is handed off asynchronously; exiting immediately can drop it.
RunLoop.main.run(until: Date().addingTimeInterval(2))
