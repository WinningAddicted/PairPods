// Checks the real VolumeKeyMonitor on real macOS: posts volume key events and lists what it reports.
import AppKit
import IOKit.hidsystem

let result = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("keytap-result.txt")
var lines = ["home \(NSHomeDirectory())", "listen permission \(CGPreflightListenEventAccess())", "post permission \(CGPreflightPostEventAccess())"]
let monitor = VolumeKeyMonitor()
monitor.start { lines.append("got \($0)") }

let listenOnly = CommandLine.arguments.contains("--listen-only") || Bundle.main.bundleIdentifier != nil
func post(_ key: Int32, _ flags: NSEvent.ModifierFlags = []) {
    for state in [0xA00, 0xB00] {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                           subtype: 8, data1: Int(key) << 16 | state, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
}
if listenOnly {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 15)) // another process posts
} else {
    post(NX_KEYTYPE_SOUND_UP); post(NX_KEYTYPE_SOUND_DOWN); post(NX_KEYTYPE_MUTE)
    post(NX_KEYTYPE_SOUND_UP, [.option, .shift]); post(NX_KEYTYPE_SOUND_UP, .option); post(NX_KEYTYPE_PLAY)
    monitor.stop()
    lines.append("stopped"); post(NX_KEYTYPE_SOUND_UP)
}
try lines.joined(separator: "\n").write(to: result, atomically: true, encoding: .utf8)
print(lines.joined(separator: "\n"))
