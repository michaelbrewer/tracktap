import AppKit
import Foundation
import SwiftUI
import TrackTapCore
import UniformTypeIdentifiers

@MainActor
final class SettingsModel: ObservableObject {
    @Published var config: TrackTapConfig
    private let onChange: (TrackTapConfig) -> Void

    init(config: TrackTapConfig, onChange: @escaping (TrackTapConfig) -> Void) {
        self.config = config
        self.onChange = onChange
    }

    func apply(_ mutate: (inout TrackTapConfig) -> Void) {
        var next = config
        mutate(&next)
        next = next.clamped()
        config = next
        onChange(next)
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
                            set: { enabled in model.apply { $0.leftEdgeBrightnessEnabled = enabled } }
                        )
                    )

                    Toggle(
                        "Right-Edge Vertical Swipe → Volume",
                        isOn: Binding(
                            get: { model.config.rightEdgeVolumeEnabled },
                            set: { enabled in model.apply { $0.rightEdgeVolumeEnabled = enabled } }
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
        .frame(width: 460)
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
        let path: String
        if !target.bundleID.isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) {
            path = url.path
        } else {
            path = target.appPath
        }
        return NSWorkspace.shared.icon(forFile: path)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model: SettingsModel

    init(config: TrackTapConfig, onChange: @escaping (TrackTapConfig) -> Void) {
        self.model = SettingsModel(config: config, onChange: onChange)
    }

    func show(currentConfig: TrackTapConfig) {
        model.config = currentConfig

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
