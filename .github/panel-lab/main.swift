// Draws candidate panels beside and on top of Apple's own volume overlay and takes pictures.
import AppKit
import CoreAudio
import IOKit.hidsystem
import SwiftUI

setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let display = CGDisplayBounds(CGMainDisplayID())
let is27 = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27

func pump(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

func post(_ key: Int32) {
    for state in [0xA00, 0xB00] {
        NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
    }
}

func shoot(_ name: String, _ r: CGRect) {
    let png = "/tmp/\(name).png"
    let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); t.arguments = ["-x", "-t", "png", "-R", "\(Int(r.minX)),\(Int(r.minY)),\(Int(r.width)),\(Int(r.height))", png]
    try? t.run(); while t.isRunning { pump(0.02) }
    guard let data = FileManager.default.contents(atPath: png) else { print("no picture \(name)"); return }
    let text = Array(data.base64EncodedString())
    for (n, s) in stride(from: 0, to: text.count, by: 3000).enumerated() { print("IMG \(name).png \(n) \(String(text[s ..< min(s + 3000, text.count)]))") }
}

func overlayWindow() -> CGRect? {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for info in list where ["Control Center", "MenuBarAgent"].contains(info[kCGWindowOwnerName as String] as? String ?? "") && (info[kCGWindowLayer as String] as? Int ?? 0) > 100 {
        if let d = info[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d), r.width == 352 { return r }
    }
    return nil
}

// audio: Apple's overlay must be the greyed-out one
func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain) }
func setDefault(_ id: AudioDeviceID) { var id = id, a = address(kAudioHardwarePropertyDefaultOutputDevice); AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, 4, &id); pump(1.5) }
func device(_ uid: String) -> AudioDeviceID {
    var a = address(kAudioHardwarePropertyTranslateUIDToDevice), cf = uid as CFString, id = AudioDeviceID(0), size = UInt32(4)
    _ = withUnsafeMutablePointer(to: &cf) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &id) }
    return id
}
func setVolume(_ uid: String, _ v: Float) { var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioObjectPropertyScopeOutput, mElement: 0), v = v; AudioObjectSetPropertyData(device(uid), &a, 0, nil, 4, &v) }
var multi = AudioDeviceID(0)
AudioHardwareCreateAggregateDevice([kAudioAggregateDeviceNameKey: "PairPods Output Device", kAudioAggregateDeviceUIDKey: "panel-lab", kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: "BlackHole2ch_UID"], [kAudioSubDeviceUIDKey: "BlackHole16ch_UID"]], kAudioAggregateDeviceMainSubDeviceKey: "BlackHole2ch_UID", kAudioAggregateDeviceIsStackedKey: 1] as CFDictionary, &multi)

func wallpaper(_ name: String, _ draw: (NSRect) -> Void) {
    let size = NSSize(width: display.width, height: display.height), image = NSImage(size: size)
    image.lockFocus(); draw(NSRect(origin: .zero, size: size)); image.unlockFocus()
    let url = URL(fileURLWithPath: "/tmp/wall-\(name).png")
    try? NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url)
    do { try NSWorkspace.shared.setDesktopImageURL(url, for: NSScreen.main!, options: [:]) } catch { print("wallpaper", error) }
    pump(3)
}

let corner = CGRect(x: display.maxX - 400, y: 0, width: 400, height: 170)
print(ProcessInfo.processInfo.operatingSystemVersionString, display)
let mine = MainActor.assumeIsolated { VolumePanel(title: "PairPods Output Device") }
let apple = MainActor.assumeIsolated { SystemVolumeOverlay() }
let walls: [(String, (NSRect) -> Void)] = [
    ("colour", { r in NSGradient(colors: [.systemPink, .systemOrange, .systemTeal, .systemIndigo])!.draw(in: r, angle: 20) }),
    ("light", { r in NSGradient(colors: [NSColor(white: 0.97, alpha: 1), NSColor(red: 0.75, green: 0.87, blue: 1, alpha: 1)])!.draw(in: r, angle: -60) }),
]
setDefault(multi)
for (wall, draw) in walls {
    wallpaper(wall, draw)
    if !is27 { post(NX_KEYTYPE_SOUND_UP); MainActor.assumeIsolated { apple?.show(0.5) }; pump(0.8); shoot("\(wall)-apple", corner); pump(2.5) }
    else { setDefault(device("BlackHole2ch_UID")); setVolume("BlackHole2ch_UID", 7 / 16); post(NX_KEYTYPE_SOUND_UP); pump(0.8); shoot("\(wall)-apple", corner); pump(2.5); setDefault(multi) }
    post(NX_KEYTYPE_SOUND_UP); pump(0.8); shoot("\(wall)-grey", corner); pump(2.5)
    // The first moments of a press, to see whether Apple's empty bar shows through
    for (n, wait) in [0.12, 0.2, 0.3, 0.45].enumerated() { post(NX_KEYTYPE_SOUND_UP); MainActor.assumeIsolated { mine.show(0.5) }; pump(wait); shoot("\(wall)-start\(n)", corner); pump(2.5) }
    for level: Float in [0.5, 0, 1] {
        post(NX_KEYTYPE_SOUND_UP); MainActor.assumeIsolated { mine.show(level) }; pump(0.8); shoot("\(wall)-mine-\(Int(level * 16))", corner); pump(2.5)
    }
}
setDefault(device("BlackHole2ch_UID")); AudioHardwareDestroyAggregateDevice(multi)
