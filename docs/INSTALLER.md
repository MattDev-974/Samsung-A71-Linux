# Installateur

Il n'y a qu'un installateur : `install.sh`. Il délègue l'écriture et le flash
à `scripts/internal/`, qui partagent les garde-fous de
`scripts/lib/disk-guard.sh`.

## Modes

```bash
./install.sh                 # menu
./install.sh sd /dev/sdX     # écrire et configurer la carte
./install.sh flash           # flasher U-Boot sur BOOT
./install.sh all             # build.sh puis sd
```

Tout argument inconnu sort en code 2. Il n'y a plus de redirection vers un
ancien installateur.

## Sécurité

- **Disque** : refuse un périphérique non amovible, en lecture seule, monté,
  utilisé en swap, ou portant le système hôte ; confirmation par saisie
  exacte du chemin.
- **Image** : vérifie la table de partition et le SHA-256 avant écriture ; le
  contenu (`/boot/Image-embedded`, `/boot/a71-headless.dtb`,
  `/etc/alpine-release`) est validé avant le `dd`.
- **Écriture** : le début de la carte est relu et comparé au hash de l'image.
- **Rootfs** : `hostname`, fuseau, `authorized_keys` (sans doublon) et mot de
  passe root.
- **Flash** : image validée par `check-uboot-image.py`, sauvegarde de `BOOT`
  exigée, confirmation explicite.

Les codes de sortie sont documentés dans `docs/INSTALL.md`.

## Console

La console USB-C (`/dev/ttyACM0`) passe par `getty`/`login` : elle demande le
mot de passe root défini à l'installation. Voir `docs/SERVER.md`.

## Migration

Depuis l'ancien chemin (archivé), voir `docs/INSTALLER-MIGRATION.md`.
