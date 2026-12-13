# Remettre Al1ce debout

Script public de restauration d'Al1ce sur une machine neuve. **Aucun secret ici** :
le code seul, la sauvegarde reste dans le dépôt privé.

## Une ligne, sur la machine neuve (Ubuntu / Debian)

```bash
curl -fsSL https://raw.githubusercontent.com/jon120399/alice-demarrage/main/installer-alice.sh -o /tmp/alice.sh && bash /tmp/alice.sh
```

Le script :

1. vérifie `git` / `python3` et installe Hermes s'il est absent ;
2. récupère la sauvegarde privée — par `gh` (un code à valider depuis le téléphone)
   ou depuis un fichier `.bundle` ;
3. restaure `SOUL.md`, mémoires, compétences, plugins, scripts, tâches planifiées
   et configuration dans le dossier d'identité (`/opt/data` par défaut) ;
4. vérifie chaque fichier par empreinte sha256 contre `manifeste.json` ;
5. liste ce qui reste à faire à la main.

Sans accès GitHub (clé USB, sauvegarde hors ligne) :

```bash
bash installer-alice.sh --bundle /media/usb/alice-sauvegarde.bundle
```

Autres options : `--depot <clone existant>`, `--cible <dossier>`, `--test`
(répétition à blanc, sans sudo), `--force` (écrase une identité existante).

## Ce qui reste forcément manuel

Rien de tout cela n'est sauvegardé, volontairement — ce sont des secrets :

1. connexion du modèle : `hermes portal login` ;
2. valeurs masquées de la configuration (tableau de bord) ;
3. jetons dans le coffre : `hermes vault add` ;
4. fichiers de compte Google ;
5. rebranchement des canaux de messagerie.

## Vérifier

Un contrôle mensuel reclone le dépôt privé dans un dossier vierge et compare les
empreintes. Une restauration est réussie quand le script affiche
`N/N fichiers identiques` — pas quand il se termine sans erreur.
