# U-Boot pour Samsung Galaxy A71 (SM-A715F)

**Statut : prototype hors appareil, image non testée. Procédure de flash prête.**
**Branche :** `feature/disk-bootloader`

Objectif : utiliser U-Boot comme chargeur de disque dans `BOOT`, tout en
conservant le contrat Android/Samsung exigé par `sboot`.

## 1. Chaîne de boot

```text
sboot
  → boot.img Android v2
      kernel = u-boot.bin (U-Boot + DTB mainline A71 ajouté en fin de binaire)
      ramdisk = cpio.gz vide
      dtb = DTB Android/Lineage (obligatoire pour sboot)
  → U-Boot
      utilise son DTB interne (sm7150-samsung-a715f)
      initialise MMC, GCC, pinctrl, RPMh
      lit le noyau sur la SD (FAT32 ou format brut)
  → Linux + DTB mainline
```

## 2. Contrat Android/Samsung conservé

| Élément | Valeur |
|---|---|
| Format | Android boot image **v2** |
| Page | 4096 |
| `kernel_addr` | `0x0000_8000` |
| `ramdisk_addr` | `0x0100_0000` |
| `tags_addr` | `0x0000_0100` |
| `dtb_addr` | `0x01f0_0000` |
| `cmdline` | `console=tty0` |
| `name` | `a71` |
| DTB d’en-tête | `artifacts/android.dtb` (Android/Lineage) |
| Ramdisk | cpio.gz vide |
| Taille | 64 Mio, zéro jusqu’à la fin |
| AVB | absent |

On ne met **jamais** le DTB mainline dans l’en-tête : `sboot` le refuse et
repasse en Download mode.

## 2 bis. Adresse de chargement et mémoire

U-Boot n’a **pas d’étage SPL** (`CONFIG_SPL` désactivé) : `sboot` charge
`u-boot.bin` directement en **DRAM** à `0x8000_8000` (`kernel_addr=0x8000`
depuis la base `0x8000_0000`), comme l’image connue. Le binaire est
position-indépendant (`CONFIG_POSITION_INDEPENDENT=y`, `TEXT_BASE=0`) :
la pile initiale est calculée relativement à `__bss_start` (+`0x180000`
après l’image), puis U-Boot se relocalise au sommet de la RAM détectée
(`ram_top`) :

- `safe` : sommet de la deuxième banque, `0x1_FCB0_0000` ;
- `debug`/`base` : sommet réel lu dans SMEM.

**SMEM n’est pas de la SRAM** : c’est une zone de DRAM réservée à
`0x8600_0000`, qui contient la table des partitions RAM
(`SMEM_USABLE_RAM_PARTITION_TABLE`). La SRAM interne est utilisée par les
étages précédents (XBL/ABL), pas par U-Boot.

## 3. Les deux DTB

| DTB | Où | Rôle |
|---|---|---|
| Android/Lineage | en-tête `boot.img` | satisfaire `sboot` |
| Mainline A71 | ajouté à `u-boot.bin` | décrire le matériel à U-Boot |

`arch/arm/mach-snapdragon/board.c` (`board_fdt_blob_setup`) préfère le DTB
**interne** à U-Boot. Le DTB Android fourni par `sboot` n'est utilisé que si
le DTB interne est invalide.

Deux stratégies mémoire cohabitent :

- `safe` déclare les **deux banques du DTB uniLoader** :
  `0x8000_0000` + 2 Gio, puis `0x1_0000_0000` + ~3,95 Gio (~5,95 Gio,
  carte 6 Gio, haut de RAM laissé au bootloader) ;
- `base` et `debug` laissent `/memory` vide : `qcom_parse_memory()` lit alors
  **SMEM** (`arch/arm/mach-snapdragon/dram.c`, table
  `SMEM_USABLE_RAM_PARTITION_TABLE`) et obtient la carte réelle.

Le DTB Android de l'en-tête a lui aussi un `/memory` vide : il ne peut pas
servir de source mémoire.

## 3 bis. Comparaison avec le DTB d'uniLoader

Le DTB embarqué dans uniLoader (`88 332` octets,
`1a06b9e4…`) n'est **pas** le DTB mainline brut : c'est une version patchée
fonctionnelle. Le DTB U-Boot construit depuis la source mainline fait
`91 896` octets avant overlay, puis `91 848` (debug) ou `91 912`
(base/safe) selon les patches.

| Point | uniLoader | U-Boot base | U-Boot debug | U-Boot safe |
|---|---|---|---|---|
| Taille DTB | 88 332 o | 91 896 o | 91 848 o | 91 912 o |
| `/memory` | deux plages | taille 0 | taille 0 | taille 0 |
| SD `mmc@8804000` | `no-1-8-v`, 50 MHz | mainline | mainline | ajoutés |
| USB `usb@a600000` | `peripheral` | `otg` + role-switch | `peripheral` | `peripheral` |
| DSI / panneau | activé | désactivé | désactivé | désactivé |
| Wi-Fi | `okay` | `disabled` | `disabled` | `disabled` |
| simplefb | `0x9c000000` | identique | identique | identique |

Trois variantes de build :

| Variante | Contenu | Environnement | Usage |
|---|---|---|---|
| `base` | DTB mainline brut, aucun patch | qcom-phone d'origine | référence / comparaison |
| `debug` | USB `peripheral` seulement | fastboot USB au boot | **contrôle SMEM** |
| `safe` | mémoire uniLoader (deux banques) + USB + SD (`no-1-8-v`, 50 MHz) | fastboot USB au boot | premier contact |
| `sdboot` | même DTB que `safe` | boot SD automatique + fallback fastboot | **boot normal** |

La variante `safe` reprend les deux banques du DTB uniLoader
(`0x8000_0000` + `0x1_0000_0000`, ~5,95 Gio au total, carte 6 Gio) : c'est la
carte mémoire qui a servi de référence. `debug` laisse `/memory` vide et
laisse U-Boot lire SMEM : il sert à vérifier la carte réelle et à isoler un
problème de mémoire si `safe` ne va pas jusqu'à l'USB.

Les variantes `debug` et `safe` utilisent `uboot/env/a71-fastboot.env` :
`preboot` vide, pas de scan UFS/SCSI, et `bootcmd=run fastboot` pour que
`fastboot oem console` puisse remonter les logs malgré l'écran cassé.

Les correctifs sont dans `uboot/dts/a71-uboot-debug.dtsi` et
`uboot/dts/a71-uboot-safe.dtsi`, ajoutés par `scripts/build-uboot.sh`. L'écran et le Wi-Fi restent désactivés
côté U-Boot : inutiles pour un chargeur headless, et le noyau utilisera son
propre DTB depuis la SD.

## 4. Ce qui a été validé hors appareil

- U-Boot au commit `496cb67596cf83a0c75a9ccf138c6fb4069c730f` ;
- toolchain Bootlin `aarch64--glibc--stable-2024.05-1` (SHA-256 vérifié) ;
- DTS mainline au commit noyau `5d80fcdb…` copiés dans
  `dts/upstream/src/arm64/qcom/` ;
- configuration :

  ```bash
  make O=build/uboot-build ARCH=arm CROSS_COMPILE=… \
      qcom_defconfig qcom-phone.config a71.config
  make O=build/uboot-build ARCH=arm CROSS_COMPILE=… -j$(nproc)
  ```

- binaires produits (environ `1,64 Mio`), avec le DTB A71 ajouté en fin de
  fichier ;
- `boot.img` candidat assemblé avec `scripts/mkbootimg.py` :
  `kernel=U-Boot`, `ramdisk` vide, `dtb=artifacts/android.dtb`, 64 Mio ;
- variantes construites : `base`, `debug`, `safe` (DTB `91 896`, `91 848`,
  `91 912` octets) ;
- en-tête relu : v2, page 4096, `dtb_size=388 050`,
  `cmdline=console=tty0` ;
- **adresse de chargement** : l'en-tête garde `kernel_addr=0x8000`, comme
  l'image connue qui démarre (offset depuis `0x8000_0000`) ; U-Boot est
  compilé en position-indépendant (`CONFIG_POSITION_INDEPENDENT=y`, entrée
  ELF `0x0`), donc il n'exige pas une adresse de lien fixe ;
- USB : un seul PHY QUSB2 dans `phys` (`phy-names="usb2-phy"`), car le PHY
  USB3/DP sm7150 n'a pas de driver U-Boot et ferait échouer DWC3 (D-023) ;
- patch local `0003-openssl4-host-tools-no-engine.patch` : OpenSSL 4 a
  supprimé l'API ENGINE. Le patch (rétroportage amont `6841b59`) désactive
  seulement le support ENGINE de `lib/rsa/rsa-sign.c` pour les **outils
  hôte** (`mkimage`, `fdt_add_pubkey`) ; le binaire cible `u-boot.bin` est
  inchangé (vérifié par hash). OpenSSL 3.x garde le comportement ENGINE.
- patch local `drivers/usb/dwc3/gadget.c` : une requête déjà terminée n'est
  plus journalisée comme erreur de dequeue (D-025), sinon `fastboot oem
  console` boucle et déborde le buffer ; console portée à 64 Kio ;
- patch local `drivers/pinctrl/qcom/pinctrl-sm7150.c` : `pin_count = 127`
  pour inclure `sdc2_data` (D-026), sinon l'état pinctrl de la carte SD
  échoue avec `-ENOENT` ;
- `scripts/check-uboot-image.py` valide chaque image après le build :
  contrat Android, DTB Android identique, U-Boot présent, `/memory` vide,
  USB/SD conformes à la variante, environnement fastboot LMB, écran/Wi-Fi
  désactivés ;
- le script `scripts/build-uboot.sh` rejoue ces étapes et produit
  `out/uboot/<variante>/boot-uboot-<variante>.img` + `SHA256SUMS`
  + `STATUS.txt` + `check.txt`.

Le hash du `boot.img` dépend de la date de compilation embarquée par U-Boot
et de la toolchain ; il n’est pas stable entre deux builds. Il faut donc le
recalculer avec `sha256sum` après chaque build, et ne jamais le considérer
comme une preuve de boot.

**Aucune image n’a été flashée.**

## 5. Pourquoi U-Boot pour un serveur headless

`qcom-phone.config` fournit :

- gadget USB ACM (`usbacm`) activable depuis le menu ou l'environnement
  fastboot ;
- fastboot et `fastboot oem console` pour récupérer le buffer
  `CONFIG_CONSOLE_RECORD` (il n'y a pas de `oem log` dans ce U-Boot) ;
- `fastboot oem run:"<commande>"` pour exécuter `mmc list`, `bdinfo`,
  `regulator list`, etc. sans shell ;
- UMS (USB mass storage) ;
- bootmenu avec timeout/retry ;
- `CONFIG_PANIC_HANG` pour lire une erreur sur l’écran ou la console.

C’est le meilleur filet de sécurité connu pour un appareil à écran cassé.

## 6. Ce qui reste à faire

1. **Premier flash** : suivre `docs/UBOOT-FIRST-FLASH.md` (variante
   `debug`), sauvegarde `BOOT` obligatoire.
2. **Vérifier l’acceptation par `sboot`** : Download mode → flash `BOOT` →
   U-Boot doit apparaître en USB (`18d1:4ee0`).
3. **Console USB/fastboot** : `fastboot oem console`, puis
   `scripts/uboot-diag.sh`.
4. **Board port restant** : simplefb, boutons/PMIC, réservations mémoire,
   et les deux stratégies mémoire (`safe` : deux banques uniLoader ;
   `debug` : SMEM) sur 6/8 Gio.
5. **Lecture SD** : FAT32 ou format brut, chargement du noyau, DTB mainline
   (utiliser `safe`).
6. **Fallback** : garder une sauvegarde fiable de `BOOT` prête.
7. **Menu** : par défaut avec timeout, pas de dépendance à l’écran.

## 7. Rollback

- une sauvegarde de `BOOT` ou un `boot.img` Android d’origine doit rester
  disponible ;
- Download mode accessible par les boutons, même écran éteint ;
- ne jamais tester sur l’unique téléphone contenant des données.

## 8. Reproduction

```bash
# premier contact (safe par défaut)
./scripts/build-uboot.sh

# variantes explicites
A71_UBOOT_VARIANT=base  ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=debug ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=safe   ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=sdboot ./scripts/build-uboot.sh

# validation avant flash
python3 scripts/check-uboot-image.py --image OUT/IMG --variant debug
```

Sorties : `out/uboot/<variante>/boot-uboot-<variante>.img`,
`SHA256SUMS`, `STATUS.txt`, `header.txt`, `check.txt`, `analysis/`.
Le script refuse de produire une image si `check-uboot-image.py` échoue.
Dépendances hôte : `git make gzip curl python3 bison flex xxd` et la toolchain
Bootlin épinglée (ou `CROSS_COMPILE=…`). Le script vérifie chaque outil et
refuse de continuer sans la toolchain. Les outils EFI capsule sont désactivés
dans `uboot/configs/a71.config` pour éviter la dépendance `gnutls` de l’hôte.

## 9. Références U-Boot

- `doc/board/qualcomm/phones.rst`
- `doc/board/qualcomm/board.rst`
- `board/qualcomm/qcom-phone.config`
- `arch/arm/mach-snapdragon/board.c`
- `drivers/mmc/msm_sdhci.c`, `clock-sm7150.c`, `pinctrl-sm7150.c`,
  `qcom-rpmh-regulator.c`
