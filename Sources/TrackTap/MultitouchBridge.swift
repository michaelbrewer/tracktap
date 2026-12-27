import CMultitouch
import Foundation
import TrackTapCore
import os

private typealias MTContactCallback = @convention(c) (
    UnsafeMutableRawPointer?,
    UnsafeMutablePointer<MTTouch>?,
    Int32,
    Double,
    Int32
) -> Int32

private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
private typealias MTRegisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
private typealias MTUnregisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
private typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer) -> Void

private let mtHandlerLock = OSAllocatedUnfairLock<(@Sendable (UInt64, [TouchContact], TimeInterval) -> Void)?>(
    initialState: nil
)

private func mtFrameCallback(
    device: UnsafeMutableRawPointer?,
    touches: UnsafeMutablePointer<MTTouch>?,
    count: Int32,
    timestamp: Double,
    frame: Int32
) -> Int32 {
    var contacts: [TouchContact] = []
    if let touches, count > 0 {
        contacts.reserveCapacity(Int(count))
        for i in 0..<Int(count) {
            let t = touches[i]
            // States 3 (makeTouch) and 4 (touching) represent active physical glass contact
            let active = (t.state == 3 || t.state == 4)
            contacts.append(
                TouchContact(
                    id: t.fingerID,
                    x: t.normalizedVector.position.x,
                    y: t.normalizedVector.position.y,
                    majorAxis: t.majorAxis,
                    isActive: active
                )
            )
        }
    }

    let deviceID = UInt64(UInt(bitPattern: device))
    // Use monotonic systemUptime so suppression deadlines match EventSuppressor's clock directly.
    let ts = ProcessInfo.processInfo.systemUptime
    let handler = mtHandlerLock.withLock { $0 }
    handler?(deviceID, contacts, ts)
    return 0
}

/// Dynamically loads Apple's private MultitouchSupport.framework and streams raw trackpad touches per device.
/// shortcut: relies on private MultitouchSupport.framework ABI (MTTouch 96-byte layout), upgrade if macOS changes struct fields.
final class MultitouchBridge {
    private var createListFn: MTDeviceCreateListFn?
    private var registerFn: MTRegisterCallbackFn?
    private var unregisterFn: MTUnregisterCallbackFn?
    private var startFn: MTDeviceStartFn?
    private var stopFn: MTDeviceStopFn?

    private var retainedDeviceList: CFArray?
    private var activeDevices: [UnsafeMutableRawPointer] = []

    var deviceCount: Int { activeDevices.count }

    init() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }

        if let s = dlsym(handle, "MTDeviceCreateList") {
            createListFn = unsafeBitCast(s, to: MTDeviceCreateListFn.self)
        }
        if let s = dlsym(handle, "MTRegisterContactFrameCallback") {
            registerFn = unsafeBitCast(s, to: MTRegisterCallbackFn.self)
        }
        if let s = dlsym(handle, "MTUnregisterContactFrameCallback") {
            unregisterFn = unsafeBitCast(s, to: MTUnregisterCallbackFn.self)
        }
        if let s = dlsym(handle, "MTDeviceStart") {
            startFn = unsafeBitCast(s, to: MTDeviceStartFn.self)
        }
        if let s = dlsym(handle, "MTDeviceStop") {
            stopFn = unsafeBitCast(s, to: MTDeviceStopFn.self)
        }
    }

    deinit {
        stop()
    }

    @discardableResult
    func start(onFrame: @escaping @Sendable (UInt64, [TouchContact], TimeInterval) -> Void) -> Int {
        stop()

        guard let createListFn, let registerFn, let startFn,
              let list = createListFn()?.takeRetainedValue() else {
            return 0
        }

        mtHandlerLock.withLock { $0 = onFrame }
        retainedDeviceList = list

        let count = CFArrayGetCount(list)
        var devices: [UnsafeMutableRawPointer] = []
        for i in 0..<count {
            if let rawPtr = CFArrayGetValueAtIndex(list, i) {
                let device = UnsafeMutableRawPointer(mutating: rawPtr)
                registerFn(device, mtFrameCallback)
                startFn(device, 0)
                devices.append(device)
            }
        }
        activeDevices = devices
        return devices.count
    }

    func stop() {
        mtHandlerLock.withLock { $0 = nil }
        for device in activeDevices {
            unregisterFn?(device, mtFrameCallback)
            stopFn?(device)
        }
        activeDevices.removeAll()
        retainedDeviceList = nil
    }
}
