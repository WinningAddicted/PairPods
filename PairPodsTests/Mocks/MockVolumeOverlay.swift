//
//  MockVolumeOverlay.swift
//  PairPodsTests
//

@testable import PairPods

@MainActor
final class MockVolumeOverlay: VolumeOverlaying {
    private(set) var levels: [Float] = []

    func show(_ level: Float) {
        levels.append(level)
    }
}
