import AppKit
import Foundation

/// Compact translucent floating HUD so volume adjustments and corner app launches give instant feedback.
@MainActor
final class OverlayHUD {
    private let panel: NSPanel
    private let iconView: NSImageView
    private let titleLabel: NSTextField
    private let levelBar: NSProgressIndicator
    private var hideWorkItem: DispatchWorkItem?

    init() {
        let rect = NSRect(x: 0, y: 0, width: 196, height: 64)
        panel = NSPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let visualEffect = NSVisualEffectView(frame: rect)
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true

        iconView = NSImageView(frame: NSRect(x: 16, y: 20, width: 24, height: 24))
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        iconView.contentTintColor = .labelColor

        titleLabel = NSTextField(labelWithString: "")
        titleLabel.frame = NSRect(x: 48, y: 34, width: 132, height: 18)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        levelBar = NSProgressIndicator(frame: NSRect(x: 48, y: 16, width: 132, height: 10))
        levelBar.isIndeterminate = false
        levelBar.minValue = 0
        levelBar.maxValue = 1
        levelBar.controlSize = .small

        visualEffect.addSubview(iconView)
        visualEffect.addSubview(titleLabel)
        visualEffect.addSubview(levelBar)
        panel.contentView = visualEffect
    }

    func showVolume(_ volume: Float) {
        let pct = Int((volume * 100).rounded())
        let symbol: String
        if pct == 0 {
            symbol = "speaker.slash.fill"
        } else if pct < 34 {
            symbol = "speaker.wave.1.fill"
        } else if pct < 67 {
            symbol = "speaker.wave.2.fill"
        } else {
            symbol = "speaker.wave.3.fill"
        }
        showLevel(volume, title: "Volume \(pct)%", symbol: symbol, accessibility: "Volume")
    }

    func showBrightness(_ brightness: Float) {
        let pct = Int((brightness * 100).rounded())
        let symbol = pct < 50 ? "sun.min.fill" : "sun.max.fill"
        showLevel(brightness, title: "Brightness \(pct)%", symbol: symbol, accessibility: "Brightness")
    }

    private func showLevel(_ level: Float, title: String, symbol: String, accessibility: String) {
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)
        titleLabel.stringValue = title
        titleLabel.frame = NSRect(x: 48, y: 34, width: 132, height: 18)
        levelBar.isHidden = false
        levelBar.doubleValue = Double(level)
        present(duration: 0.9)
    }

    func showAction(title: String, corner: String, symbol: String = "app.badge.checkmark") {
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        titleLabel.stringValue = "\(corner) · \(title)"
        titleLabel.frame = NSRect(x: 48, y: 23, width: 132, height: 18)
        levelBar.isHidden = true
        present(duration: 0.75)
    }

    private func present(duration: TimeInterval) {
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = frame.midX - panel.frame.width / 2
            let y = frame.minY + 96
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                self.panel.animator().alphaValue = 0.0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.panel.orderOut(nil)
                }
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }
}
