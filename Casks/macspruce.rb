cask "macspruce" do
  version "1.0.0"
  sha256 "7d317a97478ca7d721a7fb99016a5dfed3e16d99f67205c10b5a5f169d870f82"

  url "https://github.com/Floriandash/MacSpruce/releases/download/v#{version}/MacSpruce-#{version}.zip"
  name "MacSpruce"
  desc "Utilitaire Mac gratuit : nettoyage, performances, protection et applications"
  homepage "https://github.com/Floriandash/MacSpruce"

  depends_on macos: ">= :sonoma"

  app "MacSpruce.app"

  # L'app n'est pas notariée (pas de compte développeur Apple) : on retire la quarantaine du téléchargement.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MacSpruce.app"]
  end

  zap trash: [
    "~/Library/Application Support/MacSpruce",
    "~/Library/Preferences/io.github.floriandash.MacSpruce.plist",
  ]
end
