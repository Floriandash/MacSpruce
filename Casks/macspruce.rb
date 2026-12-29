cask "macspruce" do
  version "1.0.0"
  sha256 "3bcf5b99385f1503f5577ea1ef2088a59d7870ac1663bf2b72b2514b24a7ec4e"

  url "https://github.com/Floriandash/MacSpruce/releases/download/v#{version}/MacSpruce-#{version}.zip"
  name "MacSpruce"
  desc "Utilitaire libre et gratuit : nettoyage, performances, protection, applications"
  homepage "https://github.com/Floriandash/MacSpruce"

  depends_on macos: :sonoma

  app "MacSpruce.app"

  # « Quitter » laisse MacSpruce dans la barre des menus : TERM l'arrête vraiment avant une mise à jour.
  uninstall quit:       "io.github.floriandash.MacSpruce",
            signal:     [["TERM", "io.github.floriandash.MacSpruce"]],
            on_upgrade: :signal

  zap trash: [
    "~/Library/Application Support/MacSpruce",
    "~/Library/Preferences/io.github.floriandash.MacSpruce.plist",
  ]
end
