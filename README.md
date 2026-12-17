# Linux sur Samsung Galaxy A71 (SM-A715F)

Alpine Linux + OpenRC sur carte microSD, noyau mainline 6.18
(`WiiPlayer2/linux-sm7150`, commit `5d80fcdb…`), réseau USB (ECM/RNDIS), SSH et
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
| USB ECM/RNDIS + DHCP | fonctionnel | `docs/USB-SSH.md`, M6 |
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
- Heimdall : `dist/heimdall` fourni, ou le paquet `heimdall-flash` de la
  distribution.

Aucun fichier de firmware Samsung n'est nécessaire pour le profil serveur.
Le profil `desktop-local` demande un firmware fourni localement (jamais
committé).

## Installation pas à pas

### 1. Récupérer et vérifier le projet

```bash
git clone https://github.com/MattDev-974/Samsung-A71-Linux
cd Samsung-A71-Linux
(cd dist && sha256sum -c SHA256SUMS)
```

Les fichiers prêts à l'emploi sont dans `dist/` :

| Fichier | Rôle |
|---|---|
| `dist/boot.img` | noyau Linux + chargeur + initramfs (partition `BOOT`) |
| `dist/a71-base.tar.gz` | base Alpine/OpenRC (OpenSSH, réseau USB, NTP, modules) |
| `dist/heimdall` | outil de flash précompilé |
| `dist/SHA256SUMS` | empreintes SHA-256 |

`dist/` est un **instantané** construit avec Alpine 3.22.7. Il fonctionne,
mais n'est plus reproductible à l'identique depuis que le CDN Alpine a retiré
cette révision : voir [`docs/REPRODUCIBILITY.md`](docs/REPRODUCIBILITY.md).

### 2. Préparer Heimdall

```bash
chmod +x dist/heimdall
sudo cp dist/heimdall /usr/local/bin/heimdall
```

### 3. Repérer la carte SD

Brancher la carte (lecteur USB de préférence), puis :

```bash
lsblk -o NAME,RM,TRAN,SIZE,MODEL
```

La carte doit apparaître comme un **disque amovible** (`RM=1`, souvent
`TRAN=usb`) avec le modèle et la taille attendus. Ne jamais utiliser un disque
système.

### 4. Construire le rootfs et l'installer

D'abord à blanc, pour vérifier la cible sans rien écrire :

```bash
./scripts/a71-setup.sh --dry-run --target /dev/sdX
```

Puis pour de vrai (le script redemande de taper le chemin exact du
périphérique avant de formater) :

```bash
sudo ./scripts/a71-setup.sh --target /dev/sdX
```

L'assistant demande le nom d'hôte, le fuseau, l'authentification SSH, la clé
publique, un éventuel utilisateur, puis écrit une image ext4 `a71root` sur la
carte.

Pour un utilisateur et une clé SSH sans interaction :

```bash
sudo A71_TARGET_DEV=/dev/sdX ./scripts/a71-setup.sh --defaults
```

Sans `--target` (ou `A71_TARGET_DEV`), `--defaults` refuse de deviner un
disque.

### 5. Passer le téléphone en Download mode

1. Éteindre le téléphone (Power 20 s si nécessaire).
2. Maintenir **Volume Haut + Volume Bas** et brancher le câble.
3. Accepter l'avertissement : l'écran affiche le mode Download.

Vérifier côté PC :

```bash
lsusb | grep 04e8:685d
```

### 6. Flasher le noyau

```bash
sudo ./scripts/a71-install.sh boot          # ou : sudo ./scripts/a71-install.sh --dry-run boot
```

Le script attend le Download mode et écrit `dist/boot.img` sur la partition
`BOOT`. Il ne touche ni `USERDATA`, ni `RECOVERY`, ni `SUPER`.

### 7. Premier démarrage

1. Débrancher le câble.
2. Maintenir **Power 20 s** pour démarrer.
3. Rebrancher le câble au PC et attendre ~60 s.

Le téléphone démarre sur la carte SD : OpenRC affiche la séquence de boot,
puis `login:` sur l'écran (si l'affichage fonctionne), et le réseau USB
apparaît côté PC (interface `usb0` ou `enp…`).

### 8. Se connecter en SSH

```bash
ssh -i ~/.ssh/id_ed25519 root@172.16.42.1
```

La première connexion mémorise la clé d'hôte dans `~/.ssh/a71_known_hosts` ;
les suivantes vérifient qu'elle n'a pas changé.

Pour donner Internet au téléphone via le PC :

```bash
ip route | awk '/default/{print $5; exit}'     # interface Internet du PC
sudo ./scripts/host-nat.sh usb0                # ou l'interface USB observée
```

Puis, sur le téléphone :

```bash
apk update && apk add nano htop curl
```

## Reconstruction depuis les sources

Les sources Linux et U-Boot ne sont pas vendorees : elles sont récupérées aux
commits épinglés dans `manifest.yaml`.

```bash
./scripts/fetch-sources.sh --all
```

## Reconstruction depuis les sources

```bash
# base Alpine reproductible (sans root ni QEMU)
SOURCE_DATE_EPOCH=1767225600 ./scripts/build-base.sh out/a71-base.tar.gz

# personnalisation + installation
sudo ./scripts/a71-setup.sh --target /dev/sdX
```

Versions figées, vérification SHA-256 et procédure de mise à jour :
[`docs/REPRODUCIBILITY.md`](docs/REPRODUCIBILITY.md) et
[`docs/BUILD.md`](docs/BUILD.md).

## Revenir à Android

L'installation sur **carte SD** ne modifie pas `USERDATA` : les données
Android restent sur le téléphone, simplement inaccessibles tant que `BOOT`
contient Linux.

1. Se procurer un `boot.img` d'origine **pour SM-A715F** (sauvegarde faite
   avant l'installation, ou firmware/LineageOS officiel de votre modèle).
2. Repasser en Download mode.
3. Flasher ce fichier sur `BOOT` :

   ```bash
   sudo A71_BOOT=/chemin/vers/boot-android.img ./scripts/a71-install.sh boot
   ```

4. Redémarrer : Android doit revenir avec ses données.

Si vous avez installé dans `USERDATA` (option « écrase Android »), les données
Android sont perdues. La restauration exige un firmware complet et un outil
Samsung (Odin/Heimdall), hors du périmètre de ce dépôt. Cette procédure n'a
**pas été testée** ici ; voir [`docs/FLASH-AND-ROLLBACK.md`](docs/FLASH-AND-ROLLBACK.md).

## Dépannage

| Symptôme | Piste |
|---|---|
| Retour immédiat en Download mode | `BOOT` mal flashé : refaire l'étape 6 avec un `boot.img` valide. |
| Écran noir, mais le PC voit le téléphone | Attendre 90 s (carte lente) ; l'affichage est dégradé, ce n'est pas forcément un échec de boot. |
| Pas d'interface USB côté PC | Vérifier `ip -br addr` et `lsusb` ; rebrancher le câble ; essayer un autre port (pas de hub). |
| Pas d'adresse `172.16.42.x` | Le PC doit accepter le DHCP du téléphone. Vérifier `journalctl -k` côté PC, puis rebrancher. |
| SSH refusé (`Permission denied`) | Vérifier la clé : `ssh -vvv -i ~/.ssh/id_ed25519 root@172.16.42.1` ; la clé publique doit avoir été choisie à l'étape 4. |
| `Host key verification failed` | La carte a été réinstallée : `ssh-keygen -R 172.16.42.1` puis reconnecter. |
| `apk` : erreur TLS ou certificat | L'heure est fausse : attendre le service `a71-clock` ou lancer `ntpd -q -n -p 162.159.200.1`. |
| Carte non détectée par l'assistant | Elle est peut-être montée automatiquement : `sudo umount /dev/sdX*`, puis relancer. |
| « périphérique non amovible (RM=0) » | Utiliser un lecteur USB, ou vérifier `lsblk -o NAME,RM,TRAN,SIZE,MODEL`. Ne jamais forcer un disque système. |
| Après un `git pull`, `dist/` a changé | Revérifier `sha256sum -c dist/SHA256SUMS`. |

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
- [PROFILES](docs/PROFILES.md) — profils de l'installateur I2
- [USB-SSH](docs/USB-SSH.md) — réseau USB et SSH
- [TROUBLESHOOTING](docs/TROUBLESHOOTING.md) — pannes connues
- [A-TESTER](docs/A-TESTER.md) — ce qui reste à valider sur le téléphone
- [DECOUVERTES](docs/DECOUVERTES.md) — journal des faits techniques vérifiés
- [DISK-BOOTLOADER](docs/DISK-BOOTLOADER.md) — étude d'un chargeur de disque (expérimental)
- [UBOOT-PORT](docs/UBOOT-PORT.md) — chargeur U-Boot pour le A71 (prototype)
- [AUDIT](docs/AUDIT.md) — audit du dépôt et risques

## Licence

Voir [LICENSE](LICENSE).
