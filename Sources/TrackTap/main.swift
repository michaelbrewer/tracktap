import AppKit
import Foundation
import TrackTapCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config: TrackTapConfig
    private let engineLock: OSAllocatedUnfairLock<GestureEngine>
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

    override init() {
        let loaded = ConfigStore.load()
        self.config = loaded
        self.engineLock = OSAllocatedUnfairLock(initialState: GestureEngine(config: loaded))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsController = SettingsWindowController(config: config) { [weak self] updated in
            self?.applyConfig(updated)
        }
        setupMenuBar()
        startTouchListening()
        syncAccessibilityTap()

        // Restart multitouch listener after sleep/wake so trackpad frames don't stall
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )

        // Poll briefly so granting Accessibility in System Settings activates CGEventTap automatically
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.syncAccessibilityTap()
            }
        }

        if CommandLine.arguments.contains("--configure") {
            openSettings()
        }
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
        engineLock.withLock { $0.updateConfig(clamped) }
        suppressor.updateSuppression(SuppressionState())
        refreshConfigMenuItems()
        try? ConfigStore.save(clamped)
    }

    private func startTouchListening() {
        let engineLock = self.engineLock
        let enabledLock = self.enabledLock
        let debugMonitorLock = self.debugMonitorLock
        let suppressor = self.suppressor

        let count = bridge.start { [weak self] contacts, timestamp in
            guard enabledLock.withLock({ $0 }) else {
                suppressor.updateSuppression(SuppressionState())
                return
            }

            let (events, suppression) = engineLock.withLock { engine -> ([GestureEvent], SuppressionState) in
                let ev = engine.process(contacts: contacts, timestamp: timestamp)
                return (ev, engine.suppression)
            }

            suppressor.updateSuppression(suppression)

            let showDebug = debugMonitorLock.withLock { $0 }
            if !events.isEmpty || showDebug {
                let active = contacts.filter { $0.isActive }
                let debugText: String? = showDebug
                    ? active.first.map { String(format: " %dF %.2f,%.2f", active.count, $0.x, $0.y) } ?? ""
                    : nil

                Task { @MainActor [weak self] in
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
            } else {
                MediaKeyController.send(.mute)
                hud.showAction(title: MediaControl.mute.label, corner: corner.rawValue, symbol: MediaControl.mute.symbolName)
            }
        case .media(let control):
            MediaKeyController.send(control)
            hud.showAction(title: control.label, corner: corner.rawValue, symbol: control.symbolName)
        }
    }

    private func syncAccessibilityTap() {
        let granted = EventSuppressor.hasAccessibilityPermission(prompt: false)
        if granted {
            if !suppressor.isRunning {
                _ = suppressor.start()
            }
            accessibilityMenuItem?.title = "Accessibility: Granted (cursor freeze active)"
            accessibilityMenuItem?.isEnabled = false
        } else {
            accessibilityMenuItem?.title = "Grant Accessibility (freezes cursor on swipe)…"
            accessibilityMenuItem?.isEnabled = true
        }
    }

    @objc private func handleSystemWake() {
        engineLock.withLock { $0.reset() }
        startTouchListening()
    }

    @objc private func toggleEnabled() {
        let nowEnabled = enabledLock.withLock { flag -> Bool in
            flag.toggle()
            return flag
        }
        enableMenuItem?.state = nowEnabled ? .on : .off
        if !nowEnabled {
            engineLock.withLock { $0.reset() }
            suppressor.updateSuppression(SuppressionState())
            statusItem?.button?.title = ""
        }
        statusItem?.button?.appearsDisabled = !nowEnabled
    }

    @objc private func openSettings() {
        settingsController?.show(currentConfig: config)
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

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
