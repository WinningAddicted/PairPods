// Records what macOS itself draws for a volume key: which window, where, how long, and a picture.
import AppKit
import CoreAudio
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

func post(_ key: Int32) {
    for state in [0xA00, 0xB00] {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                           subtype: 8, data1: Int(key) << 16 | state, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    }
}

/// Runs `action`, logs every window that appears or changes for 4 seconds, then repeats it for a picture.
func observe(_ name: String, _ action: () -> Void) {
    print("=== \(name)")
    var last = windows()
    let start = Date()
    var area = CGRect.null
    action()
    while Date().timeIntervalSince(start) < 4 {
        let now = windows()
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        for (number, window) in now where last[number] != window && window.owner != "hudlab" {
            print("  \(ms)ms \(last[number] == nil ? "new" : "chg") #\(number) \(window.owner) layer \(window.layer) alpha \(window.alpha) \(window.bounds)")
            if window.bounds.width < 700 { area = area.union(window.bounds) }
        }
        for (number, window) in last where now[number] == nil { print("  \(ms)ms gone #\(number) \(window.owner)") }
        last = now
        Thread.sleep(forTimeInterval: 0.015)
    }
    action()
    Thread.sleep(forTimeInterval: 0.35)
    shoot(name + "-screen", nil)
    if !area.isNull {
        Thread.sleep(forTimeInterval: 3); action(); Thread.sleep(forTimeInterval: 0.45)
        shoot(name + "-close", area.insetBy(dx: -30, dy: -30).intersection(CGDisplayBounds(CGMainDisplayID())))
    }
    Thread.sleep(forTimeInterval: 3)
}

print(ProcessInfo.processInfo.operatingSystemVersionString, "display", CGDisplayBounds(CGMainDisplayID()), "scale", NSScreen.main?.backingScaleFactor ?? 0)
print("listen", CGPreflightListenEventAccess(), "post", CGPreflightPostEventAccess(), "capture", CGPreflightScreenCaptureAccess())

setDefaultOutput(device("BlackHole2ch_UID"))
observe("normal-up") { post(NX_KEYTYPE_SOUND_UP) }

let multi = makeMultiOutput()
setDefaultOutput(multi)
observe("multi-up") { post(NX_KEYTYPE_SOUND_UP) }

// What Apple's private overlay framework offers on this version
func describe(_ cls: AnyClass, meta: Bool = false) {
    var n = UInt32(0)
    guard let list = class_copyMethodList(meta ? object_getClass(cls) : cls, &n) else { return }
    for i in 0 ..< Int(n) { print("   \(meta ? "+" : "-")\(NSStringFromSelector(method_getName(list[i])))  \(method_getTypeEncoding(list[i]).map { String(cString: $0) } ?? "")") }
    free(list)
}
let image = "/System/Library/PrivateFrameworks/OSD.framework/OSD"
print("OSD framework", dlopen(image, RTLD_NOW) != nil)
var imageCount = UInt32(0)
let images = objc_copyImageNames(&imageCount)
for i in 0 ..< Int(imageCount) where String(cString: images[i]).contains("/OSD.framework/") {
    var n = UInt32(0)
    if let names = objc_copyClassNamesForImage(images[i], &n) {
        for k in 0 ..< Int(n) { let name = String(cString: names[k]); print(" class \(name)"); if let c: AnyClass = objc_getClass(name) as? AnyClass { describe(c, meta: true); describe(c) } }
    }
}
for name in ["OSDUIHelperProtocol", "OSDRemoteProtocol", "OSDServiceProtocol"] {
    guard let proto = objc_getProtocol(name) else { continue }
    print(" protocol \(name)")
    for required in [true, false] { var n = UInt32(0); if let l = protocol_copyMethodDescriptionList(proto, required, true, &n) { for i in 0 ..< Int(n) { print("   \(l[i].name.map(NSStringFromSelector) ?? "?")  \(l[i].types.map { String(cString: $0) } ?? "")") }; free(l) } }
}

if let osd = NSClassFromString("OSDManager") as? NSObject.Type, let manager = osd.perform(NSSelectorFromString("sharedManager"))?.takeUnretainedValue() as? NSObject {
    let selector = NSSelectorFromString("showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:")
    if manager.responds(to: selector), let imp = class_getMethodImplementation(object_getClass(manager), selector) {
        typealias Show = @convention(c) (AnyObject, Selector, Int64, UInt32, UInt32, UInt32, UInt32, UInt32, Bool) -> Void
        let call = unsafeBitCast(imp, to: Show.self)
        func show(_ image: Int64, _ filled: UInt32, _ total: UInt32) { call(manager, selector, image, CGMainDisplayID(), 0x1F4, 1500, filled, total, false) }
        func picture(_ name: String, _ body: () -> Void) {
            body(); Thread.sleep(forTimeInterval: 0.5)
            let b = CGDisplayBounds(CGMainDisplayID())
            shoot(name, ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? CGRect(x: b.maxX - 400, y: 0, width: 400, height: 170) : CGRect(x: b.midX - 130, y: b.maxY - 370, width: 260, height: 260))
            Thread.sleep(forTimeInterval: 2.6)
        }
        // Control: does the bar fill up without any private call?
        picture("a-key-only") { post(NX_KEYTYPE_SOUND_UP) }
        picture("b-key-then-4of16") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.1); show(3, 4, 16) }
        picture("c-key-then-12of16") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.1); show(3, 12, 16) }
        picture("d-key-then-1of2") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.1); show(3, 1, 2) }
        picture("e-call-only-4of16") { show(3, 4, 16) }
        picture("f-key-then-0of16") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.1); show(3, 0, 16) }
        picture("g-key-then-mute-image") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.1); show(4, 4, 16) }
        picture("h-key-only-again") { post(NX_KEYTYPE_SOUND_UP) }
        picture("i-key-twice") { post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.3); post(NX_KEYTYPE_SOUND_UP) }
    }
}
// Where the menu bar items and the overlay are
post(NX_KEYTYPE_SOUND_UP); Thread.sleep(forTimeInterval: 0.4)
for w in windows().values.sorted(by: { $0.bounds.minX < $1.bounds.minX }) where w.layer > 20 { print("  window \(w.owner) layer \(w.layer) \(w.bounds)") }
for s in NSScreen.screens { print("  screen \(s.frame) visible \(s.visibleFrame) insets \(s.safeAreaInsets)") }
setDefaultOutput(device("BlackHole2ch_UID"))
AudioHardwareDestroyAggregateDevice(multi)
