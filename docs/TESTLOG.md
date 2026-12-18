# Journal des tests sur appareil réel

Matériel : Samsung Galaxy A71 (SM-A715F), bootloader déverrouillé
(`verifiedbootstate=orange`), 6 Go, révision 6, bootloader
`A715FXXSBDXB1`, région XEO. LineageOS 23.2 installé dans `super`.
Partition `boot` = 64 Mio (PIT : 74 partitions, dont `BOOT`, `RECOVERY`,
`VBMETA`, `VBMETA_SAMSUNG`).

## Outils

- **heimdall 1.4.2** compilé depuis les sources, avec deux correctifs :
  `libusb_reset_device()` avant le handshake (PR #478) et timeout du
  handshake porté à 5 s. Sans cela : `Failed to receive handshake response`
  puis `Failed to send handshake` jusqu'au redémarrage du téléphone.
- **odin4** testé (handshake échoue également).
- QEMU `-M virt` pour valider le noyau et le rootfs hors matériel.

## Chronologie

1. Flash de `boot-uniloader.img` (uniLoader + noyau + DTB + initramfs) :
   `BOOT upload successful` à 100 %, mais au redémarrage le téléphone revient
   en Download mode.
2. Variantes testées sans succès :
   - `boot-direct.img` (noyau gzip + initramfs + DTB mainline) ;
   - image « noyau LineageOS + notre initramfs » → le noyau LineageOS démarre
     (logo figé), ce qui prouve que le bootloader accepte nos images ;
   - configs `defconfig` + fragment `sm7150.config` puis config postmarketOS
     `config-postmarketos-qcom-sm7150.aarch64` ;
   - `VA_BITS` 52 puis 48, `nokaslr`, `DRM_MSM` désactivé, framebuffer sans
     horloge, DTS 696 / 1037 / 931 lignes, `clk_ignore_unused
     pd_ignore_unused` ;
   - chargement en RAM haute (`0xaa200000`) puis basse (`0x80080000`).
3. Noyau 6.18 (branche `2025-10-13-display` du fork) : même figement.
4. QEMU : le même `Image` + `initramfs.cpio.gz` démarre et exécute `/init`
   (bannière affichée) → l'image est saine, le blocage est spécifique au
   matériel.

## Sondes bas niveau (harnais uniLoader)

uniLoader est remplacé par un payload de quelques dizaines d'octets qui
répond en couleurs sur le framebuffer (`docs/probes/`).

| Sonde | Résultat | Interprétation |
|---|---|---|
| peinture 40 o | jaune | uniLoader copie et saute correctement |
| état CPU | EL1, MMU off, caches off | état d'entrée attendu par Linux |
| magie FDT | vert | le DTB passé en x0 est un FDT valide |
| `smc #0` (PSCI_VERSION) | vert | les appels SMC depuis EL1 fonctionnent |
| payload 21 Mo, stub à la fin | bleu | aucune troncature par le bootloader |
| DTB mainline dans l'en-tête boot.img | Download mode | sboot refuse notre DTB |
| entrée du noyau patchée (marqueurs) | bleu | **le noyau s'exécute** |
| lecture `0xa1300000` (ramoops) | bloqué | zone peut-être protégée, à confirmer |

## Cause du « uniLoader ne démarre même pas » (retour Download mode)

Le `boot.img` produit initialement mettait le **DTB mainline** dans la section
`dtb` de l'en-tête. `sboot` le refuse et retombe en Download mode. Vérifié
avec une sonde : uniLoader minuscule (payload peinture) + DTB mainline dans
l'en-tête → Download mode ; avec le DTB Android/Lineage → uniLoader s'exécute
et affiche « Booting kernel… ».

Correctif : `android.dtb` (extrait du `boot.img` LineageOS par
`scripts/extract-dtb.py`) dans l'en-tête, DTB mainline embarqué dans
uniLoader. Voir `artifacts/boot-uniloader-fixed.img` et
`artifacts/boot-uniloader-small.img`.

**Vérifié sur appareil (21/10/2026)** : `boot-uniloader-fixed.img`
(créneau noyau 37 Mo) flashe à 100 % et atteint bien « Booting kernel… » ;
il ne retombe plus en Download mode. Le noyau se fige ensuite, comme avant.

## 2026-12-17 — U-Boot `safe` : premier contact USB (validé)

Matériel : SM-A715F, **6 Go**, bootloader `A715FXXSBDXB1`.

Image flashée : variante `safe` (U-Boot + DTB A71 avec les deux banques
mémoire d'uniLoader, USB `peripheral`, fastboot au démarrage), hash de build
`a885f7fe41d578436887bb70a672b9ce74ed189d37db55686b7a814ce5577411`.
Flash `--BOOT` via heimdall 1.4.2 patché, sans autre partition touchée.

Résultat après redémarrage :

```text
Bus 005 Device 007: ID 18d1:4ee0 Google Inc. Nexus/Pixel Device (fastboot)
```

Interprétation :

- `sboot` **accepte** le `boot.img` U-Boot (en-tête v2 + DTB Android) ;
- U-Boot **s'exécute** et expose le gadget fastboot `18d1:4ee0` ;
- le chemin USB DWC3 + PHY QUSB2 + `dr_mode="peripheral"` fonctionne ;
- le buffer fastboot est actif (pas de crash immédiat).

Diagnostics récupérés :

```text
fastboot devices : 2413178771   Android Fastboot
version-bootloader : U-Boot 2027.01-rc4-g496cb67596cf-dirty
product : samsung-a715f
MMC : mmc@8804000: 2
MMC : no card present
```

Le log de boot montre aussi :

- `Power domain id (0) not supported` (RPMh PD du SDCC) ;
- `msm_sdc mmc@8804000: pinctrl_select_state_full: pinctrl_config_one:
  err=-2` : bug `pin_count` du pinctrl SM7150, `sdc2_data` absent de la
  table (D-026), corrigé par patch ;
- des erreurs UFS (`ufshc@1d84000`, `qmp-ufs`) : UFS non utilisé, attendu ;
- une répétition de `dwc3-generic-peripheral ... request ... was not queued
  to ep1in-bulk`.

`fastboot oem console` a échoué après 503 lignes :
`FAILED (remote: 'Error reading console')`. Cause : le flood DWC3 remplit le
buffer `CONFIG_CONSOLE_RECORD` et le fait déborder (D-025). Correctifs
locaux : patch DWC3, buffer 64 Kio, patch pinctrl SM7150 (D-026), image
`safe` reconstruite (`e88fbb10…`).

Après reflash de l'image corrigée (`e88fbb10…`), `console-patched.txt`
montre :

- plus aucune répétition `was not queued to ep1in-bulk` (D-025 corrigé) ;
- plus d'erreur `pinctrl_config_one: err=-2` sur `mmc@8804000` (D-026
  corrigé au boot) ;
- `fastboot oem console` se termine proprement par `OKAY`.

`bdinfo` confirme la carte mémoire de `safe` :

```text
DRAM bank 0 : 0x80000000, size 0x80000000  (2 Gio)
DRAM bank 1 : 0x100000000, size 0xfcb00000 (~3,95 Gio)
relocaddr   : 0x1fc8a9000
LMB memory  : 0x80000000-0x1fcafffff, 0x17cb00000 bytes (~5,95 Gio)
```

`mmc list` montre le contrôleur SD :

```text
mmc@8804000: 2 (SD)
```

`fdt print /memory` a échoué car le pointeur de travail `fdt` n'était pas
configuré ; c'est une erreur de commande, pas de mémoire. `scripts/uboot-diag.sh`
fait maintenant `fdt addr $fdtcontroladdr` avant `fdt print`.

`bdinfo` montre aussi `Video: framebuffer@9c000000 active` (simplefb), ce qui
confirme la réservation écran.

Carte SD testée (déjà insérée) :

```text
Device          : mmc@8804000
Name            : SA32G
Capacity        : 28.9 GiB
Bus Speed       : 50000000
Mode            : SD High Speed (50MHz)
Bus Width       : 4-bit
High Capacity   : Yes
```

Le correctif pinctrl D-026 est donc validé fonctionnellement : la carte est
détectée en 4-bit/50 MHz.

`uboot-diag.sh` renvoyait « Empty console » : il passait `oem run:<cmd>` en un
seul argument. Corrigé en `fastboot oem "run:<cmd>"` (deux arguments).

Partitionnement de la carte : MBR/DOS, **une seule partition** de 1 Gio
(type 83, ext4), rootfs Alpine complet (`bin`, `etc`, `init`, `lib`…), sans
`/boot` ni noyau.

`dist/boot.img` contient en fait le noyau cible 6.18.0-rc1-a71+, le DTB A71
et l'initramfs du projet (D-027). Extraction :

```text
out/linux-boot/Image-a71          41 280 904 o
out/linux-boot/a71.dtb                88 332 o
out/linux-boot/initramfs.cpio.gz  15 428 599 o
out/linux-boot/boot-linux-test.img 56 807 424 o
```

Test RAM effectué avec `boot-linux-test.img` : Linux démarre, avec la
bannière uniLoader avant (le payload extrait de `dist/boot.img` est
uniLoader). Le rootfs Alpine est atteint.

Inventaire `sm7150-mainline` (2026-12-17) :

- `linux` : SM7150 upstream, **pas de DTS A71** ;
- `u-boot` : clocks/pinctrl SM7150, **pas de DTS A71**, et toujours
  `pin_count=126` + dequeue fastboot inconditionnel ;
- `downstream-fdt/fdt-sm-a715f` : FDT stock A71 ; mémoire
  `0x80000000` + 2 Gio et `0x100000000` + `0xfcb00000`, exactement `safe` ;
- `nightly-builds` : Xiaomi uniquement ; `pmaports` : pas de device A71.

Noyau propre construit depuis `WiiPlayer2/linux-sm7150` @
`5d80fcdb…` :

```text
out/Image          23 572 992 o, 6.18.0-rc1-a71+
out/dtb                86 Ko
out/kernel.config      226 Ko
```

Le vermagic du noyau (`6.18.0-rc1-a71+ SMP preempt mod_unload aarch64`)
correspond aux modules du rootfs. Image de test RAM sans uniLoader :

```text
out/linux-boot/boot-linux-clean-test.img  39 100 416 o
```

Test `fastboot boot` du noyau propre : Linux démarre, puis **artefacts et
figement** de l'écran. Cause probable : `CONFIG_DRM_MSM` et
`CONFIG_REGULATOR_QCOM_REFGEN` absents du noyau propre (D-029), alors que le
noyau uniLoader les a en `=y`.

Variante headless préparée : DTB `a71-headless.dtb` (GPU, MDSS et simplefb
désactivés) + noyau propre + initramfs a71 :

```text
out/linux-boot/boot-linux-headless-test.img  39 100 416 o
```

Le noyau headless (config pmaports) n'a ni UDC ni réseau : `QMP_COMBO` et
`TYPEC_QCOM_PMIC` sont des modules absents du rootfs, et le DTB headless
était basé sur le DTB U-Boot `safe` sans PHY USB3 (D-030).

Noyau reconstruit avec la config exacte de `dist/boot.img` :
`DRM_MSM=y`, `REGULATOR_QCOM_REFGEN=y`, `QMP_COMBO=y`, `TYPEC_QCOM_PMIC=y`.
Images prêtes :

```text
out/linux-boot/boot-linux-display-test.img    (écran + USB)
out/linux-boot/boot-linux-headless-dist.img   (headless + USB)
```

Test `boot-linux-display-test.img` : kernel panic « unable to mount rootfs ».
Cause probable : le script `/init` de l'initramfs ne cherche que
`/dev/mmcblk1*` et `/dev/mmcblk2*`, alors que la carte peut être
`/dev/mmcblk0` avec ce noyau.

Initramfs corrigé : scan de `/dev/mmcblk*p*` et `/dev/mmcblk*`, montage de
la première partition ext4 contenant `/etc/alpine-release` ou `/init`, et
affichage des block devices dans `/dev/kmsg` si rien n'est trouvé.

Nouvelles images :

```text
out/linux-boot/boot-linux-display-fixed.img   (écran + USB)
out/linux-boot/boot-linux-headless-fixed.img  (headless + USB)
```

Le script `/init` du dépôt (`initramfs/init`) avait la même liste figée
`mmcblk1`/`mmcblk2` : corrigé pour scanner toutes les partitions MMC, avec
logs des block devices.

Pour éliminer aussi le ramdisk externe, le noyau a été reconstruit avec
l'initramfs corrigé **intégré** :

```text
out/Image-embedded          40 Mo, 6.18.0-rc1-a71+
out/linux-boot/boot-linux-embedded-display.img
out/linux-boot/boot-linux-embedded-headless.img
```

Image de debug ACM prête :

```text
out/linux-boot/boot-linux-acm-debug.img  41 205 760 o
```

Elle contient le noyau config dist + initramfs ACM intégré + DTB headless
(USB3 conservé, écran/GPU/simplefb désactivés). L'initramfs ne monte pas le
rootfs : il crée un gadget ACM et lance un shell sur `/dev/ttyGS0`.

Test : `fastboot boot`, puis `lsusb | grep 1d6b:0104` et
`screen /dev/ttyACM0 115200`. Dans le shell : `dmesg`, `ls /sys/class/udc`,
`ls /dev/mmcblk*`, puis montage manuel de la SD.

## Conclusions

- La chaîne de boot est correcte jusqu'au saut dans le noyau.
- Le noyau mainline **s'exécute** mais n'atteint ni la console ni l'init.
- Le bootloader Samsung n'accepte que le DTB Android/Lineage dans l'en-tête
  `boot.img` : le boot direct est impossible, uniLoader est obligatoire.
- Le fork du porteur (`device/samsung-a71`) contient l'historique de mise au
  point (« Kernel boots somehow », « Device does not crash anymore after
  booting », « USB gadget is now working »…) mais notre build reproduit un
  figement précoce.

## Pistes ouvertes

- Console série `ttyMSM0` (non documentée pour ce modèle).
- Paquet pmaports du porteur (`git.web.home.dark-link.info`, inaccessible).
- Noyau minimal (fbcon + initramfs + USB uniquement).
- Lecture fiable de ramoops/pstore.

## 2026-12-17 — Rootfs 3.22.8 validé sur appareil (U-Boot sdboot)

Boot à froid depuis la carte SD, U-Boot `sdboot`, DTB headless (écran noir
normal). Résultat dans la console ACM :

```text
/etc/alpine-release = 3.22.8
rc-service a71-usb status = started
usb0  172.16.42.1/24  UP
usb1  172.16.43.1/24  UP
default via 172.16.42.132 dev usb0
```

La console root est fournie par `a71-console` sur `/dev/ttyGS0`. Le défaut
précédent (UDC présent, aucun USB) venait des scripts en 0644 ; les modes
0755 sont maintenant appliqués dans la politique, le rootfs et l'image
(`debugfs stat` le confirme).

Installation validée par le nouveau chemin :

```text
build.sh              # noyau + U-Boot + rootfs + ext4 + SD
install.sh sd       # écriture, extension, config, flash
install.sh flash            # U-Boot sdboot sur BOOT
install.sh          # menu équivalent
```

Restant à valider sur une **autre** carte : `--no-expand`, `--root-password`,
`--flash-sdboot` en une seule passe, et le rollback Android.

## 2026-12-17 — Validation locale hors appareil (agent)

Aucun téléphone, aucun disque réel, aucun flash dans cette section. Résultats
reproductibles sur l'hôte de développement.

| Commande | Résultat |
|---|---|
| `bash tests/hardening/run-tests.sh` | 28 réussites, 0 échec |
| `bash tests/uboot/run-tests.sh` | 15 réussites, 0 échec (images locales présentes) |
| `shellcheck -x` sur tous les `*.sh` suivis, `install.sh`, `build.sh` | 0 diagnostic |
| `bash -n` sur les mêmes fichiers | OK |
| `python3 -m py_compile scripts/*.py scripts/internal/*.py` | OK |
| `./scripts/check-no-blobs.sh` | OK, seule exception `artifacts/android.dtb` |
| `python3 scripts/check-doc-links.py` | 0 lien mort |
| `./scripts/repro-check.sh` | `dtb` et `base` identiques ; `ext4` et `sd` différents (horodatages, exception connue) |
| `./scripts/clean-clone-build.sh --quick --ref feature/disk-bootloader` | base 3.22.8 construite depuis un clone vierge (18 Mo) |
| `./build.sh --only rootfs/ext4/sd --force` | OK ; image vérifiée par `check-sd-image.py` |
| `debugfs` sur l'image | `/init -> /sbin/init`, `a71-console` en 0755 avec `getty`, `/etc/securetty` présent |
| `./tests/build-chain/run-tests.sh --from-worktree --reuse-sources` | **OK 1..9** : noyau, base, 581 modules, vermagic `6.18.0-rc1-a71+`, rootfs fonctionnel (6 min 18 s) |

Le test 1–9 a utilisé un arbre de travail copié, `src/` et `toolchain/`
réutilisés, et des outils hôte extraits localement (`bison`, `flex`, `xxd`,
`rsync`, `dtc`, `bc`, `cpio`) ; `work/` et `out/` étaient vierges. Le test
`build-chain` de la CI fera la même chaîne avec un clone et des sources
propres.

Pendant ce test :

- `apk.static` a affiché une fois `ERROR: 165 errors updating directory
  permissions` à l'étape `base` : bénin, expliqué ci-dessous et dans
  `docs/REPRODUCIBILITY.md` ;
- **aucune** ligne `tar: Ignoring unknown extended header keyword
  'APK-TOOLS.checksum.SHA1'` n'est apparue après le filtre
  `--warning=no-unknown-keyword`.

Non exécuté **localement** dans cet environnement (la CI le fait ou le fera) :

- `tests/installer-e2e/run-tests.sh` : pas de root/sudo ni de `/dev/loop-control`
  ici ; le job CI `installer-e2e` passe (19 réussites, 1 skip flash) ;
- `./build.sh --only heimdall` : `libusb-1.0-0-dev` absent ici ; le job CI
  `Heimdall depuis les sources` passe ;
- les étapes 10 à 17 (U-Boot, Heimdall, finalize, ext4, SD) en local : le
  test 1–9 s'arrête volontairement à `rootfs` ;
- T-A à T-K : tâches humaines, voir `docs/A-TESTER.md`.

**Changement de comportement** : la console ACM demande désormais un `login`
root (mot de passe défini à l'installation). Le test T-C doit être refait ; le
journal du 2026-12-17 ci-dessus décrit l'ancien comportement (`sh -i`).

## 2026-12-18 — Correctif couche `base/`, validateur et clean clone 1–17

Aucun appareil, aucun flash. Arbre propre (`git archive HEAD`, pas de `work/`,
`out/`, `src/` ni `toolchain/` préexistants), outils hôte extraits localement
(`bison`, `flex`, `xxd`, `rsync`, `dtc`, `bc`, `cpio`, `libusb`) :

```text
run-tests.sh: OK - 1..17, 581 modules, vermagic 6.18.0-rc1-a71+,
              rootfs fonctionnel, U-Boot et SD
```

- `validate-rootfs.sh` à l'étape 9 : **115 checks, 0 non-conformité** ;
- services `a71-usb`, `a71-net`, `a71-route`, `a71-clock`, `a71-console`
  présents en 0755 et dans `default` ; `usb-gadget.sh` présent ;
- 100 paquets, 581 modules (source `build-summary.txt`), `modules.dep` 581 ;
- `ERROR: 165 errors updating directory permissions` à l'étape `base` :
  bénin (apk non-root, modes rétablis plus tard) ;
- **0** avertissement `tar: ... APK-TOOLS.checksum.SHA1` après le filtre.

Artefacts du clean clone :

```text
out/uboot/sdboot/boot-uboot-sdboot.img
  c2ad50d91f04b08ff9e17bc0ba60df1ccf06a2486410c139608bc5cf823b9afa
work/sdcard/A71ROOT.ext4
  cb21bf036e60fe57add3aa9812d706a18b9fa59c874448b2f22bb02efedcba5f
work/sdcard/a71-sd.img
  87848549ea75c7e7d6b48e24a838cc96398a1ace8321765a8b34212a2817386d
```

La vérification loop de `install.sh sd --verify-only` a été **ignorée
localement** (pas de root/sudo ni de loop) ; elle est couverte par le job CI
`installer-e2e`. T-C/T-E restent des tâches humaines.

## 2026-12-18 — U-Boot et OpenSSL 4 (outils hôte)

Reproduction locale avec **OpenSSL 4.1.1** (même majeure que CachyOS/Arch
courant), U-Boot `496cb675…`, patches `0001`/`0002` seuls :

```text
openssl version: OpenSSL 4.1.1 1 Dec 2026 (Library: OpenSSL 4.1.1 1 Dec 2026)
rsa-sign.c:(.text+0xb): undefined reference to `ENGINE_load_builtin_engines'
rsa-sign.c:(.text+0x13): undefined reference to `ENGINE_by_id'
rsa-sign.c:(.text+0x27): undefined reference to `ENGINE_init'
rsa-sign.c:(.text+0x33): undefined reference to `ENGINE_set_default_RSA'
rsa-sign.c:(.text+0x5c): undefined reference to `ENGINE_ctrl_cmd_string'
rsa-sign.c:(.text+0x99): undefined reference to `ENGINE_free'
rsa-sign.c:(.text+0xc9): undefined reference to `ENGINE_finish'
```

Avec le patch `0003-openssl4-host-tools-no-engine.patch`, les outils hôte
(`mkimage`, `fdt_add_pubkey`, `dumpimage`) se compilent et se lient avec
OpenSSL 3.0.22 **et** 4.1.1. Le binaire cible et l'image sont identiques :

```text
u-boot.bin            d889c7cd4cbe6513ff253a6ff014928f4a8a2e49a3db802ae8e5ac97ccf670bf
boot-uboot-sdboot.img c2ad50d91f04b08ff9e17bc0ba60df1ccf06a2486410c139608bc5cf823b9afa
```

`build.sh --only deps` affiche désormais la version et, pour OpenSSL 4,
rappelle que le patch `0003` ne concerne que les outils hôte.

Clean clone 1–17 (arbre `git archive HEAD`, sources/toolchain téléchargées,
libusb extrait localement pour Heimdall) :

```text
run-tests: 1..17 OK (1-13 dans le test, 14-17 repris apres CMAKE_PREFIX_PATH)
validate-rootfs: checks=115, nonconformites=0
boot-uboot-sdboot.img c2ad50d9...
A71ROOT.ext4          822bc42849cb9b738745e8c7d7db130e3f115373ac5061355c850ae3ecd2f727
a71-sd.img            0e7167021e009ccdf104f784e7eaaf22dd8dd693be541abb1bff9099726ded96
```

La vérification loop locale reste ignorée (pas de root/sudo) ; le job CI
`installer-e2e` passe. Le job CI `uboot-openssl4` (conteneur Arch) est écrit
dans `ci/github-actions.yml` mais pas encore dans `.github/`.

## 2026-12-18 — Régression « U-Boot s'allume puis plus rien »

Signalement : carte écrite depuis un clone vierge `3576769` (17/17 OK),
`ext4load` puis plus de gadget, plus de `ttyACM0`, plus de fastboot. Une
carte baseline démarre normalement.

### Cause n°1 (bloquante) — initramfs intégré sans `/init`

`build.sh` passait `A71_INITRAMFS_DIR=$INITRAMFS_DIR`, c'est-à-dire le
répertoire de **publication** de `build-initramfs.sh` :

```text
build/initramfs-root/
  build-a/  build-b/  initramfs-a.img  initramfs-b.img
  initramfs-summary.txt  reproducibility.txt  rootfs-validation.out
```

Or `CONFIG_INITRAMFS_SOURCE` attend la **racine** de l'initramfs
(`build/initramfs-root/build-a`). Le noyau a donc embarqué les répertoires de
build, sans `/init` :

```text
$ python3 scripts/check-embedded-initramfs.py --image out/Image-embedded
FAIL absent : init
FAIL absent : bin/busybox
FAIL entree de build publiee : build-a
...
```

Après correction (`build-a`), le même contrôle donne :

```text
check-embedded-initramfs: OK offset=21753668 entries=24 init=0755 busybox=yes \
  compare=build/initramfs-root/build-a
```

### Cause n°2 — rootfs sans liens BusyBox ni runlevels après `apk --no-scripts`

`apk add/upgrade --no-scripts` ne lance ni le post-install BusyBox
(`busybox --install`) ni celui d'OpenRC. Le rootfs du build propre avait donc
223 liens d'applets en moins et 8 runlevels en moins par rapport à la
baseline :

```text
sysinit : dmesg, hwdrivers manquants
boot    : bootmisc, hostname, modules, sysctl, swap manquants
default : crond manquant
```

`build-rootfs-functional.sh` restaure maintenant explicitement les liens de
`scripts/data/busybox-links.txt` et la liste de runlevels de référence.
Comparaison après correction : **480 liens BusyBox = baseline**, runlevels
identiques. `validate-rootfs` : `checks=125, nonconformites=0` (contre 8
non-conformités avant).

### Correctifs et garde-fous

- `build.sh` : `A71_INITRAMFS_DIR=$INITRAMFS_DIR/build-a` + contrôle du
  staging ; `scripts/check-embedded-initramfs.py` vérifie le binaire livré.
- `scripts/build-kernel.sh` : refuse un `out/Image` dont l'initramfs intégré
  ne contient pas `/init`, `bin/busybox`, `lib/ld-musl-aarch64.so.1`, ou qui
  contient `build-a/`, `build-b/`, `initramfs-*.img`.
- `scripts/build-rootfs-functional.sh` : restauration des applets et
  runlevels, suppression des `*.apk-new` non fusionnés.
- `scripts/validate-rootfs.py` : référence de runlevels complète + 37
  commandes de base (dont `mkdir`, `cat`, `awk`, `grep`).
- `tests/build-chain/run-tests.sh` : contrôle de l'initramfs intégré après
  l'étape image.

### Clean clone final après les correctifs initramfs/DTB

Arbre `git archive HEAD` séparé, `src/` et `toolchain/` réutilisés. Le
build 1–13, puis dtb/uboot et finalize/ext4/sd, passe. Heimdall n'a pas été
rejoué ici (libusb absent de l'hôte) ; le job CI `heimdall` reste la
référence.

```text
validate-rootfs: checks=126, nonconformites=0
check-embedded-initramfs: OK entries=28 init=0755 busybox=yes
Image-embedded  c28a0da4a8271ed433633eed1d882da561cc94a5a27d9301eaa8156405bb0166
a71-headless.dtb 7b4aa54123231d7910ed59918dacfe528f12aacf42dd4704bba79da72df487ba
A71ROOT.ext4    0a9f25a846990912082c27a70ab319b2a172471df909f25ee5c557b713b46dcb
a71-sd.img      a94aba7b68be6b3f6eba57f0b8594aaf9207bbdea3a7aeaf261278630d40f855
boot-uboot-sdboot.img c2ad50d91f04b08ff9e17bc0ba60df1ccf06a2486410c139608bc5cf823b9afa
```

Copie prête pour l'appareil : `work/isolation/a71-sd-C7-clean-final.img`
(même hash `a94aba7b…`). Depuis le correctif de reproductibilité
(`019189d`), l'Image est reproductible (`17a4f7d8…`) et le DTB est
`7b4aa541…` ; seuls `ext4`/`SD` varient encore (D-031).

### 2026-12-18 — C7 (clean clone final) : boot + SSH

```text
uname        6.18.0-rc1-a71+ #1 SMP PREEMPT Fri Dec 18 11:17:17 UTC 2026
Image        c28a0da4a8271ed433633eed1d882da561cc94a5a27d9301eaa8156405bb0166
DTB          7b4aa54123231d7910ed59918dacfe528f12aacf42dd4704bba79da72df487ba
initramfs    a71: direct ext4 root on /dev/mmcblk2p1
USB          phy@88e8000 okay, a71-gadget lie a a600000.usb, usb0/usb1
services     a71-usb/console/net/route/clock + crond + sshd + local started
```

C7 est la première image **entièrement reconstruite** par `./build.sh` qui
boote et donne SSH après les correctifs. T-A (installation depuis zéro)
et le boot à froid/USB sont validés sur cette image ; T-C (console ACM avec
mot de passe) et T-E (SD absente → fastboot) restent à faire.

### Cartes d'isolation préparées (script `tests/device/make-isolation-images.sh`)

```text
A : rootfs propre + noyau baseline
    A71ROOT-A.ext4  cddde0649e33cd592326c28b763657e1a03e66fe88bfa9e7dcb9a16d20f02dcc
    a71-sd-A.img    b1875671e6ac86a2fb04b6da0f4b2b898059b64c454c1be36242fd71df45fb4d
B : rootfs baseline + noyau propre
    A71ROOT-B.ext4  4035e2b02db0ad2789bcf13166ca94a86caafe80ed56c264db7a50f65c5833fc
    a71-sd-B.img    ba130db13eb6cca17cc58f7170969a749c606eda72f7e4b8ff09f0db091fd19b
C : correctif complet (rootfs + noyau + initramfs corriges)
    a71-sd-C-fixed.img  88faf633c8fda5032fb3e8d91c2c5fc9e6315f181533ab08b96451a60cd91b47
```

A et B utilisent les artefacts **d'avant correction** (`Image` `66fa3557…`,
rootfs `2b343b59…`) et remplacent uniquement `/boot/Image-embedded` et
`/boot/a71-headless.dtb` (vérifié par relecture `debugfs` et `cmp`). C est
l'image du clean clone 1-17 corrigé.

### 2026-12-18 — carte A : boot et SSH OK

```text
image a71-sd-A.img  b1875671e6ac86a2fb04b6da0f4b2b898059b64c454c1be36242fd71df45fb4d
uname               6.18.0-rc1-a71+ #3 SMP PREEMPT Thu Dec 17 15:46:39 UTC 2026
/boot/Image-embedded 81e503ff28b950718f09935eaa8113fbfd19512db1ae3d76b07b8da5c5298053
/boot/a71-headless.dtb 5a90a433f4cec465b9981f7b5c4a928a837e314dd348fd4b7c6239294ecf1c1b
initramfs             a71: direct ext4 root on /dev/mmcblk2p1
gadget                configfs ok, lie a a600000.usb
reseau                usb0 172.16.42.1/24, usb1 172.16.43.1/24
services              a71-usb/console/net/route/clock + sshd + local : started
```

Conclusion : le rootfs pré-correctif (223 liens BusyBox et 8 runlevels
manquants) **n'empêche pas** le boot, le gadget, `ttyACM0` ni SSH. La cause
du silence initial est bien l'`Image` pré-corrective sans `/init` dans son
initramfs. B reste non démarrée (échec déjà prouvé par l'archive) ; C doit
valider le correctif complet et le DTB USB2-only.

## 2026-12-18 — Matrice A→C6 : isolement noyau / rootfs / initramfs / DTB

Toutes les cartes sont écrites avec `install.sh sd ... --no-expand` et
démarrées à froid, USB débranché au boot. « boot » = gadget `1d6b:0104`,
`ttyACM0`, SSH `root@172.16.42.1`.

| Carte | Noyau/initramfs | Rootfs | DTB | Résultat |
|---|---|---|---|---|
| A | baseline `81e503ff` | pré-correctif | baseline `5a90a433` | **boot + SSH** |
| E | baseline `81e503ff` | corrigé | baseline `5a90a433` | **boot + SSH** |
| F | corrigé + initramfs baseline complet | corrigé | baseline `5a90a433` | **boot + SSH** |
| C5 | corrigé + initramfs minimal (init baseline + mtab) | corrigé | baseline `5a90a433` | **boot + SSH** |
| C6 | corrigé + initramfs minimal (init baseline + mtab) | corrigé | régénéré `7b4aa541` (USB3 conservé) | **boot + SSH** |
| C7 | clean clone final `c28a0da4` + initramfs minimal | clean clone `0a9f25a8` | régénéré `7b4aa541` | **boot + SSH** |
| C | corrigé + nouvel init | corrigé | régénéré `d3d88b` (USB2-only) | rien |
| D | corrigé + nouvel init | corrigé | baseline `5a90a433` | rien |
| F2 | corrigé + initramfs baseline complet | corrigé | régénéré `d3d88b` (USB2-only) | rien |
| C3/C4 | corrigé + init minimal (sans/avec mtab) | corrigé | `d3d88b` | rien |
| B | pré-correctif | baseline | baseline | non testée (échec déjà prouvé par l'archive) |

Déductions :

1. **Rootfs pré-correctif** : A boote → les 223 liens BusyBox et 8
   runlevels manquants n'empêchent pas le boot/SSH. E boote avec le rootfs
   corrigé.
2. **Noyau reconstruit** : F boote avec l'initramfs baseline complet →
   le noyau est bon.
3. **Initramfs minimal** : C5 boote avec l'init `initramfs/init` + scan
   MMC + `/etc/mtab` ; C/D/C3/C4 échouaient avec le nouvel init
   `LABEL/blkid`/montage `ro`/absence de mtab. L'init baseline est
   conservé.
4. **DTB** : F boote, F2 (même image, DTB `d3d88b` USB2-only) ne boote
   pas ; C5 boote, C6 (même image, DTB régénéré `7b4aa541`) boote. Le DTB
   Linux doit conserver `phys = <usb2 usb3>`, `phy-names` les deux et
   `phy@88e8000 status = "okay"`. Le DTB U-Boot séparé garde USB2-only
   (D-023).

### C6 — image validée sur appareil

```text
Image-embedded 371b932b12749a591ed52ac0994b517b209451a828075f502e6dd1192c5b7b0d
a71-headless.dtb 7b4aa54123231d7910ed59918dacfe528f12aacf42dd4704bba79da72df487ba
a71-sd-C6-minimal-init-usb3-dtb.img
  b4f282fa0113f27e600d109990b183f7d6e0f467042bf27d0b8f0d7ac91090fc
```

```text
uname: 6.18.0-rc1-a71+ #13 SMP PREEMPT Fri Dec 18 10:21:25 UTC 2026
a71: direct ext4 root on /dev/mmcblk2p1
a71-gadget: configfs ok, lie a a600000.usb
a71-net: usb0/usb1 configures
rc-status: a71-usb/console/net/route/clock, crond, sshd, local started
```

C6 est une image de test composée (rootfs du clean clone + Image/DTB
reconstruits). Le clean clone final 1–17 est relancé après ces correctifs.

### 2026-12-18 — W1 : essai WiFi WCN3990, puis décision v0.2.0

Image de test locale (non versionnée, supprimée après l'essai) :
`work/isolation/a71-sd-W1-wifi.img`, SHA-256
`6cd830d5b9e9a067113a1fe9e551626f3c7d427fa9a09221e818b2455846b9ac`.

```text
Image-embedded   17a4f7d8df10e6e9873656edf1f2d544e69da008c93ae30387029413f3a85e2a
a71-headless.dtb e9da2f4ec1c6cee2030668facee9d339101968befdccecd2bd64524c250aaa79
```

W1 activait `&wifi` avec les rails A71 et la variante `samsung_a71`, et
contenait `firmware-5.bin` (officiel), un `board-2.bin` reconstruit depuis le
`bdwlan.bin` A71 et le `wlanmdsp.mbn` A71, tous en local dans `work/`.

Résultat appareil :

```text
ath10k_snoc lie a 18800000.wifi     oui
/sys/class/ieee80211                vide
wlan0                               absent
lignes ath10k dans dmesg            aucune (attente QMI)
adsp.mbn / cdsp.mbn                 absents
qca/crbtfw21.tlv                    absent
```

Le pilote s'arrête avant `ath10k_core_register()` en attendant l'événement QMI
WLFW. Le blocage est le sous-système modem/WCN3990 (firmware `modem.mbn`/`mba.mbn`
et pile QRTR/rmtfs), pas `ath10k_snoc`.

Décision : **pas de WiFi dans la v0.2.0** (choix A). Le DT repasse
`wifi@18800000` en `disabled`, les firmwares sont retirés du rootfs et W1 est
supprimée. Rebuild de contrôle sans WiFi :

```text
Image-embedded   17a4f7d8df10e6e9873656edf1f2d544e69da008c93ae30387029413f3a85e2a
a71-headless.dtb 7b4aa54123231d7910ed59918dacfe528f12aacf42dd4704bba79da72df487ba
A71ROOT.ext4     fb48f0700f8058628deda048eabc5951c65e09a2d7854419d468e32c6c9316d3
a71-sd.img       04831dd11a6c7e9066c42b4238ad0cc4ba1e4adacd0c4ac15fd0838bd7cfe5d3
```

`validate-rootfs` : 128 contrôles, 0 non-conformité. Les hashes ext4/SD
restent variables (D-031).

### 2026-12-18 — scripts build/setup/flash et réseau ECM unique

Réorganisation du chemin actif :

```text
build.sh         compilation (kernel / uboot / image / all) + out/a71-build.json
setup.sh         assistant setup-alpine + reseau USB ECM + console ACM + ecriture SD
flash-uboot.sh   flash U-Boot sdboot
install.sh       menu vers les trois scripts
```

Le réseau USB est simplifié à **un seul `usb0` ECM** (`172.16.42.1/24`) ;
RNDIS et `usb1` sont retirés. La console ACM est optionnelle
(`/etc/a71-gadget.conf`, `USB_SERIAL`).

Rebuild local après changement du rootfs :

```text
Image-embedded   17a4f7d8df10e6e9873656edf1f2d544e69da008c93ae30387029413f3a85e2a
a71-headless.dtb 7b4aa54123231d7910ed59918dacfe528f12aacf42dd4704bba79da72df487ba
A71ROOT.ext4     71b418038952a84df761fe4df8e79e2083f1459a4883792492f07213bf5458bf
a71-sd.img       d5644db9488933da9fec735fdb568f3b2ac7f5d76405eae5a541196e01078a8f
```

Contrôles :

```text
validate-rootfs : 129 controles, 0 non-conformite
tests/hardening : 28/28
tests/uboot     : 15/15
check-no-blobs  : OK (seul artifacts/android.dtb)
build.sh kernel/uboot --dry-run : OK
```

Aucun test appareil de la nouvelle image ECM/serial n'a encore été fait.
