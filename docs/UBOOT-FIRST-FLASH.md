# Premier flash U-Boot — procédure et retour arrière

**Statut :** procédure prête, **aucun flash exécuté**, aucun test appareil.
**Branche :** `feature/disk-bootloader` uniquement.
**Image recommandée pour le premier contact :** variante `safe`.

Ce document décrit le premier flash du chargeur U-Boot sur la partition
`BOOT` du Galaxy A71 (SM-A715F), écran cassé, sans accès série. L'objectif du
premier test n'est **pas** de démarrer Linux : c'est de vérifier que `sboot`
accepte l'image, que U-Boot s'exécute, et de récupérer des logs par USB.

## 1. Pourquoi `safe` et pas `debug`

| Variante | DTB | Environnement | Usage |
|---|---|---|---|
| `base` | mainline brut | qcom-phone d'origine | témoin de référence |
| `debug` | USB seul, `/memory` vide → SMEM | fastboot USB au boot | **contrôle SMEM** |
| `safe` | mémoire uniLoader (2 banques) + USB + SD | fastboot USB au boot | **premier contact** |

`safe` reprend les deux banques du DTB uniLoader
(`0x8000_0000` + `0x1_0000_0000`, ~5,95 Gio) et les correctifs USB/SD. C'est
la carte mémoire de référence, celle du DTB patché qui a servi au projet.
`debug` fait le chemin inverse : `/memory` vide et lecture de la carte réelle
dans SMEM. Il sert de contrôle si `safe` n'atteint pas l'USB.

Correctifs USB communs aux deux : `dr_mode="peripheral"` et retrait du PHY
USB3/DP sm7150, sans driver U-Boot (D-023). Le premier contact ne lit ni
carte SD ni noyau ; les correctifs SD sont donc inertes, mais ils ne gênent
pas le démarrage fastboot.

## 2. Ce qu'il faut avant de commencer

- [ ] l'appareil de test (pas un téléphone qui sert tous les jours) ;
- [ ] bootloader déverrouillé (l'appareil a déjà démarré une image non
      Samsung : uniLoader ou Linux) ;
- [ ] câble USB **de données** (pas un câble de charge seule) ;
- [ ] port USB direct sur le PC, pas de hub ;
- [ ] batterie à plus de 50 % ;
- [ ] `heimdall`, `fastboot`, `lsusb`, `dmesg` sur le PC ;
- [ ] une copie de la partition `BOOT` actuelle (section 3) ;
- [ ] l'image candidate validée (section 4) ;
- [ ] si Android démarre encore : noter `MemTotal` dans `/proc/meminfo`
      (6 ou 8 Gio), pour recouper ensuite avec `bdinfo`.

Vérifications hôte :

```bash
heimdall version
fastboot --version
lsusb
```

## 3. Sauvegarder la partition BOOT actuelle

C'est l'étape la plus importante : sans sauvegarde, un échec impose de
reflasher un firmware complet.

### 3.1 Depuis Android rooté

```bash
adb devices
adb shell su -c 'dd if=/dev/block/by-name/boot of=/sdcard/boot-original.img'
adb pull /sdcard/boot-original.img ./boot-original.img
sha256sum boot-original.img | tee boot-original.sha256
```

Si `/dev/block/by-name/boot` n'existe pas, essayer
`/dev/block/bootdevice/by-name/boot`.

### 3.2 Depuis TWRP

```bash
adb shell dd if=/dev/block/by-name/boot of=/external_sd/boot-original.img
adb pull /external_sd/boot-original.img ./boot-original.img
sha256sum boot-original.img | tee boot-original.sha256
```

### 3.3 Sans root ni recovery

**Heimdall ne sait pas dumper une partition nommée.** Sa commande `dump`
lit une puce entière (`--chip-type NAND|RAM`, `--chip-id N`), ne s'adresse
pas aux partitions et ne gère pas l'UFS de l'A71. Elle est connue pour
échouer, voire bloquer l'appareil, sur les Samsung récents : ne pas
l'utiliser.

Sans root ni TWRP, la seule solution est une image `boot.img` Android
sauvegardée **avant** le premier flash. L'ancien secours `dist/boot.img`
(hash `04dfd20221f4d27cba545c1034720b672d5afd7c8069126bd200cb53ca63526e`)
n'est plus dans le dépôt : il reste accessible via le tag `v0.1-uniloader`,
mais ce n'est pas une sauvegarde de l'appareil.

Conserver **deux copies** de la sauvegarde (PC + carte SD ou clé USB), avec
son hash. Sans cette sauvegarde, ne pas flasher.

## 4. Valider l'image candidate

```bash
git switch feature/disk-bootloader

# build (si pas déjà fait)
A71_UBOOT_VARIANT=safe CROSS_COMPILE=… ./scripts/build-uboot.sh

# validation du contrat Android + DTB U-Boot
python3 scripts/check-uboot-image.py \
    --image out/uboot/safe/boot-uboot-safe.img \
    --variant safe

# hash et copie de secours
sha256sum out/uboot/safe/boot-uboot-safe.img
```

Le validateur doit afficher `RESULTAT : CONTRAT OK`. Il vérifie notamment :

- en-tête Android v2, page 4096, name `a71` ;
- offsets `0x8000` / `0x1000000` / `0x100` / `0x1f00000` ;
- DTB Android identique à `artifacts/android.dtb` (obligatoire pour `sboot`) ;
- ramdisk cpio.gz vide ;
- U-Boot présent dans le noyau ;
- mémoire : les deux banques uniLoader exactes pour `safe`, ou `/memory`
  vide → SMEM pour `debug`/`base` ;
- USB en `peripheral`, sans role-switch, avec le seul PHY QUSB2 ;
- environnement headless : `bootcmd=run fastboot`, buffer LMB
  (`fastboot_addr_r`) et non l'adresse Kconfig hors RAM ;
- écran et Wi-Fi désactivés ;
- image de 64 Mio, sans footer AVB.

Le script `scripts/uboot-diag.sh --dry-run` permet de relire les commandes de
diagnostic avant de brancher l'appareil.

## 5. Entrer en Download mode sans écran

Éteindre l'appareil (appui long sur power), puis :

1. maintenir **Volume haut + Volume bas** ;
2. brancher le câble USB ;
3. relâcher les boutons dès que le PC détecte l'appareil.

Contrôle :

```bash
lsusb | grep -Ei '04e8:685d|05c6:9008|samsung|qualcomm'
sudo heimdall detect
sudo heimdall print-pit --no-reboot > a71.pit.txt
```

`04e8:685d` est le Download mode Samsung attendu. `05c6:9008` est le mode
crash-dump Qualcomm : l'appareil a redémarré après une erreur, il faut
repasser en Download mode.

## 6. Flasher

```bash
sudo heimdall flash --BOOT out/uboot/safe/boot-uboot-safe.img
```

Attendu : progression `BOOT` puis `BOOT upload successful`. L'appareil
redémarre seul. Ne jamais flasher `RECOVERY`, `DTBO`, `VBMETA`, `SUPER` ou
`USERDATA`.

## 7. Observer le premier démarrage

Brancher `dmesg -w` sur le PC **avant** le flash, puis après le redémarrage :

```bash
# 1. l'appareil doit apparaître en fastboot U-Boot (Google 18d1:4ee0)
lsusb | grep -i 18d1

# 2. interface fastboot
sudo fastboot devices     # sans sudo : erreur de permission possible

# 3. logs U-Boot (CONFIG_CONSOLE_RECORD)
sudo fastboot oem console

# 4. diagnostics lecture seule + logs dans out/uboot/diag-*/
./scripts/uboot-diag.sh
```

`fastboot oem console` est la commande de ce U-Boot (il n'y a pas de
`oem log`). Elle vide le buffer de console ligne par ligne.
`fastboot oem run:"mmc list"` exécute une commande U-Boot ; la sortie se
récupère avec `oem console`. La syntaxe avec deux-points est obligatoire
(U-Boot sépare le nom de commande du paramètre sur `:`).

Garder le câble USB branché pendant le redémarrage : `bootcmd=run fastboot`
attend un hôte. Sans câble, U-Boot peut retomber sur une console invisible
(écran cassé) ; dans ce cas, power-cycle avec le câble branché. Ne pas
appuyer sur les boutons pendant le fastboot : `CONFIG_CMD_FASTBOOT_ABORT_KEYED`
fait sortir en console, elle aussi invisible sans écran.

Le script `uboot-diag.sh` refuse les commandes destructrices et collecte :
`getvar all`, `bdinfo`, `mmc list`, `mmc info`, `part list`, `regulator
list`, `fdt print /memory`, `/chosen`, le contrôleur SD et le contrôleur USB.

## 8. Interpréter le résultat

| Observation | Interprétation | Action |
|---|---|---|
| `18d1:4ee0` sur `lsusb`, `fastboot devices` répond | U-Boot tourne, USB OK | lancer `uboot-diag.sh` |
| `fastboot oem console` vide | buffer vidé ou panic avant relocalisation | `oem run:"version"` puis `oem console` |
| `oem run:"mmc list"` sans carte SD | contrôleur SD non lié | garder `debug`, analyser les logs |
| écran noir, aucun USB, appareil immobile | U-Boot bloqué très tôt, mémoire ou USB | attendre 60 s ; reflasher `debug` (SMEM) pour isoler avant rollback |
| `05c6:9008` | crash-dump Qualcomm | rollback |
| retour en Download mode après flash | image refusée par `sboot` | rollback, vérifier le hash |
| redémarrages en boucle | panic U-Boot (mais `PANIC_HANG` devrait bloquer) | rollback, comparer `debug`/`base` |

Ne pas conclure « ça marche » sur un simple écran noir : seul un périphérique
USB identifié et une réponse fastboot comptent.

## 9. Retour arrière

1. éteindre l'appareil (appui long sur power) ;
2. Volume haut + Volume bas + USB ;
3. vérifier `sudo heimdall detect` ;
4. reflasher la sauvegarde :

```bash
sha256sum -c boot-original.sha256
sudo heimdall flash --BOOT boot-original.img
```

Si `boot-original.img` n'existe pas, restaurer une sauvegarde fiable de
`BOOT` (Android root, TWRP ou sauvegarde faite avant le flash).

Si le Download mode ne répond plus :

- maintenir power 10 à 20 s, débrancher/rebrancher, réessayer la combinaison ;
- essayer un autre port USB et un autre câble ;
- en dernier recours, reflasher un firmware complet avec Odin (fichiers
  officiels fournis par l'utilisateur, jamais ajoutés au dépôt).

## 10. Risques résiduels (assumés pour le premier test)

| Risque | Pourquoi | Mitigation |
|---|---|---|
| adresse de chargement `sboot` | déduite de l'image connue (`0x8000`), pas prouvée | U-Boot est PIE (`CONFIG_POSITION_INDEPENDENT`), donc indépendant de l'adresse |
| mémoire | `safe` reprend les deux banques uniLoader ; SMEM jamais exécuté sur cet appareil | `bdinfo` + `fdt print /memory` ; `debug` teste SMEM si `safe` échoue |
| USB DWC3 / gadget | pilotes U-Boot non testés sur sm7150 | `safe`/`debug` forcent `peripheral` et retirent le PHY USB3 non supporté ; rollback prêt |
| boutons / PMIC | `resin` et GPIO non validés | deux entrées `button_cmd`, mais le premier test n'en a pas besoin |
| UFS | non scanné (volontaire) | inutile pour le premier contact ; fastboot ne flashe pas l'UFS |

Ces points ne se tranchent qu'avec l'appareil. Aucun n'est une raison de
sauter la sauvegarde `BOOT`.

## 11. À ne pas faire

- ne pas flasher sans sauvegarde de `BOOT` et sans hash vérifié ;
- ne pas flasher une image dont le validateur échoue ;
- ne pas utiliser `fastboot flash` sur ce U-Boot : son backend MMC vise
  `mmc0`, qui n'existe pas dans les alias A71 (`mmc1`/`mmc2`) ; seuls
  `oem console` et `oem run` sont utilisés pour le diagnostic ;
- ne pas mettre le DTB mainline dans l'en-tête `boot.img` ;
- ne pas flasher `RECOVERY`, `DTBO`, `VBMETA`, `SUPER`, `USERDATA` ;
- ne pas merger cette branche sur `main` avant un test réel ;
- ne pas présenter l'image comme bootable tant que l'appareil n'a pas répondu.

## 12. Fiche de test à remplir

```text
Date :
Appareil : SM-A715F
RAM annoncée (6/8 Gio) :
Image flashée : safe / debug / base
SHA-256 image :
Sauvegarde BOOT : fichier + hash
Download mode détecté : oui / non
Flash heimdall : succès / échec (message)
lsusb après reboot :
fastboot devices :
oem console : oui / non (premières lignes)
mmc list :
Résultat : succès / échec
Rollback nécessaire : oui / non
Notes :
```
