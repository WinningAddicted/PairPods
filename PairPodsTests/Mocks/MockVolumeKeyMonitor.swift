//
//  MockVolumeKeyMonitor.swift
//  PairPodsTests
//

@testable import PairPods

@MainActor
final class MockVolumeKeyMonitor: VolumeKeyMonitoring {
    var hasPermission = true
    private(set) var permissionRequests = 0
    private var onPress: (@MainActor (VolumeKeyPress) -> Void)?

    var isListening: Bool {
        onPress != nil
    }

    func requestPermission() {
        permissionRequests += 1
    }

    func start(onPress: @escaping @MainActor (VolumeKeyPress) -> Void) {
        self.onPress = onPress
    }

    func stop() {
        onPress = nil
    }

    func press(_ press: VolumeKeyPress) {
        onPress?(press)
    }
}
