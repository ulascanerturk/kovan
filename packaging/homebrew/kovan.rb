cask "kovan" do
  version "0.2.0"
  sha256 "dff2fc5adb30b700f4660cb88f1a3d775449039617d9b007105e5134523f5377"

  url "https://github.com/ulascanerturk/kovan/releases/download/v#{version}/Kovan-#{version}.dmg"
  name "Kovan"
  desc "Terminal for running AI coding agents across accounts and models"
  homepage "https://github.com/ulascanerturk/kovan"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Kovan.app"

  zap trash: [
    "~/Library/Application Support/Kovan",
    "~/Library/Caches/app.kovan",
    "~/Library/HTTPStorages/app.kovan",
    "~/Library/Preferences/app.kovan.plist",
    "~/Library/Saved Application State/app.kovan.savedState",
  ]

  caveats <<~EOS
    Before uninstalling, remove your profiles in Kovan's Accounts window so that Kovan
    takes its hooks out of your agent CLIs. `brew uninstall --zap` keeps ~/.kovan
    (your agent accounts' directories) and Kovan's Keychain items.
  EOS
end
