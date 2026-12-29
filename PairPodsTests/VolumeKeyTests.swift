//
//  VolumeKeyTests.swift
//  PairPodsTests
//

import AppKit
import CoreAudio
import IOKit.hidsystem
@testable import PairPods
import Testing

@MainActor
struct VolumeKeyTests {
    private let defaults = TestDefaults.make()
    private let audio = MockAudioSystem()
    private let monitor = MockVolumeKeyMonitor()
    private let overlay = MockVolumeOverlay()
    private let devices: AudioDeviceManager
    private let sharing: AudioSharingManager
    private let volumes: AudioVolumeManager
    private let keys: VolumeKeyManager

    init() async {
        audio.devicesToReturn = [
            AudioDeviceFixtures.bluetoothDevice(id: 1, uid: "keys-a"),
            AudioDeviceFixtures.bluetoothDevice(id: 2, uid: "keys-b"),
        ]
        audio.createAggregateResult = .success(999)
        audio.defaultDevice = (nil, 999)
        devices = AudioDeviceManager(audioSystem: audio, shouldShowAlerts: false, monitorHardware: false, userDefaults: defaults, notificationCenter: NotificationCenter())
        sharing = AudioSharingManager(audioDeviceManager: devices, userDefaults: defaults)
        volumes = AudioVolumeManager(audioDeviceManager: devices, userDefaults: defaults)
        keys = VolumeKeyManager(audioDeviceManager: devices, audioSharingManager: sharing, audioVolumeManager: volumes, monitor: monitor, overlay: overlay, userDefaults: defaults)
        await devices.refreshCompatibleDevices()
    }

    // MARK: - Reading the keys

    @Test("Volume keys move by a sixteenth, or a quarter of that with Option-Shift")
    func decodesSteps() throws {
        #expect(try decode(NX_KEYTYPE_SOUND_UP) == .step(1 / 16))
        #expect(try decode(NX_KEYTYPE_SOUND_DOWN) == .step(-1 / 16))
        #expect(try decode(NX_KEYTYPE_SOUND_UP, modifiers: .shift) == .step(1 / 16))
        #expect(try decode(NX_KEYTYPE_SOUND_UP, modifiers: [.option, .shift]) == .step(1 / 64))
        #expect(try decode(NX_KEYTYPE_SOUND_DOWN, modifiers: [.option, .shift]) == .step(-1 / 64))
        #expect(try decode(NX_KEYTYPE_MUTE) == .mute)
    }

    @Test("Holding a volume key repeats it, holding mute doesn't")
    func decodesRepeats() throws {
        #expect(try decode(NX_KEYTYPE_SOUND_UP, isRepeat: true) == .step(1 / 16))
        #expect(try decode(NX_KEYTYPE_MUTE, isRepeat: true) == nil)
    }

    @Test("Ignores key releases, other media keys and the Sound settings shortcut")
    func ignoresOtherEvents() throws {
        #expect(try decode(NX_KEYTYPE_SOUND_UP, state: NX_KEYUP) == nil)
        #expect(try decode(NX_KEYTYPE_PLAY) == nil)
        #expect(try decode(NX_KEYTYPE_BRIGHTNESS_UP) == nil)
        #expect(try decode(NX_KEYTYPE_SOUND_UP, modifiers: .option) == nil)
        #expect(try decode(NX_KEYTYPE_SOUND_UP, subtype: 1) == nil)
    }

    // MARK: - Changing the volume

    @Test("Every shared device moves from its own level and stops at the ends")
    func stepsEachDevice() async {
        await setVolumes(0.25, 0.9375)
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.3125, 1)
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.375, 1)
        await volumes.handle(.step(-1 / 64))
        expectVolumes(0.359375, 0.984375)
    }

    @Test("A press moves a full step when a device reports a level slightly off a step")
    func stepsFromRoundedLevel() async {
        await setVolumes(71 / 127, 72 / 127) // Both are 9 steps, on a Bluetooth scale of 0 to 127
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.625, 0.625)
        await setVolumes(71 / 127, 72 / 127)
        await volumes.handle(.step(-1 / 16))
        expectVolumes(0.5, 0.5)
    }

    @Test("Devices left out of sharing keep their volume")
    func leavesOtherDevicesAlone() async {
        await setVolumes(0.5, 0.5)
        devices.setDeviceExcluded("keys-b", excluded: true)
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.5625, 0.5)
        await volumes.handle(.mute)
        expectVolumes(0, 0.5)
    }

    @Test("Mute silences every device, and a second press brings each level back")
    func togglesMute() async {
        await setVolumes(0.25, 0.75)
        await volumes.handle(.mute)
        expectVolumes(0, 0)
        await volumes.handle(.mute)
        expectVolumes(0.25, 0.75)
    }

    @Test("Volume up or down while muted continues from the levels before the mute")
    func stepEndsMute() async {
        await setVolumes(0.25, 0.75)
        await volumes.handle(.mute)
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.3125, 0.8125)
    }

    @Test("Moving a slider while muted ends the mute")
    func sliderEndsMute() async {
        await setVolumes(0.25, 0.75)
        await volumes.handle(.mute)
        await volumes.setVolume(for: 1, volume: 0.5)
        await volumes.handle(.step(1 / 16))
        expectVolumes(0.5625, 0.0625)
    }

    // MARK: - Listening

    @Test("Listens only while turned on, allowed and sharing")
    func listensOnlyWhenNeeded() async {
        await sharing.startSharing()
        #expect(!monitor.isListening)

        keys.setEnabled(true)
        #expect(monitor.isListening)

        monitor.hasPermission = false
        keys.refresh()
        #expect(!monitor.isListening)

        monitor.hasPermission = true
        keys.refresh()
        #expect(monitor.isListening)

        await sharing.stopSharing()
        #expect(!monitor.isListening)

        await sharing.startSharing()
        #expect(monitor.isListening)

        keys.setEnabled(false)
        #expect(!monitor.isListening)
    }

    @Test("Asks for permission only when turned on, and says so while it is missing")
    func asksForPermission() {
        monitor.hasPermission = false
        keys.refresh()
        #expect(monitor.permissionRequests == 0)
        #expect(!keys.needsPermission)

        keys.setEnabled(true)
        #expect(monitor.permissionRequests == 1)
        #expect(keys.needsPermission)

        monitor.hasPermission = true
        keys.refresh()
        #expect(monitor.permissionRequests == 1)
        #expect(!keys.needsPermission)
    }

    @Test("Stays on after a relaunch")
    func remembersSetting() {
        #expect(!keys.isEnabled)
        keys.setEnabled(true)
        let relaunched = VolumeKeyManager(audioDeviceManager: devices, audioSharingManager: sharing, audioVolumeManager: volumes, monitor: monitor, overlay: overlay, userDefaults: defaults)
        #expect(relaunched.isEnabled)
    }

    @Test("Keys change the shared devices only while they are the system output")
    func followsSystemOutput() async throws {
        keys.setEnabled(true)
        await sharing.startSharing()
        await setVolumes(0.5, 0.5)

        audio.defaultDevice = (nil, 300)
        let checks = audio.fetchDefaultOutputCalls
        monitor.press(.step(1 / 16))
        try await waitUntil { audio.fetchDefaultOutputCalls > checks }
        try await Task.sleep(for: .milliseconds(50))
        expectVolumes(0.5, 0.5)
        #expect(overlay.levels.isEmpty)

        audio.defaultDevice = (nil, 999)
        monitor.press(.step(1 / 16))
        try await waitUntil { volumes.deviceVolumes[1] == 0.5625 && volumes.deviceVolumes[2] == 0.5625 }
    }

    @Test("The overlay shows the average level of the shared devices after each press")
    func showsAverageLevel() async throws {
        keys.setEnabled(true)
        await sharing.startSharing()
        await setVolumes(0.25, 0.75)

        monitor.press(.step(1 / 16))
        try await waitUntil { overlay.levels.count == 1 }
        monitor.press(.mute)
        try await waitUntil { overlay.levels.count == 2 }
        monitor.press(.mute)
        try await waitUntil { overlay.levels.count == 3 }
        #expect(overlay.levels == [0.5625, 0, 0.5625])

        devices.setDeviceExcluded("keys-b", excluded: true)
        #expect(volumes.sharedLevel == 0.3125)
    }

    // MARK: - Helpers

    private func decode(
        _ key: Int32,
        modifiers: NSEvent.ModifierFlags = [],
        state: Int32 = NX_KEYDOWN,
        isRepeat: Bool = false,
        subtype: Int32 = NX_SUBTYPE_AUX_CONTROL_BUTTONS
    ) throws -> VolumeKeyPress? {
        let event = try #require(NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: Int16(subtype),
            data1: Int(key) << 16 | Int(state) << 8 | (isRepeat ? 1 : 0),
            data2: -1
        ))
        return VolumeKeyPress(event)
    }

    private func setVolumes(_ first: Float, _ second: Float) async {
        await volumes.setVolume(for: 1, volume: first)
        await volumes.setVolume(for: 2, volume: second)
    }

    private func expectVolumes(_ first: Float, _ second: Float, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(volumes.deviceVolumes[1] == first, sourceLocation: sourceLocation)
        #expect(volumes.deviceVolumes[2] == second, sourceLocation: sourceLocation)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(10)
        while !condition(), clock.now < deadline {
            try await clock.sleep(for: .milliseconds(20))
        }
        try #require(condition())
    }
}
