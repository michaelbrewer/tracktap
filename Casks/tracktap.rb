cask "tracktap" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/michaelbrewer/tracktap/releases/download/v#{version}/TrackTap-#{version}.dmg"
  name "TrackTap"
  desc "Trackpad hot corners and edge slides for apps, media, and volume"
  homepage "https://github.com/michaelbrewer/tracktap"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "TrackTap.app"

  zap trash: "~/Library/Application Support/TrackTap"

  caveats <<~EOS
    Ad-hoc signed releases are quarantined by macOS Gatekeeper. Clear the
    quarantine flag before opening the app:
      xattr -dr com.apple.quarantine /Applications/TrackTap.app

    To freeze the cursor during edge swipes, send media keys, and swallow
    stray clicks on corner double-taps, grant Accessibility access in:
      System Settings → Privacy & Security → Accessibility → TrackTap
  EOS
end
