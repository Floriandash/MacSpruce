<p align="center">
  <img src="assets/app_icon.png" width="140" alt="Icône MacSpruce">
</p>

<h1 align="center">MacSpruce</h1>

<p align="center">
  <strong>L'utilitaire Mac libre et gratuit : nettoyage, protection, performances et applications.</strong><br>
  Une alternative à CleanMyMac, native, sans publicité, sans abonnement, sans compte, sans télémétrie.
</p>

<p align="center">
  <a href="https://github.com/Floriandash/MacSpruce/releases/latest"><img src="https://img.shields.io/github/v/release/Floriandash/MacSpruce?style=flat-square&label=version" alt="Dernière version"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-blue?style=flat-square" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-orange?style=flat-square" alt="Swift">
  <img src="https://img.shields.io/badge/t%C3%A9l%C3%A9m%C3%A9trie-aucune-brightgreen?style=flat-square" alt="Aucune télémétrie">
  <img src="https://img.shields.io/badge/prix-gratuit-brightgreen?style=flat-square" alt="Gratuit">
  <img src="https://img.shields.io/badge/licence-GPL--3.0-lightgrey?style=flat-square" alt="GPL-3.0">
</p>

<p align="center">
  <img src="assets/screenshots/entretien.png" width="49%" alt="Entretien intelligent">
  <img src="assets/screenshots/applications.png" width="49%" alt="Applications">
</p>

## Installer en une commande

```bash
brew tap Floriandash/macspruce https://github.com/Floriandash/MacSpruce && brew install --cask floriandash/macspruce/macspruce
```

Ou, sans Homebrew :

```bash
curl -fsSL https://raw.githubusercontent.com/Floriandash/MacSpruce/main/scripts/install.sh | bash
```

Dans les deux cas, **aucune alerte « développeur non identifié »** : MacSpruce s'installe et s'ouvre directement. Il suffit de macOS 14 ou plus : **aucun autre outil à installer** (ni Xcode, ni Homebrew pour le script).

> Si vous téléchargez le `.zip` à la main depuis la page [Releases](https://github.com/Floriandash/MacSpruce/releases), macOS affichera cette alerte : *Réglages Système › Confidentialité et sécurité › Ouvrir quand même*, une seule fois. Les deux commandes ci-dessus évitent cette étape.

Mise à jour : `brew upgrade --cask floriandash/macspruce/macspruce` (ou relancez le script). Désinstallation : `brew uninstall --cask --zap floriandash/macspruce/macspruce`.

## Pourquoi MacSpruce ?

- **Gratuit, vraiment** : pas d'abonnement, pas de version « pro », pas de publicité.
- **Aucune télémétrie** : aucune donnée d'usage n'est envoyée. Les accès réseau servent à télécharger l'antivirus et ses signatures (automatique), et aux actions que vous lancez (mises à jour, test de débit).
- **Sûr par conception** : une analyse ne modifie jamais rien, chaque élément est revérifié juste avant d'être supprimé, et vos fichiers personnels vont à la Corbeille (restaurables).
- **Natif et léger** : Swift et SwiftUI, clair et sombre, application de barre des menus.

## Fonctions

| | |
|---|---|
| 🧹 **Nettoyage** | Caches, journaux, fichiers temporaires, données de développement, dossiers de projets, pièces jointes Mail, Docker et simulateurs Xcode. |
| 🛡 **Protection** | Antivirus ClamAV (installé automatiquement, signatures à jour toutes seules), règles de scripts intégrées, quarantaine restaurable, état de Gatekeeper, SIP et XProtect, éléments d'arrière-plan suspects. |
| ⚡ **Performances** | Processeur, mémoire, réseau, batterie en direct, éléments d'ouverture, tâches de maintenance, quitter une application. |
| 📦 **Applications** | Désinstallation complète, résidus d'applications, mises à jour (Sparkle, App Store), applications inutilisées, allègement des binaires universels. |
| 🗂 **Fichiers** | Fichiers volumineux, anciens téléchargements, doublons, images similaires, carte du disque (Télescope), nettoyage iCloud Drive. |
| ✨ **Confort** | Entretien intelligent en un clic, barre des menus, surveillance du disque et de la batterie, menu clic droit dans le Finder, liens `macspruce://` pour Raccourcis, assistant IA Apple sur l'appareil. |

### Ce que MacSpruce supprime, et comment

| Type | Comportement |
|---|---|
| **Données non essentielles** (caches, journaux, temporaires, traces de navigateurs, restes d'applications) | Supprimées définitivement après confirmation (réglage désactivable : tout va alors à la Corbeille). |
| **Fichiers personnels** (téléchargements, gros fichiers, doublons, photos, pièces jointes) | Jamais automatique. Liste détaillée, rien de pré-coché, confirmation, puis **Corbeille** ; la Corbeille n'est jamais vidée par l'app. |

## Confiance et sécurité

- **Créé avec Claude Code** (Anthropic), relu et testé avec lui (plus de 100 tests automatiques) : aucune clé, aucun secret ni donnée personnelle dans le dépôt. Le code est entièrement public : vous pouvez le vérifier vous-même. Il n'a pas fait l'objet d'un audit externe indépendant.
- **Tout passe par un garde-fou** (`SafetyPolicy`) : chemins canoniques, liens symboliques résolus, système, Photos, Mail, trousseaux et Time Machine exclus.
- **Aucune analyse ne démarre toute seule** : vous lancez chacune d'un clic.
- **L'assistant d'administration** (facultatif) n'exécute qu'une liste fermée de commandes et refuse tout autre programme que MacSpruce.
- **Intégrité des téléchargements** : le script vérifie l'empreinte SHA-256 de l'archive avant d'installer ; Homebrew vérifie la même empreinte.
- **Limites honnêtes** : l'antivirus (ClamAV) détecte après coup, il ne bloque pas avant exécution ; MacSpruce complète les protections d'Apple (Gatekeeper, XProtect), il ne les remplace pas. L'app n'est pas notariée par Apple (pas de compte développeur payant).
- Signaler une faille : voir [SECURITY.md](SECURITY.md).

## Premier lancement

Certains éléments (Mail, Safari, caches protégés) exigent l'**accès complet au disque** : un guide s'affiche si besoin (*Réglages Système › Confidentialité et sécurité › Accès complet au disque*). Les autorisations restent valables d'une version à l'autre.

## Compiler depuis les sources (développeurs)

Seulement pour modifier le code : macOS 14+, Xcode (Swift 5.10 ou plus récent). Les utilisateurs n'en ont pas besoin.

```bash
git clone https://github.com/Floriandash/MacSpruce.git
cd MacSpruce
swift test
./scripts/build-app.sh && open build/MacSpruce.app
```

Pour garder les mêmes autorisations d'une compilation à l'autre, créez une fois un certificat local : `./scripts/setup-signing.sh`.

```
Sources/MacSpruceCore/   moteurs : analyse, nettoyage, ClamAV, sécurité, mises à jour
Sources/MacSpruce/       application SwiftUI (vues, modèles, design)
Sources/MacSpruceFinder/ extension du menu clic droit du Finder
Sources/MacSpruceHelper/ assistant d'administration (liste fermée de commandes)
Tests/MacSpruceCoreTests/
docs/TECHNIQUE.md        choix techniques
```

## Contribuer

Les contributions sont les bienvenues, par *fork* et *pull request* : rien n'est fusionné sans relecture du mainteneur et sans que les tests passent. Voir [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

[GNU GPL v3](LICENSE) (ou ultérieure) : utilisez, étudiez, modifiez et partagez ; les versions modifiées restent sous la même licence. ClamAV (GPLv2) est installé comme programme séparé, depuis le paquet officiel de Cisco.

Inspiré par l'expérience de CleanMyMac et par des projets libres comme [Mac Sai](https://github.com/iliyami/MacSai), Pearcleaner et Mole.
