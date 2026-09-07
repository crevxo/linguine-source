"""Exercise updater validation and rollback without touching installed apps."""
import pathlib
import plistlib
import shutil
import subprocess
import tempfile
import textwrap

ROOT = pathlib.Path(__file__).resolve().parents[1]
source = (ROOT / "app/Sources/Updater.swift").read_text()
rollback = source.split("        rollback() {", 1)[1].split("        trap rollback", 1)[0]
rollback = "rollback() {" + rollback
# The production helper deletes its own script; this test runs through stdin.
rollback = rollback.replace('/bin/rm -f "$0"', ":")

with tempfile.TemporaryDirectory(prefix="linguine-check-") as temp:
    base = pathlib.Path(temp)
    for failure in (False, True):
        work = base / ("restore-failure" if failure else "restore-success")
        backup = work / "Previous.app"
        backup.mkdir(parents=True)
        old = base / ("failed-target.app" if failure else "restored.app")
        script = 'WORK="$1"; BACKUP="$WORK/Previous.app"; OLD="$2"\n'
        if failure:
            script += "function /bin/mv() { return 1; }\n"
        result = subprocess.run(["/bin/bash", "-s", "--", str(work), str(old)],
                                input=script + rollback + "\nrollback\n", text=True,
                                capture_output=True)
        assert result.returncode == 1, result
        assert backup.is_dir() if failure else old.is_dir(), result.stderr
    print("PASS: rollback restores the old app; failed restoration preserves backup")

    # Compile the actual updater class with private access relaxed for this test.
    updater = source.split("/// Presents an update", 1)[0].replace("private ", "")
    harness = r'''
    @main struct Check {
        static func main() throws {
            let app = URL(fileURLWithPath: CommandLine.arguments[1])
            let version = CommandLine.arguments[2]
            try Updater.verify(app, version: version)
            do {
                try Updater.verify(app, version: "wrong-version")
                fatalError("Accepted the wrong release version")
            } catch {}
            let plistURL = app.appendingPathComponent("Contents/Info.plist")
            let data = try Data(contentsOf: plistURL)
            var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
            plist["CFBundleIdentifier"] = "com.example.other"
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: plistURL)
            do {
                try Updater.verify(app, version: version)
                fatalError("Accepted a different app")
            } catch {}
            print("PASS: valid bundle accepted; wrong version and app rejected")
        }
    }
    '''
    binary = base / "check"
    subprocess.run(["swiftc", "-parse-as-library", "-", "-o", str(binary)],
                   input=updater + textwrap.dedent(harness), text=True, check=True)
    fixture = base / "Fixture.app"
    shutil.copytree(ROOT / "dist/Linguine.app", fixture)
    with (fixture / "Contents/Info.plist").open("rb") as file:
        version = plistlib.load(file)["CFBundleShortVersionString"]
    subprocess.run([str(binary), str(fixture), version], check=True)
