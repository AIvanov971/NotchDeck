# Homebrew cask for NotchDeck. Lives in the tap repository AIvanov971/homebrew-tap as
# Casks/notchdeck.rb; .github/workflows/distribute.yml updates version and sha256 there
# when a release is published. Install with (Homebrew 7 asks you to trust a tap first):
#   brew trust aivanov971/tap && brew install --cask aivanov971/tap/notchdeck
cask "notchdeck" do
  version "0.3.0"
  sha256 "ad9acd8d3cab65f2d2c025ef9d9beee703620a53dc60fde29e4d3169f91c7f00"

  url "https://github.com/AIvanov971/NotchDeck/releases/download/v#{version}/NotchDeck-macOS-v#{version}.zip"
  name "NotchDeck"
  desc "Open-source home for the MacBook notch: music, calendar, shelf, timer, macros"
  homepage "https://github.com/AIvanov971/NotchDeck"

  livecheck do
    url "https://aivanov971.github.io/NotchDeck/appcast.xml"
    # The feed's items carry "0.3.0" and build "30099"; compare the short version.
    strategy :sparkle, &:short_version
  end

  # The app updates itself (Sparkle).
  auto_updates true
  depends_on macos: :sonoma

  app "NotchDeck.app"

  uninstall quit: "io.github.notchdeck.NotchDeck"

  zap trash: [
    "~/Library/Application Support/NotchDeck",
    "~/Library/Caches/io.github.notchdeck.NotchDeck",
    "~/Library/HTTPStorages/io.github.notchdeck.NotchDeck",
    "~/Library/Preferences/io.github.notchdeck.NotchDeck.plist",
  ]

  caveats <<~EOS
    NotchDeck isn't notarized by Apple yet. The first time you open it, go to
    System Settings → Privacy & Security and click Open Anyway.
  EOS
end
