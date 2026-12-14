# À tester sur un vrai téléphone

Tout ce qui suit **n'a pas pu être exécuté dans l'environnement de
développement** (pas de téléphone, pas de carte SD, pas de root). Chaque fiche
donne la procédure exacte, le résultat attendu et le retour arrière.

> **Avertissement** : ces tests effacent une carte SD ou une partition du
> téléphone. Lire la fiche en entier avant de taper une commande. Ne jamais
> exécuter un test « USERDATA » sans sauvegarde complète.

## T1 — Garde-fous de `a71-install.sh sd` sur une vraie carte

**But** : vérifier que les nouveaux contrôles acceptent la bonne carte et
refusent les mauvaises.

Matériel : PC Linux, lecteur USB, carte microSD ≥ 16 Go, base
`out/a71-base.tar.gz` ou `dist/a71-base.tar.gz`.

```bash
cd Samsung-A71-Linux
lsblk -o NAME,RM,TRAN,SIZE,MODEL          # noter la carte, ex. /dev/sde

# 1. simulation, aucune écriture
./scripts/a71-install.sh --dry-run sd /dev/sde
# attendu : "cible validée", aucune commande destructive exécutée

# 2. refus d'un disque système
./scripts/a71-install.sh --dry-run sd /dev/nvme0n1
# attendu : refus (non amovible ou disque système)

# 3. refus d'une carte montée
sudo mount /dev/sde1 /mnt      # si une partition existe
./scripts/a71-install.sh --dry-run sd /dev/sde
# attendu : refus "est monté sur /mnt"
sudo umount /mnt

# 4. installation réelle
sudo A71_ROOTFS=dist/a71-base.tar.gz ./scripts/a71-install.sh sd /dev/sde
# attendu : modèle/taille affichés, saisie exacte de /dev/sde exigée,
#           mkfs.ext4, extraction, "installé sur /dev/sde"

# 5. vérification
sudo blkid /dev/sde1   # ou /dev/sde selon la carte
# attendu : TYPE="ext4", LABEL="a71root"
```

**Retour arrière** : reformater la carte (`sudo mkfs.ext4 -F /dev/sde`) ou la
réutiliser normalement ; aucune donnée du PC n'est touchée.

## T2 — Base Alpine 3.22.8 reconstruite

**But** : valider que la base produite par `build-base.sh` démarre et que les
modes critiques sont corrects.

```bash
./scripts/build-base.sh /tmp/base-a.tar.gz
./scripts/build-base.sh /tmp/base-b.tar.gz
cmp /tmp/base-a.tar.gz /tmp/base-b.tar.gz && echo "reproductible"

sudo A71_ROOTFS=/tmp/base-a.tar.gz ./scripts/a71-install.sh sd /dev/sde
sudo ./scripts/a71-install.sh boot
```

Après démarrage et connexion SSH :

```bash
cat /etc/alpine-release          # attendu : 3.22.8
ls -ld /tmp /root                # attendu : drwxrwxrwt, drwx------
ls -l /bin/bbsuid                # attendu : ---s--x--x (04111)
id                               # root
rc-service --list | head         # services a71-* présents
```

**Retour arrière** : réinstaller `dist/a71-base.tar.gz` (3.22.7) ou revenir à
Android (T8).

## T3 — Identité de la partition USERDATA (**critique, non vérifié**)

**But** : confirmer que `/dev/sda32` est bien la partition USERDATA du
SM-A715F. **Le dépôt ne le prouve pas.** Un mauvais numéro peut effacer une
autre partition.

À faire uniquement sur un téléphone de test, après sauvegarde complète.

```bash
# téléphone démarré sous Linux, en SSH
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
cat /proc/partitions
```

Noter précisément :

- le nom du disque interne (`sda`, `sdb`, …) ;
- le numéro de la partition qui contient Android/`userdata` ;
- sa taille (proche de la capacité annoncée moins le système).

Puis, **sans formater**, tester la détection en lecture seule :

```bash
sudo A71_USERDATA_PART=/dev/sdaXX ./scripts/a71-install.sh --dry-run userdata
# attendu : lsblk affiche la partition, le script s'arrête avant toute écriture
```

Si et seulement si l'identité est certaine, mettre à jour
`A71_USERDATA_PART` dans `/etc/a71-install` ou dans la documentation, puis
tester une installation réelle sur un appareil jetable.

**Retour arrière** : restauration du firmware Android complet (Odin/Heimdall)
— hors périmètre du dépôt.

## T4 — `make-sd-ext4.sh` (rootfs ext4 direct, sans table de partitions)

**But** : vérifier les gardes et le boot direct.

```bash
./scripts/make-sd-ext4.sh --dry-run /dev/sde /tmp/base-a.tar.gz
# attendu : cible validée, commandes affichées, aucune écriture

sudo ./scripts/make-sd-ext4.sh /dev/sde /tmp/base-a.tar.gz
# attendu : saisie exacte de /dev/sde, wipefs, mkfs.ext4 -L a71root, extraction
sudo ./scripts/a71-install.sh boot
```

Au démarrage, l'initramfs doit monter la carte directement
(`a71: direct ext4 root on /dev/mmcblk…`) puis `switch_root`.

**Retour arrière** : reformater la carte.

## T5 — `write-sdcard.sh` sur l'image SD de référence

**But** : valider l'écriture contrôlée de `a71-sd.img` sur `/dev/sdd`
(le script reste volontairement limité à ce périphérique et à la plage
28–33 Go).

```bash
./scripts/write-sdcard.sh --image work/sdcard/a71-sd.img --device /dev/sdd --dry-run
# attendu : toutes les gardes passent, commande dd affichée, aucune écriture

sudo ./scripts/write-sdcard.sh --image work/sdcard/a71-sd.img --device /dev/sdd
# attendu : saisie exacte de /dev/sdd, écriture, relecture SHA-256 identique
```

**Retour arrière** : réécrire une autre image ou reformater.

## T6 — SSH avec vérification de la clé d'hôte

**But** : vérifier le passage de `StrictHostKeyChecking=no` à `accept-new`
avec un `known_hosts` dédié.

```bash
rm -f ~/.ssh/a71_known_hosts
./scripts/a71-install.sh status      # 1re connexion : clé ajoutée
ssh-keygen -F 172.16.42.1 -f ~/.ssh/a71_known_hosts | head
./scripts/a71-install.sh status      # 2e connexion : pas de prompt
```

Puis réinstaller la carte (nouvelle clé d'hôte) et relancer `status` :
`accept-new` doit accepter la nouvelle clé sans casser le script ; un SSH
manuel avec l'ancien `known_hosts` doit signaler le changement.

**Retour arrière** : supprimer `~/.ssh/a71_known_hosts`.

## T7 — `--dry-run` sur les commandes sensibles

```bash
./scripts/a71-install.sh --dry-run boot
# attendu : commande heimdall affichée, aucun accès USB, aucun flash

./scripts/a71-setup.sh --dry-run --target /dev/sde
# attendu : rootfs construit, cible validée, aucune écriture sur la carte

./scripts/a71-install.sh --dry-run userdata
# attendu : vérification SSH en lecture seule, aucune écriture
```

## T8 — Retour vers Android

**But** : vérifier la procédure de rollback (non testée à ce jour).

1. Sauvegarder le `boot.img` Android d'origine **avant** toute installation.
2. Installer Linux sur carte SD (T1), démarrer (T2).
3. Repasser en Download mode.
4. Flasher l'image d'origine :

   ```bash
   sudo A71_BOOT=/chemin/boot-android.img ./scripts/a71-install.sh boot
   ```

5. Redémarrer et vérifier qu'Android démarre avec ses données.

**Attendu** : Android revient, `USERDATA` intacte (installation sur carte SD
uniquement). Si le téléphone reste en Download mode, reflasher un `boot.img`
connu bon.

## T9 — Installation dans USERDATA sur appareil jetable

**But** : valider le chemin `install_userdata` après T3.

À ne faire que si T3 a confirmé la partition, avec une sauvegarde et un moyen
de restauration.

```bash
sudo A71_ROOTFS=/tmp/base-a.tar.gz ./scripts/a71-install.sh userdata
# attendu : vérification existence/montage/racine, saisie exacte,
#           mkfs ext4 (repli ext2), extraction, sync, umount
```

Vérifier ensuite le boot et `cat /etc/a71-install` (`mode=userdata`).

## T10 — Noms des nœuds MMC dans l'initramfs

**But** : confirmer la liste codée en dur de `initramfs/init`
(`/dev/mmcblk1`, `/dev/mmcblk2`).

Depuis un shell de l'initramfs ou depuis Linux démarré :

```bash
ls /sys/class/mmc_host
ls -l /dev/mmcblk*
cat /proc/cmdline
```

Noter le nœud réel de la carte SD et le reporter dans `docs/AUDIT.md` / le
script si la liste doit être corrigée. Ne pas modifier à l'aveugle.

## T11 — Profils `desktop-open` / `desktop-local`

**But** : valider (ou invalider) les promesses GPU.

```bash
./install.sh --dry-run --profile desktop-open
./install.sh --describe-profile desktop-local
```

Un test réel exige le firmware Samsung fourni localement et la procédure
`docs/DESKTOP-LOCAL.md`. Tant que `eglChooseConfig` échoue, ne pas présenter
le GPU comme fonctionnel.

## T12 — Collecte matérielle carte SD (lecture seule)

**But** : documenter les horloges, régulateurs, bus et GPIO réels avant
d'écrire le chargeur bare-metal.

```bash
sudo ./scripts/collect-sd-hardware.sh --output /tmp/sd-hardware.txt
```

Attendu : un fichier texte contenant `mmc_host`, les cartes, `ios`, les
horloges `sdcc`, les régulateurs `l6c`/`l9c`, le GPIO 69 et `dmesg`.

Aucune écriture carte, aucun accès direct aux registres. Joindre le fichier
au compte rendu (il ne contient ni clé ni secret).

## Format de compte rendu

Pour chaque test, indiquer :

- date, modèle exact (`SM-A715F` ou `SM-A715F/DS`), version du noyau
  (`uname -r`), hash de la base utilisée ;
- commande exacte et sortie (copier-coller, pas de résumé) ;
- résultat : OK / ÉCHEC / NON CONCLUANT ;
- si ÉCHEC : `dmesg` complet et `scripts/collect-a71-runtime-logs.sh` si
  possible.
