//
//  VolumeKeyManager.swift
//  PairPods
//

import Combine
import Foundation

/// Makes the volume keys control the shared devices.
///
/// macOS can't do this itself. The multi-output device that carries shared audio has no volume
/// of its own, so the keys do nothing while it is the system output.
@MainActor
final class VolumeKeyManager: ObservableObject {
    private static let enabledKey = "PairPods.VolumeKeys"

    private let audioDeviceManager: AudioDeviceManager
    private let audioVolumeManager: AudioVolumeManager
    private let monitor: VolumeKeyMonitoring
    private let overlay: VolumeOverlaying?
    private let userDefaults: UserDefaults
    private var isSharing = false
    private var cancellable: AnyCancellable?

    @Published private(set) var isEnabled: Bool
    @Published private(set) var needsPermission = false

    init(audioDeviceManager: AudioDeviceManager,
         audioSharingManager: AudioSharingManager,
         audioVolumeManager: AudioVolumeManager,
         monitor: VolumeKeyMonitoring = VolumeKeyMonitor(),
         overlay: VolumeOverlaying? = VolumeOverlay.make(),
         userDefaults: UserDefaults = .standard)
    {
        self.audioDeviceManager = audioDeviceManager
        self.audioVolumeManager = audioVolumeManager
        self.monitor = monitor
        self.overlay = overlay
        self.userDefaults = userDefaults
        isEnabled = userDefaults.bool(forKey: Self.enabledKey)

        cancellable = audioSharingManager.$state
            .map { $0 == .active }
            .removeDuplicates()
            .sink { [weak self] isSharing in
                self?.isSharing = isSharing
                self?.refresh()
            }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: Self.enabledKey)
        if enabled {
            monitor.requestPermission()
        }
        refresh()
    }

    /// Listens only while there is shared audio to control. Call this when the permission may
    /// have changed, because macOS doesn't announce it.
    func refresh() {
        let hasPermission = monitor.hasPermission
        needsPermission = isEnabled && !hasPermission
        if isEnabled, isSharing, hasPermission {
            monitor.start { [weak self] press in self?.handle(press) }
        } else {
            monitor.stop()
        }
    }

    private func handle(_ press: VolumeKeyPress) {
        Task {
            // If the user picked another output while sharing, macOS handles the keys for it.
            guard await audioDeviceManager.isOutputDefault() else { return }
            await audioVolumeManager.handle(press)
            overlay?.show(audioVolumeManager.sharedLevel)
        }
    }
}
