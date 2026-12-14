# Chargeur de disque (option C) — étude et architecture

**Statut : proposition expérimentale, aucun code de boot modifié.**
**Branche :** `feature/disk-bootloader`
**Base :** `main` @ `d599476`

Objectif : permettre à `BOOT` de contenir un chargeur **stable et rarement
modifié**, qui lit le noyau, le DTB et l'initramfs sur la carte SD. On pourrait
alors tester un noyau ou un pilote Wi-Fi sans reflasher `BOOT`.

Ce document ne remplace pas le chemin actuel : `dist/boot.img` et
`scripts/build-boot.sh` restent intacts. Aucune image produite ici n'est
déclarée flashable.

## 1. Ce que fait réellement uniLoader aujourd'hui

Vérifié dans la source publique au commit épinglé
`4c626a73cc38308227b5c28e75558b3da574312b` :

```text
configs/a71_defconfig
  CONFIG_POSITION_INDEPENDENT=y
  CONFIG_LINUX_KRNL_HEADER_IMG=y
  CONFIG_TEXT_BASE=0xa4c00000
  CONFIG_PAYLOAD_ENTRY=0xaa200000
  CONFIG_RAMDISK_ENTRY=0xa1c17000
```

- `arch/aarch64/linker.lds.S` **embarque** `KERNEL_PATH`, `DTB_PATH` et
  `RAMDISK_PATH` dans les sections `.kernel`, `.dtb`, `.ramdisk`.
- `arch/aarch64/load-kernel.c` copie le noyau à `CONFIG_PAYLOAD_ENTRY`
  (`0xaa200000`), le ramdisk à `CONFIG_RAMDISK_ENTRY` (`0xa1c17000`), puis
  saute dans le noyau.
- `board/samsung/board-a71.c` ne déclare qu'un `simplefb`. **Aucun pilote
  MMC/SDHCI, aucun système de fichiers, aucun accès carte SD.**
- `drivers/` ne contient que `framework`, `ramdisk-handler`, `simplefb`,
  quelques timers et des drivers Samsung Exynos.

Conclusion : uniLoader est un **colis de blobs avec un saut**, pas un chargeur
de disque. L'option C demande donc du code nouveau.

## 2. Décision à prendre

| Option | Principe | Effort | Risque |
|---|---|---|---|
| **C1. Étendre uniLoader** | ajouter MMC/SDHCI + partition + FAT32 + chargement | élevé | élevé |
| **C2. lk2nd / U-Boot** | réutiliser un second étage existant | variable | lk2nd : pas de sm7150 ; U-Boot : pilotes sm7150 présents, **pas de board A71** |
| **B. Premier étage Linux + kexec** | noyau stable dans `BOOT`, `kexec` du noyau SD | moyen | kexec non testé sur SM7150 |

Vérifications faites :

- `lk2nd` (commit `14de0e3`) n'a **aucune cible sm7150/Samsung A71** dans
  `target/` ; ce n'est pas une solution immédiate.
- U-Boot mainline possède déjà les pilotes bare-metal sm7150 :
  `msm_sdhci.c` (v5), `clock-sm7150.c`, `pinctrl-sm7150.c`,
  `qcom-rpmh-regulator.c` (PM6150L), `rpmh-rsc.c`, FAT. Il **n'a pas** de
  board/DTS A71 : un portage board reste nécessaire. Voir D-019.
- `CONFIG_KEXEC=y` et `CONFIG_KEXEC_FILE=y` sont activés dans
  `artifacts/kernel.config`, mais kexec n'a jamais été testé sur l'appareil.

**Décision** : on part sur **U-Boot** comme chargeur de disque, tout en
conservant le contrat Android/Samsung (`boot.img` v2 + DTB Android dans
l'en-tête). U-Boot possède déjà les pilotes bare-metal sm7150 et une console
USB/fastboot adaptée au headless. Détail et build vérifié :
[`UBOOT-PORT.md`](UBOOT-PORT.md).

L'option B (kexec) reste le plan de repli si U-Boot ne démarre pas ou si la
lecture SD n'est pas stable.

## 3. Architecture proposée (C1)

```text
BOOT (flash, rarement modifié)
  boot.img Android v2
    kernel = uniLoader-disk
      - drivers MMC/SDHCI
      - lecteur FAT32 (ou format brut au début)
      - vérification SHA-256
      - menu / timeout / entrée par défaut
      - secours embarqué (mini initramfs ou mode USB)
    dtb = DTB Android (obligatoire pour sboot)
    ramdisk = vide

microSD
  partition 1 : A71BOOT (FAT32 à terme)
    /a71/Image
    /a71/dtb
    /a71/initramfs.cpio.gz
    /a71/cmdline
    /a71/manifest.sha256
    /a71/entries/a/...
    /a71/entries/b/...
  partition 2 : A71ROOT (ext4, rootfs Alpine)
```

Le chargeur ne lit **que** la partition de boot. L'ext4 reste géré par Linux ;
on n'implémente pas ext4 dans le chargeur.

### Séquence de boot

1. `sboot` charge `boot.img` et saute dans uniLoader-disk.
2. uniLoader initialise le contrôleur SD (alimentation, horloges, card detect).
3. Il lit l'entrée par défaut (ou celle choisie au menu).
4. Il vérifie les SHA-256 et les tailles.
5. Il charge `Image` à l'adresse prévue, `dtb` et `initramfs` en RAM.
6. Il passe le DTB dans `x0` et saute dans le noyau.
7. En cas d'échec : entrée de secours, ou mini-initramfs embarqué, ou message
   d'erreur sur l'écran/UART — jamais un écran noir silencieux.

### Contraintes matérielles

Les valeurs extraites du DTS mainline au commit épinglé sont dans
[`DISK-BOOTLOADER-HW.md`](DISK-BOOTLOADER-HW.md) : SDHC2 à `0x08804000`,
horloges GCC SDCC2, régulateurs PM6150L LDO9/LDO6 via RPMh, card-detect
GPIO69, pinctrl `sdc2_*`.

Ce qui reste **non vérifié** et ne doit pas être inventé :

- adresse de base du contrôleur SDHCI du SM7150 ;
- horloges et régulateurs nécessaires à la carte SD ;
- détection de carte (GPIO/card-detect) ;
- mode DMA ou PIO, cache maintenance ;
- accès PMIC si l'alimentation de la carte doit être activée ;
- entrées du menu (boutons volume ? UART ?) ;
- adresse et mode du framebuffer pour les messages.

Source à privilégier : le DTS mainline `sm7150-samsung-a715f.dts` au commit
noyau épinglé, et les schémas downstream. Toute valeur devra être marquée
`[V]` seulement après lecture du DTS ou mesure.

## 4. Format de boot : commencer par du brut, pas par ext4

Pour le premier prototype, ne pas écrire un pilote ext4 dans le chargeur.

### M1 : format brut `A71BOOT`

Une petite partition (ou un fichier contigu) avec un en-tête déterministe :

```text
magic        "A71BOOT1"
version      u32
header_size  u32
entry_count  u32
header_sha   sha256(header sans ce champ)
entries[]    { name[32], offset u64, size u64, sha256[32], flags u32 }
```

Les fichiers sont alignés sur 4 Kio, sans compression. Un outil hôte les écrit
et vérifie les hashes. Avantages : aucun code de système de fichiers dans le
chemin critique, facile à tester, facile à déboguer.

### M3 : FAT32 en lecture seule

Une fois MMC et le saut noyau validés, remplacer le format brut par une
lecture FAT32. L'utilisateur copie alors simplement `Image`, `dtb` et
`initramfs` sur la carte. C'est plus agréable, mais c'est du code
supplémentaire dans le chargeur : à faire seulement après M2.

## 5. État du prototype M0

Le format brut et l'outil hôte sont implémentés :

```bash
./scripts/a71boot-pack.py --output /tmp/a71boot.img \
    --image Image --dtb board.dtb --initramfs initramfs.cpio.gz \
    --cmdline "console=tty0"

./scripts/a71boot-pack.py --verify /tmp/a71boot.img
./scripts/a71boot-pack.py --list /tmp/a71boot.img
```

Le **lecteur C** du même format est aussi implémenté :

- `bootloader/common/a71boot.c` : en-tête, table d'entrées, bornes, noms,
  doublons, callback de lecture `read(offset, buf, len)` ;
- `bootloader/common/sha256.c` : SHA-256 sans libc ni allocation ;
- `bootloader/host/` : testeur hôte (`--selftest`, `--verify`) et tests de
  bout en bout avec le packer Python.

Tests : `tests/disk-bootloader/run-tests.sh` (6 tests) et
`bootloader/host/run-tests.sh` (SHA-256, lecture d'une image produite par le
packer, refus d'un payload/en-tête corrompu). Les deux sont appelés par
`tests/hardening/run-tests.sh`, donc par la CI.

Ce code ne remplace pas encore un chargeur : il lit le format, mais aucun
pilote MMC n'est branché et aucune image n'est flashable.

## 5 bis. Référence U-Boot

U-Boot est la meilleure source pour la couche disque : ses pilotes sont déjà
écrits pour un environnement bare-metal, contrairement aux pilotes Linux qui
dépendent des frameworks clk/regulator/pinctrl/IRQ/DMA.

Deux stratégies :

1. **Extraire/porter** `msm_sdhci`, `clock-sm7150`, `pinctrl-sm7150`,
   `qcom-rpmh-regulator`, `rpmh-rsc` et `fs/fat` dans uniLoader, en gardant
   l'empaquetage Android déjà validé ;
2. **Porter U-Boot** comme chargeur (`qcom-phone`) avec un board A71, ce qui
   apporte en plus la console USB ACM, fastboot, UMS et le bootmenu.

La stratégie 1 est plus proche de l'existant ; la stratégie 2 est meilleure
pour un serveur headless mais demande un portage board complet.

## 5 ter. Build uniLoader vérifié

La chaîne de compilation a été validée hors appareil :

- source : uniLoader au commit `4c626a73…` ;
- toolchain Bootlin `aarch64--glibc--stable-2024.05-1`, SHA-256 vérifié
  (`b0fad860…`) ;
- blobs de test extraits de `dist/boot.img` : `Image`, DTB Android, ramdisk ;
- `make ARCH=aarch64 CROSS_COMPILE=… a71_defconfig && make` : **OK** ;
- binaire produit : `41 728 504` octets, `ELF/Image ARM64` reconnu par
  `file`.

Il n'est pas bit-identique au slot kernel de `dist/boot.img`
(`41 280 904` octets) : l'image publiée est un instantané construit dans un
autre contexte. Cela ne bloque pas le développement, mais interdit de
présenter le rebuild comme reproductible à l'identique.

## 6. Jalons

| Jalon | Livrable | Validation |
|---|---|---|
| **M0** | ce document + format brut + outil hôte + tests | hors appareil, CI |
| **M1** | pilote MMC : lire le secteur 0 et l'afficher | sur appareil, UART/framebuffer |
| **M2** | lire l'entrée par défaut du format brut et sauter dans `Image` | sur appareil |
| **M3** | FAT32 lecture seule + menu/timeout | sur appareil |
| **M4** | A/B, SHA-256, secours, messages d'erreur | sur appareil |

Critère d'arrêt : si M1 n'est pas stable (carte non détectée, erreurs
aléatoires, horloges/PMIC non documentés), basculer sur l'option B (kexec)
plutôt que d'empiler du code non testable.

## 7. Plan de test et rollback

- **Ne jamais flasher une image non validée sur le seul téléphone disponible.**
- Garder `dist/boot.img` ou un `boot.img` Android d'origine prêt à reflasher.
- Utiliser une carte SD dédiée, jamais la carte contenant des données.
- Tester d'abord en lecture seule (M1), puis un noyau de secours connu bon.
- Chaque essai doit pouvoir revenir en Download mode : câble, `heimdall`,
  `boot.img` de secours.
- Aucun test de ce document n'a été exécuté sur appareil à ce jour.

## 7 bis. Collecte runtime avant le premier test

Avant d'écrire le pilote, exécuter sur le Linux A71 qui fonctionne déjà :

```bash
sudo ./scripts/collect-sd-hardware.sh --output /tmp/sd-hardware.txt
```

Le script est **lecture seule** : aucun accès direct aux registres SDHCI, aucune
écriture carte. Il collecte les hôtes MMC, le bus, les horloges `sdcc`, les
régulateurs `l6c`/`l9c`, le GPIO 69, les IOS et les lignes dmesg. Ces valeurs
permettront de confirmer ou corriger [`DISK-BOOTLOADER-HW.md`](DISK-BOOTLOADER-HW.md).

## 8. Risques

| Risque | Impact | Réduction |
|---|---|---|
| MMC/SDHCI mal initialisé | pas de boot | M1 isolé, PIO, valeurs issues du DTS |
| PMIC/regulators non documentés | carte non alimentée | lecture downstream, test progressif |
| Cache/MMU off, DMA incorrect | corruption mémoire | PIO d'abord, cache maintenance |
| Conflit d'adresses noyau/ramdisk/DTB | crash immédiat | vérifier les plages avant copie |
| SD absente/corrompue | écran noir | secours embarqué + message |
| `sboot` refuse l'image | Download mode | conserver le contrat Android + DTB Android |
| Perte de l'unique téléphone | projet bloqué | matériel de test dédié, rollback |

## 9. Ce que cette branche ne fait pas

- ne modifie pas `dist/boot.img` ;
- ne remplace pas `scripts/build-boot.sh` ;
- ne flashe rien ;
- ne contient aucun firmware ni blob Samsung ;
- ne prétend pas que l'option C est validée sur appareil.

## 10. Prochaine étape proposée

1. Compléter les données matérielles (DTS : SDHCI, horloges, régulateurs,
   card detect).
2. Écrire l'outil hôte du format brut et ses tests (M0).
3. Préparer un uniLoader-disk qui lit un secteur et l'affiche (M1).
4. Ne passer à M2 qu'après validation de M1 sur un appareil de test.

Tant que M1 n'est pas validé, le chemin actuel `build-base.sh` →
`a71-setup.sh` → `a71-install.sh` reste la seule voie supportée.
