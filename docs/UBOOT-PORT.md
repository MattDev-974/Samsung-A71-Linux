# U-Boot pour Samsung Galaxy A71 (SM-A715F)

**Statut : prototype hors appareil, non flashable, non testé.**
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

## 3. Les deux DTB

| DTB | Où | Rôle |
|---|---|---|
| Android/Lineage | en-tête `boot.img` | satisfaire `sboot` |
| Mainline A71 | ajouté à `u-boot.bin` | décrire le matériel à U-Boot |

`arch/arm/mach-snapdragon/board.c` (`board_fdt_blob_setup`) préfère le DTB
**interne** à U-Boot. Le DTB Android fourni par le bootloader précédent sert de
secours, notamment pour les plages mémoire. C’est exactement le comportement
voulu : U-Boot pilote le matériel avec le DTB mainline, tout en restant
compatible avec `sboot`.

## 3 bis. Comparaison avec le DTB d'uniLoader

Le DTB embarqué dans uniLoader (`88 332` octets,
`1a06b9e4…`) n'est **pas** le DTB mainline brut : c'est une version patchée
fonctionnelle. Le DTB U-Boot construit depuis la source mainline fait
`91 896` octets avant overlay, `91 944` après.

| Point | uniLoader | U-Boot base | U-Boot debug | U-Boot safe |
|---|---|---|---|---|
| Taille DTB | 88 332 o | 91 896 o | 91 880 o | 91 944 o |
| `/memory` | deux plages | taille 0 | taille 0 | deux plages |
| SD `mmc@8804000` | `no-1-8-v`, 50 MHz | mainline | mainline | ajoutés |
| USB `usb@a600000` | `peripheral` | `otg` + role-switch | `peripheral` | `peripheral` |
| DSI / panneau | activé | désactivé | désactivé | désactivé |
| Wi-Fi | `okay` | `disabled` | `disabled` | `disabled` |
| simplefb | `0x9c000000` | identique | identique | identique |

Trois variantes de build :

| Variante | Contenu | Usage |
|---|---|---|
| `base` | DTB mainline brut, aucun patch | référence / comparaison |
| `debug` | USB `peripheral` seulement | **minimum pour une console USB** |
| `safe` | mémoire + SD + USB | **recommandé pour le premier boot** |

La variante `debug` est le minimum pour déboguer sans écran : elle ne suppose
rien sur la mémoire (U-Boot retombe sur le DTB Android fourni par `sboot`) et
laisse la SD aux réglages mainline. `safe` ajoute les correctifs de fiabilité
mémoire/SD repris d'uniLoader.

Les correctifs historiques sont dans `uboot/dts/a71-uboot-debug.dtsi` + `uboot/dts/a71-uboot-safe.dtsi` et sont
ajoutés par `scripts/build-uboot.sh`. L'écran et le Wi-Fi restent désactivés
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

- binaire produit : `u-boot.bin` = `1 643 536` octets, avec DTB A71
  (`91 896` octets) ajouté en fin de fichier ;
- `boot.img` candidat assemblé avec `scripts/mkbootimg.py` :
  `kernel=U-Boot`, `ramdisk` vide, `dtb=artifacts/android.dtb`, 64 Mio ;
- variantes construites : `base`, `debug`, `safe` (DTB `91 896`, `91 880`,
  `91 944` octets) ;
- en-tête relu : v2, page 4096, `kernel_size=1 643 536`,
  `dtb_size=388 050`, `cmdline=console=tty0` ;
- le script `scripts/build-uboot.sh` rejoue ces étapes et produit
  `out/uboot/boot-uboot-UNTESTED.img` + `SHA256SUMS` + `UNTESTED.txt`.

Le hash du `boot.img` dépend de la date de compilation embarquée par U-Boot
et de la toolchain ; il n’est pas stable entre deux builds. Il faut donc le
recalculer avec `sha256sum` après chaque build, et ne jamais le considérer
comme une preuve de boot.

**Aucune image n’a été flashée.**

## 5. Pourquoi U-Boot pour un serveur headless

`qcom-phone.config` fournit :

- console USB ACM (`usbacm`) même sans écran ;
- fastboot et `fastboot oem log` pour récupérer les logs précoces ;
- UMS (USB mass storage) ;
- bootmenu avec timeout/retry ;
- `CONFIG_PANIC_HANG` pour lire une erreur sur l’écran ou la console.

C’est le meilleur filet de sécurité connu pour un appareil à écran cassé.

## 6. Ce qui reste à faire

1. **Board port A71** : simplefb/`cont_splash`, mémoire, USB DWC3, boutons,
   PMIC, réservations mémoire.
2. **Vérifier l’acceptation par `sboot`** : le `boot.img` candidat doit
   démarrer en Download mode → flash `BOOT` → U-Boot.
3. **Console USB/fastboot** : valider que l’USB gadget sort avant l’écran.
4. **Lecture SD** : FAT32 ou format brut, chargement du noyau, DTB mainline.
5. **Fallback** : garder `dist/boot.img` prêt à reflasher.
6. **Menu** : par défaut avec timeout, pas de dépendance à l’écran.

## 7. Rollback

- `dist/boot.img` ou un `boot.img` Android d’origine doit rester disponible ;
- Download mode accessible par les boutons, même écran éteint ;
- ne jamais tester sur l’unique téléphone contenant des données.

## 8. Reproduction

```bash
# recommandé pour le premier test
./scripts/build-uboot.sh

# variantes
A71_UBOOT_VARIANT=base  ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=debug ./scripts/build-uboot.sh
A71_UBOOT_VARIANT=safe  ./scripts/build-uboot.sh
```

Sorties : `out/uboot/<variante>/boot-uboot-<variante>-UNTESTED.img`,
`SHA256SUMS`, `UNTESTED.txt`, `header.txt`, `analysis/`.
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
