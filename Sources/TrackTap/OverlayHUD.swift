import AppKit
import Foundation

/// Compact translucent floating HUD so volume, brightness, corner actions, and permission guidance give instant feedback.
@MainActor
final class OverlayHUD {
    private let panel: NSPanel
    private let visualEffect: NSVisualEffectView
    private let iconView: NSImageView
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField
    private let levelBar: NSProgressIndicator
    private var hideWorkItem: DispatchWorkItem?
    private var presentationGeneration: UInt64 = 0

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

        visualEffect = NSVisualEffectView(frame: rect)
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.autoresizingMask = [.width, .height]

        iconView = NSImageView(frame: NSRect(x: 16, y: 20, width: 24, height: 24))
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        iconView.contentTintColor = .labelColor

        titleLabel = NSTextField(labelWithString: "")
        titleLabel.frame = NSRect(x: 48, y: 34, width: 132, height: 18)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.frame = NSRect(x: 48, y: 14, width: 204, height: 16)
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        levelBar = NSProgressIndicator(frame: NSRect(x: 48, y: 16, width: 132, height: 10))
        levelBar.isIndeterminate = false
        levelBar.minValue = 0
        levelBar.maxValue = 1
        levelBar.controlSize = .small

        visualEffect.addSubview(iconView)
        visualEffect.addSubview(titleLabel)
        visualEffect.addSubview(subtitleLabel)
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
        resizePanel(width: 196, height: 64)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: accessibility)
        iconView.contentTintColor = .labelColor
        titleLabel.stringValue = title
        titleLabel.frame = NSRect(x: 48, y: 34, width: 132, height: 18)
        subtitleLabel.isHidden = true
        levelBar.isHidden = false
        levelBar.doubleValue = Double(level)
        present(duration: 0.9)
    }

    func showAction(title: String, corner: String, symbol: String = "app.badge.checkmark") {
        let text = "\(corner) · \(title)"
        let width = fittedWidth(title: text, subtitle: nil, minWidth: 196, maxWidth: 340)
        resizePanel(width: width, height: 64)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        iconView.contentTintColor = .labelColor
        titleLabel.stringValue = text
        titleLabel.frame = NSRect(x: 48, y: 23, width: width - 64, height: 18)
        subtitleLabel.isHidden = true
        levelBar.isHidden = true
        present(duration: 0.75)
    }

    /// Wider 2-line HUD for permission guidance so instructions never truncate or vanish too quickly.
    func showGuidance(title: String, detail: String, symbol: String = "lock.shield.fill") {
        let width = fittedWidth(title: title, subtitle: detail, minWidth: 280, maxWidth: 400)
        resizePanel(width: width, height: 68)
        iconView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        iconView.contentTintColor = .systemOrange
        titleLabel.stringValue = title
        titleLabel.frame = NSRect(x: 48, y: 36, width: width - 64, height: 18)
        subtitleLabel.stringValue = detail
        subtitleLabel.frame = NSRect(x: 48, y: 15, width: width - 64, height: 16)
        subtitleLabel.isHidden = false
        levelBar.isHidden = true
        present(duration: 2.8)
    }

    private func fittedWidth(title: String, subtitle: String?, minWidth: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let titleW = (title as NSString).size(withAttributes: [.font: titleLabel.font as Any]).width
        let subW = subtitle.map { ($0 as NSString).size(withAttributes: [.font: subtitleLabel.font as Any]).width } ?? 0
        return min(max(ceil(max(titleW, subW)) + 68, minWidth), maxWidth)
    }

    private func resizePanel(width: CGFloat, height: CGFloat) {
        let size = NSSize(width: width, height: height)
        if panel.frame.size != size {
            panel.setContentSize(size)
            visualEffect.frame = NSRect(origin: .zero, size: size)
            iconView.frame = NSRect(x: 16, y: (height - 24) / 2, width: 24, height: 24)
        }
    }

    private func present(duration: TimeInterval) {
        presentationGeneration &+= 1
        let generation = presentationGeneration

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = frame.midX - panel.frame.width / 2
            let y = frame.minY + 96
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        // Cancel any in-flight fade-out animation before bringing the HUD back to full opacity.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            panel.animator().alphaValue = 1.0
        }
        panel.orderFrontRegardless()

        hideWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.presentationGeneration == generation else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self.panel.animator().alphaValue = 0.0
            } completionHandler: { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.presentationGeneration == generation else { return }
                    self.panel.orderOut(nil)
                }
            }
        }
        hideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }
}
