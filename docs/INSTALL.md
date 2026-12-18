# Installer sur la carte SD

Point d'entrée recommandé : `./setup.sh` pour la carte, `./flash-uboot.sh`
pour le bootloader. `install.sh` reste un menu.

## Avant de commencer

- construire les artefacts : `./build.sh all` ;
- brancher la carte via un lecteur USB (pas un disque interne) ;
- vérifier `lsblk -o NAME,RM,TRAN,SIZE,MODEL` ;
- sauvegarder `BOOT` si tu vas flasher
  (voir `docs/FLASH-AND-ROLLBACK.md`).

## Installation interactive

```bash
sudo ./setup.sh
```

L'assistant suit `setup-alpine` :

```text
keymap, hostname, réseau USB, DNS, mot de passe root, timezone,
utilisateur, SSH, NTP
```

et ajoute :

```text
console série ACM oui/non
écriture de l'image + extension de A71ROOT
```

Le réseau USB est un seul `usb0` ECM (`172.16.42.1/24`). Le DHCP dnsmasq et le
partage Internet sont optionnels. Il n'y a plus de `usb1` ni de RNDIS.

Pour voir la configuration sans écrire :

```bash
./setup.sh --plan
```

## Installation non interactive

```bash
./install.sh sd --device /dev/sdX --dry-run
sudo ./install.sh sd --device /dev/sdX --root-password
```

Options utiles : `--hostname`, `--timezone`, `--ssh-key`, `--root-password`,
`--root-password-file`, `--password-auth`, `--no-expand`, `--verify-only`,
`--yes`.

Le chemin interactif `setup.sh` ajoute : `--keymap`, `--dns`, `--ntp`,
`--user`, `--user-groups`, `--ssh-server`, `--ssh-port`, `--ssh-root-login`,
`--serial-console`, `--usb-net`, `--usb-internet`, `--usb0-addr`.

## Après l'installation

1. éjecter la carte, l'insérer dans le téléphone ;
2. démarrer à froid, USB débranché ;
3. brancher le câble : console `/dev/ttyACM0` à 115200 si activée ;
4. se connecter : `ssh root@172.16.42.1` (clé) ou avec l'utilisateur créé.

## Flasher U-Boot

```bash
sudo ./flash-uboot.sh --boot-backup ~/boot-backup.img
```

Le téléphone doit être en Download mode (Volume Haut + Bas + USB). Sans
`--boot-backup`, le script exige `SANS-SAUVEGARDE` en plus de `FLASH`.

## Détail

Voir [`SCRIPTS.md`](SCRIPTS.md) et [`INSTALLER.md`](INSTALLER.md).
