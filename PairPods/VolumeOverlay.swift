//
//  VolumeOverlay.swift
//  PairPods
//

import AppKit

/// Shows a level while macOS's volume overlay is up.
///
/// macOS brings that overlay up for every volume key, but with nothing in it while sharing,
/// because the shared output has no volume.
@MainActor
protocol VolumeOverlaying {
    func show(_ level: Float)
}

enum VolumeOverlay {
    @MainActor
    static func make() -> VolumeOverlaying? {
        if #available(macOS 27, *) {
            VolumePanel(title: AudioDeviceManager.outputName)
        } else {
            SystemVolumeOverlay()
        }
    }
}

/// Fills in macOS's own overlay.
///
/// No public API can do that, so this uses the private framework that macOS uses itself. macOS
/// 27 stopped accepting it from other apps. If it ever goes away, the overlay stays empty.
@MainActor
final class SystemVolumeOverlay: VolumeOverlaying {
    private typealias ShowImage = @convention(c) (
        AnyObject, Selector, Int64, CGDirectDisplayID, UInt32, UInt32, UInt32, UInt32, Bool
    ) -> Void

    private static let showImageSelector = NSSelectorFromString(
        "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
    )

    private let manager: NSObject
    private let showImage: ShowImage
    private var updates: Task<Void, Never>?

    init?() {
        guard dlopen("/System/Library/PrivateFrameworks/OSD.framework/OSD", RTLD_LAZY) != nil,
              let managerClass = NSClassFromString("OSDManager") as? NSObject.Type,
              let manager = managerClass.perform(NSSelectorFromString("sharedManager"))?
                  .takeUnretainedValue() as? NSObject,
              let method = class_getInstanceMethod(object_getClass(manager), Self.showImageSelector)
        else {
            logWarning("macOS's volume overlay isn’t available")
            return nil
        }
        self.manager = manager
        showImage = unsafeBitCast(method_getImplementation(method), to: ShowImage.self)
    }

    /// macOS empties the overlay on every key press, at about the same moment as this fills it
    /// in, and later when the overlay has to start up first. Repeating it makes sure that this
    /// comes last.
    func show(_ level: Float) {
        updates?.cancel()
        updates = Task {
            var elapsed = 0
            for time in [0, 50, 250, 600] {
                if time > 0 {
                    try? await Task.sleep(for: .milliseconds(time - elapsed))
                }
                guard !Task.isCancelled else { return }
                elapsed = time
                draw(level, fadingAfter: UInt32(1000 - elapsed))
            }
        }
    }

    private func draw(_ level: Float, fadingAfter milliseconds: UInt32) {
        // Since macOS 26, only the image that used to mean "muted" takes a level.
        let speaker: Int64 = 3, muted: Int64 = 4
        let image = if #available(macOS 26, *) { muted } else { level > 0 ? speaker : muted }
        let screen = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        showImage(
            manager, Self.showImageSelector, image,
            screen as? CGDirectDisplayID ?? CGMainDisplayID(),
            0x1F4, // the priority that macOS uses
            milliseconds,
            UInt32((level * 64).rounded()), 64, false
        )
    }
}
