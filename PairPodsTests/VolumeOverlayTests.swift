//
//  VolumeOverlayTests.swift
//  PairPodsTests
//

import CoreGraphics
@testable import PairPods
import Testing

@MainActor
struct VolumeOverlayTests {
    /// Private API, so this is the test that says when a macOS update takes it away.
    @Test("The call behind macOS's own overlay exists and takes levels")
    func systemOverlayTakesLevels() async throws {
        let overlay = try #require(SystemVolumeOverlay())
        overlay.show(0.5)
        overlay.show(0) // replaces the updates still to come for the first level
        try await Task.sleep(for: .milliseconds(700))
    }

    /// Both windows were measured with the menu bar 30 points high, where macOS draws its
    /// overlay with the top left corner at these points.
    @Test("The panel lines up with macOS's overlay")
    @available(macOS 26, *)
    func panelLinesUp() {
        let onMacOS26 = CGRect(x: 1571, y: 0, width: 352, height: 149)
        #expect(VolumePanel.topLeft(over: onMacOS26, menuBarBottom: 30) == CGPoint(x: 1602, y: 40))
        let onMacOS27 = CGRect(x: 673, y: 30, width: 352, height: 149)
        #expect(VolumePanel.topLeft(over: onMacOS27, menuBarBottom: 30) == CGPoint(x: 704, y: 40))
    }

    @Test("The panel can be asked for levels while macOS shows no overlay")
    @available(macOS 26, *)
    func panelWaitsForOverlay() async throws {
        let panel = VolumePanel(title: "Test")
        panel.show(0.25)
        panel.show(0.75)
        try await Task.sleep(for: .milliseconds(100))
    }
}
