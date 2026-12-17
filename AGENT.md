# AGENT.md — état du chantier « chargeur de disque »

**Dernière mise à jour :** 2026-12-14
**Branche de travail :** `feature/disk-bootloader`
**PR :** draft #6 — https://github.com/MattDev-974/Samsung-A71-Linux/pull/6
**Règle :** tout le travail reste sur cette branche. Ne pas merger sur `main`,
ne pas modifier `dist/`, ne flasher aucun appareil sans procédure de rollback.

## 1. Objectif

Remplacer le noyau embarqué dans `boot.img` par un chargeur de disque
capable de lire le noyau, le DTB et l'initramfs sur la carte SD, pour un
serveur headless (écran cassé).

Décision : **U-Boot**. Il possède déjà les pilotes bare-metal sm7150
(MMC/SDHCI v5, GCC, pinctrl, RPMh, FAT) et une console USB/fastboot adaptée
au headless.

## 2. État actuel

| Élément | État |
|---|---|
| Audit / docs de base | fait, sur `main` |
| Garde-fous disque | fait, testés, sur `main` |
| Format A71BOOT + packer Python | fait |
| Lecteur C A71BOOT + SHA-256 | fait, testé sur hôte |
| Données DTS carte SD | extraites et documentées |
| U-Boot sm7150 : build | **OK hors appareil** |
| `boot.img` U-Boot candidat | **assemblé, validé, non flashé** |
| Overlay DTB A71 (USB, SD) | **appliqué et vérifié** |
| Mémoire U-Boot | **validée** : `safe` deux banques (bdinfo 5,95 Gio) ; `debug`/`base` : SMEM |
| Environnement headless (fastboot au boot) | **ajouté** |
| Validateur d'image avant flash | **ajouté, testé** |
| Outil de diagnostic fastboot | **ajouté** |
| Premier contact USB réel | **validé** (`18d1:4ee0`, 2026-12-17) |
| `oem console` fiable | **validé le 2026-12-17** (`OKAY`, plus de flood) |
| `uboot-diag.sh` | **corrigé** : `fastboot oem "run:<cmd>"` en deux arguments |
| Pinctrl carte SD | **erreur de boot disparue ; carte SD à tester** |
| Carte SD | **validée** : SA32G, 28,9 Gio, 50 MHz, 4-bit |
| Procédure premier flash + rollback | **écrite** (`docs/UBOOT-FIRST-FLASH.md`) |
| Noyau propre (sans uniLoader) | **construit** (`out/Image`, 6.18.0-rc1-a71+) |
| Image de test RAM propre | **artefacts écran** (DRM_MSM absent, D-029) |
| Variante headless | **prête** (`boot-linux-headless-test.img`) |
| Noyau config dist | **construit** (écran + PHY USB en dur) |
| Rootfs 3.22.8 + image SD | **reconstruits, modes 0755** (`work/sdcard/a71-sd.img`) |
| Boot à froid sdboot | **validé** (ACM + usb0/usb1) |
| Installateur SD générique | **ajouté** (`a71-disk-install.sh`) |
| Build depuis zéro | **orchestrateur** (`build-all.sh`) |
| Images display/headless-dist | **prêtes**, test appareil à faire |
| Panic rootfs | **initramfs corrigé** : scan de tous les `mmcblk*` |
| Kernel + initramfs intégré | **construit** (`out/Image-embedded`) |
| Images embedded display/headless | **prêtes**, test appareil à faire |
| Debug ACM (shell USB avant rootfs) | **prêt** (`boot-linux-acm-debug.img`) |
| Board port A71 complet | **partiel : à valider sur appareil** |
| Test appareil | **impossible pour l'instant** |
| CI | verte sur la branche |

### Contrat Android conservé

- header v2, page 4096 ;
- `kernel` = `u-boot.bin` (U-Boot + DTB mainline A71 ajouté) ;
- `ramdisk` = cpio.gz vide ;
- `dtb` = `artifacts/android.dtb` (Android/Lineage), **jamais** le DTB mainline ;
- offsets `0x8000`, `0x1000000`, `0x100`, `0x1f00000` ;
- `cmdline=console=tty0`, `name=a71`, 64 Mio, pas d'AVB.

### Deux DTB

- **Android/Lineage** : dans l'en-tête `boot.img`, pour `sboot` uniquement.
- **Mainline A71** : ajouté à `u-boot.bin`, utilisé par U-Boot.
  `board_fdt_blob_setup()` préfère le DTB interne ; le DTB Android n'est lu
  que si l'interne est invalide.
- **Mémoire** : deux stratégies (D-021).
  `safe` reprend les deux banques du DTB uniLoader (`0x8000_0000` + 2 Gio,
  `0x1_0000_0000` + ~3,95 Gio, ~5,95 Gio au total, carte 6 Gio).
  `debug` et `base` laissent `/memory` vide → U-Boot lit SMEM (`dram.c`).
  Le DTB Android a aussi un `/memory` vide : il ne peut pas servir de source.
  Ne jamais remplacer les deux banques par une seule plage.

### Comparaison DTB (D-020)

Le DTB d'uniLoader (88 332 o, `1a06b9e4…`) est une version **patchée** :
mémoire en deux plages, SD `no-1-8-v`/50 MHz, USB `peripheral`, DSI/Wi-Fi
actifs. U-Boot est construit en trois variantes :

- `base` : DTB mainline brut (91 896 o), mémoire 0 (SMEM), USB `otg`, SD
  mainline ; environnement qcom-phone d'origine (référence) ;
- `debug` : USB `peripheral` seulement (91 848 o) ; `/memory` vide → SMEM ;
  fastboot USB au boot ; **contrôle de la carte réelle** ;
- `safe` : mémoire uniLoader (deux banques, ~5,95 Gio) + USB + SD
  `no-1-8-v`/50 MHz (91 912 o) ; fastboot USB au boot ; premier contact ;
- `sdboot` : même DTB que `safe` ; boot automatique depuis
  `/boot/Image-embedded` + `/boot/a71-headless.dtb`, fallback fastboot.

L'overlay est dans `uboot/dts/a71-uboot-debug.dtsi` et
`uboot/dts/a71-uboot-safe.dtsi`. DSI/Wi-Fi restent désactivés (headless).

Le patch source d'origine (fait avec une autre IA) n'est pas dans le dépôt.
Le diff sémantique a récupéré les correctifs critiques ; si le patch original
est retrouvé, le comparer à `uboot/dts/a71-uboot-debug.dtsi` + `uboot/dts/a71-uboot-safe.dtsi` avant de continuer.

## 3. Fichiers importants

```text
docs/DISK-BOOTLOADER.md        étude option C
docs/DISK-BOOTLOADER-HW.md     données DTS carte SD
docs/UBOOT-PORT.md             architecture U-Boot + contrat Android
docs/DECOUVERTES.md            journal D-001…D-024
docs/UBOOT-FIRST-FLASH.md     premier flash, interprétation, rollback
docs/A-TESTER.md               procédures appareil (T1…T12)

scripts/build-uboot.sh         build U-Boot + boot.img candidat
scripts/check-uboot-image.py   validateur image avant flash
scripts/uboot-diag.sh          logs fastboot + diagnostics lecture seule
scripts/extract-linux-boot.py  extrait Image + DTB + initramfs de dist
scripts/fetch-sources.sh       clone kernel/U-Boot aux commits épinglés
scripts/build-kernel.sh        noyau épinglé → out/Image + out/dtb
uboot/configs/a71.config       fragment de config
uboot/env/a71-fastboot.env     env headless (fastboot au boot)
uboot/patches/                 patches U-Boot (DWC3, D-025)
uboot/dts/a71-uboot-debug.dtsi console USB minimale
uboot/dts/a71-uboot-safe.dtsi  USB + carte SD
scripts/collect-sd-hardware.sh collecte lecture seule sur téléphone

bootloader/common/             lecteur A71BOOT + SHA-256 bare-metal
bootloader/host/               testeur hôte
scripts/a71boot-pack.py        packer du format A71BOOT
tests/disk-bootloader/         tests packer
tests/uboot/                   tests du validateur d'image
```

## 4. Commandes utiles

```bash
# tests généraux
bash tests/installer/run-tests.sh
bash tests/hardening/run-tests.sh
shellcheck -x scripts/*.sh install.sh build.sh

# sources amont (kernel + U-Boot), non vendorees
./scripts/fetch-sources.sh --all
./scripts/fetch-sources.sh --check

# noyau (config A71 connue bonne par défaut)
./scripts/build-kernel.sh

# noyau avec initramfs intégré
A71_INITRAMFS_DIR=build/initramfs-root ./scripts/build-kernel.sh

# build U-Boot + boot.img candidat (safe par défaut)
CROSS_COMPILE=/chemin/aarch64-buildroot-linux-gnu- ./scripts/build-uboot.sh

# variantes
A71_UBOOT_VARIANT=base  CROSS_COMPILE=… ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=debug CROSS_COMPILE=… ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=safe   CROSS_COMPILE=… ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=sdboot CROSS_COMPILE=… ./scripts/build-uboot.sh

# validation avant flash
python3 scripts/check-uboot-image.py \
    --image out/uboot/safe/boot-uboot-safe-UNTESTED.img --variant safe

# diagnostics une fois l'appareil en fastboot U-Boot
./scripts/uboot-diag.sh

# sorties
out/uboot/<variante>/boot-uboot-<variante>-UNTESTED.img
out/uboot/<variante>/SHA256SUMS
out/uboot/<variante>/UNTESTED.txt
out/uboot/<variante>/check.txt
out/uboot/<variante>/header.txt

# tests
bash tests/uboot/run-tests.sh
make -C bootloader/host test
```

Dépendances hôte du build U-Boot : `git make gzip curl python3 bison flex xxd`
+ toolchain Bootlin épinglée (ou `CROSS_COMPILE`). Les outils EFI capsule sont
désactivés (`uboot/configs/a71.config`) pour éviter `gnutls`.

## 5. État du build U-Boot (hors appareil)

- U-Boot : commit `496cb67596cf83a0c75a9ccf138c6fb4069c730f` ;
- Linux DTS : commit `5d80fcdbbb3fbf399d3db66b0f14497d11c9489a` ;
- toolchain : Bootlin `aarch64--glibc--stable-2024.05-1`, SHA-256 vérifié ;
- config : `qcom_defconfig` + `qcom-phone.config` + `a71.config` ;
- résultat : `u-boot.bin` ≈ 1,64 Mio, DTB A71 ≈ 91,9 Kio ;
- `boot.img` candidat : 64 Mio, header v2, kernel U-Boot, DTB Android,
  ramdisk vide ;
- variantes `base` / `debug` / `safe` reconstruites et validées par
  `check-uboot-image.py` ;
- `debug` et `safe` embarquent `uboot/env/a71-fastboot.env` :
  `preboot` vide, `bootcmd=run fastboot`, deux boutons de menu ;
- premier contact USB validé le 2026-12-17 (`18d1:4ee0`) ;
- `fastboot oem console` cassé par le flood DWC3 : patch
  `uboot/patches/0001-dwc3-...` + buffer console 64 Kio (D-025) ;
- pinctrl SM7150 : `pin_count` à 127 pour inclure `sdc2_data`
  (`uboot/patches/0002-...`, D-026) ;
- image `safe` reconstruite (`e88fbb10…`), à reflasher. **Le reste des
  diagnostics appareil reste à faire.**

Le hash du `boot.img` dépend de la date de compilation U-Boot et de la
toolchain. Il est recalculé à chaque build.

## 6. Étapes à venir

### Étape 1 — Board port A71 (hors appareil) — fait au maximum

- [x] DTS U-Boot : `simplefb` en `0x9c000000`, réservations mémoire présentes ;
- [x] USB DWC3 + QUSB2 PHY + gadget fastboot : `CONFIG_*`, clocks et gates
  sm7150 vérifiés ; PHY USB3/DP retiré car sans driver U-Boot (D-023) ;
- [x] boutons : Volume Down (PMIC `resin`) et Volume Up (GPIO), tous deux
  ajoutés comme entrée de menu ;
- [x] SD : SDHC2, GCC SDCC2, RPMh PM6150L LDO6/LDO9, GPIO 69 présents ;
- [x] `CONFIG_PANIC_HANG`, `CONFIG_CONSOLE_RECORD`, `oem console`,
  `oem run` présents ;
- [x] mémoire : `safe` reprend les deux banques uniLoader ; `debug`/`base`
      lisent SMEM ;
- [ ] reste à confirmer sur appareil : les deux stratégies mémoire, USB
      gadget, boutons, simplefb.

Critère : build reproductible, binaire ARM64, en-tête `boot.img` conforme,
aucun changement de `dist/`.

### Étape 2 — Premier flash (quand disponible)

Procédure complète : `docs/UBOOT-FIRST-FLASH.md`. Résumé :

- [ ] sauvegarder la partition `BOOT` actuelle (root/TWRP/heimdall dump) et
  vérifier son SHA-256 ; garder deux copies ;
- [ ] valider `safe` avec `check-uboot-image.py --variant safe` ;
- [ ] entrer en Download mode (Volume haut + bas + USB), `heimdall detect` ;
- [ ] `sudo heimdall flash --BOOT out/uboot/safe/boot-uboot-safe-UNTESTED.img` ;
- [ ] observer `lsusb` (`18d1:4ee0`), `fastboot devices`,
  `fastboot oem console`, puis `scripts/uboot-diag.sh` ;
- [ ] en cas d'échec : reflasher la sauvegarde `BOOT` et documenter.

Critère de succès : périphérique fastboot identifié et logs U-Boot récupérés.
Pas seulement « l'écran s'allume ».

### Étape 2 bis — Après le premier contact

- [x] `bdinfo` confirme les deux banques de `safe` (~5,95 Gio) et
      `relocaddr = 0x1fc8a9000` ;
- [x] `mmc list` voit le contrôleur SD (`mmc@8804000: 2 (SD)`) ;
- [x] carte SD : SA32G, 28,9 Gio, mode 50 MHz, 4-bit ;
- [ ] `part list mmc 2`, lister les fichiers, charger le noyau ;
- [ ] tester `debug` (SMEM) : `fdt print /memory` vide, `bdinfo` identique ;
- [ ] documenter les résultats dans `UBOOT-FIRST-FLASH.md` (fiche) et
  `DECOUVERTES.md`.

### Étape 3 — Lecture SD

- [ ] lancer `scripts/collect-sd-hardware.sh` sur le Linux actuel (T12) ;
- [ ] valider MMC/SDHCI, GCC SDCC2, RPMh LDO6/LDO9, GPIO 69 ;
- [ ] ajouter la lecture FAT32 ou format brut ;
- [ ] charger `Image`/`dtb`/`initramfs` et sauter dans Linux ;
- [ ] fallback si SD absente/corrompue.

### Étape 4 — Serveur headless

- [ ] console USB ACM validée avant l’écran ;
- [ ] bootmenu/timeout, A/B, rollback ;
- [ ] `dist/boot.img` ou image de secours embarquée ;
- [ ] documenter dans `A-TESTER.md` et `HARDWARE-STATUS.md`.

## 7. Points de vigilance

- **Ne pas mettre le DTB mainline dans l’en-tête `boot.img`** : `sboot` le
  refuse.
- **Ne pas supprimer `artifacts/android.dtb`** : il est requis par `sboot`.
- **Ne pas flasher** sans sauvegarde de `BOOT` et procédure de rollback.
- **Ne pas présenter** le candidat comme bootable : aucun test réel.
- **Ne pas coder une RAM non vérifiée** : `safe` garde les deux banques
  uniLoader (~6 Gio, 8 Gio non exploités sur un modèle 8 Gio) ; `debug`
  lit SMEM. Ne pas fusionner les deux banques en une seule plage.
- **Ne pas compter sur `fastboot oem log`** : utiliser `oem console`
  (D-022).
- **Le premier flash se fait avec `safe`** (mémoire uniLoader) ; `debug`
  (SMEM) sert de contrôle si `safe` n'atteint pas l'USB.
- **Ne pas oublier les deux banques** : `safe` les reprend d'uniLoader ;
  ne pas les remplacer par une seule plage couvrant le trou.
- **Ne pas modifier `main`** ni `dist/`.
- Le DTB U-Boot a l’écran/Wi-Fi désactivés : c’est volontaire pour le
  chargeur ; le noyau utilisera son DTB SD.
- Si U-Boot ne démarre pas, l’option B (kexec) reste le plan de repli.

## 8. Commandes de vérification rapide

```bash
git branch --show-current          # doit être feature/disk-bootloader
git status --short                # doit être propre après commit
bash -n scripts/build-uboot.sh
bash tests/uboot/run-tests.sh
python3 scripts/check-uboot-image.py \
    --image out/uboot/safe/boot-uboot-safe-UNTESTED.img --variant safe
cat out/uboot/safe/header.txt
```

## 9. Journal

- 2026-12-14 : audit/DTS, packer + lecteur C, build U-Boot sm7150,
  `qcom_defconfig`+`qcom-phone`, overlay DTB, `boot.img` candidat.
  Aucun test appareil.
- 2026-12-14 : variantes `base`/`debug`/`safe`, mémoire retirée du DTB
  (SMEM), environnement fastboot headless, validateur d'image, outil de
  diagnostic, procédure de premier flash + rollback. Aucun test appareil.
- 2026-12-17 : flash `safe` validé sur SM-A715F 6 Go ; U-Boot expose
  `18d1:4ee0`, `getvar` répond. `oem console` échoue par overflow du buffer
  à cause du flood DWC3 (D-025) ; patch + buffer 64 Kio. Le pinctrl SM7150
  oublie `sdc2_data` (D-026) ; patch. Image `safe` reconstruite.
- 2026-12-17 : carte SD validée (SA32G, 28,9 Gio, 4-bit/50 MHz), rootfs
  ext4 de 1 Gio. `dist/boot.img` contient le noyau 6.18 + DTB + initramfs
  (D-027) ; extracteur ajouté. Boot RAM réussi via `fastboot boot` (bannière
  uniLoader, puis Alpine). FDT stock `sm7150-mainline/downstream-fdt`
  confirme la mémoire (D-028). Noyau propre construit depuis
  `WiiPlayer2/linux-sm7150` @ `5d80fcdb…` (6.18.0-rc1-a71+, vermagic
  compatible) ; le boot propre donne des artefacts écran (DRM_MSM absent,
  D-029) ; variante headless prête. Noyau config dist construit
  (`DRM_MSM=y`, `QMP_COMBO=y`, `TYPEC_QCOM_PMIC=y`), images
  display/headless-dist prêtes (D-030). Panic « unable to mount rootfs » :
  l'initramfs ne cherchait que mmcblk1/2 ; initramfs corrigé qui scanne
  tous les mmcblk, images `*-fixed.img` prêtes.
