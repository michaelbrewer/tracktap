import ApplicationServices
import CoreGraphics
import Foundation
import TrackTapCore
import os

private struct TapRuntimeState: @unchecked Sendable {
    var suppression = SuppressionState()
    var swallowedLeftDown = false
    var port: UncheckedBox<CFMachPort>?
    var anchorPoint: CGPoint?
    var lockedPoint: CGPoint?
}

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
}

private let tapStateLock = OSAllocatedUnfairLock(initialState: TapRuntimeState())

private func eventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let portBox = tapStateLock.withLock({ $0.port }) {
            CGEvent.tapEnable(tap: portBox.value, enable: true)
        }
        return Unmanaged.passUnretained(event)
    }

    let eventLoc = (type == .mouseMoved || type == .leftMouseDragged) ? event.location : .zero
    let now = (type == .leftMouseDown || type == .leftMouseUp) ? ProcessInfo.processInfo.systemUptime : 0

    let result: (swallow: Bool, warpTo: CGPoint?) = tapStateLock.withLock { state in
        let shouldSuppressClick = state.suppression.suppressClicks
            || (state.suppression.suppressClicksUntil > 0 && now < state.suppression.suppressClicksUntil)

        switch type {
        case .mouseMoved, .leftMouseDragged:
            guard state.suppression.freezeCursor else { return (false, nil) }
            let lock = state.lockedPoint ?? eventLoc
            state.lockedPoint = lock
            let drifted = abs(eventLoc.x - lock.x) > 0.5 || abs(eventLoc.y - lock.y) > 0.5
            return (true, drifted ? lock : nil)
        case .leftMouseDown:
            if shouldSuppressClick {
                state.swallowedLeftDown = true
                return (true, nil)
            }
            return (false, nil)
        case .leftMouseUp:
            if state.swallowedLeftDown {
                state.swallowedLeftDown = false
                return (true, nil)
            }
            return (shouldSuppressClick, nil)
        default:
            return (false, nil)
        }
    }

    if let lock = result.warpTo {
        // WindowServer updates hardware cursor before session taps; warp pins it visually in place.
        CGWarpMouseCursorPosition(lock)
    }

    return result.swallow ? nil : Unmanaged.passUnretained(event)
}

/// Pins the graphical cursor during left/right edge swipes and runs a CGEventTap on a dedicated
/// thread to swallow stray mouse moves and tap-to-click events during gestures.
final class EventSuppressor: @unchecked Sendable {
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var machPort: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    var isRunning: Bool { machPort != nil }

    static var isAXTrusted: Bool {
        AXIsProcessTrusted()
    }

    static var canPostEvents: Bool {
        CGPreflightPostEventAccess()
    }

    static func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": prompt] as CFDictionary
        let axTrusted = AXIsProcessTrustedWithOptions(options)
        if prompt && !CGPreflightPostEventAccess() {
            CGRequestPostEventAccess()
        }
        return axTrusted && CGPreflightPostEventAccess()
    }

    func updateSuppression(_ next: SuppressionState) {
        let currentPos: CGPoint? = (next.trackingEdge || next.freezeCursor)
            ? CGEvent(source: nil)?.location
            : nil

        enum CursorAction {
            case none
            case warp(CGPoint)
            case release
        }

        let action: CursorAction = tapStateLock.withLock { state in
            let wasFrozen = state.suppression.freezeCursor
            state.suppression = next

            if next.trackingEdge && state.anchorPoint == nil {
                state.anchorPoint = currentPos
            } else if !next.trackingEdge && !next.freezeCursor {
                state.anchorPoint = nil
            }

            if next.freezeCursor {
                if !wasFrozen {
                    let lock = state.anchorPoint ?? currentPos
                    state.lockedPoint = lock
                    if let lock { return .warp(lock) }
                    return .none
                } else if let lock = state.lockedPoint,
                          let pos = currentPos,
                          abs(pos.x - lock.x) > 0.5 || abs(pos.y - lock.y) > 0.5 {
                    return .warp(lock)
                }
                return .none
            } else if wasFrozen {
                state.lockedPoint = nil
                state.anchorPoint = nil
                return .release
            }

            return .none
        }

        switch action {
        case .none:
            break
        case .warp(let point):
            CGWarpMouseCursorPosition(point)
        case .release:
            // Clears macOS's 0.25s post-warp local-event suppression interval so pointer resumes instantly.
            CGAssociateMouseAndMouseCursorPosition(1)
        }
    }

    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        guard Self.hasAccessibilityPermission(prompt: false) else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue)

        // Prefer HID-level tap so pointer moves are intercepted before WindowServer routing; fallback to session tap.
        let createdPort = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: eventTapCallback,
            userInfo: nil
        ) ?? CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: eventTapCallback,
            userInfo: nil
        )

        guard let port = createdPort else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let portBox = UncheckedBox(value: port)
        let sourceBox = UncheckedBox(value: source)
        self.machPort = port
        self.runLoopSource = source
        tapStateLock.withLock { $0.port = portBox }

        let ready = DispatchSemaphore(value: 0)
        let bgThread = Thread { [weak self] in
            let rl = CFRunLoopGetCurrent()
            self?.runLoop = rl
            if let src = sourceBox.value {
                CFRunLoopAddSource(rl, src, .commonModes)
            }
            CGEvent.tapEnable(tap: portBox.value, enable: true)
            ready.signal()
            CFRunLoopRun()
        }
        bgThread.name = "com.tracktap.eventtap"
        bgThread.qualityOfService = .userInteractive
        self.thread = bgThread
        bgThread.start()
        ready.wait()
        return true
    }

    func stop() {
        if let port = machPort {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let rl = runLoop {
            CFRunLoopStop(rl)
        }
        let wasFrozen = tapStateLock.withLock { state -> Bool in
            let frozen = state.suppression.freezeCursor
            state.port = nil
            state.suppression = SuppressionState()
            state.swallowedLeftDown = false
            state.anchorPoint = nil
            state.lockedPoint = nil
            return frozen
        }
        if wasFrozen {
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        machPort = nil
        runLoopSource = nil
        runLoop = nil
        thread = nil
    }

    deinit {
        stop()
    }
}
