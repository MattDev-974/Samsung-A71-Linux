# Démarrage rapide (U-Boot / sdboot)

Installer Alpine Linux 3.22.8 sur un Galaxy A71 (SM-A715F) depuis un PC Linux,
avec **U-Boot comme chargeur de disque** : la carte SD contient une partition
`A71ROOT` ext4 avec `/boot/Image-embedded` et `/boot/a71-headless.dtb`.

**Temps** : ~10 min avec une image déjà construite, ~30–60 min pour tout
recompiler (noyau + U-Boot + rootfs). **À savoir** : la carte SD sera
entièrement effacée, et `BOOT` sera remplacé par U-Boot. Android reste intact
sur `USERDATA`.

## Prérequis

- un PC Linux (Debian/Ubuntu, Fedora, Arch…) ;
- un câble USB **de données** ;
- une carte microSD **16 Go minimum** (elle sera entièrement effacée) ;
- le bootloader déverrouillé (`verifiedbootstate=orange`) ;
- `heimdall` (construit par `./build.sh`, ou paquet `heimdall-flash`) ;
- ~15 Go d'espace libre pour les sources et les builds.

## 1. Récupérer le projet

```bash
git clone https://github.com/MattDev-974/Samsung-A71-Linux
cd Samsung-A71-Linux
```

## 2. Dépendances hôte

```bash
# le premier build verifie les dependances
sudo ./build.sh --install-deps
# sans root (Debian/Ubuntu), pour fdisk/sfdisk et kmod/depmod :
./build.sh --install-deps --local-deps
```

## 3. Construire l'image SD

```bash
./build.sh
```

L'orchestrateur enchaîne : sources épinglées, toolchain, minirootfs aarch64,
bootstrap apk x86_64, noyau + modules, rootfs fonctionnel, initramfs intégré,
DTB headless, U-Boot sdboot, image ext4 et image SD.

Sorties :

```text
work/sdcard/A71ROOT.ext4
work/sdcard/a71-sd.img
out/uboot/sdboot/boot-uboot-sdboot.img
```

Reprendre ou forcer une étape :

```bash
./build.sh --from rootfs
./build.sh --only sd --force
./build.sh --force
```

## 4. Repérer la carte SD

```bash
lsblk -o NAME,RM,TRAN,SIZE,MODEL
```

La carte doit être un **disque amovible** (`RM=1`, `TRAN=usb`). Ne jamais
prendre un disque système.

## 5. Installer sur la carte

Vérification à blanc :

```bash
./install.sh sd --device /dev/sdX --dry-run
```

Installation réelle (la carte est effacée) :

```bash
sudo ./install.sh sd --device /dev/sdX \
    --hostname a71 \
    --timezone Indian/Reunion \
    --ssh-key ~/.ssh/id_ed25519.pub \
    --root-password
```

L'installateur écrit l'image MBR, étend `A71ROOT` à toute la carte, applique
le nom d'hôte, le fuseau, la clé publique et le mot de passe root.

Options :

| Option | Effet |
|---|---|
| `--no-expand` | garder la partition de 1 Gio |
| `--verify-only` | vérifier image + carte sans écrire |
| `--root-password` | demander le mot de passe root (obligatoire) |
| `--root-password-file FILE` | mot de passe root depuis un fichier |
| `--password-auth` | autoriser SSH par mot de passe (déconseillé) |
| `--flash-sdboot` | flasher U-Boot après l'installation |
| `--boot-backup FILE` | sauvegarde de `BOOT` exigée pour le flash |
| `--uboot-image FILE` | autre image U-Boot |
| `--yes` | ne pas redemander le chemin du périphérique |

Alternative interactive : `sudo ./install.sh`.

## 6. Flasher U-Boot sdboot

Si tu n'as pas utilisé `--flash-sdboot` :

1. Éteindre le téléphone (Power 20 s).
2. Maintenir **Volume Haut + Volume Bas** et brancher l'USB.
3. Vérifier `lsusb | grep 04e8:685d`.
4. Flasher :

```bash
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
```

Seule la partition `BOOT` est écrite.

## 7. Premier démarrage

1. Insérer la carte SD.
2. Débrancher l'USB.
3. Démarrer.

U-Boot attend 3 s puis charge `/boot/Image-embedded` et
`/boot/a71-headless.dtb`. L'écran reste noir (DTB headless, normal). Si la SD
manque, U-Boot retombe en fastboot.

Rebrancher l'USB au PC :

- `/dev/ttyACM0` : console `login` root (`a71-console`, mot de passe) ;
- `usb0` : `172.16.42.1/24` (CDC-ECM + DHCP).

## 8. Se connecter

```bash
screen /dev/ttyACM0 115200
ssh -i ~/.ssh/id_ed25519 root@172.16.42.1
```

Internet via le PC :

```bash
sudo ./scripts/host-nat.sh usb0
```

Puis sur le téléphone :

```bash
apk update && apk add nano htop curl
```

## Revenir à Android

1. Récupérer un `boot.img` d'origine pour SM-A715F.
2. Passer en Download mode.
3. Flasher :

```bash
sudo heimdall flash --BOOT /chemin/vers/boot-android.img
```

4. Retirer la carte SD et redémarrer.

`USERDATA` n'est pas modifié par l'installation sur carte SD.

## Si ça ne démarre pas

| Symptôme | Piste |
|---|---|
| Retour immédiat en Download mode | `BOOT` mal flashé → `sudo ./flash-uboot.sh` |
| Écran noir, pas d'USB | attendre 90 s, vérifier `lsusb | grep 1d6b` |
| Pas de `/dev/ttyACM0` | vérifier `usb0` sur le PC, rebrancher ; la console a peut-être été désactivée à l’installation |
| Pas d'adresse `172.16.42.x` | DHCP du téléphone : `ip addr` côté PC, rebrancher |
| SSH refusé | clé absente de `/root/.ssh/authorized_keys` ; utiliser la console ACM et le mot de passe root |
| `rc-service: not found` | tu es dans l'initramfs de test, pas dans le rootfs |

Dépannage complet : [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
