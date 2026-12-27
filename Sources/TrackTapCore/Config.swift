import Foundation

public enum Corner: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case topLeft = "TL"
    case topRight = "TR"
    case bottomLeft = "BL"
    case bottomRight = "BR"

    public var label: String {
        switch self {
        case .topLeft: "Top-Left"
        case .topRight: "Top-Right"
        case .bottomLeft: "Bottom-Left"
        case .bottomRight: "Bottom-Right"
        }
    }
}

public struct AppTarget: Codable, Sendable, Equatable {
    public let name: String
    public let bundleID: String
    public let appPath: String

    public init(name: String, bundleID: String, appPath: String) {
        self.name = name
        self.bundleID = bundleID
        self.appPath = appPath
    }
}

public enum MediaControl: String, CaseIterable, Codable, Sendable {
    case playPause = "play_pause"
    case nextTrack = "next"
    case previousTrack = "previous"
    case mute = "mute"

    public var label: String {
        switch self {
        case .playPause: "Play / Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        case .mute: "Mute / Unmute"
        }
    }

    public var symbolName: String {
        switch self {
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.end.fill"
        case .previousTrack: "backward.end.fill"
        case .mute: "speaker.slash.fill"
        }
    }
}

public enum CornerAction: Codable, Sendable, Equatable {
    case app(AppTarget)
    case media(MediaControl)

    public var displayName: String {
        switch self {
        case .app(let target): target.name
        case .media(let control): control.label
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, app, media
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .type)
        switch kind {
        case "app":
            self = .app(try c.decode(AppTarget.self, forKey: .app))
        case "media":
            self = .media(try c.decode(MediaControl.self, forKey: .media))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: c,
                debugDescription: "Unknown corner action type: \(kind)"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let target):
            try c.encode("app", forKey: .type)
            try c.encode(target, forKey: .app)
        case .media(let control):
            try c.encode("media", forKey: .type)
            try c.encode(control, forKey: .media)
        }
    }
}

public struct TrackTapConfig: Codable, Sendable, Equatable {
    public var cornerWidth: Float = 0.20
    public var cornerHeight: Float = 0.22
    public var leftEdgeMaxX: Float = 0.12
    public var rightEdgeMinX: Float = 0.88
    public var leftEdgeBrightnessEnabled: Bool = true
    public var rightEdgeVolumeEnabled: Bool = true

    // Tap & double-tap timing / motion thresholds
    public var maxTapDuration: TimeInterval = 0.28
    public var maxTapTravel: Float = 0.06
    public var maxDoubleTapInterval: TimeInterval = 0.40
    public var postFireCooldown: TimeInterval = 0.35

    // Palm / resting-hand filter (typical fingertip majorAxis is 7-13mm)
    public var maxFingerMajorAxis: Float = 22.0

    // Edge vertical swipe thresholds (shared by left brightness & right volume)
    public var volumeLockVerticalDelta: Float = 0.035
    public var volumeCancelHorizontalDelta: Float = 0.030
    public var volumeVerticalRatio: Float = 1.6
    // A 60% vertical sweep along an edge spans 0% -> 100%
    public var volumeSensitivity: Float = 1.65
    public var brightnessSensitivity: Float = 1.65

    public var cornerActions: [Corner: CornerAction] = Self.defaultCornerActions

    public static let defaultCornerActions: [Corner: CornerAction] = [
        .topLeft: .app(AppTarget(
            name: "Antigravity",
            bundleID: "com.google.antigravity",
            appPath: "/Applications/Antigravity.app"
        )),
        .topRight: .app(AppTarget(
            name: "Music",
            bundleID: "com.apple.Music",
            appPath: "/System/Applications/Music.app"
        )),
        .bottomLeft: .app(AppTarget(
            name: "Brave",
            bundleID: "com.brave.Browser",
            appPath: "/Applications/Brave Browser.app"
        )),
        .bottomRight: .app(AppTarget(
            name: "WhatsApp",
            bundleID: "net.whatsapp.WhatsApp",
            appPath: "/Applications/WhatsApp.app"
        )),
    ]

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case cornerWidth, cornerHeight, leftEdgeMaxX, rightEdgeMinX
        case leftEdgeBrightnessEnabled, rightEdgeVolumeEnabled
        case maxTapDuration, maxTapTravel, maxDoubleTapInterval, postFireCooldown
        case maxFingerMajorAxis
        case volumeLockVerticalDelta, volumeCancelHorizontalDelta, volumeVerticalRatio
        case volumeSensitivity, brightnessSensitivity
        case cornerActions
        case cornerApps // Legacy key migrated seamlessly on load
    }

    // Decode with per-field defaults and migrate legacy `cornerApps` so older config.json files never lose user mappings.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TrackTapConfig()
        cornerWidth = try c.decodeIfPresent(Float.self, forKey: .cornerWidth) ?? d.cornerWidth
        cornerHeight = try c.decodeIfPresent(Float.self, forKey: .cornerHeight) ?? d.cornerHeight
        leftEdgeMaxX = try c.decodeIfPresent(Float.self, forKey: .leftEdgeMaxX) ?? d.leftEdgeMaxX
        rightEdgeMinX = try c.decodeIfPresent(Float.self, forKey: .rightEdgeMinX) ?? d.rightEdgeMinX
        leftEdgeBrightnessEnabled = try c.decodeIfPresent(Bool.self, forKey: .leftEdgeBrightnessEnabled) ?? d.leftEdgeBrightnessEnabled
        rightEdgeVolumeEnabled = try c.decodeIfPresent(Bool.self, forKey: .rightEdgeVolumeEnabled) ?? d.rightEdgeVolumeEnabled
        maxTapDuration = try c.decodeIfPresent(TimeInterval.self, forKey: .maxTapDuration) ?? d.maxTapDuration
        maxTapTravel = try c.decodeIfPresent(Float.self, forKey: .maxTapTravel) ?? d.maxTapTravel
        maxDoubleTapInterval = try c.decodeIfPresent(TimeInterval.self, forKey: .maxDoubleTapInterval) ?? d.maxDoubleTapInterval
        postFireCooldown = try c.decodeIfPresent(TimeInterval.self, forKey: .postFireCooldown) ?? d.postFireCooldown
        maxFingerMajorAxis = try c.decodeIfPresent(Float.self, forKey: .maxFingerMajorAxis) ?? d.maxFingerMajorAxis
        volumeLockVerticalDelta = try c.decodeIfPresent(Float.self, forKey: .volumeLockVerticalDelta) ?? d.volumeLockVerticalDelta
        volumeCancelHorizontalDelta = try c.decodeIfPresent(Float.self, forKey: .volumeCancelHorizontalDelta) ?? d.volumeCancelHorizontalDelta
        volumeVerticalRatio = try c.decodeIfPresent(Float.self, forKey: .volumeVerticalRatio) ?? d.volumeVerticalRatio
        volumeSensitivity = try c.decodeIfPresent(Float.self, forKey: .volumeSensitivity) ?? d.volumeSensitivity
        brightnessSensitivity = try c.decodeIfPresent(Float.self, forKey: .brightnessSensitivity) ?? d.brightnessSensitivity

        if let actions = try c.decodeIfPresent([Corner: CornerAction].self, forKey: .cornerActions) {
            cornerActions = actions
        } else if let legacyApps = try c.decodeIfPresent([Corner: AppTarget].self, forKey: .cornerApps) {
            cornerActions = legacyApps.mapValues { .app($0) }
        } else {
            cornerActions = d.cornerActions
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cornerWidth, forKey: .cornerWidth)
        try c.encode(cornerHeight, forKey: .cornerHeight)
        try c.encode(leftEdgeMaxX, forKey: .leftEdgeMaxX)
        try c.encode(rightEdgeMinX, forKey: .rightEdgeMinX)
        try c.encode(leftEdgeBrightnessEnabled, forKey: .leftEdgeBrightnessEnabled)
        try c.encode(rightEdgeVolumeEnabled, forKey: .rightEdgeVolumeEnabled)
        try c.encode(maxTapDuration, forKey: .maxTapDuration)
        try c.encode(maxTapTravel, forKey: .maxTapTravel)
        try c.encode(maxDoubleTapInterval, forKey: .maxDoubleTapInterval)
        try c.encode(postFireCooldown, forKey: .postFireCooldown)
        try c.encode(maxFingerMajorAxis, forKey: .maxFingerMajorAxis)
        try c.encode(volumeLockVerticalDelta, forKey: .volumeLockVerticalDelta)
        try c.encode(volumeCancelHorizontalDelta, forKey: .volumeCancelHorizontalDelta)
        try c.encode(volumeVerticalRatio, forKey: .volumeVerticalRatio)
        try c.encode(volumeSensitivity, forKey: .volumeSensitivity)
        try c.encode(brightnessSensitivity, forKey: .brightnessSensitivity)
        try c.encode(cornerActions, forKey: .cornerActions)
    }

    /// Clamps editable fields to safe ranges so hand-edited JSON cannot break gesture tracking.
    public func clamped() -> TrackTapConfig {
        var copy = self
        copy.cornerWidth = min(max(copy.cornerWidth, 0.10), 0.35)
        copy.cornerHeight = min(max(copy.cornerHeight, 0.10), 0.35)
        copy.leftEdgeMaxX = min(max(copy.leftEdgeMaxX, 0.05), 0.25)
        copy.rightEdgeMinX = min(max(copy.rightEdgeMinX, 0.75), 0.95)
        copy.volumeSensitivity = min(max(copy.volumeSensitivity, 0.5), 3.5)
        copy.brightnessSensitivity = min(max(copy.brightnessSensitivity, 0.5), 3.5)
        copy.maxTapDuration = min(max(copy.maxTapDuration, 0.12), 0.60)
        copy.maxDoubleTapInterval = min(max(copy.maxDoubleTapInterval, 0.15), 0.80)
        return copy
    }

    public func corner(forX x: Float, y: Float) -> Corner? {
        let isLeft = x <= cornerWidth
        let isRight = x >= (1.0 - cornerWidth)
        let isBottom = y <= cornerHeight
        let isTop = y >= (1.0 - cornerHeight)

        if isLeft && isTop { return .topLeft }
        if isRight && isTop { return .topRight }
        if isLeft && isBottom { return .bottomLeft }
        if isRight && isBottom { return .bottomRight }
        return nil
    }

    public func isInLeftEdge(x: Float) -> Bool {
        leftEdgeBrightnessEnabled && x <= leftEdgeMaxX
    }

    public func isInRightEdge(x: Float) -> Bool {
        rightEdgeVolumeEnabled && x >= rightEdgeMinX
    }
}

public enum ConfigStore {
    public static var defaultURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("TrackTap", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    /// Loads saved config or falls back cleanly to defaults if missing or unreadable.
    /// If an existing file cannot be decoded, backs it up to `config.json.corrupt` before falling back so hand edits aren't silently lost.
    public static func load(from url: URL = defaultURL) -> TrackTapConfig {
        guard let data = try? Data(contentsOf: url) else {
            return TrackTapConfig()
        }
        if let decoded = try? JSONDecoder().decode(TrackTapConfig.self, from: data) {
            return decoded.clamped()
        }
        let backupURL = url.appendingPathExtension("corrupt")
        if !FileManager.default.fileExists(atPath: backupURL.path) {
            try? data.write(to: backupURL, options: .atomic)
        }
        return TrackTapConfig()
    }

    public static func save(_ config: TrackTapConfig, to url: URL = defaultURL) throws {
        let clamped = config.clamped()
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(clamped)
        try data.write(to: url, options: .atomic)
    }
}
