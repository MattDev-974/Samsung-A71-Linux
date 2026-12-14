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
| `boot.img` U-Boot candidat | **assemblé, non flashé** |
| Overlay DTB A71 (mémoire/SD/USB) | **appliqué et vérifié** |
| Board port A71 complet | **pas fait** |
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

- **Android/Lineage** : dans l'en-tête `boot.img`, pour `sboot`.
- **Mainline A71** : ajouté à `u-boot.bin`, utilisé par U-Boot.
  `board_fdt_blob_setup()` préfère le DTB interne ; l'Android sert de secours
  mémoire.

### Comparaison DTB (D-020)

Le DTB d'uniLoader (88 332 o, `1a06b9e4…`) est une version **patchée** :
mémoire en deux plages, SD `no-1-8-v`/50 MHz, USB `peripheral`, DSI/Wi-Fi
actifs. U-Boot est construit en trois variantes :

- `base` : DTB mainline brut (91 896 o), mémoire 0, USB `otg`, SD mainline ;
- `debug` : USB `peripheral` seulement (91 880 o), **minimum pour la console
  USB** ;
- `safe` : mémoire + SD + USB (91 944 o), **recommandé pour le premier test**.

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
docs/DECOUVERTES.md            journal D-001…D-020
docs/A-TESTER.md               procédures appareil (T1…T12)

scripts/build-uboot.sh         build U-Boot + boot.img candidat
uboot/configs/a71.config       fragment de config
uboot/dts/a71-uboot-debug.dtsi console USB minimale
uboot/dts/a71-uboot-safe.dtsi  mémoire + SD + USB
scripts/collect-sd-hardware.sh collecte lecture seule sur téléphone

bootloader/common/             lecteur A71BOOT + SHA-256 bare-metal
bootloader/host/               testeur hôte
scripts/a71boot-pack.py        packer du format A71BOOT
tests/disk-bootloader/         tests packer
```

## 4. Commandes utiles

```bash
# tests généraux
bash tests/installer/run-tests.sh
bash tests/hardening/run-tests.sh
shellcheck -x scripts/*.sh install.sh build.sh

# build U-Boot + boot.img candidat (safe par défaut)
CROSS_COMPILE=/chemin/aarch64-buildroot-linux-gnu- ./scripts/build-uboot.sh

# variantes
A71_UBOOT_VARIANT=base  CROSS_COMPILE=… ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=debug CROSS_COMPILE=… ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=safe  CROSS_COMPILE=… ./scripts/build-uboot.sh

# sorties
out/uboot/<variante>/boot-uboot-<variante>-UNTESTED.img
out/uboot/<variante>/SHA256SUMS
out/uboot/<variante>/UNTESTED.txt
out/uboot/<variante>/analysis/stock-boot-analysis.txt

# tests du lecteur C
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
- **aucun test appareil**.

Le hash du `boot.img` dépend de la date de compilation U-Boot et de la
toolchain. Il est recalculé à chaque build.

## 6. Étapes à venir

### Étape 1 — Board port A71 (hors appareil)

- [ ] DTS U-Boot : vérifier `simplefb` / `cont_splash`, réservations mémoire ;
- [ ] vérifier USB DWC3 + PHY + gadget ACM ;
- [ ] vérifier boutons/volume et PMIC ;
- [ ] vérifier que `qcom-phone` ne dépend pas d’un driver absent ;
- [ ] réduire les drivers au strict nécessaire pour le premier boot ;
- [ ] produire une image avec `CONFIG_PANIC_HANG` et `CONFIG_CONSOLE_RECORD`.

Critère : build reproductible, binaire ARM64, en-tête `boot.img` conforme,
aucun changement de `dist/`.

### Étape 2 — Premier test appareil (quand disponible)

- [ ] sauvegarder / garder `dist/boot.img` ;
- [ ] flasher `boot-uboot-UNTESTED.img` sur `BOOT` ;
- [ ] observer Download mode / écran / USB (`lsusb`, console ACM) ;
- [ ] récupérer `fastboot oem log` si possible ;
- [ ] en cas d'échec : reflasher `dist/boot.img` et documenter.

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
- **Ne pas flasher** sans appareil de test et rollback.
- **Ne pas présenter** le candidat comme bootable : aucun test réel.
- **Ne pas modifier `main`** ni `dist/`.
- Le DTB U-Boot a l’écran/Wi-Fi désactivés : c’est volontaire pour le
  chargeur ; le noyau utilisera son DTB SD.
- Si U-Boot ne démarre pas, l’option B (kexec) reste le plan de repli.

## 8. Commandes de vérification rapide

```bash
git branch --show-current          # doit être feature/disk-bootloader
git status --short                # doit être propre après commit
bash -n scripts/build-uboot.sh
sha256sum out/uboot/boot-uboot-UNTESTED.img
cat out/uboot/header.txt
```

## 9. Journal

- 2026-12-14 : audit/DTS, packer + lecteur C, build U-Boot sm7150,
  `qcom_defconfig`+`qcom-phone`, overlay DTB, `boot.img` candidat.
  Aucun test appareil.
