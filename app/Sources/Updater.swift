import SwiftUI
import AppKit

/// Checks GitHub Releases for a newer build. Downloads and installation require
/// an explicit user request.
final class Updater: ObservableObject {
    static let shared = Updater()
    private init() {}

    /// crevxo/<repo>, lowercase, matching the app name. This is a distribution
    /// repo for release zips — it is not the source repo this code lives in.
    private static let repo = "crevxo/linguine"

    struct Release {
        let version: String   // tag_name with the leading "v" stripped
        let zipURL: URL
    }

    @Published private(set) var available: Release?
    @Published private(set) var updating = false
    @Published private(set) var progressNote = ""
    @Published private(set) var errorMessage: String?

    private var checked = false

    // MARK: - checking

    /// Starts an asynchronous update check without blocking launch.
    func checkOnLaunch() {
        guard !checked else { return }
        checked = true
        Task.detached(priority: .utility) { [weak self] in
            guard let self, let release = try? await Self.fetchLatest() else { return }
            guard Self.isNewer(release.version, than: Self.currentVersion) else { return }
            await MainActor.run { self.available = release }
        }
    }

    func dismiss() { available = nil }

    private static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: String }
    }

    private static func fetchLatest() async throws -> Release {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Linguine-Updater", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 8

        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        let rel = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard let zip = rel.assets.first(where: { $0.name.hasSuffix(".zip") }),
              let url = URL(string: zip.browser_download_url) else { throw URLError(.resourceUnavailable) }

        let version = rel.tag_name.hasPrefix("v") ? String(rel.tag_name.dropFirst()) : rel.tag_name
        return Release(version: version, zipURL: url)
    }

    /// Dotted version compare, so "1.10" reads as newer than "1.9" rather than
    /// losing to a string comparison.
    private static func isNewer(_ a: String, than b: String) -> Bool {
        let av = a.split(separator: ".").map { Int($0) ?? 0 }
        let bv = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(av.count, bv.count) {
            let x = i < av.count ? av[i] : 0
            let y = i < bv.count ? bv[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - updating

    /// Download → unzip → verify → hand off to a helper script that waits for
    /// this process to exit, then swaps the bundle and relaunches. The running
    /// binary can't overwrite itself while it's the thing executing.
    func startUpdate() {
        guard let release = available, !updating else { return }
        updating = true
        errorMessage = nil

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            do {
                await self.note("Downloading…")
                let zip = try await Self.download(release.zipURL)

                await self.note("Unpacking…")
                let workDir = zip.deletingLastPathComponent()
                try Self.unzip(zip, into: workDir)

                guard let newApp = Self.findApp(in: workDir) else {
                    throw Self.Fail.badBundle
                }
                try Self.verify(newApp, version: release.version)

                let target = URL(fileURLWithPath: Bundle.main.bundlePath)
                let script = try Self.writeHelperScript(pid: ProcessInfo.processInfo.processIdentifier)
                try Self.spawn(script, oldApp: target, newApp: newApp, version: release.version)

                await MainActor.run { NSApp.terminate(nil) }
            } catch {
                await MainActor.run {
                    self.updating = false
                    self.errorMessage = "Update failed. Try again later."
                }
            }
        }
    }

    @MainActor private func note(_ s: String) { progressNote = s }

    private enum Fail: Error { case badBundle }

    private static func download(_ url: URL) async throws -> URL {
        let (tmp, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("linguine-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    /// ditto preserves the resource forks and extended attributes a plain
    /// unzip would drop, and it ships with macOS.
    private static func unzip(_ zip: URL, into dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, dir.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Fail.badBundle }
    }

    /// The release zip isn't guaranteed to be a bare .app at the top level —
    /// the current one wraps it in a folder alongside install.sh and the root
    /// helper. Search a few levels down for the first .app and ignore
    /// everything else; a self-update only ever replaces the app bundle, not
    /// the privileged pieces that need sudo.
    private static func findApp(in dir: URL, depth: Int = 3) -> URL? {
        guard depth > 0 else { return nil }
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        if let hit = items.first(where: { $0.pathExtension == "app" }) { return hit }
        for item in items {
            guard (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if let hit = findApp(in: item, depth: depth - 1) { return hit }
        }
        return nil
    }

    private static func verify(_ app: URL, version: String) throws {
        let plistURL = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == "com.linguine.app",
              plist["CFBundlePackageType"] as? String == "APPL",
              plist["CFBundleShortVersionString"] as? String == version,
              let exec = plist["CFBundleExecutable"] as? String,
              !exec.isEmpty, !exec.contains("/"), exec != ".", exec != ".."
        else { throw Fail.badBundle }

        let binary = app.appendingPathComponent("Contents/MacOS/\(exec)").path
        guard FileManager.default.isExecutableFile(atPath: binary) else { throw Fail.badBundle }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        check.arguments = ["--verify", "--deep", "--strict", app.path]
        try check.run()
        check.waitUntilExit()
        guard check.terminationStatus == 0 else { throw Fail.badBundle }
    }

    private static func writeHelperScript(pid: Int32) throws -> URL {
        let script = """
        #!/bin/bash
        set -eE
        OLD="$1"
        NEW="$2"
        VERSION="$3"

        verify_app() {
            local app="$1"
            local plist="$app/Contents/Info.plist"
            local executable
            [ -f "$plist" ] || return 1
            [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "com.linguine.app" ] || return 1
            [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" = "$VERSION" ] || return 1
            executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist" 2>/dev/null)
            [ -n "$executable" ] || return 1
            [ -x "$app/Contents/MacOS/$executable" ] || return 1
            /usr/bin/codesign --verify --deep --strict "$app" >/dev/null 2>&1
        }

        # Wait for the running app to actually exit before touching its bundle.
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done

        PARENT=$(/usr/bin/dirname "$OLD")
        WORK=$(/usr/bin/mktemp -d "$PARENT/.linguine-update.XXXXXX")
        STAGED="$WORK/Linguine.app"
        BACKUP="$WORK/Previous.app"

        rollback() {
            trap - ERR INT TERM
            if [ -d "$BACKUP" ]; then
                if [ -e "$OLD" ]; then
                    if ! /bin/mv "$OLD" "$WORK/Failed.app"; then
                        echo "Update failed. Previous app preserved at $BACKUP" >&2
                        /bin/rm -f "$0"
                        exit 1
                    fi
                fi
                if /bin/mv "$BACKUP" "$OLD"; then
                    /bin/rm -rf "$WORK"
                else
                    echo "Update failed. Previous app preserved at $BACKUP" >&2
                fi
            else
                /bin/rm -rf "$WORK"
            fi
            /bin/rm -f "$0"
            exit 1
        }
        trap rollback ERR INT TERM

        # Finish and verify the copy before moving the current app.
        /usr/bin/ditto "$NEW" "$STAGED"
        verify_app "$STAGED"
        [ -d "$OLD" ]

        # Keep the previous app until the installed replacement also verifies.
        /bin/mv "$OLD" "$BACKUP"
        /bin/mv "$STAGED" "$OLD"
        verify_app "$OLD"
        /usr/bin/xattr -cr "$OLD" 2>/dev/null || true
        /usr/bin/open "$OLD"

        trap - ERR INT TERM
        /bin/rm -rf "$WORK"
        /bin/rm -f "$0"
        """
        let path = FileManager.default.temporaryDirectory
            .appendingPathComponent("linguine-relaunch-\(UUID().uuidString).sh")
        try script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        return path
    }

    private static func spawn(_ script: URL, oldApp: URL, newApp: URL, version: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, oldApp.path, newApp.path, version]
        try p.run()   // detaches; it outlives this process once we quit
    }
}

/// Presents an update before any download or replacement begins.
struct UpdateBanner: View {
    @ObservedObject var updater = Updater.shared

    var body: some View {
        if let release = updater.available {
            VStack(alignment: .leading, spacing: 10) {
                Text("A new version (v\(release.version)) is available.")
                    .font(.system(size: 13, weight: .semibold))

                if updater.updating {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(updater.progressNote).font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                } else if let err = updater.errorMessage {
                    Text(err).font(.system(size: 13)).foregroundStyle(.secondary)
                }

                if !updater.updating {
                    HStack(spacing: 8) {
                        Pill(active: true, action: { updater.startUpdate() }) { Text("Update") }
                        Pill(action: { updater.dismiss() }) { Text("Later") }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(.quaternary))
        }
    }
}
