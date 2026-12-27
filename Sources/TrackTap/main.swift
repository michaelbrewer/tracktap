import AppKit
import Foundation
import TrackTapCore
import os

private struct TouchRouterState: Sendable {
    var config: TrackTapConfig
    var engines: [UInt64: GestureEngine] = [:]

    mutating func process(deviceID: UInt64, contacts: [TouchContact], timestamp: TimeInterval) -> ([GestureEvent], SuppressionState) {
        var engine = engines[deviceID] ?? GestureEngine(config: config)
        let events = engine.process(contacts: contacts, timestamp: timestamp)
        engines[deviceID] = engine

        var combined = SuppressionState()
        for eng in engines.values {
            let s = eng.suppression
            combined.trackingEdge = combined.trackingEdge || s.trackingEdge
            combined.freezeCursor = combined.freezeCursor || s.freezeCursor
            combined.suppressClicks = combined.suppressClicks || s.suppressClicks
            combined.suppressClicksUntil = max(combined.suppressClicksUntil, s.suppressClicksUntil)
        }
        return (events, combined)
    }

    mutating func updateConfig(_ newConfig: TrackTapConfig) {
        config = newConfig
        for key in engines.keys {
            engines[key]?.updateConfig(newConfig)
        }
    }

    mutating func resetAll() {
        for key in engines.keys {
            engines[key]?.reset()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config: TrackTapConfig
    private let routerLock: OSAllocatedUnfairLock<TouchRouterState>
    private let enabledLock = OSAllocatedUnfairLock(initialState: true)
    private let debugMonitorLock = OSAllocatedUnfairLock(initialState: false)

    private let bridge = MultitouchBridge()
    private let suppressor = EventSuppressor()
    private let volumeController = VolumeController()
    private let brightnessController = BrightnessController()
    private let hud = OverlayHUD()
    private var settingsController: SettingsWindowController?

    private var statusItem: NSStatusItem?
    private var enableMenuItem: NSMenuItem?
    private var accessibilityMenuItem: NSMenuItem?
    private var deviceStatusItem: NSMenuItem?
    private var cornerMenuItems: [Corner: NSMenuItem] = [:]
    private var leftEdgeMenuItem: NSMenuItem?
    private var rightEdgeMenuItem: NSMenuItem?
    private var monitorMenuItem: NSMenuItem?
    private var permissionPollTimer: Timer?
    private var lastAutoPromptTime: Date = .distantPast
    private var isRelaunching = false
    private let launchedAfterAXRelaunch = CommandLine.arguments.contains("--relaunched-for-ax")

    override init() {
        let loaded = ConfigStore.load()
        self.config = loaded
        self.routerLock = OSAllocatedUnfairLock(initialState: TouchRouterState(config: loaded))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let axGranted = EventSuppressor.hasAccessibilityPermission(prompt: false)
        settingsController = SettingsWindowController(
            config: config,
            accessibilityGranted: axGranted,
            onChange: { [weak self] updated in
                self?.applyConfig(updated)
            },
            onOpenAccessibility: { [weak self] in
                self?.requestAccessibility()
            },
            onRelaunch: { [weak self] in
                self?.relaunchApp(reopenSettings: true, markAutoRelaunch: false)
            }
        )
        setupMenuBar()
        startTouchListening()

        // Open Settings before checking Accessibility so auto-relaunch knows whether Settings was visible.
        if CommandLine.arguments.contains("--configure") {
            openSettings()
        }
        syncAccessibilityTap()

        // Restart multitouch listener after sleep/wake so trackpad frames don't stall
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Poll lightly so granting or revoking Accessibility in System Settings updates live
        let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                self?.syncAccessibilityTap()
            }
        }
        timer.tolerance = 0.5
        permissionPollTimer = timer
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        permissionPollTimer?.invalidate()
        bridge.stop()
        suppressor.stop()
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(
                systemSymbolName: "hand.tap",
                accessibilityDescription: "TrackTap"
            )
            button.image?.isTemplate = true
        }

        let menu = NSMenu()

        let statusLine = NSMenuItem(title: "Trackpad: Initializing…", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        self.deviceStatusItem = statusLine

        let toggle = NSMenuItem(title: "Enabled", action: #selector(toggleEnabled), keyEquivalent: "e")
        toggle.target = self
        toggle.state = .on
        menu.addItem(toggle)
        self.enableMenuItem = toggle

        let axItem = NSMenuItem(
            title: "Accessibility: Checking…",
            action: #selector(requestAccessibility),
            keyEquivalent: ""
        )
        axItem.target = self
        menu.addItem(axItem)
        self.accessibilityMenuItem = axItem

        menu.addItem(.separator())

        let cornersHeader = NSMenuItem(title: "Corner Double-Tap", action: nil, keyEquivalent: "")
        cornersHeader.isEnabled = false
        menu.addItem(cornersHeader)

        for corner in Corner.allCases {
            let cornerItem = NSMenuItem(
                title: "",
                action: #selector(triggerCornerFromMenu(_:)),
                keyEquivalent: ""
            )
            cornerItem.target = self
            cornerItem.representedObject = corner.rawValue
            menu.addItem(cornerItem)
            cornerMenuItems[corner] = cornerItem
        }

        let leftEdgeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        leftEdgeItem.isEnabled = false
        menu.addItem(leftEdgeItem)
        self.leftEdgeMenuItem = leftEdgeItem

        let rightEdgeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        rightEdgeItem.isEnabled = false
        menu.addItem(rightEdgeItem)
        self.rightEdgeMenuItem = rightEdgeItem

        menu.addItem(.separator())

        let configureItem = NSMenuItem(title: "Configure…", action: #selector(openSettings), keyEquivalent: ",")
        configureItem.target = self
        menu.addItem(configureItem)

        let monitorItem = NSMenuItem(
            title: "Show Live Touch Coordinates",
            action: #selector(toggleMonitor),
            keyEquivalent: ""
        )
        monitorItem.target = self
        monitorItem.state = .off
        menu.addItem(monitorItem)
        self.monitorMenuItem = monitorItem

        menu.addItem(.separator())

        let restartItem = NSMenuItem(title: "Relaunch TrackTap", action: #selector(relaunchFromMenu), keyEquivalent: "r")
        restartItem.target = self
        menu.addItem(restartItem)

        let quitItem = NSMenuItem(title: "Quit TrackTap", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        refreshConfigMenuItems()
    }

    private func refreshConfigMenuItems() {
        for corner in Corner.allCases {
            guard let item = cornerMenuItems[corner] else { continue }
            if let action = config.cornerActions[corner] {
                item.title = "  \(corner.rawValue) (\(corner.label)) → \(action.displayName)"
                item.isEnabled = true
            } else {
                item.title = "  \(corner.rawValue) (\(corner.label)) → Disabled"
                item.isEnabled = false
            }
        }
        leftEdgeMenuItem?.title = config.leftEdgeBrightnessEnabled
            ? "  Left Edge ↕ → Screen Brightness"
            : "  Left Edge ↕ → Disabled"
        rightEdgeMenuItem?.title = config.rightEdgeVolumeEnabled
            ? "  Right Edge ↕ → System Volume"
            : "  Right Edge ↕ → Disabled"
    }

    private func applyConfig(_ newConfig: TrackTapConfig) {
        let clamped = newConfig.clamped()
        self.config = clamped
        routerLock.withLock { $0.updateConfig(clamped) }
        suppressor.updateSuppression(SuppressionState())
        refreshConfigMenuItems()
        do {
            try ConfigStore.save(clamped)
        } catch {
            hud.showGuidance(title: "Could Not Save Config", detail: error.localizedDescription, symbol: "exclamationmark.triangle.fill")
        }
    }

    private func startTouchListening() {
        let routerLock = self.routerLock
        let enabledLock = self.enabledLock
        let debugMonitorLock = self.debugMonitorLock
        let suppressor = self.suppressor

        let count = bridge.start { [weak self] deviceID, contacts, timestamp in
            guard enabledLock.withLock({ $0 }) else {
                suppressor.updateSuppression(SuppressionState())
                return
            }

            let (events, suppression) = routerLock.withLock { router in
                router.process(deviceID: deviceID, contacts: contacts, timestamp: timestamp)
            }

            suppressor.updateSuppression(suppression)

            let showDebug = debugMonitorLock.withLock { $0 }
            if !events.isEmpty || showDebug {
                let active = contacts.filter { $0.isActive }
                let debugText: String? = showDebug
                    ? active.first.map { String(format: " %dF %.2f,%.2f", active.count, $0.x, $0.y) } ?? ""
                    : nil

                // Serial FIFO dispatch on main queue guarantees volume/brightness deltas precede *SwipeEnded.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if let debugText {
                        self.statusItem?.button?.title = debugText
                    }
                    for event in events {
                        self.handle(event)
                    }
                }
            }
        }

        deviceStatusItem?.title = count > 0
            ? "Trackpad: Active (\(count) device\(count == 1 ? "" : "s"))"
            : "Trackpad: Not detected"
    }

    private func handle(_ event: GestureEvent) {
        switch event {
        case .cornerDoubleTap(let corner):
            guard let action = config.cornerActions[corner] else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            executeCornerAction(action, corner: corner)

        case .volumeDelta(let delta):
            if let newVol = volumeController.adjust(by: delta) {
                hud.showVolume(newVol)
            }

        case .volumeSwipeEnded:
            volumeController.resetHapticStep()

        case .brightnessDelta(let delta):
            if let newLevel = brightnessController.adjust(by: delta) {
                hud.showBrightness(newLevel)
            }

        case .brightnessSwipeEnded:
            brightnessController.resetHapticStep()
        }
    }

    private func executeCornerAction(_ action: CornerAction, corner: Corner) {
        switch action {
        case .app(let target):
            hud.showAction(title: target.name, corner: corner.rawValue)
            AppSwitcher.openOrSwitch(to: target)
        case .media(.mute):
            if let muted = volumeController.toggleMute() {
                hud.showAction(
                    title: muted ? "Muted" : "Unmuted",
                    corner: corner.rawValue,
                    symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
                )
            } else if MediaKeyController.send(.mute) {
                hud.showAction(title: MediaControl.mute.label, corner: corner.rawValue, symbol: MediaControl.mute.symbolName)
            } else {
                guideMissingAccessibility(for: MediaControl.mute.label)
            }
        case .media(let control):
            if MediaKeyController.send(control) {
                hud.showAction(title: control.label, corner: corner.rawValue, symbol: control.symbolName)
            } else {
                guideMissingAccessibility(for: control.label)
            }
        }
    }

    private func guideMissingAccessibility(for feature: String) {
        hud.showGuidance(
            title: "Enable Accessibility for \(feature)",
            detail: "Opening Privacy & Security → Accessibility…"
        )
        let now = Date()
        if now.timeIntervalSince(lastAutoPromptTime) >= 15 {
            lastAutoPromptTime = now
            openSettings()
            requestAccessibility()
        }
    }

    private func syncAccessibilityTap() {
        let axTrusted = EventSuppressor.isAXTrusted
        let canPost = EventSuppressor.canPostEvents

        // macOS caches CGPreflightPostEventAccess() per process; auto-relaunch once when AX flips on so PostEvent activates immediately.
        if axTrusted && !canPost && !launchedAfterAXRelaunch && !isRelaunching && Bundle.main.bundleURL.pathExtension == "app" {
            relaunchApp(reopenSettings: settingsController?.isVisible == true, markAutoRelaunch: true)
            return
        }

        let granted = axTrusted && canPost
        settingsController?.updateAccessibilityStatus(granted)
        if granted {
            let active = suppressor.isRunning || suppressor.start()
            accessibilityMenuItem?.title = active
                ? "Accessibility: Granted (cursor freeze active)"
                : "Accessibility: Granted (event tap unavailable)"
            accessibilityMenuItem?.isEnabled = !active
        } else {
            if suppressor.isRunning {
                suppressor.stop()
            }
            accessibilityMenuItem?.title = "Grant Accessibility (media keys & cursor freeze)…"
            accessibilityMenuItem?.isEnabled = true
        }
    }

    @objc private func handleSystemWake() {
        routerLock.withLock { $0.resetAll() }
        startTouchListening()
    }

    @objc private func toggleEnabled() {
        let nowEnabled = enabledLock.withLock { flag -> Bool in
            flag.toggle()
            return flag
        }
        enableMenuItem?.state = nowEnabled ? .on : .off
        if !nowEnabled {
            routerLock.withLock { $0.resetAll() }
            suppressor.updateSuppression(SuppressionState())
            statusItem?.button?.title = ""
        }
        statusItem?.button?.appearsDisabled = !nowEnabled
    }

    @objc private func openSettings() {
        let granted = EventSuppressor.hasAccessibilityPermission(prompt: false)
        settingsController?.show(currentConfig: config, accessibilityGranted: granted)
    }

    @objc private func toggleMonitor() {
        let enabled = debugMonitorLock.withLock { flag -> Bool in
            flag.toggle()
            return flag
        }
        monitorMenuItem?.state = enabled ? .on : .off
        if !enabled {
            statusItem?.button?.title = ""
        }
    }

    @objc private func requestAccessibility() {
        _ = EventSuppressor.hasAccessibilityPermission(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        syncAccessibilityTap()
    }

    @objc private func triggerCornerFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let corner = Corner(rawValue: raw),
              let action = config.cornerActions[corner] else { return }
        executeCornerAction(action, corner: corner)
    }

    @objc private func relaunchFromMenu() {
        relaunchApp(reopenSettings: settingsController?.isVisible == true, markAutoRelaunch: false)
    }

    private func relaunchApp(reopenSettings: Bool, markAutoRelaunch: Bool) {
        guard !isRelaunching else { return }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            hud.showGuidance(title: "Relaunch Required", detail: "Restart TrackTap from terminal to apply permissions.")
            return
        }
        isRelaunching = true

        let bundlePath = Bundle.main.bundlePath
        var launchArgs = ["--args"]
        if reopenSettings { launchArgs.append("--configure") }
        if markAutoRelaunch { launchArgs.append("--relaunched-for-ax") }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        var scriptArgs = ["-c", "sleep 0.35; app=\"$1\"; shift; /usr/bin/open -n \"$app\" \"$@\"", "_", bundlePath]
        if launchArgs.count > 1 {
            scriptArgs.append(contentsOf: launchArgs)
        }
        task.arguments = scriptArgs
        do {
            try task.run()
            NSApplication.shared.terminate(nil)
        } catch {
            isRelaunching = false
            hud.showGuidance(title: "Could Not Relaunch", detail: "Quit and reopen TrackTap manually.")
        }
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
