// Records what macOS itself draws for a volume key: which window, where, how long, and a picture.
import AppKit
import CoreAudio
import ScreenCaptureKit
import IOKit.hidsystem

setvbuf(stdout, nil, _IONBF, 0)
let system = AudioObjectID(kAudioObjectSystemObject)

func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
}

func device(_ uid: String) -> AudioDeviceID {
    var addr = address(kAudioHardwarePropertyTranslateUIDToDevice)
    var cf = uid as CFString
    var id = AudioDeviceID(0)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    _ = withUnsafeMutablePointer(to: &cf) {
        AudioObjectGetPropertyData(system, &addr, UInt32(MemoryLayout<CFString>.size), $0, &size, &id)
    }
    return id
}

func setDefaultOutput(_ id: AudioDeviceID) {
    var id = id
    var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    let status = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
    print("default output -> \(id) status \(status)")
    Thread.sleep(forTimeInterval: 1.5)
}

func makeMultiOutput() -> AudioDeviceID {
    let description: [String: Any] = [
        kAudioAggregateDeviceNameKey: "PairPods Output Device", kAudioAggregateDeviceUIDKey: "hud-lab-multi",
        kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: "BlackHole2ch_UID"], [kAudioSubDeviceUIDKey: "BlackHole16ch_UID"]],
        kAudioAggregateDeviceMainSubDeviceKey: "BlackHole2ch_UID", kAudioAggregateDeviceIsStackedKey: 1,
    ]
    var id = AudioDeviceID(0)
    print("create multi-output status", AudioHardwareCreateAggregateDevice(description as CFDictionary, &id))
    return id
}

struct Window: Equatable {
    let number: Int, owner: String, layer: Int, alpha: Double, bounds: CGRect
}

func windows() -> [Int: Window] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var result: [Int: Window] = [:]
    for info in list {
        guard let number = info[kCGWindowNumber as String] as? Int, let dict = info[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: dict) else { continue }
        result[number] = Window(number: number, owner: info[kCGWindowOwnerName as String] as? String ?? "?", layer: info[kCGWindowLayer as String] as? Int ?? 0,
                                alpha: ((info[kCGWindowAlpha as String] as? Double ?? 1) * 100).rounded() / 100, bounds: bounds)
    }
    return result
}

@discardableResult func run(_ path: String, _ args: [String]) -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path); process.arguments = args
    try? process.run(); process.waitUntilExit()
    return process.terminationStatus
}

func emit(_ file: String, as name: String) {
    guard let data = FileManager.default.contents(atPath: file) else { print("no picture \(name)"); return }
    let text = Array(data.base64EncodedString())
    for (n, start) in stride(from: 0, to: text.count, by: 3000).enumerated() {
        print("IMG \(name) \(n) \(String(text[start ..< min(start + 3000, text.count)]))")
    }
}

func shoot(_ name: String, _ rect: CGRect?) {
    let png = "/tmp/\(name).png", jpg = "/tmp/\(name).jpg"
    var args = ["-x", "-t", "png"]
    if let r = rect { args += ["-R", "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))"] }
    run("/usr/sbin/screencapture", args + [png])
    if rect == nil { run("/usr/bin/sips", ["-s", "format", "jpeg", "-s", "formatOptions", "60", "-Z", "900", png, "--out", jpg]); emit(jpg, as: name + ".jpg") }
    else { emit(png, as: name + ".png") }
}

func post(_ key: Int32, _ flags: NSEvent.ModifierFlags = []) {
    for state in [0xA00, 0xB00] {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                           subtype: 8, data1: Int(key) << 16 | state, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    }
}


// MARK: Apple's private overlay call

typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
let selector = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
_ = dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_NOW)
let manager = (NSClassFromString("OSDManager") as! NSObject.Type).perform(NSSelectorFromString("sharedManager"))!.takeUnretainedValue() as! NSObject
let call = unsafeBitCast(class_getMethodImplementation(object_getClass(manager), selector)!, to: Show.self)
func show(_ image: Int64, _ filled: UInt32, _ total: UInt32 = 16) { call(manager, selector, image, CGMainDisplayID(), 0x1F4, 1500, filled, total, false) }

func shootLater(_: String) {}

// MARK: frame by frame recording

let isNew = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
let display = CGDisplayBounds(CGMainDisplayID())
let area = isNew ? CGRect(x: display.maxX - 400, y: 0, width: 400, height: 170) : CGRect(x: display.midX - 130, y: display.maxY - 370, width: 260, height: 260)

final class Recorder: NSObject, SCStreamOutput {
    var stream: SCStream?
    let lock = NSLock()
    private var frames: [(Double, String)] = []
    /// Bar row and its ends inside `area`, found from a picture on this version.
    var bar = isNew ? (y: 81, from: 112, to: 333, icon: 101) : (y: 205, from: 51, to: 210, icon: 100)

    func begin() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let config = SCStreamConfiguration()
        config.sourceRect = area; config.width = Int(area.width); config.height = Int(area.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60); config.pixelFormat = kCVPixelFormatType_32BGRA; config.showsCursor = false
        let stream = SCStream(filter: SCContentFilter(display: content.displays[0], excludingWindows: []), configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "frames"))
        try await stream.startCapture()
        self.stream = stream
    }

    func stream(_: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of _: SCStreamOutputType) {
        guard let image = buffer.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(image, .readOnly); defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self), stride = CVPixelBufferGetBytesPerRow(image)
        func lum(_ x: Int, _ y: Int) -> Int { let p = base + y * stride + x * 4; return (Int(p[0]) + Int(p[1]) + Int(p[2])) / 3 }
        let lit = (bar.from ... bar.to).filter { lum($0, bar.y) > 150 }.count
        let icon = (bar.icon - 5 ... bar.icon + 3).map { lum($0, bar.y) }.max()!
        let text = "fill \(Int((Double(lit) / Double(bar.to - bar.from + 1) * 16).rounded()))/16 icon \(icon / 32 * 32) panel \(lum(200, 66) / 8 * 8)"
        lock.lock(); frames.append((buffer.presentationTimeStamp.seconds, text)); lock.unlock()
    }

    func reset() { lock.lock(); frames = []; lock.unlock() }
    func report(from zero: Double) {
        lock.lock(); let all = frames; lock.unlock()
        var last = ""
        for (time, text) in all where text != last { print("   \(Int((time - zero) * 1000))ms \(text)"); last = text }
    }
}

let recorder = Recorder()
let ready = DispatchSemaphore(value: 0)
Task { do { try await recorder.begin() } catch { print("capture failed", error) }; ready.signal() }
ready.wait(); Thread.sleep(forTimeInterval: 1)

func record(_ name: String, seconds: Double = 2.6, _ body: () -> Void) {
    print("--- \(name)"); recorder.reset()
    let zero = CACurrentMediaTime(); body(); Thread.sleep(forTimeInterval: seconds); recorder.report(from: zero)
}

print(ProcessInfo.processInfo.operatingSystemVersionString, display, "capture", CGPreflightScreenCaptureAccess())

// MARK: the real app, end to end

func volume(_ uid: String, set new: Float? = nil) -> Float {
    let id = device(uid)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioObjectPropertyScopeOutput, mElement: 0)
    if !AudioObjectHasProperty(id, &addr) { addr.mElement = 1 }
    var value = new ?? 0, size = UInt32(4)
    if new != nil { AudioObjectSetPropertyData(id, &addr, 0, nil, size, &value) }
    AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
    return value
}

func defaultOutputName() -> String {
    var id = AudioDeviceID(0), size = UInt32(4), addr = address(kAudioHardwarePropertyDefaultOutputDevice)
    AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id)
    var name = "" as CFString; var nameSize = UInt32(MemoryLayout<CFString>.size), nameAddr = address(kAudioObjectPropertyName)
    _ = withUnsafeMutablePointer(to: &name) { AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, $0) }
    return name as String
}

if CommandLine.arguments.contains("--who") {
    // Who owns the overlay window, and what else that process shows
    let before = Set(windows().keys); post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.6)
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for info in list {
        let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0, number = info[kCGWindowNumber as String] as? Int ?? 0
        guard (info[kCGWindowLayer as String] as? Int ?? 0) > 20 else { continue }
        print(before.contains(number) ? "old" : "NEW", info[kCGWindowOwnerName as String] ?? "", "layer", info[kCGWindowLayer as String] ?? "", "bundle", NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "-", info[kCGWindowBounds as String].map { "\($0)".replacingOccurrences(of: "\n", with: "") } ?? "")
    }
    exit(0)
}
if CommandLine.arguments.contains("--set-volumes") {
    print("volumes", volume("BlackHole2ch_UID", set: 0.25), volume("BlackHole16ch_UID", set: 0.5)); exit(0)
}
if CommandLine.arguments.contains("--e2e") {
    func volumes() { print("   VOLUMES  2ch \(volume("BlackHole2ch_UID"))  16ch \(volume("BlackHole16ch_UID"))") }
    let size = NSSize(width: display.width, height: display.height), picture = NSImage(size: size)
    picture.lockFocus(); NSGradient(colors: [.systemPink, .systemOrange, .systemTeal, .systemIndigo])!.draw(in: NSRect(origin: .zero, size: size), angle: 20); picture.unlockFocus()
    let url = URL(fileURLWithPath: "/tmp/wall.png")
    try? NSBitmapImageRep(data: picture.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
    try? NSWorkspace.shared.setDesktopImageURL(url, for: NSScreen.main!, options: [:]); Thread.sleep(forTimeInterval: 3)
    print("default output:", defaultOutputName()); volumes()
    record("first press after launch", seconds: 3.5) { post(NX_KEYTYPE_SOUND_UP) }; volumes()
    record("volume up again") { post(NX_KEYTYPE_SOUND_UP) }; volumes()
    record("held up, 6 repeats every 80ms", seconds: 3) { for _ in 0 ..< 6 { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.08) } }; volumes()
    record("held down, 8 repeats every 40ms", seconds: 3) { for _ in 0 ..< 8 { post(NX_KEYTYPE_SOUND_DOWN); Thread.sleep(forTimeInterval: 0.04) } }; volumes()
    record("mute") { post(NX_KEYTYPE_MUTE) }; volumes()
    record("mute again") { post(NX_KEYTYPE_MUTE) }; volumes()
    record("option-shift up") { post(NX_KEYTYPE_SOUND_UP, [.option, .shift]) }; volumes()
    post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.6); shoot("e2e-up", area); shoot("e2e-up-screen", nil); for (n, wait) in [0.25, 0.25, 0.25, 0.3].enumerated() { Thread.sleep(forTimeInterval: wait); shoot("e2e-fade\(n)", area) }; Thread.sleep(forTimeInterval: 2.5)
    post(NX_KEYTYPE_MUTE); Thread.sleep(forTimeInterval: 0.6); shoot("e2e-mute", area); Thread.sleep(forTimeInterval: 2.5)
    post(NX_KEYTYPE_MUTE); Thread.sleep(forTimeInterval: 2.5)
    print("default output:", defaultOutputName())
    setDefaultOutput(device("BlackHole2ch_UID"))
    record("another output is selected: macOS handles the key") { post(NX_KEYTYPE_SOUND_UP) }; volumes()
    exit(0)
}

let multi = makeMultiOutput()
setDefaultOutput(multi)
post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 3) // first use is slow

for image: Int64 in [3, 4, 5, 2] { for level: UInt32 in [0, 4, 8, 16] { record("call image \(image) level \(level)") { show(image, level) } } }
show(4, 8); Thread.sleep(forTimeInterval: 0.5); shoot("image4-8of16", area); Thread.sleep(forTimeInterval: 2.6)
show(4, 0); Thread.sleep(forTimeInterval: 0.5); shoot("image4-0of16", area); Thread.sleep(forTimeInterval: 2.6)

record("animation 4 to 8 to 12") { show(4, 4); Thread.sleep(forTimeInterval: 0.6); show(4, 8); Thread.sleep(forTimeInterval: 0.6); show(4, 12) }
record("key only") { post(NX_KEYTYPE_SOUND_UP) }
for delay in [0.0, 0.01, 0.03, 0.06, 0.12] { record("key, call after \(Int(delay * 1000))ms") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: delay); show(4, 8) } }
for delay in [0.01, 0.03] {
    record("held key, 10 repeats every 80ms, call after \(Int(delay * 1000))ms", seconds: 3) {
        for n in 0 ..< 10 { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: delay); show(4, UInt32(4 + n)); Thread.sleep(forTimeInterval: 0.08 - delay) }
    }
}

// Which service the framework talks to, for the sandbox
var count = UInt32(0)
if let ivars = class_copyIvarList(object_getClass(manager), &count) {
    for i in 0 ..< Int(count) {
        let name = String(cString: ivar_getName(ivars[i])!), type = ivar_getTypeEncoding(ivars[i]).map { String(cString: $0) } ?? ""
        print("ivar \(name) \(type)")
        guard type.hasPrefix("@"), let value = object_getIvar(manager, ivars[i]) else { continue }
        let items: [Any] = (value as? [Any]) ?? (value as? NSDictionary).map { Array($0.allValues) } ?? [value]
        for item in items { if let o = item as? NSObject, o.responds(to: NSSelectorFromString("serviceName")) { print("SERVICE \(o.perform(NSSelectorFromString("serviceName"))?.takeUnretainedValue() as? String ?? "?")") } else { print("   \(String(describing: item).prefix(160))") } }
    }
}

if FileManager.default.fileExists(atPath: "OSDCheck.app") || CommandLine.arguments.contains("--sandbox") {
    for app in ["OSDCheckPlain.app", "OSDCheckAllowed.app"] { shootLater("sandboxed-\(app)"); record("sandboxed \(app)", seconds: 5) { run("/usr/bin/open", ["-n", app]) } }
}
setDefaultOutput(device("BlackHole2ch_UID"))
AudioHardwareDestroyAggregateDevice(multi)
