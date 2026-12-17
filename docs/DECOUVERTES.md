# Journal des découvertes techniques

Ce document centralise les faits **intéressants et réutilisables** découverts
pendant le développement : structure des images, adresses, contenu des
initramfs, options du noyau, contraintes du bootloader, résultats de tests.

Il ne remplace pas :

- [`AUDIT.md`](AUDIT.md) — problèmes et risques ;
- [`HARDWARE-STATUS.md`](HARDWARE-STATUS.md) — état matériel ;
- [`A-TESTER.md`](A-TESTER.md) — procédures restant à valider sur téléphone ;
- [`TESTLOG.md`](TESTLOG.md) — historique des essais.

## Conventions de confiance

Chaque affirmation porte un marqueur :

| Marqueur | Signification |
|---|---|
| **[V]** | vérifié dans le dépôt ou par une commande reproductible hors appareil |
| **[R]** | reproduit (build, hash, comparaison bit-à-bit) |
| **[D]** | documenté historiquement, non revérifié dans cette session |
| **[M]** | mesuré sur le téléphone (date à préciser) |
| **[N]** | non vérifié, hypothèse ou information manquante |
| **[É]** | étude/raisonnement, pas une mesure |

Règles :

- ne jamais noter un secret, une clé privée ou un firmware ;
- toujours indiquer la commande ou le fichier qui permet de revérifier ;
- dater les mesures appareil ;
- si une information change, corriger l'entrée plutôt que la dupliquer.

## Index des fiches

| # | Sujet | Confiance |
|---|---|---|
| D-001 | Structure de `dist/boot.img` | [V] [R] |
| D-002 | Le « kernel » du boot.img est uniLoader | [V] [D] |
| D-003 | Contenu de l'initramfs embarqué | [V] |
| D-004 | Adresses de l'en-tête boot : déclaratives, pas runtime | [V] [É] |
| D-005 | Adresses runtime candidates de uniLoader/noyau | [D] [N] |
| D-006 | Carte RAM du SM7150 | [D] [N] |
| D-007 | Le rootfs n'est pas dans le boot.img | [V] [D] |
| D-008 | Wi-Fi en modules et options noyau utiles | [V] |
| D-009 | Base Alpine reproductible 3.22.8 | [R] |
| D-010 | `dist/` est un instantané 3.22.7 non reproductible | [D] [R] |
| D-011 | Chaîne legacy `build.sh` cassée | [V] |
| D-012 | Garde-fous disque et `--dry-run` | [V] |
| D-013 | USERDATA `/dev/sda32` non prouvée | [N] |
| D-014 | DTB Android versionné et contrôle anti-blob | [V] |
| D-015 | CI : ShellCheck 0.11 et permission `workflows` | [V] |
| D-016 | Kexec / chargeur « BIOS » : ce qui est activé | [V] [N] |
| D-017 | Adresses et absence de stockage dans uniLoader | [V] |
| D-018 | Données DTS de la carte SD (SDHC2, GCC, RPMh, GPIO) | [V] |
| D-019 | U-Boot a des pilotes bare-metal sm7150 (MMC, GCC, pinctrl, RPMh) | [V] |
| D-020 | DTB U-Boot vs DTB uniLoader : patches nécessaires | [V] |
| D-021 | Mémoire U-Boot : SMEM ou banques uniLoader, pas le DTB Android | [V] |
| D-022 | Logs headless : fastboot `oem console`, pas `oem log` | [V] |
| D-023 | USB U-Boot : retirer le PHY USB3/DP sm7150 non supporté | [V] |
| D-024 | Buffer fastboot : adresse Kconfig hors RAM, utiliser LMB | [V] |
| D-025 | `oem console` : boucle DWC3 et overflow du buffer | [V] [N] |
| D-026 | pinctrl SM7150 : `sdc2_data` absent de la table | [V] [N] |
| D-027 | `dist/boot.img` contient noyau 6.18 + DTB + initramfs | [V] [N] |
| D-028 | FDT downstream stock A71 : confirmation mémoire/SD/USB | [V] |
| D-029 | Noyau propre : DRM_MSM absent, artefacts écran | [V] [N] |
| D-030 | Noyau config dist : écran + PHY USB en dur | [V] [N] |
| D-031 | Rootfs 3.22.8 + image SD reproductibles | [V] [N] |
| D-032 | Scripts overlay du rootfs en 0644 : gadget muet | [V] |
| D-033 | Installateur SD générique + build orchestré | [V] [N] |

---

## D-001 — Structure de `dist/boot.img`

**Confiance : [V] [R]** — analysé et reconstruit hors appareil.

Image Android boot **v2**, page 4096, taille apparente **67 108 864 o**
(64 Mio), fichier creux (~39 Mio sur disque), **sans AVB**.

| Offset | Taille | Contenu |
|---:|---:|---|
| `0` | 4 096 | en-tête Android v2 |
| `4 096` | 41 280 904 | kernel = uniLoader |
| `41 287 680` | 97 | ramdisk cpio.gz vide |
| `41 291 776` | 388 050 | DTB Android/Lineage |
| `41 680 896` | 25 427 968 | zéros jusqu'à 64 Mio |

```text
boot.img   04dfd20221f4d27cba545c1034720b672d5afd7c8069126bd200cb53ca63526e
kernel     18c93df95bc8a475f388e76509567fc10e6c3530d335edefbc625c67f1c478dd
ramdisk    9219131c397eec370be38c754b2118e4b54666811401f7a6359661cdffcf596b
dtb        451e5946f841fab9ad8b65b16e328e03560c64001c4d5600bcac3d016a023c14
```

Commande :

```bash
./scripts/analyze-stock-boot.sh --input dist/boot.img --output /tmp/boot-analysis
```

**Conséquence** : le boot.img publié est auto-contenu ; le rootfs est ailleurs.

## D-002 — Le « kernel » du boot.img est uniLoader

**Confiance : [V] pour les chaînes observées, [D] pour l'identité historique.**

Le slot kernel (41 280 904 o) contient uniLoader, pas directement `Image` :

- chaîne `Linux version` à l'offset `15 122 568` ;
- chaîne `uniLoader` à l'offset `41 274 827` ;
- `HISTORICAL-RUNTIME.md` (tag `v0.1-uniloader`) indique que ce binaire est
  identique à `work/uniLoader/uniLoader` et que l'`Image` embarquée est le
  build #35.

**Conséquence** : modifier le noyau ou le DTB impose de reconstruire uniLoader
puis de reflasher `BOOT` avec la stratégie actuelle.

## D-003 — Contenu de l'initramfs embarqué

**Confiance : [V]** — extrait du binaire uniLoader.

| Élément | Valeur |
|---|---|
| Flux gzip | offset `25 845 760` dans le slot kernel |
| Taille décompressée | **33 122 816 o** |
| Format | cpio newc |
| Entrées | **808** |
| BusyBox | 919 304 o |
| `usr/sbin/sshd` | 526 824 o |
| Modules `.ko` | **13** (ath10k, remoteproc, rpmsg, rtc…) |
| `/init` | 1 831 o (version historique) |
| `/sbin/a71-system` | 4 890 o |
| `apk`, OpenRC, `/sbin/init` | **absents** |
| `wpa_supplicant`, `dnsmasq`, `chronyd` | **absents** dans cette version |

DTB mainline embarqué : offset `25 755 648`, taille **88 332 o**.

**Conséquence** : c'est un mini-système BusyBox de secours (réseau USB/SSH),
pas un Alpine complet. `switch_root` bascule vers la carte SD quand elle est
trouvée.

## D-004 — Adresses de l'en-tête boot : déclaratives, pas runtime

**Confiance : [V] pour les valeurs, [É] pour l'incohérence.**

```text
kernel_addr  = 0x0000_8000
ramdisk_addr = 0x0100_0000
tags_addr    = 0x0000_0100
dtb_addr     = 0x01f0_0000
```

Un kernel de 41 280 904 o (≈ 39,4 Mio) chargé à `0x8000` couvrirait le ramdisk
(`0x1000000`) et le DTB (`0x1f00000`). Ces champs ne peuvent donc pas être des
adresses physiques absolues telles quelles.

`manifest.yaml` les classait en `boot_image.legacy_observed` ;
`boot_image.validated.*` a été rempli le 2026-12-17 depuis l'image validée.

**Conséquence** : ne jamais calculer une adresse runtime à partir de ces
valeurs.

## D-005 — Adresses runtime candidates de uniLoader/noyau

**Confiance : [D] pour les essais, [N] pour la valeur finale.**

- `0x80080000` (RAM basse) et `0xaa200000` (RAM haute) ont été testés comme
  adresses de chargement du noyau ;
- les valeurs `0xa4c00000` (chargement uniLoader), `0xaa200000` (noyau) et
  `0xa1c17000` (ramdisk) sont **confirmées dans la source publique**
  d'uniLoader au commit `4c626a73…` (voir D-017) ;
- elles restent **non mesurées au runtime** sur le téléphone.

**Pour mesurer** (sur téléphone) : `cat /proc/iomem`, `dmesg | grep -i memory`,
et instrumentation précoce d'uniLoader.

## D-006 — Carte RAM du SM7150

**Confiance : [D] [N].**

- RAM utilisable observée : **5,4 Gio** ;
- deux plages commençant à `0x8000_0000` et `0x1_0000_0000` ;
- trou entre `0xC000_0000` et `0x1_0000_0000` ;
- bornes exactes des plages : **non documentées** dans le dépôt.

**Conséquence** : `patch-dtb-mem.py` déclare deux plages ; une seule plage
couvrant le trou provoque un blocage dans `map_mem`.

## D-007 — Le rootfs n'est pas dans le boot.img

**Confiance : [V] [D].**

- `boot.img` ne contient que uniLoader + ramdisk vide + DTB Android + zéros ;
- le rootfs Alpine est dans `dist/a71-base.tar.gz` / `out/a71-base.tar.gz` ;
- au runtime historique, la racine était `/dev/mmcblk2p1` en ext4.

**Conséquence** : changer un paquet, un service ou une configuration ne
demande **aucun reflash** de `BOOT`.

## D-008 — Wi-Fi en modules et options noyau utiles

**Confiance : [V]** — lu dans `artifacts/kernel.config`.

```text
CONFIG_ATH10K=m
CONFIG_ATH10K_SNOC=m
CONFIG_CFG80211=m
CONFIG_MAC80211=m
CONFIG_RFKILL=m
CONFIG_KEXEC=y
CONFIG_KEXEC_FILE=y
CONFIG_MMC=y
CONFIG_MMC_SDHCI=y
CONFIG_EXT4_FS=y
CONFIG_VFAT_FS=y
CONFIG_CRYPTO_SHA256=y
```

**Conséquences** :

- un test de pilote Wi-Fi **module-only** se fait en copiant le `.ko` sur la SD,
  sans reflasher `BOOT` ;
- un changement de config noyau, de code intégré ou de DTB impose aujourd'hui
  un reflash de `BOOT` ;
- kexec, MMC, ext4 et FAT sont activés : l'option « premier étage Linux +
  kexec » est techniquement plausible, mais **non testée sur ce téléphone**.

## D-009 — Base Alpine reproductible 3.22.8

**Confiance : [R].**

```text
Alpine 3.22.8
63 paquets aux versions exactes (configs/alpine-packages.lock)
SHA-256 de out/a71-base.tar.gz : 942d50786cb74e9eee5261e7c531cdfa31a706d6841192dbb6b61daa0656b2df
deux builds consécutifs : identiques
```

Procédure et limites : [`REPRODUCIBILITY.md`](REPRODUCIBILITY.md).

## D-010 — `dist/` est un instantané 3.22.7 non reproductible

**Confiance : [D] [R].**

- `dist/a71-base.tar.gz` a été construit quand Alpine 3.22.7 était courant ;
- Alpine ne conserve pas les anciennes révisions de paquets sur le CDN ;
- un rebuild actuel produit 3.22.8 et un hash différent.

**Conséquence** : `dist/` reste utilisable mais n'est pas une preuve de
reproductibilité. Ne pas promettre un rebuild bit-à-bit de ce fichier.

## D-011 — Chaîne legacy `build.sh` cassée

**Confiance : [V].**

`build.sh` appelle `build-rootfs.sh`, qui copie `rootfs/`, alors que `rootfs/`
n'existe pas. Il manque aussi `src/kernel`, `src/uniLoader`, `toolchain/`,
`android/dtb`.

**Conséquence** : la chaîne qui fonctionne est `build-base.sh` →
`a71-setup.sh` → `a71-install.sh`. `build.sh` doit être réparé ou remplacé par
un message explicite.

## D-012 — Garde-fous disque et `--dry-run`

**Confiance : [V]** — 20 tests hermétiques.

`scripts/lib/disk-guard.sh` refuse :

- un disque non amovible (`RM != 1`) ;
- le disque système (`/`, `/boot`) ;
- une partition montée, le swap, un holder ;
- une cible en lecture seule.

Puis il affiche modèle/taille/transport et exige la saisie exacte du chemin.
`--dry-run` valide tout sans écrire.

## D-013 — USERDATA `/dev/sda32` non prouvée

**Confiance : [N]** — point critique.

Le dépôt ne contient aucune preuve que `/dev/sda32` est bien la partition
USERDATA du SM-A715F. Un mauvais numéro peut effacer une autre partition.

**Procédure** : [`A-TESTER.md`](A-TESTER.md), test T3. À faire en lecture seule
d'abord, avec sauvegarde complète.

## D-014 — DTB Android versionné et contrôle anti-blob

**Confiance : [V].**

- `artifacts/android.dtb` = DTB Android/Lineage, SHA-256 `451e5946…`, présent
  aussi dans le slot `dtb` de `dist/boot.img` ;
- ce n'est pas un firmware exécutable, mais il est dérivé d'une image Android ;
- `scripts/check-no-blobs.sh` échoue sur `.mbn`, `.b00`, `.mdt`, `.pit`,
  `.tar.md5`, etc., et **avertit seulement** pour `artifacts/android.dtb` ;
- aucun firmware Samsung n'est versionné.

**Décision ouverte** : retirer `artifacts/android.dtb` et `dist/` du dépôt, ou
assumer leur statut legacy (voir audit C1/C2).

## D-015 — CI : ShellCheck 0.11 et permission `workflows`

**Confiance : [V].**

- `ubuntu-latest` embarque ShellCheck 0.11, qui signale `SC2329` sur les
  fonctions `cleanup()` appelées via `trap` ;
- corrigé dans la PR #4 (`SC2317,SC2329` justifiés + suppression d'une fonction
  morte) ;
- le jeton de développement n'avait pas la permission GitHub `workflows` :
  `.github/workflows/ci.yml` a dû être ajouté par le mainteneur ;
- avertissement restant : `actions/checkout@v4` utilise Node.js 20, déprécié
  par GitHub Actions.

## D-016 — Kexec / chargeur « BIOS » : ce qui est activé

**Confiance : [V] pour les options, [N] pour le fonctionnement runtime.**

`CONFIG_KEXEC=y`, `CONFIG_KEXEC_FILE=y`, MMC, ext4 et FAT sont activés dans la
config publiée. Cela rend crédible un premier étage Linux qui monte la SD puis
`kexec` un noyau de test, sans reflasher `BOOT`.

Mais :

- `kexec` n'a **pas été testé** sur ce SM7150 avec `sboot` ;
- uniLoader, tel qu'utilisé, **embarque** les blobs et ne lit pas la SD ;
- un vrai chargeur disque devrait implémenter MMC + système de fichiers +
  vérification + fallback, ce qui déplace le risque vers le tout premier étage.

**Recommandation** : module-only d'abord, puis kexec (B) si l'itération noyau
devient fréquente, chargeur disque (C) seulement si un menu multi-noyaux est
nécessaire.

## D-017 — Adresses et absence de stockage dans uniLoader

**Confiance : [V]** — source publique clonée au commit épinglé.

```text
configs/a71_defconfig
  CONFIG_TEXT_BASE     = 0xa4c00000
  CONFIG_PAYLOAD_ENTRY = 0xaa200000
  CONFIG_RAMDISK_ENTRY = 0xa1c17000
```

- `arch/aarch64/linker.lds.S` embarque le noyau, le DTB et le ramdisk dans les
  sections `.kernel`, `.dtb`, `.ramdisk` ;
- `arch/aarch64/load-kernel.c` copie le noyau à `0xaa200000`, le ramdisk à
  `0xa1c17000`, puis saute dans le noyau ;
- `board/samsung/board-a71.c` ne déclare qu'un `simplefb` ;
- aucun pilote MMC/SDHCI, aucun système de fichiers, aucun accès carte SD.

**Conséquence** : l'option C (chargeur de disque) n'est pas une configuration
d'uniLoader, c'est du code nouveau. Voir
`DISK-BOOTLOADER.md` (tag `v0.1-uniloader`).

## D-018 — Données DTS de la carte SD

**Confiance : [V]** — DTS mainline au commit `5d80fcdb…`.

| Élément | Valeur |
|---|---|
| Contrôleur | `sdhc_2` à `0x08804000`, `qcom,sdhci-msm-v5` |
| Bus | 4 bits |
| Horloges | `GCC_SDCC2_AHB_CLK`, `GCC_SDCC2_APPS_CLK`, `RPMH_CXO_CLK` |
| GCC | base `0x00100000`, taille `0x1f0000` |
| `vmmc` | PM6150L LDO9, 2.95–3.1 V |
| `vqmmc` | PM6150L LDO6, 1.648–3.1 V |
| Régulateurs | via **RPMh** (`apps_rsc` à `0x18200000`) |
| Card-detect | TLMM GPIO 69, actif haut |
| Pinctrl | `sdc2_clk`, `sdc2_cmd`, `sdc2_data` |
| DLL / DDR | `0x0007642c` / `0x80040868` |

**Conséquence** : un chargeur bare-metal doit gérer RPMh + GCC + TLMM + SDHCI,
pas seulement SDHCI. Détail et risques : [`DISK-BOOTLOADER-HW.md`](DISK-BOOTLOADER-HW.md).

## D-019 — U-Boot a des pilotes bare-metal sm7150

**Confiance : [V]** — source U-Boot `master`, consultée le 2026-12-14.

Fichiers présents :

| Fichier U-Boot | Rôle |
|---|---|
| `drivers/mmc/msm_sdhci.c` | SDHCI Qualcomm, variante **v5** |
| `drivers/clk/qcom/clock-sm7150.c` | horloges GCC, dont `GCC_SDCC2_AHB/APPS_CLK` |
| `drivers/pinctrl/qcom/pinctrl-sm7150.c` | pinctrl TLMM, dont `sdc2_clk/cmd/data` |
| `drivers/power/regulator/qcom-rpmh-regulator.c` | régulateurs RPMh, dont **PM6150L LDO6/LDO9** |
| `drivers/soc/qcom/rpmh-rsc.c`, `rpmh.c` | transport RPMh |
| `fs/fat/` | FAT16/FAT32 |
| `board/qualcomm/qcom-phone.config` | console USB ACM, fastboot, UMS, bootmenu |

Il n'y a **pas** de DTS/board A71 dans U-Boot, mais le support SoC sm7150
existe. C'est une bien meilleure base que les pilotes Linux pour un chargeur
bare-metal.

**Conséquence** : l'option C peut être un **portage U-Boot** (ou une
extraction de ses pilotes vers uniLoader), au lieu d'une réécriture complète.
Pour un serveur headless, `qcom-phone` apporte en plus une console USB et
fastboot, ce qui corrige le problème de l'écran cassé.

**Build hors appareil validé** : `qcom_defconfig` + `qcom-phone.config` +
`a71.config` avec le DTS mainline A71 produisent `u-boot.bin` (U-Boot + DTB
A71 ajouté). `scripts/build-uboot.sh` assemble le `boot.img` candidat avec
`artifacts/android.dtb` dans l'en-tête. Voir [`UBOOT-PORT.md`](UBOOT-PORT.md).

## D-020 — DTB U-Boot vs DTB uniLoader

**Confiance : [V]** — extraction et compilation hors appareil, 2026-12-14.

| Point | uniLoader (88 332 o, `1a06b9e4…`) | U-Boot base (91 896 o) | U-Boot debug (91 848 o) | U-Boot safe (91 912 o) |
|---|---|---|---|---|
| mémoire | deux plages | taille 0 (SMEM) | taille 0 (SMEM) | deux plages uniLoader |
| SD | `no-1-8-v`, 50 MHz | mainline | mainline | ajoutés |
| USB | `peripheral` | `otg` + role-switch | `peripheral` | `peripheral` |
| DSI/panneau | activé | désactivé | désactivé | désactivé |
| Wi-Fi | `okay` | `disabled` | `disabled` | `disabled` |
| simplefb / reserved-memory | identiques | identiques | identiques | identiques |

Variantes : `base` (référence), `debug` (USB seul, contrôle SMEM),
`safe` (mémoire uniLoader + USB + SD, premier contact). Voir D-021 pour les
deux stratégies mémoire.

Le DTB uniLoader est une version **patchée fonctionnelle**, pas le mainline
brut. Ces patches sont repris dans `uboot/dts/a71-uboot-debug.dtsi` et
`uboot/dts/a71-uboot-safe.dtsi` pour U-Boot. L'écran et le Wi-Fi restent
désactivés côté U-Boot (headless) ; le noyau les réactive avec son DTB chargé
depuis la SD.

Diff sémantique complet : **709 nœuds** dans uniLoader, **706** dans le
mainline ; les trois nœuds manquants sont
`/soc@0/display-subsystem@ae00000/dsi@ae94000/panel@0` et ses sous-nœuds.

Patchs fonctionnels identifiés et repris :

- `mmc@8804000` : `no-1-8-v`, `max-frequency=50 MHz` (variante `safe`) ;
- `usb@a600000` : `dr_mode="peripheral"`, suppression de `usb-role-switch`
  (variantes `debug` et `safe`) ;
- panneau/DSI/Wi-Fi : activés dans uniLoader, laissés désactivés dans U-Boot
  car inutiles au chargeur headless.

Le patch mémoire en deux plages d'uniLoader est repris **uniquement dans
`safe`** ; `debug` et `base` laissent `/memory` vide pour que U-Boot lise
SMEM. Les deux stratégies sont documentées en D-021.

Différences non reprises (volontairement ou non critiques) :

- `phy@88e8000` (QMP USB) activé dans uniLoader, désactivé dans U-Boot ;
- `ldo16` : valeurs min/max non canoniques dans le blob uniLoader ;
- décalages de phandles (panneau en moins), `gpio-ranges`, thermal-zones,
  `smpa3-regulator` : bruit de reconstruction, pas des patchs fonctionnels.

**Le patch source d'origine n'est pas dans le dépôt.** Si tu retrouves le
fichier de patch ou l'arbre uniLoader modifié, il faut le comparer à
`uboot/dts/a71-uboot-debug.dtsi` + `uboot/dts/a71-uboot-safe.dtsi` pour récupérer d'éventuelles modifications
invisibles dans le binaire.

## D-021 — Mémoire U-Boot : SMEM ou banques uniLoader, pas le DTB Android

**Confiance : [V]** — lecture du code U-Boot épinglé et du DTB Android,
2026-12-14. Comportement runtime non testé sur l'appareil.

Chaîne réelle dans `arch/arm/mach-snapdragon/` :

1. `board_fdt_blob_setup()` (`board.c`) garde le DTB **interne** dès qu'il est
   valide ; le DTB fourni par `sboot` n'est utilisé que si l'interne est
   invalide.
2. `qcom_parse_memory()` (`dram.c`) :
   - DTB interne avec `/memory` vide → bascule sur **SMEM**
     (`SMEM_USABLE_RAM_PARTITION_TABLE`) ;
   - DTB **externe** avec `/memory` vide → aucun repli SMEM, la mémoire reste
     vide et U-Boot plante plus loin.
3. Le DTB Android de `artifacts/android.dtb` a un `/memory` de 16 octets tous
   nuls : il ne peut donc **pas** servir de source mémoire.

Le « trou » de D-006 n'est pas un trou physique : la plage basse de 2 Gio
(`0x8000_0000`–`0x1_0000_0000`) a booté jusqu'à l'espace utilisateur
(`docs/BOOT-PROGRESS.md`). Le blocage à 6 Gio venait de la plage unique qui
incluait les ~55 Mio du haut réservés au bootloader, pas de `0xC000_0000`.
Les deux banques d'uniLoader excluent justement ce haut de RAM.

Deux stratégies sont conservées :

- `safe` reprend **les deux banques du DTB uniLoader** :
  `0x8000_0000` + 2 Gio, puis `0x1_0000_0000` + ~3,95 Gio, soit ~5,95 Gio
  au total. C'est une carte **6 Gio** (les ~55 Mio du haut restent au
  bootloader), pas une carte 8 Gio. Sur un modèle 8 Gio, 2 Gio seraient
  inutilisés, sans danger. C'est la carte de référence du DTB patché.
- `debug` et `base` laissent `/memory` vide : U-Boot lit alors **SMEM** et
  obtient la carte réelle de l'appareil, sans valeur codée en dur.

Les deux sont utiles : `safe` teste la carte de référence, `debug` permet
d'isoler un problème mémoire si `safe` n'atteint pas l'USB. Le DTB Android
de l'en-tête reste inutilisable comme source mémoire (son `/memory` est vide).

À vérifier sur appareil :

- `safe` : **validé sur appareil**, `bdinfo` montre les deux banques
  (`0x80000000` + 2 Gio, `0x100000000` + `0xfcb00000`) et `relocaddr =
  0x1fc8a9000` ; le FDT downstream stock (`fdt-sm-a715f`) déclare
  **exactement les mêmes deux banques** (D-028) ;
- `debug` : `fdt print /memory` doit rester vide, `bdinfo` doit annoncer la
  taille réelle lue dans SMEM.

Voir [`UBOOT-FIRST-FLASH.md`](UBOOT-FIRST-FLASH.md).

## D-022 — Logs headless : fastboot `oem console`, pas `oem log`

**Confiance : [V]** — lecture de `drivers/fastboot/fb_command.c` et de
`board/qualcomm/qcom-phone.env`, 2026-12-14. Non testé sur appareil.

- `CONFIG_FASTBOOT_CMD_OEM_CONSOLE` est activé ; la commande réelle est
  `fastboot oem console`. Elle vide `CONFIG_CONSOLE_RECORD` ligne par ligne.
  Le code interne "MORE" (`FASTBOOT_MULTIRESPONSE_START`) est remplacé par des
  réponses `INFO` avant l'envoi : le client fastboot standard n'a pas besoin
  de le connaître.
- Il n'y a **pas** de `oem log` : `CONFIG_FASTBOOT_OEM_BOARD` est désactivé et
  aucune fonction `fastboot_oem_board()` n'existe pour ce board dans U-Boot.
  La doc U-Boot `phones.rst` mentionne `oem log`, mais ce n'est pas implémenté
  ici.
- L'environnement `qcom-phone` par défaut ne met pas `usbacm` dans
  `stdin`/`stdout` : il faut choisir « Enable serial console gadget » dans le
  menu. Écran cassé + navigation à l'aveugle = pas exploitable.
- `preboot=scsi scan` sonde UFS/SCSI avant tout : inutile et risqué pour un
  premier contact.

D'où `uboot/env/a71-fastboot.env` (variantes `debug` et `safe`) :

- `preboot=`, pas de scan de stockage ;
- `bootcmd=run fastboot` : l'appareil expose fastboot au démarrage ;
- `fastboot oem run:"<cmd>"` (deux-points obligatoires : U-Boot découpe le
  nom de commande sur `:`) permet `bdinfo`, `mmc list`, `regulator list`,
  `fdt print`, etc. sans shell ; la sortie se lit avec `oem console` ;
- deux entrées `button_cmd` : Volume Down (PMIC `resin`) et Volume Up (GPIO),
  car un seul des deux pilotes peut se lier.

`scripts/uboot-diag.sh` automatise cette collecte en lecture seule.

## D-023 — USB U-Boot : retirer le PHY USB3/DP sm7150 non supporté

**Confiance : [V]** — lecture de `drivers/phy/qcom/` et du DTS mainline,
2026-12-14. Non testé sur appareil.

Le DTS mainline A71 déclare pour `usb@a600000` :

```dts
phys = <&usb_1_hsphy>, <&usb_1_qmpphy QMP_USB43DP_USB3_PHY>;
phy-names = "usb2-phy", "usb3-phy";
```

Or `usb_1_qmpphy` (`qcom,sm7150-qmp-usb3-dp-phy`) est `status = "disabled"`
et U-Boot ne connaît que `qcom,sc7280-qmp-usb3-dp-phy` et
`qcom,sdm845-qmp-usb3-dp-phy` : aucun driver ne se lie.

`dwc3_setup_phy()` appelle `generic_phy_get_bulk()`, qui échoue si **un seul**
PHY listé ne se lie pas ; l'échec remonte et le contrôleur DWC3 n'est pas
initialisé. Conséquence : pas de fastboot USB du tout.

Correctif dans `uboot/dts/a71-uboot-debug.dtsi` (donc aussi `safe`) :

```dts
&usb_1_dwc3 {
	dr_mode = "peripheral";
	/delete-property/ usb-role-switch;
	phys = <&usb_1_hsphy>;
	phy-names = "usb2-phy";
};
```

Le mode `maximum-speed = "high-speed"` du DTS est conservé : USB 2.0 suffit
pour fastboot. Le PHY QUSB2 (`qcom,qusb2-v2-phy`) a bien un driver U-Boot.
Le validateur vérifie désormais `phys` (un seul élément) et `phy-names`.

## D-024 — Buffer fastboot : adresse Kconfig hors RAM, utiliser LMB

**Confiance : [V]** — lecture de `qcom-phone.config`, `board.c` et du DTS,
2026-12-14. Non testé sur appareil.

`qcom-phone.config` fixe :

```text
CONFIG_FASTBOOT_BUF_ADDR=0x1A000000
CONFIG_FASTBOOT_BUF_SIZE=0x7000000
```

Or la RAM de l'A71 commence à `0x80000000` : `0x1A000000` n'est pas une
adresse RAM valide. Le commentaire de `board/qualcomm/qcom-phone.env` le
dit : « Fastboot is keen to use the address from kconfig, but we allocate
its buffer at runtime. »

`board_late_init()` (`arch/arm/mach-snapdragon/board.c`) alloue le buffer
avec LMB et publie son adresse dans `fastboot_addr_r`. Il faut donc lancer :

```text
fastboot -l $fastboot_addr_r usb 0
```

c'est-à-dire `run fastboot`, et **pas** `fastboot usb 0` nu. L'environnement
`uboot/env/a71-fastboot.env` utilise `bootcmd=run fastboot`.

À vérifier sur appareil : `printenv fastboot_addr_r` doit être dans une
plage RAM (`0x8…` ou plus), et `fastboot getvar max-download-size` doit
répondre `0x7000000`.

## D-025 — `oem console` : boucle DWC3 et overflow du buffer

**Confiance : [V]** — corrigé et **validé sur appareil le 2026-12-17**.
Observé sur SM-A715F 6 Go.

Logs réels :

```text
dwc3-generic-peripheral usb@a600000: request ...c0 was not queued to ep1in-bulk
(suite répétée)
FAILED (remote: 'Error reading console')
```

Cause : `fastboot_tx_write()` (`drivers/usb/gadget/f_fastboot.c`) appelle
`usb_ep_dequeue()` avant chaque réponse, même quand la requête précédente
est déjà terminée. Le driver DWC3 journalise alors une erreur. Chaque ligne
de `oem console` provoque une nouvelle erreur, elle-même enregistrée dans
`CONFIG_CONSOLE_RECORD` : le buffer ne se vide jamais, il déborde
(`GD_FLG_RECORD_OVF`), et `console_record_readline()` renvoie `-ENOSPC`.

Correctif local :

- `uboot/patches/0001-dwc3-gadget-ignore-dequeue-of-unqueued-request.patch` :
  `dwc3_gadget_ep_dequeue()` traite une requête non queued comme un no-op
  (au lieu de `dev_err`) ;
- `CONFIG_CONSOLE_RECORD_OUT_SIZE=0x10000` (64 Kio) pour garder tout le log
  de boot A71 ;
- `scripts/build-uboot.sh` applique les patches de `uboot/patches/` après un
  `git checkout -f` du commit épinglé.

Références : discussions U-Boot « USB: error messages on DWC3 gadget endpoint
dequeue » (Rasmus Villemoes) et « usb: gadget: fastboot: avoid stale IN
dequeue » (Sam Day).

Image `safe` reconstruite avec ce patch et celui de D-026 : `e88fbb10…`.
Après reflash, `fastboot oem console` se termine bien par `OKAY`, sans
répétition DWC3. Validé dans
`out/uboot/device-2026-12-17/console-patched.txt`.


## D-033 — Installateur SD générique + build orchestré

**Confiance : [V]** pour la chaîne construite et le boot validé ; **[N]** pour
les variantes non testées (`--no-expand`, `--root-password`, flash en une
passe).

Le chemin U-Boot/sdboot remplace `a71-setup.sh`/`a71-install.sh` (uniLoader)
par :

```text
./build.sh --install-deps     dépendances hôte (apt/dnf/pacman)
./build.sh --local-deps       fdisk/kmod sans root (Debian/Ubuntu)
./build.sh                    fetch → toolchain → noyau → rootfs → SD
./install.sh sd /dev/sdX      écriture, extension, config, flash
./install.sh flash            U-Boot sdboot sur BOOT
./install.sh                  menu build/install/flash
```

`install.sh` reprend les garde-fous de `lib/disk-guard.sh` :
périphérique amovible, non monté, hors disque système, confirmation exacte.
Après écriture, il étend la partition 1 à toute la carte (`sfdisk` +
`resize2fs`), applique `/etc/hostname`, `/etc/hosts`, `/etc/timezone`,
`/etc/localtime`, `/root/.ssh/authorized_keys`, puis peut flasher
`out/uboot/sdboot/...` avec heimdall.

`build.sh` orchestre les scripts existants sans les réécrire :
`fetch-sources.sh`, `prepare-toolchain.sh`, `prepare-rootfs.sh`,
`scripts/internal/prepare-apk-bootstrap.sh`, `kernel-build.sh`,
`integrate-kernel-modules.sh`,
`build-rootfs-functional.sh`, `build-initramfs.sh`, `build-kernel.sh`,
`scripts/internal/make-headless-dtb.py`, `build-uboot.sh`,
`scripts/internal/finalize-rootfs-boot.sh`,
`build-rootfs-image.sh`, `build-sd-image.sh`.

`scripts/internal/make-headless-dtb.py` supprime l'étape manuelle de patch du
DTB : il désactive
framebuffer/GPU, déclare les deux banques mémoire, limite la SD à
`max-frequency = <50 MHz>` sans 1.8 V, et force le DWC3 en peripheral/USB2.
Le DTB produit est vérifié après recompilation.

## D-032 — Scripts overlay du rootfs en 0644 : gadget muet

**Confiance : [V]** — image 3.22.8 inspectée et bootée, 2026-12-17.

Le rootfs 3.22.8 boote (écran noir headless), l'UDC est bien
`a600000.usb`, mais aucun gadget USB ne monte. Cause : la politique de modes
`configs/rootfs-mode-policy.txt` ne listait pas les scripts ajoutés en
surcouche, qui ont été écrits en **0644** dans l'image :

```text
/usr/local/sbin/usb-gadget.sh   0644
/etc/init.d/a71-console         0644
/sbin/a71-system                0644
```

Le service `a71-usb` appelle `/usr/local/sbin/usb-gadget.sh start` : sans
bit exécutable, il échoue, donc pas de RNDIS/ECM/ACM, pas de `usb0`/`usb1`,
pas de console ACM.

Correctif : lignes `f 0755` pour `usb-gadget.sh`, `a71-console`, `a71-route`,
`a71-clock`, `a71-system` et `10-a71-rescue.start`. Test immédiat :
`chmod 755` sur ces fichiers dans le rootfs monté, puis reboot.

Image reconstruite avec les modes corrigés (vérifiés par `debugfs stat`) :


```text
A71ROOT.ext4  ffcbbab5c50168ad8d21330e38d94bb5269ee940303f8c1decc780b833f7cfda
a71-sd.img    a597dbadcbc5ab6313f287ba577a444a75c0245e4926063be20456106faa2115
```

Le pipeline A/B a aussi révélé un bug de publication : `cmp -l` renvoie 1
quand les images diffèrent, et `set -o pipefail` faisait sortir le script
avant la copie de `A71ROOT.ext4` ; corrigé par `|| true` sur la capture des
champs variables. `bbsuid_source` est désormais dérivé du paquet réel
(`1.37.0-r21`), et `module_count` du résumé utilise la valeur attendue (581).

## D-031 — Rootfs 3.22.8 + image SD reproductibles

**Confiance : [V]** pour le contenu, **[N]** pour le boot sur la nouvelle SD.
2026-12-17.

Pipeline complet :

```text
out/a71-base-3.22.8.tar.gz
  + modules noyau A71 (581)
  + minirootfs x86_64 (apk) / aarch64 (modes)
  → work/rootfs/rootfs-functional (117 paquets, 3.22.8)
  → work/sdcard/A71ROOT.ext4
  → work/sdcard/a71-sd.img
```

Caractéristiques :

- `/init -> /sbin/init`, fstab `LABEL=A71ROOT` ;
- `/boot/Image-embedded` (noyau 6.18 + initramfs intégré) ;
- `/boot/a71-headless.dtb` ;
- gadget RNDIS + ECM + **ACM** et service `a71-console` ;
- `sudo` retiré (politique de modes : pas de setuid) ;
- 581 modules, `modules.dep` généré par `kmod depmod` ;
- image ext4 1 Gio, label `A71ROOT`, `e2fsck` OK ;
- image disque 1 074 790 400 octets.

Hashes :

```text
A71ROOT.ext4  d07ec4a056c31b32ae51bd195cd9ff0d34e61eaad418087aa89fd9ddd4a5a641
a71-sd.img    535699442631cf2179daa3aaa19f23c47a29d2e2e4c2df6c9d092827e1ee9d32
```

L’ext4 n’est pas **bit-identique** entre deux builds A/B (timestamps,
checksums de métadonnées), mais le contenu, les liens, modes, UID/GID et le
manifeste sont identiques ; le build A est publié. Le script
`build-rootfs-image.sh` doit être lancé avec `A71_H2_KEEP=1` pour conserver
les images A/B jusqu’à la publication (workaround documenté).

## D-030 — Noyau config dist : écran + PHY USB en dur

**Confiance : [V]** pour la config, **[N]** pour le boot appareil.
2026-12-17.

Le noyau reconstruit avec la config exacte de `dist/boot.img`
(`out/linux-boot/kernel.config.dist`) a :

```text
CONFIG_DRM_MSM=y
CONFIG_REGULATOR_QCOM_REFGEN=y
CONFIG_PHY_QCOM_QMP_COMBO=y
CONFIG_TYPEC_QCOM_PMIC=y
CONFIG_USB_DWC3_QCOM=y
```

contrairement au noyau « propre » (pmaports + a71-extra) qui a
`DRM_MSM` absent et `QMP_COMBO`/`TYPEC_QCOM_PMIC` en modules, modules absents
du rootfs. C'est la cause des artefacts écran et de l'absence d'UDC.

Images de test (RAM, sans flash) :

```text
out/linux-boot/boot-linux-display-test.img   écran activé, USB3 conservé
out/linux-boot/boot-linux-headless-dist.img écran/GPU/simplefb désactivés, USB3 conservé
```

Le DTB écran vient de `out/linux-boot/a71.dtb` (uniLoader Linux, USB3 PHY
okay). Le DTB headless est le même avec GPU/MDSS/simplefb désactivés.

## D-029 — Noyau propre : DRM_MSM absent, artefacts écran

**Confiance : [V]** pour la config, **[N]** pour le boot headless.
Observé le 2026-12-17.

Le noyau construit depuis `configs/upstream/pmaports-sm7150.config` +
`configs/a71-extra.config` **n'active pas le display** :

```text
out/kernel.config                 : # CONFIG_DRM_MSM is not set
                                    # CONFIG_REGULATOR_QCOM_REFGEN is not set
out/linux-boot/kernel.config.dist : CONFIG_DRM_MSM=y
                                    CONFIG_REGULATOR_QCOM_REFGEN=y
```

Le noyau de `dist/boot.img` (uniLoader) avait `DRM_MSM=y` et
`REGULATOR_QCOM_REFGEN=y` ; c'est pour ça qu'il pilotait l'écran. Le noyau
propre ne binde ni MSM/DSI ni le panneau : l'écran reste dans l'état laissé
par le bootloader, d'où les artefacts, et le fbcon/simplefb peut donner
l'impression d'un figement.

Pour un serveur headless, on ne veut pas de display. Le DTB
`uboot/dts/a71-linux-headless.dts` part du DTB U-Boot `safe` (mémoire deux
banques, USB peripheral, SD 50 MHz) et désactive en plus :

- `gpu@5000000` ;
- `display-subsystem@ae00000` ;
- `simple-framebuffer` dans `/chosen`.

Image de test : `out/linux-boot/boot-linux-headless-test.img` (39 Mo).
Si le boot headless est stable, on garde ce DTB pour le serveur. Si on veut
l'écran, il faut reconstruire le noyau avec
`out/linux-boot/kernel.config.dist` (ou activer `DRM_MSM` +
`REGULATOR_QCOM_REFGEN` + le panneau).

## D-028 — FDT downstream stock A71 : confirmation mémoire/SD/USB

**Confiance : [V]** — FDT lu depuis
`sm7150-mainline/downstream-fdt`, fichier `fdt-sm-a715f` (564 883 o),
2026-12-17.

Le FDT stock du SM-A715F (`model = "Samsung A71 PROJECT Rev0.6"`) confirme :

- **mémoire** : `reg = <0x0 0x80000000 0x0 0x80000000
  0x1 0x0 0x0 0xfcb00000>` — exactement les deux banques de la variante
  `safe` (2 Gio + ~3,95 Gio, haut de RAM réservé) ;
- **carte SD** : `sdhci@8804000`, bus 4 bits, horloges jusqu'à 200 MHz,
  alimentation 2,95 V ; notre `safe` reste conservateur (`no-1-8-v`,
  50 MHz), ce qui fonctionne avec la carte testée ;
- **USB3/DP** : `phy@88e8000` en `status = "disabled"`, ce qui confirme
  qu'il ne faut pas le mettre dans `phys` côté U-Boot (D-023) ;
- **écran** : `cont_splash_region@9c000000` (0x1700000, 23 Mio) alors que
  `simple-framebuffer` n'utilise que `0x9e3400` (1080×2400×32) ;
- **boutons** : `gpio_keys/vol_up` ; le reste passe par le PMIC (PON).

Inventaire `sm7150-mainline` au 2026-12-17 :

| Dépôt | Utilité pour l'A71 |
|---|---|
| `linux` | SM7150 upstream, **pas de DTS A71** ; le DTS A71 reste dans `WiiPlayer2/linux-sm7150` |
| `u-boot` | SM7150 clocks/pinctrl, **pas de DTS A71** ; toujours `pin_count=126` et dequeue fastboot inconditionnel, donc nos patches restent nécessaires |
| `downstream-fdt` | **référence stock A71** (mémoire, SD, USB, écran) |
| `nightly-builds` | Xiaomi uniquement, pas d'A71 |
| `pmaports` | paquet générique `sm7150`, pas de device Samsung A71 |

Conclusion : le choix de source (noyau `WiiPlayer2/linux-sm7150`, U-Boot
upstream + patches locaux) reste le bon ; le FDT downstream valide la carte
mémoire et l'USB2-only.

## D-027 — `dist/boot.img` contient noyau 6.18 + DTB + initramfs

**Confiance : [V]** pour l'extraction, **[N]** pour le boot via U-Boot.
Découvert le 2026-12-17.

La section kernel de `dist/boot.img` (41 280 904 o) n'est pas un simple
bootloader : elle contient un **noyau Linux ARM64 6.18.0-rc1-a71+**, le DTB
mainline A71 (`1a06b9e4…`, 88 332 o) et un **initramfs gzip de 15,4 Mo**
(33,1 Mo décompressé) dont le script `/init` est le sélecteur de mode a71
(`switch_root` vers `/dev/mmcblk2p1`). Le noyau a `CONFIG_EXT4_FS=y`,
`CONFIG_MMC_SDHCI_MSM=y` et les modules du rootfs sont en
`/lib/modules/6.18.0-rc1-a71+`.

`scripts/extract-linux-boot.py` extrait de `dist/boot.img` :

```text
out/linux-boot/Image-a71          41 280 904 o
out/linux-boot/a71.dtb                88 332 o
out/linux-boot/initramfs.cpio.gz  15 428 599 o
```

Ces fichiers permettent un **boot RAM** via `fastboot boot` (sans toucher à
`BOOT` ni à la SD), puis un boot persistant depuis `/boot` de la SD.

--- 

## D-026 — pinctrl SM7150 : `sdc2_data` absent de la table

**Confiance : [V]** — corrigé et **validé sur appareil le 2026-12-17** :
la carte SA32G (28,9 Gio) est détectée en 4-bit, 50 MHz, SD High Speed.

Log réel :

```text
msm_sdc mmc@8804000: pinctrl_select_state_full: pinctrl_config_one: err=-2
MMC: no card present
```

Cause : dans `drivers/pinctrl/qcom/pinctrl-sm7150.c`,
`sm7150_data.pin_data.pin_count` vaut `126`, alors que
`special_pins_start = 119` et que `msm_special_pins_data[]` contient
**8** entrées (119..126). Le pin `sdc2_data` est donc à l'index 126, hors
de la boucle de `pinctrl_pin_name_to_selector()` (0..125). La conversion
nom → sélecteur renvoie `-ENOENT`, et l'état pinctrl `sdc2-on-state` échoue.

Correctif local
`uboot/patches/0002-pinctrl-sm7150-include-sdc2-data-special-pin.patch` :
`pin_count = 127` (119 GPIO + 8 spéciaux), ce qui applique bien
CLK/CMD/DATA et le GPIO de détection de carte.

Autre warning du même boot, non corrigé :

```text
MMC: Power domain id (0) not supported
```

Le power domain RPMh du SDCC n'est pas supporté par `qcom-rpmhpd.c` ; le
contrôleur se lie quand même (`mmc@8804000: 2`). À confirmer avec une carte
SD insérée après reflash.

---

## Questions ouvertes

| # | Question | Comment trancher |
|---|---|---|
| Q-01 | `/dev/sda32` est-elle USERDATA ? | T3, lecture seule + sauvegarde |
| Q-02 | Nœuds MMC réels de la carte SD ? | T10 (`/sys/class/mmc_host`) |
| Q-03 | Adresses runtime uniLoader/noyau/DTB ? | `/proc/iomem`, dmesg, instrumentation |
| Q-04 | Kexec fonctionne-t-il sur ce SM7150 ? | prototype B sur appareil |
| Q-05 | Le DTB Android doit-il rester versionné ? | décision C1/C2 |
| Q-06 | `--allow-untrusted` peut-il être retiré ? | nouvelle clé Alpine dans `alpine-keys` |
| Q-07 | `tests/phase1` peut-il devenir hermétique ? | remplacer les dépendances `work/` par des fixtures |
| Q-08 | Actions GitHub à jour (Node 20 → 24) ? | PR avec permission `workflows` |

## Modèle pour une nouvelle fiche

````markdown
## D-0XX — Titre court

**Confiance : [V|R|D|M|N|É]** — date, contexte.

Fait observé.

Preuve / commande :

```bash
commande reproductible
```

Conséquence pratique.

À faire / question restante.
````
