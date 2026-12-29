cask "disbar" do
  version "1.7.3"
  sha256 "864acf2d7d2f8ac5eef0667f0e56878490098491a00b963ff1acd22ef53295dc"

  url "https://github.com/stuible/disbar/releases/download/v#{version}/Disbar-#{version}.zip"
  name "Disbar"
  desc "Hides the macOS Protection Override Live Activity and menu bar icon"
  homepage "https://github.com/stuible/disbar"

  depends_on macos: :golden_gate
  depends_on arch: :arm64

  auto_updates true

  app "Disbar.app"

  uninstall quit:   "com.stuible.Disbar",
            script: {
              # Launch through LaunchServices so macOS checks Disbar's own file access, not
              # the terminal's. If the restore still fails, uninstall anyway; the saved originals
              # are kept for a reinstall's in-app Uninstall.
              executable:   "/usr/bin/open",
              args:         ["-W", "-n", "-a", "#{appdir}/Disbar.app", "--args", "--restore"],
              sudo:         false,
              must_succeed: false,
            }

  zap trash: [
    "~/Library/Preferences/com.stuible.Disbar.plist",
    "~/Library/Caches/com.stuible.Disbar",
    "~/Library/HTTPStorages/com.stuible.Disbar",
  ]
end
