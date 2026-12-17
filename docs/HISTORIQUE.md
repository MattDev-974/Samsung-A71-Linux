# Historique : abandon de l'ancien chargeur

## Pourquoi

Le premier chemin de boot utilisait un chargeur minimal (uniLoader) dont le
rôle était de charger le noyau depuis la partition `BOOT`. Il ne fournissait
ni pilote MMC complet, ni système de fichiers : impossible de lire une carte
SD de façon fiable, et le noyau se figeait après le saut (voir
`docs/DECOUVERTES.md`, D-019 et les entrées de `docs/TESTLOG.md`).

U-Boot `sdboot` résout le problème :

- pilote MMC et lecture ext4 natifs ;
- boot automatique de `/boot/Image-embedded` et `/boot/a71-headless.dtb` ;
- repli fastboot si la carte ou le noyau manque ;
- console USB (`oem console`) et fastboot pour le diagnostic.

Le 2026-12-17, le boot à froid du rootfs Alpine 3.22.8 a été validé sur
SM-A715F : console ACM, `usb0`/`usb1`, réseau et SSH.

## Où retrouver l'ancien code

| Réf | Contenu |
|---|---|
| branche `archive/main-uniloader` | dernier `main` de l'ancien chemin (`d599476`) |
| tag `v0.1-uniloader` | même commit |
| `docs/DECOUVERTES.md` | journal des découvertes matérielles (conservé) |
| `docs/PROVENANCE.md` | provenance des sources historiques |
| `docs/AUDIT.md` | audit de l'ancien dépôt (contexte) |

L'ancien historique Git n'est **jamais réécrit** : aucune réécriture, aucun
squash de `main`.

## Ce qui a été retiré du chemin actif

- `installer.py`, `scripts/a71-install.sh`, `scripts/a71-setup.sh` ;
- la chaîne `build-uniloader.sh` / `build-boot.sh` / `build-rootfs.sh` ;
- le format `A71BOOT` et `bootloader/` ;
- les binaires `dist/boot.img`, `dist/a71-base.tar.gz`, le cache minirootfs ;
- les documents actifs du chemin historique.

Le seul binaire encore versionné est `artifacts/android.dtb`, exigé dans
l'en-tête `boot.img` par `sboot`, jusqu'au test T-J (`docs/A-TESTER.md`).

## Références actuelles

- `docs/UBOOT-PORT.md` : port U-Boot, variantes et invariants ;
- `docs/UBOOT-FIRST-FLASH.md` : premier flash et diagnostic ;
- `docs/BASELINE-2026-12-17.md` : référence connue bonne.
