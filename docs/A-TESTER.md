# À tester sur appareil

**Ces tests sont humains.** L'agent prépare la fiche et ne coche rien à la
place de Matt. Consigner chaque résultat dans `docs/TESTLOG.md` avec la date,
la carte SD utilisée et le SHA-256 de l'image.

## Prérequis

- une **autre carte SD** que celle de la baseline (16 Go minimum) ;
- un câble USB de données ;
- la sauvegarde de `BOOT` Android (voir `docs/FLASH-AND-ROLLBACK.md`) ;
- une image construite : `./build.sh` et `./build.sh --only heimdall` ;
- le téléphone en Download mode pour les flashs.

## T-A — Installation depuis zéro

Suivre uniquement `README.md` (clone → `./build.sh` → `./install.sh sd`).

Attendu : boot à froid, console ACM `login:`, SSH par clé.

## T-B — `--no-expand`

```bash
sudo ./install.sh sd /dev/sdX --no-expand --root-password
```

Attendu : la partition `A71ROOT` reste à 1 Gio, boot OK.

## T-C — Console ACM avec mot de passe

```bash
sudo ./install.sh sd /dev/sdX --root-password
```

Attendu :

- `/dev/ttyACM0` affiche `login:` ;
- mot de passe correct → shell root ;
- mauvais mot de passe → refus ;
- **aucun shell sans mot de passe**.

C'est un changement par rapport au journal du 2026-12-17 : le test doit être
refait.

## T-D — Flash en une passe

```bash
sudo ./install.sh sd /dev/sdX --root-password \
    --flash-sdboot --boot-backup ~/boot-backup.img
```

Attendu : installation puis flash sans commande supplémentaire.

## T-E — SD absente

Démarrer sans carte SD.

Attendu : repli fastboot (`18d1:4ee0`).

## T-F — SD présente, noyau absent

Supprimer `/boot/Image-embedded` de la carte, puis démarrer.

Attendu : repli fastboot, pas de boucle de redémarrage.

## T-G — 10 démarrages à froid

Attendu : 10/10 réussis.

## T-H — Rollback Android

```bash
sudo ./install.sh flash --image ~/boot-backup.img --boot-backup ~/boot-backup.img
# ou
sudo heimdall flash --BOOT ~/boot-backup.img
```

Attendu : Android redémarre. **Test bloquant pour la release**, pas pour le
merge du code.

## T-I — Reflasher `sdboot` après rollback

Attendu : retour à T-A.

## T-J — DTB d'en-tête depuis les sources

Construire un `boot.img` avec un DTB d'en-tête issu des sources (et non
`artifacts/android.dtb`), flasher.

Attendu : `sboot` l'accepte et U-Boot démarre.

Tant que T-J n'est pas passé, `artifacts/android.dtb` reste le seul binaire
versionné.

## T-K — Heimdall compilé par le projet

```bash
./build.sh --only heimdall
sudo ./install.sh flash --boot-backup ~/boot-backup.img
```

Attendu : flash complet sans interruption USB, avec
`build/tools/heimdall/bin/heimdall`.

## Résultats

| Test | Date | Résultat | Notes |
|---|---|---|---|
| T-A | | non testé | |
| T-B | | non testé | |
| T-C | | non testé | |
| T-D | | non testé | |
| T-E | | non testé | |
| T-F | | non testé | |
| T-G | | non testé | |
| T-H | | non testé | |
| T-I | | non testé | |
| T-J | | non testé | |
| T-K | | non testé | |
