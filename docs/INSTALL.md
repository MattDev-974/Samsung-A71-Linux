# Installer sur la carte SD

Point d'entrée unique : `./install.sh`. L'installation écrit
`work/sdcard/a71-sd.img` sur une carte **entièrement effacée**, étend la
partition `A71ROOT` à toute la carte, applique la configuration, et peut
flasher U-Boot.

## Avant de commencer

- construire l'image : `./build.sh` (compile aussi Heimdall) ;
- brancher la carte via un lecteur USB (pas un disque interne) ;
- vérifier le chemin avec `lsblk -o NAME,RM,TRAN,SIZE,MODEL` ;
- sauvegarder `BOOT` si tu vas flasher (voir `docs/FLASH-AND-ROLLBACK.md`).

## Menu

```bash
./install.sh
```

## Installer sur une carte

```bash
./install.sh sd --device /dev/sdX --dry-run
sudo ./install.sh sd --device /dev/sdX \
    --hostname a71 \
    --timezone Indian/Reunion \
    --ssh-key ~/.ssh/id_ed25519.pub \
    --root-password
```

Ou en positionnel :

```bash
sudo ./install.sh sd /dev/sdX
```

Le script demande de taper **exactement** le chemin du périphérique avant
d'effacer. `--yes` supprime cette seconde confirmation, jamais les
garde-fous.

### Options

| Option | Effet |
|---|---|
| `--device DEV` | carte SD (ou argument positionnel) |
| `--image FILE` | image disque (défaut `work/sdcard/a71-sd.img`) |
| `--hostname NAME` | nom d'hôte (défaut `a71`) |
| `--timezone TZ` | fuseau (défaut `UTC`) |
| `--ssh-key FILE` | clé publique root |
| `--root-password` | demande le mot de passe root (obligatoire en pratique) |
| `--root-password-file FILE` | mot de passe root non interactif |
| `--password-auth` | autorise SSH par mot de passe (déconseillé) |
| `--no-expand` | ne pas étendre `A71ROOT` |
| `--flash-sdboot` | flashe U-Boot après installation |
| `--boot-backup FILE` | sauvegarde de `BOOT` exigée avant le flash |
| `--verify-only` | vérifie image et cible, n'écrit rien |
| `--dry-run` | affiche les opérations, n'écrit rien |
| `--yes` | ne redemande pas le périphérique |

## Codes de sortie

| Code | Sens |
|---|---|
| 0 | succès |
| 2 | usage (option, nom d'hôte, fuseau) |
| 3 | garde-fou disque (non amovible, monté, disque système, swap) |
| 4 | image absente, invalide ou hash différent |
| 5 | écriture / relecture / redimensionnement |
| 6 | configuration du rootfs |
| 7 | flash U-Boot |

## Flasher U-Boot

```bash
sudo ./install.sh flash --boot-backup ~/boot-backup.img
```

Le téléphone doit être en Download mode (Volume Haut + Bas + USB). Sans
`--boot-backup`, le script exige une confirmation supplémentaire
`SANS-SAUVEGARDE`. Une image invalide est refusée avant tout appel à
Heimdall.

## Après l'installation

1. éjecter la carte, l'insérer dans le téléphone ;
2. démarrer à froid, USB débranché ;
3. brancher le câble : console `/dev/ttyACM0` à 115200 ;
4. se connecter : `ssh root@172.16.42.1` (clé) ou via la console (mot de passe).

Voir `docs/QUICKSTART.md` et `docs/TROUBLESHOOTING.md`.
