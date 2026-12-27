# TrackTap

**Turn the corners and edges of your Mac trackpad into instant app launchers, media keys, and smooth volume/brightness sliders.**

![TrackTap overview showing corner double-tap zones, left-edge brightness swipe, and right-edge volume swipe](https://cdn.jsdelivr.net/gh/michaelbrewer/tracktap@8391ab6/docs/screenshots/social-preview.png)

TrackTap is a tiny, offline, native Swift menu-bar utility with zero third-party dependencies.

### Settings & Floating HUD (Dark & Light Mode)

| Dark Mode (Settings + Volume HUD) | Light Mode (Settings + Brightness HUD) |
| :---: | :---: |
| ![TrackTap Settings in Dark Mode with Volume HUD](https://cdn.jsdelivr.net/gh/michaelbrewer/tracktap@8391ab6/docs/screenshots/settings-dark.png) | ![TrackTap Settings in Light Mode with Brightness HUD](https://cdn.jsdelivr.net/gh/michaelbrewer/tracktap@8391ab6/docs/screenshots/settings-light.png) |

## Features

- **4 Configurable Corner Hot Zones (`TL`, `TR`, `BL`, `BR`):** Double-tap any corner to launch/switch to an app (if already running, brings it straight to the front and reopens closed windows) **or** trigger system media controls (**Play / Pause**, **Next Track**, **Previous Track**, **Mute / Unmute**).
- **Right-Edge Vertical Swipe → System Volume:** Smooth continuous CoreAudio volume control with 5% haptic detents and a compact floating HUD.
- **Left-Edge Vertical Swipe → Screen Brightness:** Smooth continuous brightness control for built-in and Apple displays with 5% haptic detents and HUD.
- **Cursor Freeze & Palm Rejection:** Pins the cursor cleanly while sliding along an edge, resumes pointer movement immediately on lift, cancels edge swipes when dragging horizontally inward or using 2+ fingers, and filters resting palms by contact ellipse size and tap duration.
- **Live Configuration:** Click the menu-bar icon → **Configure…** (`⌘,`) to assign apps or media controls per corner, toggle edges, tune sensitivity/zone size, or edit `~/Library/Application Support/TrackTap/config.json`.

### Default Mappings

| Zone | Default Action |
| --- | --- |
| **TL** (Top-Left Double-Tap) | Antigravity |
| **TR** (Top-Right Double-Tap) | Music |
| **BL** (Bottom-Left Double-Tap) | Brave |
| **BR** (Bottom-Right Double-Tap) | WhatsApp |
| **Left Edge** (Vertical Swipe) | Screen Brightness |
| **Right Edge** (Vertical Swipe) | System Volume |

## Install

### Option 1 — Build from Source (Recommended)

Requires **macOS 14+** and **Xcode / Swift 6**.

```bash
git clone https://github.com/michaelbrewer/tracktap.git
cd tracktap
swift test
./scripts/build.sh --install
```

`build.sh` generates `Resources/AppIcon.icns` if needed, builds the release binary, signs with your local `Apple Development` or `Developer ID` cert (falling back to ad-hoc `-`), installs `/Applications/TrackTap.app`, and launches it into your menu bar.

### Option 2 — Homebrew Cask

```bash
brew tap michaelbrewer/tracktap https://github.com/michaelbrewer/tracktap
brew install --cask tracktap
xattr -dr com.apple.quarantine /Applications/TrackTap.app
```

### Option 3 — GitHub Releases DMG

Download `TrackTap-<version>.dmg` from Releases and drag **TrackTap.app** to `/Applications`. While release DMGs are ad-hoc signed, clear Gatekeeper quarantine once before launching:

```bash
xattr -dr com.apple.quarantine /Applications/TrackTap.app
```

## Permissions & Privacy

- **100% offline & zero telemetry:** TrackTap makes no network requests and stores only your JSON config in `~/Library/Application Support/TrackTap/config.json`.
- **No keystroke logging:** Accessibility permission (`System Settings → Privacy & Security → Accessibility`) is used strictly to run a tiny `CGEventTap` in [Sources/TrackTap/EventSuppressor.swift](Sources/TrackTap/EventSuppressor.swift) that swallows `mouseMoved` / `leftMouse*` events only during active edge swipes and corner double-taps, plus posting media key events (`Play/Pause`, `Next`, `Previous`). When you grant Accessibility in System Settings, TrackTap automatically relaunches once so macOS CoreGraphics picks up the new permission immediately.
- **Private macOS APIs:** Reading global raw trackpad contacts and built-in display brightness uses Apple's private `MultitouchSupport.framework` and `DisplayServices.framework` (loaded dynamically via `dlopen`). Because of this, TrackTap runs unsandboxed and cannot be distributed via the Mac App Store.

## Packaging & Release

```bash
# Native DMG + SHA-256
./scripts/build.sh --dmg

# Universal (arm64 + x86_64) signed & notarized DMG
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
./scripts/build.sh --universal --dmg
```

Tagging `v<version>` matching [VERSION](VERSION) triggers [.github/workflows/release.yml](.github/workflows/release.yml) to run tests, build a universal DMG, and publish a GitHub Release.

## Architecture

| Path | Role |
| --- | --- |
| `Sources/CMultitouch/` | Exact 96-byte C ABI layout for `MTTouch` |
| `Sources/TrackTapCore/` | Pure Swift gesture state machine, config, and `ConfigStore` (unit tested) |
| `Sources/TrackTap/` | Menu-bar app, `MultitouchBridge`, `EventSuppressor`, `SystemActions`, `OverlayHUD`, `SettingsWindow` |
| `scripts/make-icon.swift` | Generates multi-resolution `Resources/AppIcon.icns` |
| `scripts/build.sh` | Builds, signs, packages `.dmg` + `.sha256`, and installs `/Applications/TrackTap.app` |

## License

MIT — see [LICENSE](LICENSE).
