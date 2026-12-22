cask "moorings" do
  # The app updates itself, so there is no version here to keep in step, and `brew upgrade` leaves
  # it alone.
  version :latest
  sha256 :no_check

  url "https://github.com/marckraw/moorings/releases/latest/download/Moorings.zip"
  name "Moorings"
  desc "Names with a padlock for the tools that run on localhost"
  homepage "https://github.com/marckraw/moorings"

  depends_on arch: :arm64
  depends_on macos: :sequoia

  app "Moorings.app"
  binary "#{appdir}/Moorings.app/Contents/Helpers/moorings"

  # The router and the trust go with `moorings uninstall`. Not from here: this runs on an upgrade
  # too, which would ask for the password again.
  uninstall quit: "dev.mrck.moorings"

  zap launchctl: [
        "dev.mrck.moorings.router",
        "dev.mrck.moorings.tool.*",
      ],
      trash:     [
        "~/Library/Application Support/Moorings",
        "~/Library/Caches/dev.mrck.moorings",
        "~/Library/Logs/Moorings",
        "~/Library/Logs/Moorings.log",
        "~/Library/Preferences/dev.mrck.moorings.plist",
      ]
end
