//
//  VolumeOverlay.swift
//  PairPods
//

import AppKit

@MainActor
protocol VolumeOverlaying {
    func show(_ level: Float)
}

/// Shows a level in macOS's own volume overlay.
///
/// macOS brings the overlay up for every volume key, but leaves it empty while sharing, because
/// the shared output has no volume. No public API can fill it in, so this uses the private
/// framework behind the overlay. Without it, the overlay just stays empty.
@MainActor
final class VolumeOverlay: VolumeOverlaying {
    private typealias ShowImage = @convention(c) (
        AnyObject, Selector, Int64, CGDirectDisplayID, UInt32, UInt32, UInt32, UInt32, Bool
    ) -> Void

    private static let showImageSelector = NSSelectorFromString(
        "showImage:onDisplayID:priority:msecUntilFade:filledChiclets:totalChiclets:locked:"
    )

    private let manager: NSObject
    private let showImage: ShowImage
    private var update: Task<Void, Never>?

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

    /// macOS empties the overlay just after each key press. Following within a frame hides
    /// that, and the second call covers the times when macOS was slower.
    func show(_ level: Float) {
        update?.cancel()
        update = Task {
            for delay in [10, 90] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                draw(level)
            }
        }
    }

    private func draw(_ level: Float) {
        // Since macOS 26, only the image that used to mean "muted" takes a level.
        let speaker: Int64 = 3, muted: Int64 = 4
        let image = if #available(macOS 26, *) { muted } else { level > 0 ? speaker : muted }
        let screen = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
        showImage(
            manager, Self.showImageSelector, image,
            screen as? CGDirectDisplayID ?? CGMainDisplayID(),
            0x1F4, // the priority that macOS uses
            1000, // milliseconds until it fades
            UInt32((level * 64).rounded()), 64, false
        )
    }
}
