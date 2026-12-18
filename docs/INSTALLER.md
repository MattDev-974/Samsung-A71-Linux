# Installateur

Trois scripts séparés :

```text
build.sh         compile le noyau, U-Boot et l'image SD
setup.sh         assistant setup-alpine + spécificités A71
flash-uboot.sh   flashe U-Boot sdboot sur BOOT
install.sh       menu vers les trois scripts
```

Détail complet : [`SCRIPTS.md`](SCRIPTS.md).

## `setup.sh`

```bash
sudo ./setup.sh
./setup.sh --plan
```

Le flux suit `setup-alpine` : keymap, hostname, réseau, DNS, mot de passe
root, timezone, NTP, utilisateur, SSH. Trois étapes sont spécifiques A71 :

1. réseau USB unique `usb0` ECM (`172.16.42.1/24`), DHCP et Internet
   optionnels ;
2. console série ACM `ttyGS0`, oui/non, avec `getty`/`login` ;
3. écriture de l'image SD et extension de `A71ROOT`.

Il utilise les artefacts décrits dans `out/a71-build.json` et refuse une image
dont le hash diffère. Il ne compile rien.

Les réponses non secrètes sont enregistrées dans `out/a71-answers.conf`.

## `flash-uboot.sh`

```bash
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
sudo ./flash-uboot.sh --image out/uboot/sdboot/boot-uboot-sdboot.img
```

Le téléphone doit être en Download mode. L'image est vérifiée par
`scripts/check-uboot-image.py` avant Heimdall. Sans `--boot-backup`, il faut
taper `SANS-SAUVEGARDE` en plus de `FLASH`.

## `install.sh`

```bash
./install.sh          # menu
./install.sh build    # build.sh
./install.sh setup    # setup.sh
./install.sh flash    # flash-uboot.sh
./install.sh all      # build puis setup
```

L'ancien chemin non interactif `./install.sh sd --device ...` reste
disponible pour les tests et la CI.

## Sécurité

- **Disque** : refuse un périphérique non amovible, en lecture seule, monté,
  utilisé en swap, ou portant le système hôte ; confirmation par saisie
  exacte du chemin.
- **Image** : vérifie la table de partition, le SHA-256 et le contenu
  (`/boot/Image-embedded`, `/boot/a71-headless.dtb`, `/etc/alpine-release`)
  avant le `dd`.
- **Écriture** : le début de la carte est relu et comparé au hash de l'image.
- **Rootfs** : `e2fsck`, montage rw, sauvegarde des fichiers modifiés,
  écriture puis `sync`, `e2fsck` final.
- **Root/SSH** : mot de passe root obligatoire ; SSH par clé par défaut ;
  mots de passe SSH explicitement activés seulement avec `--password-auth`.
- **Flash** : image validée, sauvegarde `BOOT` exigée, confirmation explicite.

## Codes de sortie

| Code | Sens |
|---|---|
| 0 | succès |
| 2 | usage / option invalide |
| 3 | garde-fou disque |
| 4 | image absente, invalide ou hash différent |
| 5 | écriture / relecture / redimensionnement |
| 6 | configuration du rootfs |
| 7 | flash U-Boot |

## Console

La console USB-C (`/dev/ttyACM0`) passe par `getty`/`login` : elle demande le
mot de passe root. Elle peut être désactivée à l'installation ; dans ce cas
seul SSH reste disponible.

## Migration

Depuis l'ancien chemin archivé, voir `INSTALLER-MIGRATION.md`.
