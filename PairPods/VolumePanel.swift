//
//  VolumePanel.swift
//  PairPods
//

import SwiftUI

/// A copy of macOS's volume overlay with a level in it, placed right on top of the empty one.
@available(macOS 26, *)
@MainActor
final class VolumePanel: VolumeOverlaying {
    /// Clear space around the drawing, for the edge of the glass
    private static let margin: CGFloat = 20

    private let state = VolumePanelState()
    private let window: NSPanel
    private var tracking: Task<Void, Never>?

    init(title: String) {
        window = NSPanel(
            contentRect: CGRect(origin: .zero, size: VolumePanelView.size)
                .insetBy(dx: -Self.margin, dy: -Self.margin),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(
            rootView: VolumePanelView(title: title, state: state).padding(Self.margin)
        )
        window.appearance = NSAppearance(named: .darkAqua) // like macOS's, also in light mode
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.alphaValue = 0
    }

    func show(_ level: Float) {
        state.level = CGFloat(level)
        guard tracking == nil else { return }
        tracking = Task {
            await coverOverlay()
            tracking = nil
        }
    }

    /// Follows macOS's overlay from the moment it comes up until it is gone.
    private func coverOverlay() async {
        var overlay = findOverlay()
        for _ in 0 ..< 150 where overlay == nil {
            try? await Task.sleep(for: .milliseconds(10))
            overlay = findOverlay()
        }
        guard overlay != nil else { return }

        var isShown = false
        while let found = overlay {
            window.level = NSWindow.Level(rawValue: found.layer + 1)
            place(over: found.frame)
            if !isShown {
                isShown = true
                window.orderFrontRegardless()
                fade(to: 1, duration: 0.12)
            }
            try? await Task.sleep(for: .milliseconds(30))
            overlay = findOverlay()
        }
        fade(to: 0, duration: 0.2)
    }

    private func fade(to alpha: CGFloat, duration: TimeInterval) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            window.animator().alphaValue = alpha
        }
    }

    /// The overlay's window, with its frame measured from the top left of the primary screen.
    /// Windows can be listed without any permission.
    private func findOverlay() -> (frame: CGRect, layer: Int)? {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[CFString: Any]]
        return windows?.lazy.compactMap { window -> (frame: CGRect, layer: Int)? in
            guard let bounds = window[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds),
                  let layer = window[kCGWindowLayer] as? Int,
                  // Menus and Control Center come from the same process
                  (300 ... 420).contains(frame.width), (100 ... 200).contains(frame.height),
                  let owner = window[kCGWindowOwnerPID] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier,
                  ["com.apple.MenuBarAgent", "com.apple.controlcenter"].contains(app)
            else { return nil }
            return (frame, layer)
        }.first
    }

    private func place(over overlay: CGRect) {
        guard let primary = NSScreen.screens.first else { return }
        let top = primary.frame.maxY
        let center = CGPoint(x: overlay.midX, y: top - overlay.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? primary
        // The visible area starts one point below the menu bar
        let corner = Self.topLeft(over: overlay, menuBarBottom: top - screen.visibleFrame.maxY - 1)
        window.setFrameTopLeftPoint(CGPoint(x: corner.x - Self.margin, y: top - corner.y + Self.margin))
    }

    /// macOS centers the drawing in its window, 10 points below the menu bar.
    static func topLeft(over overlay: CGRect, menuBarBottom: CGFloat) -> CGPoint {
        CGPoint(
            x: overlay.midX - VolumePanelView.size.width / 2,
            y: max(overlay.minY, menuBarBottom) + 10
        )
    }
}

private final class VolumePanelState: ObservableObject {
    @Published var level: CGFloat = 0
}

/// Measurements are those of macOS's overlay.
@available(macOS 26, *)
private struct VolumePanelView: View {
    static let size = CGSize(width: 290, height: 64)
    private static let barWidth: CGFloat = 222

    let title: String
    @ObservedObject var state: VolumePanelState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(width: 260, height: 16, alignment: .leading)
                .offset(x: 15, y: 10)
            Image(systemName: "speaker.fill")
                .frame(width: 12, height: 14)
                .offset(x: 13, y: 34)
            Image(systemName: "speaker.wave.3.fill")
                .frame(width: 20, height: 14)
                .offset(x: 255, y: 34)
            bar.offset(x: 30, y: 38.75)
            ticks.offset(x: 34.5, y: 45.5)
        }
        .font(.system(size: 11))
        .foregroundStyle(.white)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private var bar: some View {
        ZStack(alignment: .leading) {
            Capsule().opacity(0.1)
            Capsule().frame(width: Self.barWidth * state.level)
        }
        .frame(width: Self.barWidth, height: 4)
        .animation(.smooth(duration: 0.12), value: state.level)
    }

    private var ticks: some View {
        HStack(spacing: 0) {
            ForEach(0 ..< 17) { tick in
                if tick > 0 {
                    Spacer(minLength: 0)
                }
                Circle().frame(width: 1.5, height: 1.5)
            }
        }
        .frame(width: 212.5)
        .opacity(0.2)
    }
}
