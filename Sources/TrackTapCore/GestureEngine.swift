import Foundation

public struct TouchContact: Sendable, Equatable {
    public let id: Int32
    public let x: Float
    public let y: Float
    public let majorAxis: Float
    public let isActive: Bool

    public init(id: Int32, x: Float, y: Float, majorAxis: Float = 10.0, isActive: Bool = true) {
        self.id = id
        self.x = x
        self.y = y
        self.majorAxis = majorAxis
        self.isActive = isActive
    }
}

public enum GestureEvent: Sendable, Equatable {
    case cornerDoubleTap(Corner)
    case volumeDelta(Float)
    case volumeSwipeEnded
    case brightnessDelta(Float)
    case brightnessSwipeEnded
}

public struct SuppressionState: Sendable, Equatable {
    /// True while a 1-finger touch started in an active edge strip and has not cancelled yet.
    public var trackingEdge: Bool
    public var freezeCursor: Bool
    public var suppressClicks: Bool
    /// Monotonic uptime deadline (`ProcessInfo.systemUptime` / touch timestamp) until which stray post-tap clicks are swallowed even after fingers lift.
    public var suppressClicksUntil: TimeInterval

    public init(
        trackingEdge: Bool = false,
        freezeCursor: Bool = false,
        suppressClicks: Bool = false,
        suppressClicksUntil: TimeInterval = 0
    ) {
        self.trackingEdge = trackingEdge
        self.freezeCursor = freezeCursor
        self.suppressClicks = suppressClicks
        self.suppressClicksUntil = suppressClicksUntil
    }
}

/// Pure, deterministic state machine mapping trackpad frames to corner double-taps,
/// left-edge continuous brightness swipes, and right-edge continuous volume swipes.
public struct GestureEngine: Sendable {
    public private(set) var config: TrackTapConfig

    private enum EdgeSlideKind: Sendable {
        case leftBrightness
        case rightVolume
    }

    private struct ActiveTouch: Sendable {
        let id: Int32
        let startX: Float
        let startY: Float
        let startTime: TimeInterval
        let startCorner: Corner?
        let startEdge: EdgeSlideKind?
        var lastX: Float
        var lastY: Float
        var maxTravel: Float
        var maxMajorAxis: Float
        var edgeLocked: Bool
        var edgeCancelled: Bool
        var contaminatedByMultiTouch: Bool
    }

    private struct PendingTap: Sendable {
        let corner: Corner
        let liftTime: TimeInterval
    }

    private var activeTouch: ActiveTouch?
    private var pendingTap: PendingTap?
    private var wasMultiTouch = false
    private var lastFireTime: TimeInterval = -.infinity
    private var suppressClicksUntil: TimeInterval = -.infinity

    public private(set) var suppression = SuppressionState()

    public init(config: TrackTapConfig = TrackTapConfig()) {
        self.config = config.clamped()
    }

    public mutating func updateConfig(_ newConfig: TrackTapConfig) {
        self.config = newConfig.clamped()
        reset()
    }

    public mutating func reset() {
        activeTouch = nil
        pendingTap = nil
        wasMultiTouch = false
        suppression = SuppressionState()
    }

    /// Processes a single frame of raw touches and returns any triggered gesture events.
    public mutating func process(contacts: [TouchContact], timestamp: TimeInterval) -> [GestureEvent] {
        var events: [GestureEvent] = []
        let active = contacts.filter { $0.isActive }

        // Expire stale pending tap
        if let pending = pendingTap, (timestamp - pending.liftTime) > config.maxDoubleTapInterval {
            pendingTap = nil
        }

        // Multi-touch cancels any in-flight 1-finger gesture cleanly until all fingers lift
        if active.count > 1 {
            wasMultiTouch = true
            if var current = activeTouch {
                if current.edgeLocked, let edge = current.startEdge {
                    events.append(endEvent(for: edge))
                }
                current.edgeLocked = false
                current.edgeCancelled = true
                current.contaminatedByMultiTouch = true
                activeTouch = current
            }
            pendingTap = nil
            updateSuppression(timestamp: timestamp)
            return events
        }

        // Finger lifted (0 active contacts)
        guard let finger = active.first else {
            wasMultiTouch = false
            if let ended = activeTouch {
                activeTouch = nil
                if ended.edgeLocked, let edge = ended.startEdge {
                    events.append(endEvent(for: edge))
                } else if !ended.contaminatedByMultiTouch,
                          let corner = ended.startCorner,
                          let fired = handleCornerTapLift(ended: ended, corner: corner, timestamp: timestamp) {
                    events.append(fired)
                }
            }
            updateSuppression(timestamp: timestamp)
            return events
        }

        // Ignore trailing finger after a multi-touch gesture until all fingers lift
        if wasMultiTouch {
            updateSuppression(timestamp: timestamp)
            return events
        }

        // Single finger present
        if var current = activeTouch {
            if current.id != finger.id {
                // Previous finger vanished and a new finger appeared in the same frame
                if current.edgeLocked, let edge = current.startEdge {
                    events.append(endEvent(for: edge))
                }
                activeTouch = startTracking(finger: finger, timestamp: timestamp)
                updateSuppression(timestamp: timestamp)
                return events
            }

            let dxFromStart = finger.x - current.startX
            let dyFromStart = finger.y - current.startY
            let travel = hypot(dxFromStart, dyFromStart)
            current.maxTravel = max(current.maxTravel, travel)
            current.maxMajorAxis = max(current.maxMajorAxis, finger.majorAxis)

            // Left-edge brightness or right-edge volume vertical slide
            if let edge = current.startEdge, !current.contaminatedByMultiTouch && !current.edgeCancelled {
                if current.edgeLocked {
                    let dy = finger.y - current.lastY
                    if abs(dy) > 0.0005 {
                        events.append(deltaEvent(for: edge, dy: dy))
                    }
                } else {
                    let absDx = abs(dxFromStart)
                    let absDy = abs(dyFromStart)
                    if absDy >= config.volumeLockVerticalDelta && absDy >= absDx * config.volumeVerticalRatio {
                        current.edgeLocked = true
                        pendingTap = nil
                        events.append(deltaEvent(for: edge, dy: dyFromStart))
                    } else if absDx >= config.volumeCancelHorizontalDelta && absDx > absDy {
                        // Moving inward onto trackpad -> normal pointer move
                        current.edgeCancelled = true
                    }
                }
            }

            current.lastX = finger.x
            current.lastY = finger.y
            activeTouch = current
        } else {
            activeTouch = startTracking(finger: finger, timestamp: timestamp)
        }

        updateSuppression(timestamp: timestamp)
        return events
    }

    private func startTracking(finger: TouchContact, timestamp: TimeInterval) -> ActiveTouch {
        let rawCorner = config.corner(forX: finger.x, y: finger.y)
        // Ignore corners with no action configured so clicks pass through untouched
        let corner = rawCorner.flatMap { config.cornerActions[$0] != nil ? $0 : nil }
        let edge: EdgeSlideKind?
        if config.isInRightEdge(x: finger.x) {
            edge = .rightVolume
        } else if config.isInLeftEdge(x: finger.x) {
            edge = .leftBrightness
        } else {
            edge = nil
        }

        return ActiveTouch(
            id: finger.id,
            startX: finger.x,
            startY: finger.y,
            startTime: timestamp,
            startCorner: corner,
            startEdge: edge,
            lastX: finger.x,
            lastY: finger.y,
            maxTravel: 0,
            maxMajorAxis: finger.majorAxis,
            edgeLocked: false,
            edgeCancelled: false,
            contaminatedByMultiTouch: false
        )
    }

    private func deltaEvent(for edge: EdgeSlideKind, dy: Float) -> GestureEvent {
        switch edge {
        case .leftBrightness:
            .brightnessDelta(dy * config.brightnessSensitivity)
        case .rightVolume:
            .volumeDelta(dy * config.volumeSensitivity)
        }
    }

    private func endEvent(for edge: EdgeSlideKind) -> GestureEvent {
        switch edge {
        case .leftBrightness: .brightnessSwipeEnded
        case .rightVolume: .volumeSwipeEnded
        }
    }

    private mutating func handleCornerTapLift(ended: ActiveTouch, corner: Corner, timestamp: TimeInterval) -> GestureEvent? {
        let duration = timestamp - ended.startTime
        guard duration <= config.maxTapDuration,
              ended.maxTravel <= config.maxTapTravel,
              ended.maxMajorAxis <= config.maxFingerMajorAxis,
              (timestamp - lastFireTime) >= config.postFireCooldown else {
            return nil
        }

        if let pending = pendingTap,
           pending.corner == corner,
           (timestamp - pending.liftTime) <= config.maxDoubleTapInterval {
            pendingTap = nil
            lastFireTime = timestamp
            // Keep click suppression briefly so macOS tap-to-click doesn't click behind the switched app
            suppressClicksUntil = timestamp + 0.14
            return .cornerDoubleTap(corner)
        } else {
            pendingTap = PendingTap(corner: corner, liftTime: timestamp)
            return nil
        }
    }

    private mutating func updateSuppression(timestamp: TimeInterval) {
        let trackingEdge: Bool = {
            guard let current = activeTouch else { return false }
            return current.startEdge != nil && !current.edgeCancelled && !current.contaminatedByMultiTouch
        }()
        let freeze = activeTouch?.edgeLocked ?? false
        let secondTapInSameCorner: Bool = {
            guard let current = activeTouch,
                  let pending = pendingTap,
                  current.startCorner == pending.corner,
                  current.maxTravel <= config.maxTapTravel,
                  !current.edgeLocked else { return false }
            return true
        }()
        let suppress = freeze || secondTapInSameCorner
        let deadline = timestamp < suppressClicksUntil ? suppressClicksUntil : 0
        suppression = SuppressionState(
            trackingEdge: trackingEdge,
            freezeCursor: freeze,
            suppressClicks: suppress,
            suppressClicksUntil: deadline
        )
    }
}
