# Scripts : build, setup, flash

Trois scripts séparés, avec `install.sh` comme menu. Chacun a une seule
responsabilité :

| Script | Rôle | Ne fait jamais |
|---|---|---|
| `build.sh` | compiler noyau, U-Boot, rootfs, image SD | écrire une carte, flasher |
| `setup.sh` | assistant `setup-alpine` + spécificités A71 | compiler |
| `flash-uboot.sh` | flasher `boot-uboot-sdboot.img` sur `BOOT` | compiler, configurer une SD |
| `install.sh` | menu vers les trois scripts | travail direct |

## Enchaînement

```bash
./build.sh all
sudo ./setup.sh
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
```

Ou via le menu :

```bash
./install.sh
```

## 1. `build.sh`

### Raccourcis

```bash
./build.sh kernel     # deps, fetch, toolchain, noyau + modules
./build.sh uboot      # deps, fetch, toolchain, U-Boot sdboot
./build.sh image      # chaîne complète jusqu'à l'image SD
./build.sh all        # tout (défaut)
./build.sh deps       # vérification des dépendances hôte
./build.sh fetch      # sources épinglées + toolchain
```

### Options

```text
--clean              reconstruire depuis zéro (alias : --force)
--jobs N             parallélisme
--kernel-config FILE configuration noyau
--uboot-variant      variante U-Boot (sdboot)
--install-deps       installer les paquets hôte (root/sudo)
--local-deps         fdisk/kmod locaux sans root (Debian/Ubuntu)
--no-deps            ne pas vérifier les dépendances
--epoch N            SOURCE_DATE_EPOCH
--dry-run            afficher sans exécuter
```

Les options historiques `--from`, `--to`, `--only` restent disponibles ; elles
sont exclusives avec les raccourcis.

### Sorties

```text
out/Image-embedded                        noyau + initramfs intégré
out/a71-headless.dtb                      DTB headless
out/uboot/sdboot/boot-uboot-sdboot.img    image BOOT U-Boot
work/sdcard/A71ROOT.ext4                  rootfs ext4
work/sdcard/a71-sd.img                    image SD complète
out/BUILDINFO.txt                         versions + hashes
out/a71-build.json                        manifeste pour setup/flash
```

Le manifeste contient les chemins, tailles, SHA-256, commits noyau/U-Boot et
l'epoch. `setup.sh` refuse de partir d'une image différente du manifeste.

## 2. `setup.sh`

Assistant interactif qui reprend le flux `setup-alpine` : keymap, hostname,
DNS, mot de passe root, timezone, NTP, utilisateur, SSH, puis installation.
Seules trois étapes sont spécifiques A71 :

1. **réseau USB** : un seul `usb0` ECM, `172.16.42.1/24`, DHCP dnsmasq et
   partage Internet optionnels ;
2. **console série** : ACM `ttyGS0` avec `getty`/`login`, oui/non ;
3. **disque** : écriture de l'image SD, extension de `A71ROOT`.

```bash
sudo ./setup.sh
./setup.sh --plan        # aucune écriture, affiche la configuration
```

### Questions A71

```text
Réseau USB ECM (usb0) [oui]
  Adresse usb0 [172.16.42.1/24]
  Serveur DHCP dnsmasq [oui]
  Partage Internet via le PC [oui]

Console série ACM (ttyGS0) [oui]
  Débit [115200]
```

Si la console et SSH sont désactivés, l'assistant refuse de continuer sans
confirmation explicite. Si SSH est actif sans réseau USB, il avertit.

### Ce qui est écrit sur la carte

```text
/etc/hostname, /etc/hosts
/etc/timezone, /etc/localtime
/etc/resolv.conf
/etc/conf.d/loadkmap          (si bkeymaps disponible)
/etc/network/interfaces       (lo ; usb0 via a71-net)
/etc/a71-gadget.conf          USB_ECM / USB_SERIAL / SERIAL_BAUD
/etc/a71-net.conf             USB_NET / USB0_ADDR / USB_DHCP / USB_INTERNET
/etc/ssh/sshd_config          port, root login, password auth
/etc/ssh/ssh_host_*           clés d'hôte générées à l'installation
/root/.ssh/authorized_keys
/home/<user>/.ssh/authorized_keys
/etc/shadow                    root + utilisateur
/etc/runlevels/default/*       sshd, chronyd, a71-*
/etc/a71-install               métadonnées (image, hash, options)
```

Les réponses non secrètes sont enregistrées dans `out/a71-answers.conf` pour
rejouer la configuration.

## 3. `flash-uboot.sh`

```bash
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
sudo ./flash-uboot.sh --image out/uboot/sdboot/boot-uboot-sdboot.img
./flash-uboot.sh --dry-run
```

Le téléphone doit être en **Download mode**. L'image est vérifiée par
`scripts/check-uboot-image.py` avant Heimdall. Sans `--boot-backup`, il faut
taper `SANS-SAUVEGARDE` en plus de `FLASH`.

## Codes de sortie communs

| Code | Sens |
|---|---|
| 0 | succès |
| 2 | usage / option invalide |
| 3 | garde-fou disque |
| 4 | image absente, invalide ou hash différent |
| 5 | écriture / relecture / redimensionnement |
| 6 | configuration du rootfs |
| 7 | flash U-Boot |

## Dossier `trash/`

Les fichiers qui ne sont plus appelés par le build, l'installateur, les tests
ou la CI sont déplacés dans `trash/`, avec une note dans `trash/README.md`.
Ils seront supprimés dans un lot ultérieur.

## Fichiers supprimés du chemin actif

- `scripts/audit-wifi-firmware.sh`
- `scripts/check-runtime-contract.sh`
- `scripts/collect-a71-runtime-logs.sh`
- `scripts/collect-sd-hardware.sh`
- `scripts/compare-rootfs-builds.sh`
- `scripts/provision-ssh-key.sh`
- `docs/USB-INTERNET.md`
- `docs/LOCAL-SAMSUNG-FIRMWARE.md`
