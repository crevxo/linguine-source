import AppKit

/// First-launch setup, so Linguine can be installed by dragging it into Applications: offer to
/// move out of Downloads, then install the root helper through the macOS password prompt.
enum Setup {
    /// True when Linguine moved itself and a fresh copy is starting from Applications.
    static func moveToApplicationsIfNeeded() -> Bool {
        let current = originalLocation(of: Bundle.main.bundleURL)
        guard needsMove(current.path) else { return false }
        // Replace an existing copy where it already lives; its login item points there.
        let personal = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/" + current.lastPathComponent)
        let destination = FileManager.default.fileExists(atPath: personal.path)
            ? personal : URL(fileURLWithPath: "/Applications").appendingPathComponent(current.lastPathComponent)

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Linguine to your Applications folder?"
        let place = current.path.hasPrefix("/Volumes/") ? "the installer" : current.deletingLastPathComponent().lastPathComponent
        alert.informativeText = "It is running from \(place). "
            + (FileManager.default.fileExists(atPath: destination.path)
               ? "The copy already in Applications goes to the Trash."
               : "Linguine will reopen from Applications.")
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
            try fm.copyItem(at: current, to: destination)
            try? fm.trashItem(at: current, resultingItemURL: nil)
        } catch {
            fail("Linguine could not move itself", "Drag Linguine into the Applications folder in Finder instead. \(error.localizedDescription)")
            return false
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
        return true
    }

    /// The helper is what actually stops charging. Without it Linguine can only watch.
    static func installHelperIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: "/Library/LaunchDaemons/com.linguine.daemon.plist")
                || !fm.fileExists(atPath: "/usr/local/libexec/linguined"),
              let script = Bundle.main.path(forResource: "setup", ofType: "sh") else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Install Linguine's charging helper?"
        alert.informativeText = "A small background helper is what actually stops your Mac charging. macOS will ask for your password once."
        alert.addButton(withTitle: "Install Helper")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // The script runs as root, so only from a bundle whose signature still holds.
        let verify = Process()
        verify.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        verify.arguments = ["--verify", "--deep", "--strict", Bundle.main.bundlePath]
        guard (try? verify.run()) != nil else { return }
        verify.waitUntilExit()
        guard verify.terminationStatus == 0 else {
            fail("Linguine's files have been changed", "Download Linguine again, then open it from Applications.")
            return
        }

        let args = [script, NSUserName(), String(getuid()), NSHomeDirectory(), Bundle.main.bundlePath, "--no-launch"]
        let command = "/bin/bash " + args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }.joined(separator: " ")
        let source = "do shell script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        // -128 is the user pressing Cancel on the password prompt.
        if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
            fail("The helper could not be installed", (error[NSAppleScript.errorMessage] as? String) ?? "Unknown error.")
        }
    }

    /// Anywhere but an Applications folder, except build output, which is run in place on purpose.
    static func needsMove(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return parent != "/Applications" && !parent.hasPrefix("/Applications/")
            && parent != home + "/Applications" && !parent.hasPrefix(home + "/Applications/")
            && (parent as NSString).lastPathComponent != "dist"
    }

    private static func fail(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    /// Opened from Downloads, macOS runs a hidden read-only copy (App Translocation); moving
    /// that would do nothing, so find where the real one sits.
    private static func originalLocation(of url: URL) -> URL {
        guard url.path.contains("/AppTranslocation/"),
              let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY),
              let symbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL") else { return url }
        typealias Original = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        let original = unsafeBitCast(symbol, to: Original.self)
        return original(url as CFURL, nil).map { $0.takeRetainedValue() as URL } ?? url
    }
}
