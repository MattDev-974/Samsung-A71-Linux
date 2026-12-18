# Linux sur Samsung Galaxy A71 (SM-A715F)

Alpine Linux + OpenRC sur carte microSD, noyau mainline 6.18
(`WiiPlayer2/linux-sm7150`, commit `5d80fcdb…`), réseau USB ECM (usb0), SSH et
horloge NTP. **Aucun firmware ni blob Samsung n'est distribué** : le firmware
local reste fourni par l'utilisateur.

> **État réel** : la base serveur USB/SSH est validée sur appareil
> (historique documenté). L'écran est dégradé, le GPU ne produit aucun rendu
> GLES validé, le Wi-Fi, le Bluetooth, l'audio et le modem ne sont pas
> fonctionnels. Tout ce qui n'est pas prouvé ci-dessous est **non testé**.

## Ce qui marche / ce qui ne marche pas

| Domaine | État | Preuve |
|---|---|---|
| CPU SM7150, RAM 5,4 Gio | fonctionnel | `docs/HARDWARE-STATUS.md` (M6) |
| Racine ext4 sur microSD | fonctionnel | `docs/HARDWARE-STATUS.md` (M6) |
| USB ECM (usb0) + DHCP | fonctionnel | `docs/USB-SSH.md`, M6 |
| SSH par clé | fonctionnel | `docs/USB-SSH.md` |
| Horloge NTP (pas de RTC utilisable) | fonctionnel | `docs/CLOCK-AND-RTC.md` |
| Thermiques | fonctionnel | M6 |
| Écran / DRM | dégradé (console avec erreurs DSI/PLL, pas d'affichage graphique validé) | `docs/DISPLAY.md`, M6 |
| GPU / GLES | non fonctionnel (`eglChooseConfig` échoue) | `docs/GPU.md` |
| Wi-Fi | non fonctionnel (pilote/firmware/userspace bloqués) | `docs/WIFI.md` |
| Bluetooth | non testé (non détecté) | M6 |
| Audio | non fonctionnel | `docs/AUDIO.md` |
| Modem / téléphonie | non testé | — |
| Tactile | non testé (non détecté) | M6 |
| Batterie / charge | non testé | M6 |
| Caméra | non testé | — |
| Capteurs | non testés | M6 |
| UFS interne (Android) | non testé (jamais monté) | M6 |
| Retour à Android | procédure documentée, non testée dans ce dépôt | `docs/FLASH-AND-ROLLBACK.md` |

Détail et limites : [`docs/HARDWARE-STATUS.md`](docs/HARDWARE-STATUS.md).
Les points à confirmer sur un vrai téléphone sont listés dans
[`docs/A-TESTER.md`](docs/A-TESTER.md).

## Prérequis

- un PC sous Linux (x86_64 ou arm64) ;
- un **câble USB de données** (beaucoup de câbles ne font que charger) ;
- une carte microSD **16 Go minimum** — elle sera **entièrement effacée** ;
- le bootloader du téléphone **déverrouillé** (`verifiedbootstate=orange`) ;
- les droits root sur le PC pour écrire la carte et flasher (ou `sudo`) ;
- ~2 Go d'espace libre sur le PC ;
- Heimdall : construit par `./build.sh` (ou le paquet `heimdall-flash` de la
  distribution).

Aucun fichier de firmware Samsung n'est nécessaire pour le rootfs serveur.
Les options bureau (`docs/DESKTOP-*.md`) peuvent demander un firmware fourni
localement, jamais committé.

## Installation pas à pas

### 1. Récupérer le projet

```bash
git clone https://github.com/MattDev-974/Samsung-A71-Linux
cd Samsung-A71-Linux
```

`git clone --depth 1` suffit pour construire : l'historique complet (~170 Mo)
n'est utile que pour consulter l'ancien chemin (tag `v0.1-uniloader`).

Le chemin **U-Boot/sdboot** utilise une image disque complète
(`work/sdcard/a71-sd.img`) : table MBR, partition `A71ROOT` ext4, noyau et DTB
dans `/boot`, rootfs Alpine 3.22.8. U-Boot est flashé séparément sur `BOOT`.

### 2. Dépendances hôte

```bash
# le premier build verifie les dependances
sudo ./build.sh --install-deps
# sans root (Debian/Ubuntu) pour fdisk/sfdisk et kmod/depmod :
./build.sh --install-deps --local-deps
```

Outils principaux : `gcc make bison flex bc xxd cpio rsync dtc git curl
python3 openssl e2fsprogs fdisk kmod`, plus Heimdall pour le flash
(`cmake`, `pkg-config`, `libusb-1.0`).

### 3. Construire l'image (ou réutiliser l'existante)

Tout reconstruire depuis les sources épinglées de `manifest.yaml` :

```bash
./build.sh all
```

Compiler seulement le noyau ou U-Boot :

```bash
./build.sh kernel
./build.sh uboot
```

Reprendre à une étape, ou forcer une reconstruction :

```bash
./build.sh --from rootfs
./build.sh --only sd --force
```

`./build.sh` écrit `out/a71-build.json` (chemins + hashes) utilisé par
`setup.sh` et `flash-uboot.sh`. Voir [`docs/SCRIPTS.md`](docs/SCRIPTS.md).

Étapes : `deps fetch toolchain minirootfs apkbootstrap kernel base modules
rootfs initramfs image dtb uboot heimdall finalize ext4 sd`.

Sorties :

```text
work/sdcard/A71ROOT.ext4
work/sdcard/a71-sd.img
out/uboot/sdboot/boot-uboot-sdboot.img
build/tools/heimdall/bin/heimdall
```

Les noyaux et U-Boot ne sont pas vendorés : `fetch-sources.sh` clone les
commits exacts de `manifest.yaml` dans `src/kernel` et `build/uboot-src`.
Heimdall est compilé depuis `v1.4.2` avec deux patchs versionnés.

### 4. Repérer la carte SD

Brancher la carte (lecteur USB de préférence), puis :

```bash
lsblk -o NAME,RM,TRAN,SIZE,MODEL
```

La carte doit être un **disque amovible** (`RM=1`, souvent `TRAN=usb`). Ne
jamais utiliser un disque système.

### 5. Installer sur la carte

L'assistant interactif reprend le flux `setup-alpine` (keymap, hostname,
réseau USB, DNS, mot de passe root, timezone, utilisateur, SSH, NTP) et ajoute
seulement la console série ACM et l'écriture de l'image :

```bash
sudo ./setup.sh
./setup.sh --plan        # aucune écriture
```

Le réseau est un seul `usb0` ECM (`172.16.42.1/24`), avec DHCP et partage
Internet optionnels. La console ACM est un simple oui/non.

Le chemin non interactif reste disponible :

```bash
./install.sh sd --device /dev/sdX --dry-run
sudo ./install.sh sd --device /dev/sdX --root-password
```

L'installateur :

1. vérifie l'image et son SHA-256 ;
2. refuse un disque non amovible, monté, swap ou système ;
3. écrit `a71-sd.img` (la carte est **entièrement effacée**) ;
4. étend `A71ROOT` à toute la capacité de la carte ;
5. applique la configuration Alpine et les options A71.

Voir [`docs/SCRIPTS.md`](docs/SCRIPTS.md) et [`docs/INSTALL.md`](docs/INSTALL.md).

### 6. Flasher U-Boot sdboot

Si tu n'as pas utilisé `--flash-sdboot` :

1. Éteindre le téléphone (Power 20 s si nécessaire).
2. Maintenir **Volume Haut + Volume Bas** et brancher le câble.
3. Vérifier `lsusb | grep 04e8:685d`.
4. Flasher :

```bash
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
```

Le script attend le Download mode et écrit uniquement `BOOT` avec
`out/uboot/sdboot/boot-uboot-sdboot.img`.

### 7. Premier démarrage

1. Insérer la carte SD.
2. Débrancher l'USB.
3. Démarrer le téléphone.

U-Boot attend 3 s, charge `/boot/Image-embedded` et
`/boot/a71-headless.dtb`, puis passe la main au noyau. L'écran reste **noir**
(c'est normal : DTB headless). Si la carte ou les fichiers manquent, U-Boot
retombe en fastboot.

Rebrancher l'USB au PC. Le téléphone expose :

- `/dev/ttyACM0` : console `login` root sur `ttyGS0` (optionnelle, mot de passe
  obligatoire) ;
- `usb0` : `172.16.42.1/24` (CDC-ECM, DHCP).

### 8. Se connecter

Console série :

```bash
screen /dev/ttyACM0 115200
```

SSH par clé :

```bash
ssh -i ~/.ssh/id_ed25519 root@172.16.42.1
```

Pour donner Internet au téléphone via le PC :

```bash
sudo ./scripts/host-nat.sh usb0
```

Puis, sur le téléphone :

```bash
apk update && apk add nano htop curl
```

## Reconstruction et personnalisation

```bash
# tout reconstruire (noyau + U-Boot + rootfs + ext4 + SD)
./build.sh --force

# seulement le rootfs et l'image SD
./build.sh --from rootfs --force

# seulement l'image SD
./build.sh --only sd --force
```

L'installateur applique la configuration **après** écriture de l'image :
inutile de reconstruire le rootfs pour changer le nom d'hôte, le fuseau ou la
clé SSH. Les versions figées, les SHA-256 et la procédure de mise à jour sont
dans [`docs/REPRODUCIBILITY.md`](docs/REPRODUCIBILITY.md) et
[`docs/BUILD.md`](docs/BUILD.md).

## Revenir à Android

L'installation sur **carte SD** ne modifie pas `USERDATA` : les données
Android restent sur le téléphone, simplement inaccessibles tant que `BOOT`
contient Linux.

Le chemin U-Boot/sdboot ne touche que `BOOT` et la carte SD. Pour revenir à
Android :

1. Se procurer un `boot.img` d'origine **pour SM-A715F** (sauvegarde faite
   avant l'installation, ou firmware/LineageOS officiel de votre modèle).
2. Repasser en Download mode (`Volume Haut + Bas` + USB).
3. Flasher ce fichier sur `BOOT` :

   ```bash
   sudo heimdall flash --BOOT /chemin/vers/boot-android.img
   ```

4. Retirer la carte SD et redémarrer : Android doit revenir avec ses données.

Le rootfs Linux reste sur la carte SD et ne modifie pas `USERDATA`. La
restauration complète d'un firmware Samsung (Odin/Heimdall) reste hors du
périmètre de ce dépôt ; voir
[`docs/FLASH-AND-ROLLBACK.md`](docs/FLASH-AND-ROLLBACK.md).

## Dépannage

| Symptôme | Piste |
|---|---|
| Retour immédiat en Download mode | `BOOT` mal flashé : refaire l'étape 6 (`./install.sh flash`) avec l'image sdboot. |
| Écran noir, mais le PC voit le téléphone | Attendre 90 s (carte lente) ; l'affichage est dégradé, ce n'est pas forcément un échec de boot. |
| Pas d'interface USB côté PC | Vérifier `ip addr` (BusyBox n'a pas `-br`) et `lsusb` ; rebrancher le câble ; essayer un autre port (pas de hub). |
| Pas d'adresse `172.16.42.x` | Le PC doit accepter le DHCP du téléphone. Vérifier `journalctl -k` côté PC, puis rebrancher. |
| SSH refusé (`Permission denied`) | Vérifier la clé : `ssh -vvv -i ~/.ssh/id_ed25519 root@172.16.42.1` ; la clé publique doit avoir été fournie à l'étape 5. |
| `Host key verification failed` | La carte a été réinstallée : `ssh-keygen -R 172.16.42.1` puis reconnecter. |
| `apk` : erreur TLS ou certificat | L'heure est fausse : attendre le service `a71-clock` ou lancer `ntpd -q -n -p 162.159.200.1`. |
| Carte non détectée par l'assistant | Elle est peut-être montée automatiquement : `sudo umount /dev/sdX*`, puis relancer. |
| « périphérique non amovible (RM=0) » | Utiliser un lecteur USB, ou vérifier `lsblk -o NAME,RM,TRAN,SIZE,MODEL`. Ne jamais forcer un disque système. |
| `busybox-suid` / `depmod` absent | `./build.sh --install-deps` (ou `--local-deps`), puis relancer le build. |

Dépannage complet : [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md).

## Sécurité des écritures

Tous les scripts qui écrivent sur un disque :

- vérifient que la cible est un **disque amovible** (`RM=1`) non monté ;
- refusent le disque système (`/`, `/boot`), le swap et les partitions
  montées ;
- affichent modèle, taille et transport ;
- exigent la **saisie exacte** du chemin du périphérique ;
- acceptent `--dry-run` pour tout valider sans écrire.

Détails et limites : [`docs/AUDIT.md`](docs/AUDIT.md).

## Documentation

- [QUICKSTART](docs/QUICKSTART.md) — version courte
- [BUILD](docs/BUILD.md) — construction et couches
- [REPRODUCIBILITY](docs/REPRODUCIBILITY.md) — versions figées et rebuild
- [GIT-HYGIENE](docs/GIT-HYGIENE.md) — taille de l'historique et clones
- [CHANGELOG](CHANGELOG.md) — version 0.2.0
- [USB-SSH](docs/USB-SSH.md) — réseau USB et SSH
- [TROUBLESHOOTING](docs/TROUBLESHOOTING.md) — pannes connues
- [A-TESTER](docs/A-TESTER.md) — ce qui reste à valider sur le téléphone
- [DECOUVERTES](docs/DECOUVERTES.md) — journal des faits techniques vérifiés
- [DISK-BOOTLOADER-HW](docs/DISK-BOOTLOADER-HW.md) — données matérielles de la carte SD
- [HISTORIQUE](docs/HISTORIQUE.md) — abandon de l'ancien chargeur
- [UBOOT-PORT](docs/UBOOT-PORT.md) — chargeur U-Boot pour le A71 (prototype)
- [AUDIT](docs/AUDIT.md) — audit du dépôt et risques

## Licence

Voir [LICENSE](LICENSE).
