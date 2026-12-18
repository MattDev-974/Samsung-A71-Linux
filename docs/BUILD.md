# Construire les images

Tout passe par `./build.sh`. Aucun autre script n'est nécessaire pour un
build complet ; les briques sont dans `scripts/` et `scripts/internal/`.

## Dépendances

```bash
sudo ./build.sh --install-deps          # apt / dnf / pacman
./build.sh --install-deps --local-deps  # fdisk + kmod sans root (Debian/Ubuntu)
./build.sh --no-deps                    # ne pas vérifier
```

Outils requis : `bash awk sed grep tar gzip xz git make gcc bison flex bc xxd
cpio curl python3 perl file openssl sha256sum e2fsprogs fdisk sfdisk kmod
rsync dtc cmake pkg-config g++ libusb-1.0` (les trois derniers pour Heimdall).

## Commandes

```bash
./build.sh all                # tout, en réutilisant l'existant
./build.sh kernel             # deps, fetch, toolchain, noyau + modules
./build.sh uboot              # deps, fetch, toolchain, U-Boot sdboot
./build.sh image              # chaîne complète jusqu'à l'image SD
./build.sh deps               # vérification des dépendances hôte
./build.sh fetch              # sources épinglées + toolchain
./build.sh --force            # tout reconstruire
./build.sh --from rootfs      # reprendre à une étape
./build.sh --to rootfs        # s'arrêter après une étape
./build.sh --only sd --force  # une seule étape
./build.sh --dry-run          # afficher les commandes
```

Les raccourcis sont exclusifs avec `--from/--to/--only`.

Étapes : `deps fetch toolchain minirootfs apkbootstrap kernel base modules
rootfs initramfs image dtb uboot heimdall finalize ext4 sd`.

Le build ne monte rien, ne flashe rien et ne demande pas `sudo`, sauf
`--install-deps`.

## Sorties

```text
out/Image-embedded                      noyau + initramfs intégré
out/a71-headless.dtb                    DTB headless
out/uboot/sdboot/boot-uboot-sdboot.img   image BOOT U-Boot
build/tools/heimdall/bin/heimdall       Heimdall compilé (flash)
work/sdcard/A71ROOT.ext4                rootfs ext4
work/sdcard/a71-sd.img                  image SD complète
out/BUILDINFO.txt                       versions + hashes
out/a71-build.json                      manifeste (setup.sh, flash-uboot.sh)
```

`out/a71-build.json` contient les chemins, tailles et SHA-256 des artefacts
disponibles, ainsi que les commits noyau/U-Boot et l'epoch. `setup.sh` refuse
une image qui ne correspond pas au manifeste.

## Sources et intégrité

**OpenSSL hôte** : `build.sh` affiche la version à l'étape 1. OpenSSL 3.x
utilise l'API ENGINE historique ; OpenSSL 4.x (CachyOS/Arch, Fedora récent)
n'a plus cette API, et le patch `uboot/patches/0003` compile les outils hôte
U-Boot sans ENGINE. Le binaire cible `u-boot.bin` n'est pas modifié.

Les sources ne sont pas vendorées : `fetch-sources.sh` clone le noyau et
U-Boot aux commits de `manifest.yaml`. La toolchain Bootlin et le minirootfs
Alpine sont vérifiés par SHA-256. Les paquets de la base sont verrouillés par
version dans `configs/alpine-packages.lock`.

Les limites de reproductibilité (hash bit-à-bit, horodatages ext4) sont
décrites dans `docs/REPRODUCIBILITY.md`.

## En cas d'échec

Chaque étape est indépendante et peut être relancée :

```bash
./build.sh --only kernel --force
./build.sh --only rootfs --force
./build.sh --from finalize
```

Les journaux sont dans `work/` et `out/`. Voir `docs/TROUBLESHOOTING.md`.
