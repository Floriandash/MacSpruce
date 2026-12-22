cask "macspruce" do
  version "1.0.0"
  sha256 "fbf6cb5f4c14f2361730be20624713793fef3fefba0346bbe8c110add9e4cbe5"

  url "https://github.com/Floriandash/MacSpruce/releases/download/v#{version}/MacSpruce-#{version}.zip"
  name "MacSpruce"
  desc "Utilitaire libre et gratuit : nettoyage, performances, protection, applications"
  homepage "https://github.com/Floriandash/MacSpruce"

  depends_on macos: :sonoma

  app "MacSpruce.app"

  # L'app n'est pas notariée (pas de compte développeur Apple) : on retire la quarantaine du téléchargement.
  postflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{appdir}}/MacSpruce.app"]
  end

  # « Quitter » laisse MacSpruce dans la barre des menus : TERM l'arrête vraiment avant une mise à jour.
  uninstall quit:       "io.github.floriandash.MacSpruce",
            signal:     [["TERM", "io.github.floriandash.MacSpruce"]],
            on_upgrade: :signal

  zap trash: [
    "~/Library/Application Support/MacSpruce",
    "~/Library/Preferences/io.github.floriandash.MacSpruce.plist",
  ]
end
