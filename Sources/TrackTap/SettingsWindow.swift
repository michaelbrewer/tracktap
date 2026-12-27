import AppKit
import Foundation
import SwiftUI
import TrackTapCore
import UniformTypeIdentifiers

@MainActor
final class SettingsModel: ObservableObject {
    @Published var config: TrackTapConfig
    @Published var accessibilityGranted: Bool
    private let onChange: (TrackTapConfig) -> Void
    private let onOpenAccessibility: () -> Void
    private let onRelaunch: () -> Void

    init(
        config: TrackTapConfig,
        accessibilityGranted: Bool,
        onChange: @escaping (TrackTapConfig) -> Void,
        onOpenAccessibility: @escaping () -> Void,
        onRelaunch: @escaping () -> Void
    ) {
        self.config = config
        self.accessibilityGranted = accessibilityGranted
        self.onChange = onChange
        self.onOpenAccessibility = onOpenAccessibility
        self.onRelaunch = onRelaunch
    }

    func apply(_ mutate: (inout TrackTapConfig) -> Void) {
        var next = config
        mutate(&next)
        next = next.clamped()
        config = next
        onChange(next)
    }

    func openAccessibilitySettings() {
        onOpenAccessibility()
    }

    func relaunchApp() {
        onRelaunch()
    }

    func pickApp(for corner: Corner) {
        let panel = NSOpenPanel()
        panel.title = "Choose App for \(corner.label) (\(corner.rawValue))"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let bundle = Bundle(url: url)
        let fallbackName = url.deletingPathExtension().lastPathComponent
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? fallbackName
        let bundleID = bundle?.bundleIdentifier ?? ""

        let target = AppTarget(name: displayName, bundleID: bundleID, appPath: url.path)
        apply { $0.cornerActions[corner] = .app(target) }
    }

    func setMedia(_ control: MediaControl, for corner: Corner) {
        apply { $0.cornerActions[corner] = .media(control) }
        // Play/Pause, Next, and Previous post HID events that macOS drops until Accessibility is enabled.
        if control != .mute && !accessibilityGranted {
            onOpenAccessibility()
        }
    }

    func setEdgeEnabled(left: Bool? = nil, right: Bool? = nil) {
        let turningOn = (left == true && !config.leftEdgeBrightnessEnabled)
            || (right == true && !config.rightEdgeVolumeEnabled)
        apply {
            if let left { $0.leftEdgeBrightnessEnabled = left }
            if let right { $0.rightEdgeVolumeEnabled = right }
        }
        if turningOn && !accessibilityGranted {
            onOpenAccessibility()
        }
    }

    func clearCorner(_ corner: Corner) {
        apply { $0.cornerActions.removeValue(forKey: corner) }
    }

    func resetDefaults() {
        let defaults = TrackTapConfig()
        config = defaults
        onChange(defaults)
    }

    func revealConfigFile() {
        let url = ConfigStore.defaultURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? ConfigStore.save(config, to: url)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.accessibilityGranted {
                accessibilityBanner
            }

            GroupBox("Corner Double-Tap Actions") {
                VStack(spacing: 8) {
                    ForEach(Corner.allCases, id: \.self) { corner in
                        cornerRow(corner)
                        if corner != Corner.allCases.last {
                            Divider()
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            GroupBox("Trackpad Edges & Zones") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(
                        "Left-Edge Vertical Swipe → Brightness",
                        isOn: Binding(
                            get: { model.config.leftEdgeBrightnessEnabled },
                            set: { enabled in model.setEdgeEnabled(left: enabled) }
                        )
                    )

                    Toggle(
                        "Right-Edge Vertical Swipe → Volume",
                        isOn: Binding(
                            get: { model.config.rightEdgeVolumeEnabled },
                            set: { enabled in model.setEdgeEnabled(right: enabled) }
                        )
                    )

                    let anyEdgeEnabled = model.config.leftEdgeBrightnessEnabled || model.config.rightEdgeVolumeEnabled

                    HStack {
                        Text("Edge Swipe Speed")
                            .frame(width: 118, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { Double(model.config.volumeSensitivity) },
                                set: { v in
                                    model.apply {
                                        $0.volumeSensitivity = Float(v)
                                        $0.brightnessSensitivity = Float(v)
                                    }
                                }
                            ),
                            in: 0.8...3.0
                        )
                        .disabled(!anyEdgeEnabled)
                        Text(String(format: "%.1f×", model.config.volumeSensitivity))
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }

                    HStack {
                        Text("Edge Strip Width")
                            .frame(width: 118, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { Double(1.0 - model.config.rightEdgeMinX) },
                                set: { width in
                                    model.apply {
                                        $0.leftEdgeMaxX = Float(width)
                                        $0.rightEdgeMinX = Float(1.0 - width)
                                    }
                                }
                            ),
                            in: 0.08...0.20
                        )
                        .disabled(!anyEdgeEnabled)
                        Text("\(Int(((1.0 - model.config.rightEdgeMinX) * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }

                    HStack {
                        Text("Corner Size")
                            .frame(width: 118, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { Double(model.config.cornerWidth) },
                                set: { v in
                                    model.apply {
                                        $0.cornerWidth = Float(v)
                                        $0.cornerHeight = min(Float(v) + 0.02, 0.35)
                                    }
                                }
                            ),
                            in: 0.12...0.30
                        )
                        Text("\(Int((model.config.cornerWidth * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .padding(.vertical, 4)
            }

            HStack {
                Button("Show config.json") {
                    model.revealConfigFile()
                }
                Spacer()
                Button("Reset Defaults") {
                    model.resetDefaults()
                }
            }
        }
        .padding(16)
        .frame(width: 468)
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.title3)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Accessibility Permission Required")
                        .font(.callout.weight(.semibold))
                    Text("Needed for media controls (Play/Pause, Next, Previous), freezing the cursor on edge swipes, and blocking stray corner clicks.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Enable TrackTap in Privacy & Security → Accessibility, then click Relaunch if macOS doesn't apply it automatically. (If an old entry is listed, remove it with − and re-add /Applications/TrackTap.app.)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Relaunch TrackTap") {
                    model.relaunchApp()
                }
                .controlSize(.small)
                Button("Open Accessibility Settings") {
                    model.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.orange.opacity(0.12))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.orange.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func cornerRow(_ corner: Corner) -> some View {
        let action = model.config.cornerActions[corner]
        HStack(spacing: 10) {
            Text(corner.rawValue)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .frame(width: 26, height: 22)
                .background(Color.secondary.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 5))

            Text(corner.label)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            switch action {
            case .app(let target):
                Image(nsImage: appIcon(for: target))
                    .resizable()
                    .frame(width: 20, height: 20)
                Text(target.name)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case .media(let control):
                Image(systemName: control.symbolName)
                    .frame(width: 20, height: 20)
                    .foregroundStyle(Color.accentColor)
                Text(control.label)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case nil:
                Text("Disabled")
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Menu("Set…") {
                Button("Choose App…") {
                    model.pickApp(for: corner)
                }
                Divider()
                ForEach(MediaControl.allCases, id: \.self) { control in
                    Button(control.label) {
                        model.setMedia(control, for: corner)
                    }
                }
                Divider()
                Button("Disable") {
                    model.clearCorner(corner)
                }
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func appIcon(for target: AppTarget) -> NSImage {
        let path = AppSwitcher.resolveAppURL(for: target)?.path ?? target.appPath
        return NSWorkspace.shared.icon(forFile: path)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: SettingsModel

    var isVisible: Bool {
        window?.isVisible == true
    }

    init(
        config: TrackTapConfig,
        accessibilityGranted: Bool,
        onChange: @escaping (TrackTapConfig) -> Void,
        onOpenAccessibility: @escaping () -> Void,
        onRelaunch: @escaping () -> Void
    ) {
        self.model = SettingsModel(
            config: config,
            accessibilityGranted: accessibilityGranted,
            onChange: onChange,
            onOpenAccessibility: onOpenAccessibility,
            onRelaunch: onRelaunch
        )
    }

    func updateAccessibilityStatus(_ granted: Bool) {
        if model.accessibilityGranted != granted {
            model.accessibilityGranted = granted
        }
    }

    func show(currentConfig: TrackTapConfig, accessibilityGranted: Bool) {
        model.config = currentConfig
        model.accessibilityGranted = accessibilityGranted

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(model: model))
        let win = NSWindow(contentViewController: hosting)
        win.title = "TrackTap Settings"
        win.styleMask = [.titled, .closable]
        win.isReleasedWhenClosed = false
        win.center()
        self.window = win

        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        win.orderFrontRegardless()
    }
}
