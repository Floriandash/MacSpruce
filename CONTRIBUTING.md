# Contribuer à MacSpruce

Merci de votre aide ! MacSpruce touche à des fichiers de l'utilisateur : la prudence prime sur la rapidité.

## Comment ça marche sur GitHub

Personne d'autre que le mainteneur ne peut modifier le dépôt directement. Vous proposez, le mainteneur relit et décide :

1. **Forkez** le dépôt (bouton « Fork »), puis clonez *votre* copie.
2. Créez une **branche** (`git checkout -b ma-correction`).
3. Faites vos changements, gardez `swift test` au vert.
4. **Poussez** sur votre fork et ouvrez une **pull request**. Les tests tournent automatiquement ; la PR n'est fusionnée qu'après relecture du mainteneur.

Un contrôle automatique cherche aussi les secrets et signale les zones sensibles. Il ne garantit pas qu'une contribution est sûre : la décision reste au mainteneur, quelle que soit l'expérience de l'auteur.

## Règles

- **Sécurité des données d'abord.** Toute suppression passe par `TrashService` et `SafetyPolicy` (Sources/MacSpruceCore). N'ajoutez jamais de suppression directe ailleurs. Le non essentiel (caches, traces) peut être supprimé après confirmation ; les fichiers personnels vont à la Corbeille.
- **Aucune analyse ne démarre toute seule** : toujours sur clic de l'utilisateur.
- **Pas de télémétrie, pas de compte, pas de service payant.**
- **Dites la vérité** : une fonction n'est annoncée que si elle est implémentée et vérifiée. Sinon, « En développement ».
- **Pas de secrets** (clés, jetons, e-mails personnels) dans le code, les tests ni l'historique.
- Ajoutez un test pour tout comportement de sécurité ou de suppression.
- Les composants externes (ClamAV…) restent des programmes séparés, avec leur licence.

## Compiler et tester

```bash
swift test
./scripts/build-app.sh && open build/MacSpruce.app
```

Prérequis : macOS 14+, Xcode (Swift 5.10+). Le projet est sous licence GPL-3.0 : vos contributions le sont aussi.
