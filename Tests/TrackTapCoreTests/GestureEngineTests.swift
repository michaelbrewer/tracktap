import CMultitouch
import Foundation
import Testing
@testable import TrackTapCore

@Suite("TrackTap GestureEngine")
struct GestureEngineTests {

    private func tap(_ engine: inout GestureEngine, id: Int32, x: Float, y: Float, down: Double, up: Double, majorAxis: Float = 10) -> [GestureEvent] {
        var out: [GestureEvent] = []
        out += engine.process(contacts: [TouchContact(id: id, x: x, y: y, majorAxis: majorAxis)], timestamp: down)
        out += engine.process(contacts: [], timestamp: up)
        return out
    }

    @Test("MTTouch C struct matches 96-byte Apple ABI layout")
    func mtTouchStructLayout() {
        #expect(MemoryLayout<MTTouch>.size == 96)
    }

    @Test("Default corner mappings match Antigravity, Music, Brave, WhatsApp")
    func defaultCornerMappings() {
        let cfg = TrackTapConfig()
        #expect(cfg.cornerActions[.topLeft]?.displayName == "Antigravity")
        #expect(cfg.cornerActions[.topRight]?.displayName == "Music")
        #expect(cfg.cornerActions[.bottomLeft]?.displayName == "Brave")
        #expect(cfg.cornerActions[.bottomRight]?.displayName == "WhatsApp")
    }

    @Test("Double-tap triggers each of the four corners")
    func allFourCornersDoubleTap() {
        let cases: [(Corner, Float, Float)] = [
            (.topLeft, 0.08, 0.92),
            (.topRight, 0.93, 0.92),
            (.bottomLeft, 0.08, 0.08),
            (.bottomRight, 0.93, 0.08),
        ]

        for (expected, x, y) in cases {
            var engine = GestureEngine()
            let first = tap(&engine, id: 1, x: x, y: y, down: 1.00, up: 1.08)
            #expect(first.isEmpty)

            // On second tap touch-down, click suppression activates before lift
            _ = engine.process(contacts: [TouchContact(id: 2, x: x, y: y)], timestamp: 1.20)
            #expect(engine.suppression.suppressClicks == true)

            let second = engine.process(contacts: [], timestamp: 1.27)
            #expect(second == [.cornerDoubleTap(expected)])
            // Must not leave indefinite click suppression active once fingers lift; uses a finite uptime deadline instead.
            #expect(engine.suppression.suppressClicks == false)
            #expect(engine.suppression.suppressClicksUntil > 1.27)
            #expect(engine.suppression.suppressClicksUntil <= 1.45)
        }
    }

    @Test("Rejects slow taps, drifted taps, palm contacts, mismatched corners, and triple-tap double-fire")
    func rejectsInvalidCornerTaps() {
        // Too slow (> 0.28s)
        do {
            var engine = GestureEngine()
            _ = tap(&engine, id: 1, x: 0.08, y: 0.92, down: 1.0, up: 1.08)
            let second = tap(&engine, id: 2, x: 0.08, y: 0.92, down: 1.20, up: 1.60)
            #expect(second.isEmpty)
        }

        // Palm / large ellipse contact
        do {
            var engine = GestureEngine()
            _ = tap(&engine, id: 1, x: 0.08, y: 0.08, down: 1.0, up: 1.08, majorAxis: 28.0)
            let second = tap(&engine, id: 2, x: 0.08, y: 0.08, down: 1.18, up: 1.25, majorAxis: 28.0)
            #expect(second.isEmpty)
        }

        // Different corners (TL then TR)
        do {
            var engine = GestureEngine()
            _ = tap(&engine, id: 1, x: 0.08, y: 0.92, down: 1.0, up: 1.08)
            let second = tap(&engine, id: 2, x: 0.92, y: 0.92, down: 1.18, up: 1.25)
            #expect(second.isEmpty)
        }

        // Drifted finger (> 0.06 travel)
        do {
            var engine = GestureEngine()
            _ = tap(&engine, id: 1, x: 0.08, y: 0.92, down: 1.0, up: 1.08)
            _ = engine.process(contacts: [TouchContact(id: 2, x: 0.08, y: 0.92)], timestamp: 1.18)
            _ = engine.process(contacts: [TouchContact(id: 2, x: 0.18, y: 0.92)], timestamp: 1.21)
            let second = engine.process(contacts: [], timestamp: 1.24)
            #expect(second.isEmpty)
        }

        // Cooldown prevents 3rd quick tap from firing again
        do {
            var engine = GestureEngine()
            _ = tap(&engine, id: 1, x: 0.08, y: 0.92, down: 1.00, up: 1.06)
            let fire = tap(&engine, id: 2, x: 0.08, y: 0.92, down: 1.15, up: 1.21)
            #expect(fire == [.cornerDoubleTap(.topLeft)])
            let third = tap(&engine, id: 3, x: 0.08, y: 0.92, down: 1.28, up: 1.33)
            #expect(third.isEmpty)
        }
    }

    @Test("Right-edge vertical swipe locks volume, freezes cursor, and ends on lift")
    func rightEdgeVolumeSwipe() {
        var engine = GestureEngine()
        // Touch down on right edge
        #expect(engine.process(contacts: [TouchContact(id: 1, x: 0.94, y: 0.40)], timestamp: 1.00).isEmpty)
        #expect(engine.suppression.freezeCursor == false)

        // Slide upward past lock threshold (+0.05)
        let lockedEvents = engine.process(contacts: [TouchContact(id: 1, x: 0.94, y: 0.45)], timestamp: 1.03)
        #expect(engine.suppression.freezeCursor == true)
        #expect(lockedEvents.count == 1)
        if case .volumeDelta(let delta) = lockedEvents[0] {
            #expect(delta > 0.05)
        } else {
            Issue.record("Expected positive volumeDelta")
        }

        // Continue sliding downward
        let downEvents = engine.process(contacts: [TouchContact(id: 1, x: 0.93, y: 0.35)], timestamp: 1.06)
        #expect(downEvents.count == 1)
        if case .volumeDelta(let delta) = downEvents[0] {
            #expect(delta < -0.10)
        } else {
            Issue.record("Expected negative volumeDelta")
        }

        // Lift finger ends volume swipe and unfreezes cursor
        let endEvents = engine.process(contacts: [], timestamp: 1.10)
        #expect(endEvents == [.volumeSwipeEnded])
        #expect(engine.suppression.freezeCursor == false)
    }

    @Test("Inward horizontal drag from right edge cancels volume so normal mousing works")
    func rightEdgeHorizontalMoveCancelsVolume() {
        var engine = GestureEngine()
        _ = engine.process(contacts: [TouchContact(id: 1, x: 0.95, y: 0.50)], timestamp: 1.00)
        // Move horizontally left into the trackpad
        let moveLeft = engine.process(contacts: [TouchContact(id: 1, x: 0.90, y: 0.51)], timestamp: 1.03)
        #expect(moveLeft.isEmpty)
        #expect(engine.suppression.freezeCursor == false)

        // Subsequent vertical movement should NOT trigger volume
        let moveUp = engine.process(contacts: [TouchContact(id: 1, x: 0.90, y: 0.70)], timestamp: 1.06)
        #expect(moveUp.isEmpty)
        #expect(engine.suppression.freezeCursor == false)
    }

    @Test("Multi-touch cancels active volume swipe and ignores trailing single finger")
    func multiTouchCancelsGestures() {
        var engine = GestureEngine()
        // Lock right-edge volume
        _ = engine.process(contacts: [TouchContact(id: 1, x: 0.94, y: 0.40)], timestamp: 1.00)
        _ = engine.process(contacts: [TouchContact(id: 1, x: 0.94, y: 0.46)], timestamp: 1.02)
        #expect(engine.suppression.freezeCursor == true)

        // 2nd finger touches down -> cancels volume immediately
        let cancelEvents = engine.process(
            contacts: [
                TouchContact(id: 1, x: 0.94, y: 0.46),
                TouchContact(id: 2, x: 0.50, y: 0.50),
            ],
            timestamp: 1.04
        )
        #expect(cancelEvents == [.volumeSwipeEnded])
        #expect(engine.suppression.freezeCursor == false)

        // Trailing finger lifts in corner should NOT count as tap 1
        _ = engine.process(contacts: [TouchContact(id: 1, x: 0.94, y: 0.92)], timestamp: 1.08)
        _ = engine.process(contacts: [], timestamp: 1.10)
        let followUp = tap(&engine, id: 3, x: 0.94, y: 0.92, down: 1.18, up: 1.24)
        #expect(followUp.isEmpty)
    }

    @Test("ConfigStore saves, reloads, clamps bounds, and falls back to defaults on missing/corrupt JSON")
    func configStoreRoundTripAndFallback() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrackTapTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("config.json")

        // Missing file returns defaults
        let missing = ConfigStore.load(from: fileURL)
        #expect(missing == TrackTapConfig())

        // Save customized config with media controls, app action, cleared corner, and out-of-range values
        var custom = TrackTapConfig()
        custom.cornerActions[.topLeft] = .app(AppTarget(name: "Terminal", bundleID: "com.apple.Terminal", appPath: "/System/Applications/Utilities/Terminal.app"))
        custom.cornerActions[.topRight] = .media(.playPause)
        custom.cornerActions[.bottomLeft] = .media(.nextTrack)
        custom.cornerActions.removeValue(forKey: .bottomRight)
        custom.rightEdgeVolumeEnabled = false
        custom.cornerWidth = 0.99 // should clamp to 0.35
        custom.volumeSensitivity = 9.0 // should clamp to 3.5

        try ConfigStore.save(custom, to: fileURL)
        let reloaded = ConfigStore.load(from: fileURL)
        #expect(reloaded.cornerActions[.topLeft]?.displayName == "Terminal")
        #expect(reloaded.cornerActions[.topRight] == .media(.playPause))
        #expect(reloaded.cornerActions[.bottomLeft] == .media(.nextTrack))
        #expect(reloaded.cornerActions[.bottomRight] == nil)
        #expect(reloaded.rightEdgeVolumeEnabled == false)
        #expect(reloaded.cornerWidth == 0.35)
        #expect(reloaded.volumeSensitivity == 3.5)

        // Corrupt JSON backs up original file and falls back cleanly to defaults
        try Data("{not valid json".utf8).write(to: fileURL)
        let fallback = ConfigStore.load(from: fileURL)
        #expect(fallback == TrackTapConfig())
        let backupURL = fileURL.appendingPathExtension("corrupt")
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
    }

    @Test("Left-edge vertical swipe locks brightness, freezes cursor, and inward drag cancels")
    func leftEdgeBrightnessSwipe() {
        var engine = GestureEngine()
        #expect(engine.process(contacts: [TouchContact(id: 1, x: 0.05, y: 0.40)], timestamp: 1.00).isEmpty)
        #expect(engine.suppression.trackingEdge == true)
        #expect(engine.suppression.freezeCursor == false)

        let upEvents = engine.process(contacts: [TouchContact(id: 1, x: 0.05, y: 0.46)], timestamp: 1.03)
        #expect(engine.suppression.freezeCursor == true)
        #expect(upEvents.count == 1)
        if case .brightnessDelta(let delta) = upEvents[0] {
            #expect(delta > 0.05)
        } else {
            Issue.record("Expected positive brightnessDelta")
        }

        let endEvents = engine.process(contacts: [], timestamp: 1.08)
        #expect(endEvents == [.brightnessSwipeEnded])
        #expect(engine.suppression.freezeCursor == false)

        // Inward horizontal swipe right from left edge cancels brightness
        _ = engine.process(contacts: [TouchContact(id: 2, x: 0.05, y: 0.50)], timestamp: 2.00)
        let moveRight = engine.process(contacts: [TouchContact(id: 2, x: 0.11, y: 0.51)], timestamp: 2.03)
        #expect(moveRight.isEmpty)
        #expect(engine.suppression.freezeCursor == false)
        let thenUp = engine.process(contacts: [TouchContact(id: 2, x: 0.11, y: 0.70)], timestamp: 2.06)
        #expect(thenUp.isEmpty)
    }

    @Test("Older config.json using legacy cornerApps migrates cleanly to cornerActions")
    func backwardsCompatibleConfigDecoding() throws {
        let legacyJSON = """
        {
          "cornerApps": {
            "TL": { "name": "Terminal", "bundleID": "com.apple.Terminal", "appPath": "/System/Applications/Utilities/Terminal.app" }
          },
          "rightEdgeVolumeEnabled": false
        }
        """
        let decoded = try JSONDecoder().decode(TrackTapConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.cornerActions[.topLeft]?.displayName == "Terminal")
        #expect(decoded.rightEdgeVolumeEnabled == false)
        #expect(decoded.leftEdgeBrightnessEnabled == true)
        #expect(decoded.leftEdgeMaxX == 0.12)
    }

    @Test("Live config update disables cleared corners and right/left edges")
    func liveConfigUpdateBehavior() {
        var cfg = TrackTapConfig()
        cfg.cornerActions.removeValue(forKey: .topLeft)
        cfg.leftEdgeBrightnessEnabled = false
        cfg.rightEdgeVolumeEnabled = false

        var engine = GestureEngine()
        engine.updateConfig(cfg)

        // Cleared TL corner should not fire or suppress clicks
        _ = tap(&engine, id: 1, x: 0.08, y: 0.92, down: 1.00, up: 1.06)
        _ = engine.process(contacts: [TouchContact(id: 2, x: 0.08, y: 0.92)], timestamp: 1.15)
        #expect(engine.suppression.suppressClicks == false)
        let second = engine.process(contacts: [], timestamp: 1.21)
        #expect(second.isEmpty)

        // Disabled right-edge and left-edge swipes should not lock or freeze cursor
        _ = engine.process(contacts: [TouchContact(id: 3, x: 0.94, y: 0.40)], timestamp: 2.00)
        let rightSlide = engine.process(contacts: [TouchContact(id: 3, x: 0.94, y: 0.55)], timestamp: 2.04)
        #expect(rightSlide.isEmpty)
        #expect(engine.suppression.freezeCursor == false)

        _ = engine.process(contacts: [], timestamp: 2.10)
        _ = engine.process(contacts: [TouchContact(id: 4, x: 0.05, y: 0.40)], timestamp: 2.20)
        let leftSlide = engine.process(contacts: [TouchContact(id: 4, x: 0.05, y: 0.55)], timestamp: 2.24)
        #expect(leftSlide.isEmpty)
        #expect(engine.suppression.freezeCursor == false)
    }
}
