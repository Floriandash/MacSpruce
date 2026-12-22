# Notes techniques

## Protection antivirus

- **Moteur : ClamAV**, programme séparé (GPLv2) : MacSpruce ne lie pas `libclamav`. Installé automatiquement au premier lancement depuis le paquet officiel de Cisco (signature et notarisation vérifiées, `ManagedTools`), dans `~/Library/Application Support/MacSpruce/tools`, sans droits administrateur ni Homebrew.
- Signatures dans `~/Library/Application Support/MacSpruce/clamav`, mises à jour automatiquement (au plus une fois par 24 h) par `freshclam`.
- `ClamAVScanner` / démon `clamd` privé : liens symboliques non suivis, dossier de quarantaine exclu, annulable.
- **Règles de scripts** (Swift, `ScriptRules.swift`) : six règles ciblées (téléchargement puis exécution, base64 exécuté, accès distant, fausse demande de mot de passe, désactivation de Gatekeeper, extraction du Trousseau).
- Quarantaine = **déplacement** (jamais suppression) vers un dossier privé 0700, restaurable sans écrasement.
- La surveillance par FSEvents détecte **après coup** ; MacSpruce n'utilise pas Endpoint Security et ne le promet pas. Aucun service payant ni VirusTotal.

## Suppression

`TrashService` est le seul code qui modifie le disque. Chaque élément est revalidé par `SafetyPolicy` juste avant l'action. Les données non essentielles (`TrashService.isDisposable` : caches, journaux, traces, restes d'applications hors conteneurs) sont supprimées définitivement après confirmation ; tout le reste va à la Corbeille.

## Assistant d'administration

Démon `SMAppService` (`MacSpruceHelper`) activé une seule fois par l'utilisateur (Réglages Système › Éléments de connexion). Liste fermée de commandes (`PrivilegedWhitelist`), connexions XPC acceptées uniquement depuis MacSpruce signé par le même certificat. Sans lui, repli sur l'invite d'administrateur de macOS.

## Distribution et signature

- `scripts/build-app.sh --zip` : app universelle (arm64 + x86_64), archive `.zip` et empreinte `.sha256`. Signature par le certificat local stable « MacSpruce Local Signing » (`scripts/setup-signing.sh`), pour que les autorisations macOS persistent entre les versions.
- Pas de compte Apple Developer : l'app n'est ni signée « Developer ID » ni notariée. Les installations par Homebrew (`Casks/macspruce.rb`) et par `scripts/install.sh` retirent l'attribut de quarantaine, donc pas d'alerte Gatekeeper. Un téléchargement manuel déclenche « développeur non identifié » (Ouvrir quand même).
- Publication : `./scripts/build-app.sh --zip` puis `gh release create vX.Y.Z build/MacSpruce-X.Y.Z.zip build/MacSpruce-X.Y.Z.zip.sha256`, ou lancement manuel de `.github/workflows/release.yml` sur un tag (exige les secrets de signature). Mettre à jour `version` et `sha256` de `Casks/macspruce.rb` à chaque version.
- Outils externes optionnels côté utilisateur : `lipo` (allègement des binaires universels) vient des « Outils de ligne de commande » d'Apple (`xcode-select --install`, sans Xcode) ; l'app l'indique si absent.

## Autorisations macOS

Demandées uniquement au moment de l'action concernée (textes explicatifs dans `Info.plist`). L'accès complet au disque sert à l'antivirus et à certaines pièces jointes Mail ; il est expliqué avant toute demande.
