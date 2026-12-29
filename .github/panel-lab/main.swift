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

final class Level: ObservableObject { @Published var value: CGFloat = 0.5 }

struct Candidate: View {
    @ObservedObject var level: Level
    let kind: String
    let title: String

    var body: some View {
        content
            .frame(width: 290, height: 64)
            .modifier(Glass(kind: kind))
            .padding(20)
    }

    @ViewBuilder var content: some View {
        if kind.contains("slider") {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Slider(value: .constant(level.value), in: 0 ... 1, step: 1 / 16) { EmptyView() }
                    minimumValueLabel: { Image(systemName: "speaker.fill").font(.system(size: 11)) }
                    maximumValueLabel: { Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)) }
                    .sliderThumbVisibility(.hidden).controlSize(.small).tint(.primary).labelsHidden()
                    .environment(\.controlActiveState, .key)
            }.padding(.horizontal, 15)
        } else {
            ZStack(alignment: .topLeading) {
                Text(title).font(.system(size: 13, weight: .semibold)).frame(height: 16).offset(x: 15, y: 10)
                Image(systemName: "speaker.fill").font(.system(size: 11)).frame(width: 12, height: 14).offset(x: 13, y: 34)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).frame(width: 20, height: 14).offset(x: 255, y: 34)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.2))
                    Capsule().fill(.primary).frame(width: 222 * level.value)
                }
                .frame(width: 222, height: 4).offset(x: 30, y: 38.75)
                .animation(.smooth(duration: 0.2), value: level.value)
                HStack(spacing: 0) { ForEach(0 ..< 17) { n in Circle().fill(.primary.opacity(0.3)).frame(width: 1.5, height: 1.5); if n < 16 { Spacer(minLength: 0) } } }
                    .frame(width: 214).offset(x: 34, y: 46)
            }.frame(width: 290, height: 64, alignment: .topLeading)
        }
    }
}

struct Glass: ViewModifier {
    let kind: String
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        if kind.contains("thick") { content.background(.ultraThickMaterial, in: shape).glassEffect(.regular, in: shape) }
        else if kind.contains("tint") { content.glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.75)), in: shape) }
        else { content.glassEffect(.regular, in: shape) }
    }
}

func panel(_ kind: String, _ level: Level, title: String = "PairPods Output Device", topLeft: CGPoint) -> NSPanel {
    let p = NSPanel(contentRect: NSRect(x: topLeft.x - 20, y: display.height - topLeft.y - 64 - 20, width: 330, height: 104), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
    p.level = NSWindow.Level(rawValue: 2006); p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    p.contentView = NSHostingView(rootView: Candidate(level: level, kind: kind, title: title))
    p.orderFrontRegardless()
    return p
}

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

let level = Level()
let corner = CGRect(x: display.maxX - 400, y: 0, width: 400, height: 170)
print(ProcessInfo.processInfo.operatingSystemVersionString, display)
let walls: [(String, (NSRect) -> Void)] = [
    ("colour", { r in NSGradient(colors: [.systemPink, .systemOrange, .systemTeal, .systemIndigo])!.draw(in: r, angle: 20) }),
    ("light", { r in NSGradient(colors: [NSColor(white: 0.97, alpha: 1), NSColor(red: 0.75, green: 0.87, blue: 1, alpha: 1)])!.draw(in: r, angle: -60) }),
]
for (wall, draw) in walls {
    wallpaper(wall, draw)
    // Apple's own, live, at half volume (one step up from 7/16)
    setDefault(device("BlackHole2ch_UID")); setVolume("BlackHole2ch_UID", 7 / 16)
    post(NX_KEYTYPE_SOUND_UP); pump(0.7); shoot("\(wall)-apple", corner); pump(2.5)
    setDefault(multi)
    post(NX_KEYTYPE_SOUND_UP); pump(0.7); print("overlay window", overlayWindow() ?? .null); shoot("\(wall)-apple-grey", corner); pump(2.5)
    let x = display.maxX - 320, y: CGFloat = 40
    level.value = 0.5
    for kind in ["bar", "slider", "bar-tint", "bar-thick"] {
        let alone = panel(kind, level, topLeft: CGPoint(x: x, y: y)); pump(0.7); shoot("\(wall)-\(kind)-alone", corner); alone.orderOut(nil); pump(0.3)
        // on top of Apple's greyed-out one
        post(NX_KEYTYPE_SOUND_UP); pump(0.35)
        guard let w = overlayWindow() else { print("no overlay window for \(kind)"); continue }
        let over = panel(kind, level, title: kind == "bar-thick" ? "AirPods Pro" : "PairPods Output Device", topLeft: CGPoint(x: w.midX - 145, y: 40)); pump(0.4)
        shoot("\(wall)-\(kind)-over", CGRect(x: min(w.minX - 20, display.maxX - 400), y: 0, width: 400, height: 170)); over.orderOut(nil); pump(2.5)
    }
}
setDefault(device("BlackHole2ch_UID")); AudioHardwareDestroyAggregateDevice(multi)
