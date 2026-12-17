> **Nouveau chemin U-Boot/sdboot (2026-12-17).** L'installation actuelle
> utilise une image disque (`work/sdcard/a71-sd.img`), U-Boot `sdboot` sur
> `BOOT`, et `scripts/a71-disk-install.sh` pour écrire/configurer la carte.
> Voir [README](../README.md) et [QUICKSTART](QUICKSTART.md). Les sections
> ci-dessous décrivent le chemin uniLoader historique, conservé dans le tag
> `archive/uniloader-2026-12-17`.

# Construction des images (approche reproductible)

Deux couches, comme un `pmbootstrap` simplifié :

```
base/                    surcouche déclarative (fichiers versionnés)
scripts/build-base.sh    Alpine + surcouche  ->  out/a71-base.tar.gz
scripts/a71-setup.sh     base + configuration ->  rootfs installé sur la carte
scripts/a71-install.sh   flash du noyau (BOOT) et installation
```

## 1. La base (`scripts/build-base.sh`)

Construite **sans root et sans émulateur** : `apk.static` (x86_64) installe des
paquets `aarch64` avec `--no-scripts`, puis le script rejoue explicitement ce
que les scripts post-install feraient :

| Étape rejouée | Détail |
|---|---|
| utilisateur `sshd` | `/etc/passwd`, `/etc/group`, `/var/empty` |
| liens busybox | 518 applets (`/bin/ls`, `/sbin/init`, …) depuis `scripts/data/busybox-links.txt` |
| runlevels OpenRC | `sysinit` (devfs, dmesg, hwdrivers), `boot` (hostname, modules, syslog…), `default` (sshd, chronyd, crond, local, a71-*) |
| dépôts + clés apk | `/etc/apk/repositories`, `/etc/apk/keys` |
| certificats | bundle CA + `/etc/ssl/cert.pem` (sinon TLS échoue) |
| locale | `LANG=C.UTF-8` |

Contenu de `base/` :

```
base/init                        PID 1 -> exec /sbin/init (OpenRC)
base/etc/init.d/a71-{usb,net,route,clock}   services du téléphone
base/etc/local.d/10-a71-rescue.start        filet de sécurité (sshd)
base/etc/modules                 rtc-pm8xxx
base/etc/ssl/…                   bundle CA + cert.pem
base/lib/modules/<kernel>/       rtc + wifi (14 modules)
scripts/data/busybox-links.txt   applets busybox
```

Paquets : versions exactes listées dans `configs/alpine-packages.lock`
(Alpine 3.22.8). Les outils `apk.static`/`alpine-keys` et leurs SHA-256 sont
dans `configs/alpine-tools.lock`.

Archive déterministe : `--owner=0 --group=0 --sort=name --mtime` fixe,
`SOURCE_DATE_EPOCH` pour `/etc/a71-version`, et mode `04111` forcé pour
`bin/bbsuid`. Voir [`REPRODUCIBILITY.md`](REPRODUCIBILITY.md).

## 2. L'image (`scripts/a71-setup.sh`)

Ne fait **que de la configuration** (écriture de fichiers) :

- `/etc/hostname`, `/etc/hosts`, `/etc/timezone`, `/etc/localtime` ;
- `/etc/shadow` (mot de passe root haché SHA-512, ou `*` verrouillé) ;
- `/etc/ssh/sshd_config.d/10-a71.conf` (root login, auth par clé/mot de passe) ;
- `/root/.ssh/authorized_keys` (+ celui de l'utilisateur créé) ;
- utilisateur normal + groupe `wheel` + `/etc/sudoers.d/` ;
- `sshd` retiré du runlevel si « pas de serveur SSH » ;
- `/etc/a71-install` (trace) et `/etc/a71-version`.

Puis installation sur la carte (ext4) ou USERDATA.

## 3. Validation

Avant publication, l'image est extraite sur le téléphone et testée en `chroot` :

```
busybox OK / shell OK / OpenSSH_10.0p2 / apk-tools 2.14.12 aarch64
rc-service --list -> a71-clock a71-net a71-route a71-usb
```

## 4. Publication

`dist/` contient les artefacts prêts à l'emploi (`boot.img`, `a71-base.tar.gz`,
`heimdall`, `SHA256SUMS`). L'utilisateur final ne construit rien : il lance
`scripts/a71-setup.sh` qui compose la base avec sa configuration.

## 5. Sources amont : kernel et U-Boot (pas de vendoring)

Le dépôt ne versionne **pas** les arbres Linux ni U-Boot : ce sont des
sources amont de plusieurs centaines de Mo, avec leur propre historique et
licence. On versionne uniquement l'intégration :

```text
manifest.yaml                 dépôts + commits épinglés
configs/                      configs noyau (pmaports + a71)
uboot/configs, uboot/dts,
uboot/env, uboot/patches      intégration U-Boot A71
scripts/build-kernel.sh       build noyau épinglé
scripts/build-uboot.sh        build U-Boot épinglé + boot.img
```

Récupération des sources aux commits exacts de `manifest.yaml` :

```bash
./scripts/fetch-sources.sh --all
# ou séparément
./scripts/fetch-sources.sh --kernel
./scripts/fetch-sources.sh --uboot
# vérification sans réseau
./scripts/fetch-sources.sh --check
```

Répertoires (ignorés par git) :

```text
src/kernel          WiiPlayer2/linux-sm7150
build/uboot-src     u-boot/u-boot
```

Les builds appellent automatiquement `fetch-sources.sh` si les sources
manquent. Pour un build hors ligne, récupérer les sources une fois puis
utiliser `--check`.

Le noyau utilise par défaut `configs/a71-kernel.config` (config connue bonne
du chemin U-Boot : écran + USB/PHY en dur). Pour la variante pmaports +
`a71-extra.config` :

```bash
A71_KERNEL_CONFIG=configs/upstream/pmaports-sm7150.config \
    ./scripts/build-kernel.sh
```

Pour intégrer un initramfs directement dans l'Image (utile si le passage du
ramdisk externe par le bootloader est douteux) :

```bash
A71_INITRAMFS_DIR=build/initramfs-root ./scripts/build-kernel.sh
```

Dépendances hôte : `git make gzip tar bison flex xxd bc sha256sum`, la
toolchain Bootlin (`scripts/prepare-toolchain.sh`) et, pour U-Boot,
`python3`. Aucune source amont n'est copiée dans git.
