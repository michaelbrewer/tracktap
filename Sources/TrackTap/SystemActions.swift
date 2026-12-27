import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import TrackTapCore

@MainActor
enum AppSwitcher {
    /// Opens the configured app, or switches directly to it if already running.
    static func openOrSwitch(to target: AppTarget) {
        if !target.bundleID.isEmpty,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).first {
            if app.isHidden {
                app.unhide()
            }
            app.activate()
        }

        // Calling openApplication on an already-running app switches to its Space and reopens its window if all windows were closed.
        guard let url = resolveAppURL(for: target) else { return }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
    }

    static func resolveAppURL(for target: AppTarget) -> URL? {
        if !target.bundleID.isEmpty,
           let found = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) {
            return found
        }
        let fallback = URL(fileURLWithPath: target.appPath)
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }
}

@MainActor
private struct HapticDetent {
    private var lastStep: Int = -1

    mutating func reset() {
        lastStep = -1
    }

    mutating func tickIfNeeded(forNormalizedValue value: Float) {
        let step = Int((value * 20.0).rounded()) // Haptic detent every 5%
        if step != lastStep {
            lastStep = step
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
    }
}

@MainActor
final class VolumeController {
    private var detent = HapticDetent()

    func resetHapticStep() {
        detent.reset()
    }

    /// Adjusts default output volume by `delta` (-1.0...1.0) and returns the new volume (0.0...1.0).
    func adjust(by delta: Float) -> Float? {
        guard let deviceID = defaultOutputDeviceID(),
              let current = getVolume(deviceID: deviceID) else {
            return nil
        }

        let target = max(0.0, min(1.0, current + delta))
        guard setVolume(deviceID: deviceID, volume: target) else { return nil }

        // Automatically unmute when turning volume up; mute cleanly when dragged to zero
        _ = setMuted(deviceID: deviceID, muted: target <= 0.005)
        detent.tickIfNeeded(forNormalizedValue: target)
        return target
    }

    /// Toggles system output mute directly via CoreAudio and returns the new muted state on success.
    func toggleMute() -> Bool? {
        guard let deviceID = defaultOutputDeviceID(),
              let currentlyMuted = getMuted(deviceID: deviceID) else {
            return nil
        }
        let next = !currentlyMuted
        return setMuted(deviceID: deviceID, muted: next) ? next : nil
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return (status == noErr && deviceID != kAudioObjectUnknown) ? deviceID : nil
    }

    private func getVolume(deviceID: AudioDeviceID) -> Float? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }

        // Fallback to left channel scalar for devices without VirtualMainVolume
        address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        )
        if AudioObjectHasProperty(deviceID, &address) {
            var volume: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr {
                return volume
            }
        }
        return nil
    }

    private func setVolume(deviceID: AudioDeviceID, volume: Float) -> Bool {
        var val = volume
        let size = UInt32(MemoryLayout<Float32>.size)

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(deviceID, &address),
           AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
           settable.boolValue {
            return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &val) == noErr
        }

        // Fallback: set stereo channels 1 and 2 directly
        var anySet = false
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            var chSettable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &chAddr),
               AudioObjectIsPropertySettable(deviceID, &chAddr, &chSettable) == noErr,
               chSettable.boolValue {
                if AudioObjectSetPropertyData(deviceID, &chAddr, 0, nil, size, &val) == noErr {
                    anySet = true
                }
            }
        }
        return anySet
    }

    private func getMuted(deviceID: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var flag: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &flag) == noErr else { return nil }
        return flag != 0
    }

    @discardableResult
    private func setMuted(deviceID: AudioDeviceID, muted: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(deviceID, &address),
              AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
              settable.boolValue else { return false }

        var flag: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &flag) == noErr
    }
}

/// Adjusts built-in / Apple display brightness via DisplayServices.framework.
/// shortcut: supports built-in and Apple displays only; upgrade with DDC/CI (IOAVService) for 3rd-party external monitors.
@MainActor
final class BrightnessController {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias CanChangeFn = @convention(c) (CGDirectDisplayID) -> Bool

    private var getFn: GetFn?
    private var setFn: SetFn?
    private var canChangeFn: CanChangeFn?
    private var detent = HapticDetent()

    init() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        if let s = dlsym(handle, "DisplayServicesGetBrightness") {
            getFn = unsafeBitCast(s, to: GetFn.self)
        }
        if let s = dlsym(handle, "DisplayServicesSetBrightness") {
            setFn = unsafeBitCast(s, to: SetFn.self)
        }
        if let s = dlsym(handle, "DisplayServicesCanChangeBrightness") {
            canChangeFn = unsafeBitCast(s, to: CanChangeFn.self)
        }
    }

    func resetHapticStep() {
        detent.reset()
    }

    /// Adjusts screen brightness by `delta` (-1.0...1.0) and returns the new level (0.0...1.0).
    func adjust(by delta: Float) -> Float? {
        guard let getFn, let setFn, let displayID = targetDisplayID() else { return nil }
        var current: Float = 0
        guard getFn(displayID, &current) == 0 else { return nil }

        let target = max(0.0, min(1.0, current + delta))
        guard setFn(displayID, target) == 0 else { return nil }

        detent.tickIfNeeded(forNormalizedValue: target)
        return target
    }

    private func targetDisplayID() -> CGDirectDisplayID? {
        let mainID = CGMainDisplayID()
        if canChangeFn?(mainID) ?? true {
            return mainID
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &displays, &count) == .success else { return nil }
        for i in 0..<Int(count) {
            if canChangeFn?(displays[i]) == true {
                return displays[i]
            }
        }
        return nil
    }
}

/// Sends system-wide macOS media key events (Play/Pause, Next, Previous, Mute).
/// Requires Accessibility / PostEvent permission (`CGPreflightPostEventAccess()`).
@MainActor
enum MediaKeyController {
    // Verified against macOS SDK <IOKit/hidsystem/ev_keymap.h>
    private static let keyMute = 7
    private static let keyPlay = 16
    private static let keyNext = 17
    private static let keyPrevious = 18

    /// Returns false if macOS PostEvent/Accessibility permission is missing (events would be silently dropped).
    @discardableResult
    static func send(_ control: MediaControl) -> Bool {
        guard CGPreflightPostEventAccess() else {
            return false
        }

        let keyCode: Int
        switch control {
        case .playPause: keyCode = keyPlay
        case .nextTrack: keyCode = keyNext
        case .previousTrack: keyCode = keyPrevious
        case .mute: keyCode = keyMute
        }

        postAuxKey(keyCode, down: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) {
            postAuxKey(keyCode, down: false)
        }
        return true
    }

    private static func postAuxKey(_ keyCode: Int, down: Bool) {
        let data1 = (keyCode << 16) | ((down ? 0xa : 0xb) << 8)
        guard let event = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0,
            context: nil,
            subtype: 8, // NX_SUBTYPE_AUX_CONTROL_BUTTONS
            data1: data1,
            data2: -1
        )?.cgEvent else { return }
        event.post(tap: .cghidEventTap)
    }
}
