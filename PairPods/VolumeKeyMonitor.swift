//
//  VolumeKeyMonitor.swift
//  PairPods
//

import AppKit
import IOKit.hidsystem

enum VolumeKeyPress: Equatable {
    /// Signed change in volume, where 1 is the whole range.
    case step(Float)
    case mute
}

extension VolumeKeyPress {
    /// The volume keys arrive as system-defined events. `data1` holds the key in its high
    /// 16 bits, then a byte for down or up, then the auto-repeat flag.
    init?(_ event: NSEvent) {
        guard event.type == .systemDefined,
              Int32(event.subtype.rawValue) == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
              Int32((event.data1 >> 8) & 0xFF) == NX_KEYDOWN
        else { return nil }

        // Same steps as macOS, which also opens Sound settings for Option on its own.
        let step: Float
        switch event.modifierFlags.intersection([.option, .shift]) {
        case .option: return nil
        case [.option, .shift]: step = 1 / 64
        default: step = 1 / 16
        }

        let isRepeat = event.data1 & 1 == 1
        switch Int32((event.data1 >> 16) & 0xFFFF) {
        case NX_KEYTYPE_SOUND_UP: self = .step(step)
        case NX_KEYTYPE_SOUND_DOWN: self = .step(-step)
        case NX_KEYTYPE_MUTE where !isRepeat: self = .mute
        default: return nil
        }
    }
}

@MainActor
protocol VolumeKeyMonitoring {
    var hasPermission: Bool { get }
    func requestPermission()
    func start(onPress: @escaping @MainActor (VolumeKeyPress) -> Void)
    func stop()
}

/// Reports volume key presses through a listen-only event tap.
///
/// Listening needs only Input Monitoring, which a sandboxed app can ask for. Swallowing the
/// keys as well would need a far broader permission.
@MainActor
final class VolumeKeyMonitor: VolumeKeyMonitoring {
    private var tap: Tap?
    private var onPress: (@MainActor (VolumeKeyPress) -> Void)?

    var hasPermission: Bool {
        CGPreflightListenEventAccess()
    }

    func requestPermission() {
        CGRequestListenEventAccess()
    }

    func start(onPress: @escaping @MainActor (VolumeKeyPress) -> Void) {
        guard tap == nil else { return }
        self.onPress = onPress
        tap = Tap(monitor: self)
        if tap == nil {
            logWarning("Couldn’t create the event tap for the volume keys")
        }
    }

    func stop() {
        tap = nil
    }

    fileprivate func receive(_ press: VolumeKeyPress) {
        onPress?(press)
    }

    /// macOS turns a tap off when the app takes too long to respond.
    fileprivate func resume() {
        tap?.enable()
    }

    /// Owns the event tap and removes it when released. The callback's pointer to the monitor
    /// is unretained, and stays valid because the monitor owns this.
    private final class Tap {
        private let port: CFMachPort

        init?(monitor: VolumeKeyMonitor) {
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                // Last in line, so a key that another app already handled isn't handled twice.
                place: .tailAppendEventTap,
                options: .listenOnly,
                eventsOfInterest: 1 << NX_SYSDEFINED,
                callback: volumeKeyTapCallback,
                userInfo: Unmanaged.passUnretained(monitor).toOpaque()
            ) else { return nil }
            self.port = port
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        }

        func enable() {
            CGEvent.tapEnable(tap: port, enable: true)
        }

        deinit {
            CFMachPortInvalidate(port)
        }
    }
}

/// Runs on the main thread, because the tap's source is on the main run loop.
private func volumeKeyTapCallback(
    proxy _: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    context: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let context else { return nil }
    let monitor = Unmanaged<VolumeKeyMonitor>.fromOpaque(context).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { monitor.resume() }
    } else if let press = NSEvent(cgEvent: event).flatMap(VolumeKeyPress.init) {
        MainActor.assumeIsolated { monitor.receive(press) }
    }
    return nil // Ignored for a listen-only tap
}
