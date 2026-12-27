# AGENTS.md

Non-obvious macOS invariants and release rules for TrackTap. Check `Package.swift`, `README.md`, and `scripts/build.sh` for layout and build flags rather than duplicating them here.

## macOS Runtime Invariants

- **Keep `MTTouch` in C (`Sources/CMultitouch`).** Swift struct layout is not ABI-guaranteed to match Apple's private `MultitouchSupport.framework`; preserve the C definition and its 96-byte `MemoryLayout<MTTouch>.size` test.
- **Load private frameworks dynamically via `dlopen`.** `MultitouchSupport` and `DisplayServices` are loaded at runtime so TrackTap stays unsandboxed without hard-linking private binaries; keep `TrackTapCore` pure Swift with zero AppKit/private-API imports so unit tests stay deterministic.
- **Send media keys via `NSEvent.otherEvent(.systemDefined, subtype: 8)` + `CGEvent.post(tap: .cghidEventTap)`.** `MediaRemote.framework` (`MRMediaRemoteSendCommand`) is entitlement-blocked for third-party processes since macOS 15.4. Always pass `modifierFlags: []`, `timestamp: ProcessInfo.processInfo.systemUptime`, a brief (~15 ms) key-down → key-up gap, and gate on `CGPreflightPostEventAccess()`.
- **Pin the cursor explicitly during edge slides.** Returning `nil` for `.mouseMoved` in a `CGEventTap` drops events to apps while WindowServer still moves the visual pointer. Keep `CGWarpMouseCursorPosition` while sliding, and call `CGAssociateMouseAndMouseCursorPosition(1)` on release to flush macOS's 0.25 s post-warp input cooldown.
- **Expire post-tap click suppression by monotonic clock.** Multitouch callbacks stop once fingers lift; store an uptime deadline (`SuppressionState.suppressClicksUntil`) checked inside `EventSuppressor` instead of a bare boolean that can swallow external mouse clicks indefinitely.
- **Keep `OverlayHUD` generation-guarded.** Track a monotonic presentation generation so an in-flight fade-out completion never calls `orderOut(nil)` on a newer HUD.

## Permissions & Concurrency

- **Auto-relaunch once when Accessibility flips on.** `AXIsProcessTrusted()` updates live, while CoreGraphics caches `CGPreflightPostEventAccess()` for the lifetime of the process. Keep the one-shot `--relaunched-for-ax` guard and restrict self-relaunch to `.app` bundles (`Bundle.main.bundleURL.pathExtension == "app"`). On permission revocation, call `suppressor.stop()`.
- **Isolate multi-trackpad state and preserve FIFO order.** Route touch frames to a per-`deviceID` `GestureEngine` and dispatch events to the main thread with serial `DispatchQueue.main.async` (not unstructured `Task { @MainActor }`, which can reorder `*SwipeEnded` ahead of deltas).
- **Preserve user config on decode failure.** Decode `TrackTapConfig` with `decodeIfPresent` per-field defaults, clamp editable ranges in `clamped()`, and back up unreadable files to `config.json.corrupt` before falling back to defaults.

## Build, Signing & Release

- **Match signing to target.** Local `--install` signs with `Apple Development` (or `Developer ID Application`) so macOS keeps Accessibility grants across rebuilds. Public `--dmg` releases sign with `Developer ID Application` (when configured) or ad-hoc `-`, never a personal `Apple Development` cert.
- **Compile all 10 icon sizes via `iconutil`.** Generate `Resources/AppIcon.icns` from `Resources/AppIcon-1024.png` with `scripts/make-icon.swift` rather than `actool` (which omits sizes like `32x32@2x` needed by System Settings).
- **Keep `VERSION` as single source of truth.** Bump `VERSION` (stamped into `Info.plist` by `scripts/build.sh` and checked by `release.yml`), update `Casks/tracktap.rb` version + `sha256` from the published DMG, and verify `swift test`, `plutil -lint Resources/Info.plist`, and `brew style Casks/tracktap.rb` all pass before pushing a release tag.
- **GitHub Actions secrets gotcha.** Pass signing/notarization secrets via step `env:` and branch in shell rather than referencing `${{ secrets.* }}` inside step `if:` expressions.
- **Keep README screenshots reliable.** Commit PNGs under `docs/screenshots/` and reference them in `README.md` via commit-SHA-pinned `https://cdn.jsdelivr.net/gh/michaelbrewer/tracktap@<sha>/...` URLs (bump `@<sha>` whenever replacing an image) so README visuals survive `raw.githubusercontent.com` 503 blips.
