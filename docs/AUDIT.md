> Audit historique du chemin uniLoader (2026-10). Les constats encore
> pertinents ont été traités ou suivis dans `docs/ROADMAP-PROMOTION-MAIN.md`.
> L'ancien code est accessible via le tag `v0.1-uniloader`.

# Audit du dépôt Samsung-A71-Linux

**Date de l'audit** : 2026-12-12
**Branche** : `improve/fiabilite-securite-docs`
**Commit de départ** : `a4416c5` (`main`)
**Portée** : lecture complète du dépôt, sans exécution des scripts
d'installation, sans écriture sur un périphérique bloc, sans accès au
téléphone.

Ce document décrit l'état **avant** les corrections de cette branche. L'audit
historique du 2026-10-22, qui décrivait la migration vers l'installateur I2,
est conservé dans `docs/archive/AUDIT-2026-10-22.md` (tag `v0.1-uniloader`).

Aucun secret n'est reproduit ici. Aucune mesure matérielle nouvelle n'a été
faite : les affirmations sur le téléphone sont soit observées dans le dépôt,
soit marquées **non vérifié**.

## Comment lire cet audit

| Marqueur | Signification |
|---|---|
| **[dépôt]** | observé directement dans les fichiers |
| **[documenté]** | écrit dans la documentation du projet, non revérifié |
| **[non vérifié]** | ni observé, ni démontré : à confirmer sur appareil |

Gravité :

- **Critique** : perte de données, écriture sur le mauvais disque, secret ou
  blob versionné, contournement de privilèges.
- **Important** : échec silencieux, erreur non gérée, mauvaise reproductibilité,
  dépendance non vérifiée, mauvaise pratique réseau.
- **Confort** : documentation, messages, lisibilité, cohérence.

## 1. Carte du projet

Le dépôt contient **trois chaînes** qui ne s'utilisent pas ensemble :

1. la chaîne **« artefact »** (recommandée par le README actuel) :
   `build-base.sh` → `a71-setup.sh` → `a71-install.sh` ;
2. la chaîne **« sources »** historique : `build.sh` → `build-kernel.sh`,
   `build-rootfs.sh`, `build-boot.sh` ;
3. l'installateur **I2** en Python : `install.sh` → `installer.py` + profils.

### 1.1 Chaîne artefact (celle qui produit `dist/`)

| Ordre | Entrée | Script | Sortie / effet |
|---|---|---|---|
| 1 | `base/`, `scripts/data/busybox-links.txt`, dépôt Alpine | `scripts/build-base.sh` | `out/a71-base.tar.gz` (Alpine + OpenRC + surcouche A71) |
| 2 | `out/a71-base.tar.gz` ou `dist/a71-base.tar.gz`, réponses utilisateur, clé SSH publique | `scripts/a71-setup.sh` | `../work/a71-custom-rootfs.tar.gz`, puis appelle `a71-install.sh sd|userdata`; option `--flash` |
| 3 | rootfs tar.gz + carte SD ou téléphone | `scripts/a71-install.sh sd DEV` / `userdata` | carte ext4 `a71root` ou partition USERDATA formatée et remplie |
| 4 | `dist/boot.img` (ou `A71_BOOT`) + Download mode | `scripts/a71-install.sh boot` | flash Heimdall de la partition `BOOT` |
| 5 | téléphone | `a71-install.sh status|logs|pkgs` | lecture d'état, journaux, `apk add` via SSH |

Alternative directe pour la carte : `scripts/make-sd-ext4.sh DEV rootfs.tar.gz`
(formate le disque entier en ext4, sans table de partitions).

### 1.2 Chaîne sources historique (`build.sh`)

| Script | Entrée | Sortie | État observé |
|---|---|---|---|
| `build.sh` | — | orchestre les trois étapes | **[dépôt]** appelle une chaîne cassée |
| `scripts/build-kernel.sh` | `src/kernel/`, `src/pmaports/`, `toolchain/`, `configs/a71-extra.config` | `out/Image`, `out/dtb`, `out/kernel.config` | sources absentes du dépôt |
| `scripts/build-rootfs.sh` | `rootfs/` (supprimé), Alpine, `build/tools/qemu-aarch64-static` | `out/initramfs.cpio.gz` | `cp -a "$ROOT/rootfs/."` échoue |
| `scripts/build-boot.sh` | `out/Image`, `out/dtb`, `out/initramfs.cpio.gz`, `src/uniLoader`, `android/dtb` | `out/boot-*.img`, `out/uniLoader.img` | dépendances absentes |
| `scripts/build-test-uni.sh` | uniLoader, Image, DTB, mini-initramfs | image de test | outil de mise au point |
| `scripts/mkbootimg.py`, `extract-dtb.py`, `dtb-bootargs.py`, `patch-dtb-mem.py` | images/DTB | boot.img/DTB modifiés | outils unitaires |

### 1.3 Installateur I2 (`install.sh` / `installer.py`)

- `install.sh` exécute `installer.py` ; le fichier contient aussi un crochet
  de compatibilité `manifest_get_or_default` utilisé par les tests.
- `installer.py` charge `profiles/*.yaml` (`server`, `desktop-open`,
  `desktop-local`), valide `manifest.yaml`, prépare un rootfs, un initramfs et
  un `boot.img`, puis écrit dans `work/builds/` (public) ou
  `work/private/builds/` (profil local, 0700/0600).
- Le contrat CLI historique (`--check`, `--dry-run`, `--no-write`, `--jobs`,
  `--version`, `--help`) est implémenté dans `legacy_main()`.
- `scripts/preflight.sh` est une bibliothèque de prédiagnostic, sourcée par
  `common.sh`/l'installateur.

### 1.4 Outils de construction/validation (nouvelle génération)

| Domaine | Scripts | Entrées → sorties |
|---|---|---|
| Acquisition | `prepare-rootfs.sh`, `prepare-toolchain.sh` | URLs épinglées → arbres vérifiés |
| Noyau | `kernel-build.sh`, `merge-kernel-config.sh`, `check-config.sh` | sources + config → Image/modules/DTB + rapports |
| Rootfs | `integrate-kernel-modules.sh`, `build-rootfs-functional.sh`, `validate-rootfs.sh`, `rootfs-modes.py` | rootfs de base + modules → rootfs validé |
| Initramfs / boot | `build-initramfs.sh`, `mkcpio.py`, `build-uniloader.sh`, `check-boot-contract.sh`, `package-boot-candidate.sh`, `package_boot.py`, `android_boot.py` | rootfs + uniLoader → initramfs/boot candidat |
| Image SD | `build-rootfs-image.sh`, `ext4-manifest.py`, `build-sd-image.sh`, `write-sdcard.sh` | rootfs → `A71ROOT.ext4`, image MBR, écriture contrôlée |
| Preuves | `compare-builds.sh`, `compare-rootfs-builds.sh`, `reproduce-historical-boot.sh`, `audit-boot-artifacts.sh`, `analyze-stock-boot.sh`, `analyze-kernel-errors.py` | artefacts → rapports de reproductibilité |

### 1.5 Composants embarqués et scripts embarqués

- `base/` : surcouche du rootfs (PID 1 `base/init`, services OpenRC
  `a71-{usb,net,route,clock}`, `usb-gadget.sh`, `wifi-connect`, modules
  binaires, certificats).
- `initramfs/init` : sélecteur de mode (ext4 direct, image loop, mode RAM).
- `scripts/a71-openrc-setup.sh` : exécuté **sur le téléphone** pour migrer
  vers OpenRC ; écrit `/init`, `/etc/inittab`, les services.
- `scripts/sync-a71-time.sh`, `provision-ssh-key.sh`,
  `collect-a71-runtime-logs.sh` : opérations ponctuelles depuis le PC.
- `scripts/host-nat.sh`, `host-usb-internet.sh`,
  `install-a71-host-*-persistence.sh` : configuration réseau du PC hôte.
- `docs/probes/` : sondes bas niveau historiques (non utilisées par le build).

## 2. Problèmes classés par gravité

### 2.1 Critique

| # | Fichier:ligne | Problème | Correction proposée | Risque de régression |
|---|---|---|---|---|
| C1 | `artifacts/android.dtb` (fichier versionné, 379 Kio) | DTB Android/Lineage extrait d'un firmware Samsung, **versionné** dans le dépôt. `manifest.yaml` déclare pourtant `android_dtb.source: user_provided_boot_image` et « aucun téléchargement/extraction automatique ». | Retirer le fichier du suivi Git, ajouter un `.gitignore`, documenter l'extraction locale par l'utilisateur (`extract-dtb.py`). | Moyen : `build-boot.sh` et `installer.py` cherchent ce DTB. Ils doivent échouer avec un message clair si l'utilisateur ne l'a pas fourni. |
| C2 | `dist/` (boot.img 64 Mio, a71-base.tar.gz 21 Mio, heimdall 148 Kio) | Binaires finaux **versionnés**, non reconstruits par la CI, sans provenance reproductible. Le `boot.img` embarque le DTB Android de C1. | Ne plus versionner `dist/` ; publier les artefacts en *release* GitHub avec `SHA256SUMS`, et documenter la reconstruction. | Élevé pour le quickstart « sans rien compiler ». Garder les fichiers le temps de la transition ou les déplacer vers une release. À décider explicitement (voir §4). |
| C3 | `scripts/build-rootfs.sh:110-125,202` | Génère des **clés SSH hôte privées dans l'image** (`ssh-keygen -q -A -f "$R"`) : la même clé privée est distribuée à tous les utilisateurs. | Ne jamais générer de clé hôte à la construction ; les générer au premier démarrage (`build-rootfs-functional.sh` le fait déjà correctement). | Faible : uniquement la chaîne legacy, déjà cassée. |
| C4 | `scripts/build-rootfs.sh:31,202` | Mot de passe root par défaut **`a71`**, affiché en clair à la fin du build. | Supprimer le mot de passe par défaut, verrouiller root (`*`) et laisser `a71-setup.sh` le définir. | Faible : script legacy, mais un utilisateur peut encore l'exécuter. |
| C5 | `scripts/a71-install.sh:36-57` | `install_sd` formate **n'importe quel** `/dev/sd*` ou `/dev/mmcblk*` après un simple `OUI` : aucune vérification `RM`, aucun refus du disque système, `umount "${dev}"*` peut démonter autre chose, pas de contrôle des partitions montées. | Bibliothèque de garde commune (`lsblk -o NAME,RM,TRAN,SIZE,MODEL`), refus du disque système et des partitions montées, affichage modèle/taille, saisie du chemin exact, `--dry-run`. | Moyen : l'interface `sd /dev/sdX` doit rester identique. Les nouveaux contrôles peuvent refuser une carte mal détectée (`RM=0` sur certains lecteurs) : prévoir un message et une variable d'échappement documentée, jamais silencieuse. |
| C6 | `scripts/a71-install.sh:60-86` | `install_userdata` formate **`/dev/sda32` en dur** (données Android). Aucune vérification que c'est bien USERDATA, ni qu'elle n'est pas montée, ni qu'elle n'est pas la racine courante. Repli `mkfs.ext2` silencieux. | Rendre la partition configurable (`A71_USERDATA_PART`, défaut `/dev/sda32` conservé), vérifier sur le téléphone (existence, non montée, pas la racine), afficher le modèle de partition, confirmation par saisie, `--dry-run`. | Moyen : le numéro de partition `32` n'est documenté nulle part dans le dépôt **[non vérifié]** ; ne pas le changer sans test appareil. |
| C7 | `scripts/make-sd-ext4.sh:22-26` | `wipefs -a` + `mkfs.ext4` après **5 secondes de sommeil**, sans confirmation ni contrôle `RM`/montage/disque système. | Mêmes gardes que C5, confirmation par saisie du chemin, `--dry-run`, trap de démontage. | Moyen : script alternatif ; garder les deux arguments positionnels. |
| C8 | `scripts/a71-setup.sh:117-119,171-189` | `USERNAME`/`HOSTNAME` saisis librement et injectés **bruts** dans `/etc/passwd`, `/etc/group`, `/etc/hosts` et `sudoers.d`. Un nom contenant un saut de ligne ou `:` peut créer une entrée arbitraire, voire une règle sudo. | Valider les noms (`[a-z_][a-z0-9_-]*`, longueur bornée), refuser `root`, échapper les valeurs sed, écrire les fichiers avec `printf` et des valeurs contrôlées. | Faible : les noms valides continuent de fonctionner ; les noms exotiques sont refusés avec un message clair. |
| C9 | `scripts/a71-install.sh:19,67-68` | SSH vers le téléphone avec `StrictHostKeyChecking=no` et `UserKnownHostsFile=/dev/null` : toute clé d'hôte est acceptée. | Conserver un `known_hosts` dédié (`~/.ssh/a71_known_hosts`) et `accept-new` ; option d'échappement documentée pour la première connexion. | Faible : la première connexion demande une confirmation si `accept-new` n'est pas utilisé ; comportement à garder simple. |
| C10 | `scripts/a71-setup.sh:162,174` | Le mot de passe root/utilisateur est passé en **argument** à `openssl passwd -6` : visible dans `ps` et dans l'historique de processus. | Utiliser `openssl passwd -6 -stdin` avec le secret sur l'entrée standard ; ne jamais l'écrire dans un fichier temporaire. | Faible. |

### 2.2 Important

| # | Fichier:ligne | Problème | Correction proposée | Risque de régression |
|---|---|---|---|---|
| I1 | `a71-install.sh:12`, `a71-setup.sh:11`, `make-sd-ext4.sh:11`, `build-base.sh:11`, `host-nat.sh` | `set -eu` sans `pipefail`; pas de `trap` de nettoyage (montages, répertoires temporaires, loop devices). Les tubes masquent les erreurs (`curl … | tar`, `apk … | tail`). | Passer en `#!/usr/bin/env bash` + `set -Eeuo pipefail` pour les scripts hôte, traps `EXIT INT TERM`, fonctions `cleanup` idempotentes. | Moyen : `pipefail` peut révéler des erreurs jusqu'ici ignorées (ex. `grep` sans correspondance). Chaque tube doit être revu. |
| I2 | plusieurs scripts | Aucune vérification des dépendances au démarrage : `a71-setup.sh` n'exige pas `openssl`, `tar` ; `a71-install.sh` n'exige pas `lsblk`, `mkfs.ext4`, `tar` ; `build-base.sh` n'exige pas `curl`, `cpio`, `gzip`. | Fonction `require_tools` avec un message par outil manquant, avant toute action destructive. | Faible. |
| I3 | `build-base.sh:14,32-50,55` | Version Alpine **flottante** (`v3.22`), téléchargements sans `--fail` ni SHA-256, paquets installés avec `--allow-untrusted`, `tar … 2>/dev/null || true` masque les corruptions. | Épingler `3.22.8`, vérifier les SHA-256 publiés, utiliser `curl --fail --show-error --location`, refuser un index/paquet corrompu. | Moyen : `--allow-untrusted` est actuellement nécessaire car la clé d'index Alpine n'est pas dans le keyring. Documenter la décision et vérifier au minimum les archives téléchargées par SHA-256. |
| I4 | `build-base.sh:146,153-154` | Réputé reproductible, mais `/etc/a71-version` contient `built=$(date …)` et l'archive dépend implicitement de l'horloge pour ce fichier. | Utiliser `SOURCE_DATE_EPOCH` (défaut fixe) pour `built` et les mtimes ; documenter le rebuild bit-à-bit. | Faible : la valeur devient fixe sauf si l'utilisateur la surcharge. |
| I5 | `build-kernel.sh:1-30`, `docs/BUILD.md` | Le commentaire parle de la branche `device/samsung-a71`, alors que `manifest.yaml` épingle `2025-10-13-display` / `5d80fcdb…`; aucune vérification du commit de `src/kernel` ni de `src/pmaports`. | Lire le commit attendu dans `manifest.yaml` et vérifier `git -C src/kernel rev-parse HEAD`; échouer sinon. | Faible si le dépôt local est au bon commit ; les builds historiques peuvent devoir être resynchronisés. |
| I6 | `build.sh:15-18` + `build-rootfs.sh:132` | `build.sh` est le point d'entrée documenté historiquement mais échoue : `rootfs/` a été supprimé et `build-rootfs.sh` le copie encore. | Marquer `build.sh` comme obsolète (message explicite vers `build-base.sh`/I2) ou le réparer. Ne pas le laisser échouer au milieu du build. | Moyen : des utilisateurs peuvent encore l'appeler ; un message clair vaut mieux qu'une erreur `cp` incompréhensible. |
| I7 | `base/sbin/a71-system:123-160` | Le script se termine par `while true; do wait; done` **avant** le premier démarrage, l'horloge et la route : tout le code qui suit est mort. | Déplacer la boucle `wait` à la fin, ou supprimer le code mort et s'appuyer sur OpenRC. | Faible : code de secours RAM, non utilisé sur l'image OpenRC. |
| I8 | `initramfs/init:15-38` | Détection de racine par liste codée en dur (`/dev/mmcblk1`, `mmcblk2`) et essais de montage ext4 successifs, sans `LABEL=`/`UUID=`, sans `fsck`, sans journalisation exploitable. | Utiliser `LABEL=A71ROOT` (déjà défini dans `manifest.yaml`) ou `blkid`, journaliser chaque essai, ne jamais monter un périphérique non lié à la carte. | Moyen : le nom des nœuds MMC dépend du noyau **[non vérifié]** ; garder la liste en secours. |
| I9 | `a71-install.sh:15-17`, `a71-setup.sh:16` | Chemins par défaut **hors dépôt** (`../work/…`), absents d'un clone neuf. `a71-setup.sh` retombe sur `dist/` seulement pour la base, pas pour la sortie. | Résoudre les défauts dans l'ordre `out/`, `dist/`, puis `../work/` ; message explicite si absent. | Faible : les variables `A71_*` restent prioritaires. |
| I10 | `a71-setup.sh:145,245` | Extraction d'archive sans protection contre les chemins absolus/`..` (archive locale, mais peut être fournie par `A71_BASE`). | Valider les entrées (`tar -tzf`) avant extraction, refuser `..` et chemins absolus. | Faible, sauf archives exotiques. |
| I11 | `installer.py:170,225,547-550` | Chemins `work/…` **relatifs au cwd** alors que `ROOT` est connu : l'installateur I2 échoue s'il est lancé depuis un autre répertoire. | Construire les chemins depuis `ROOT.parent`. | Faible ; corrige un cas d'usage courant. |
| I12 | `installer.py:233-241,282-318` | `safe_extract_zip` vérifie les noms mais utilise `extractall` (pas de limite de taille décompressée, pas de vérification des permissions) ; `validate_samsung` fait une recherche textuelle de modèle/build, pas une validation cryptographique. | Extraire membre par membre avec limite cumulée, vérifier les modes ; documenter que la validation reste déclarative. | Faible pour les profils publics ; ne pas promettre plus que ce qui est vérifié. |
| I13 | `scripts/*.sh` (18 avertissements ShellCheck) | Avertissements réels : `SC2086` (guillemets), `SC2162` (`read`), `SC2015` (`A && B || C`), `SC2034` (variables mortes), `SC1007` (`REF= …`), `SC2317` (code inatteignable). | Corriger ; pour les cas volontaires, commentaire `# shellcheck disable=…` avec justification. | Moyen : certaines variables « mortes » sont des contrats de test ; vérifier avant suppression. |
| I14 | absence de `.github/workflows/` | Aucune CI : ni ShellCheck, ni `bash -n`, ni test `--dry-run`, ni build reproductible, ni détection de blobs. | Ajouter `ci.yml` (voir §4). | Nul. |
| I15 | `scripts/install-a71-host-persistence.sh:4`, `install-a71-host-ecm-persistence.sh:4` | Noms d'interface physique codés en dur (`enp48s0f4u1`, `enp48s0f4u1i2`), dépendants de la machine de l'auteur. | Garder les valeurs par défaut mais afficher un message clair avec `A71_USB_IF`/`A71_ECM_IF` et lister les interfaces disponibles. | Faible. |
| I16 | `a71-install.sh:44` | `umount "${dev}"*` glob : peut démonter des partitions qui ne sont pas des enfants du disque (ou échouer silencieusement), et le `|| true` masque un démontage impossible. | Boucler sur `lsblk -ln -o NAME "$dev"`, refuser si une partition reste montée. | Faible. |

### 2.3 Confort

| # | Fichier | Problème | Correction proposée | Risque |
|---|---|---|---|---|
| F1 | `README.md` | Page de statut courte : pas de prérequis complets, pas de retour Android pas à pas, pas de dépannage, pas de tableau « ce qui marche / ne marche pas ». | Réécrire le README avec ces sections, en liant les docs existantes. | Nul. |
| F2 | `docs/AUDIT.md` (ancien) | Audit daté du 2026-10-22 décrivant un état qui n'est plus celui de `main`. | Archiver et pointer vers le présent audit. | Nul. |
| F3 | `docs/BUILD.md:20`, `base/busybox-links.txt` | Le tableau mentionne `base/busybox-links.txt`, le fichier réel est `scripts/data/busybox-links.txt`. | Corriger la doc. | Nul. |
| F4 | `docs/QUICKSTART.md`, `docs/INSTALL.md`, `docs/SDCARD.md` | Certaines commandes ne fonctionnent que depuis un répertoire précis, ou supposent `dist/` versionné (C2). | Aligner après les changements de C2/README. | Nul. |
| F5 | messages des scripts | Mélange français/anglais, accents variables, messages tronqués (`build-base.sh` `| tail -3`). | Uniformiser en français, afficher les erreurs complètes en cas d'échec. | Nul. |
| F6 | `build-base.sh` | Pas de `--help`, pas d'option de sortie autre que l'argument positionnel. | Ajouter `--help` en conservant l'argument positionnel. | Nul. |

## 3. Ce qui n'a pas pu être vérifié

Ces points ne doivent **pas** être présentés comme fonctionnels :

| Sujet | Statut | Où c'est documenté |
|---|---|---|
| Partitions réelles du SM-A715F (`/dev/sda32` = USERDATA, noms MMC) | **non vérifié** | `a71-install.sh`, `initramfs/init` |
| Écran / DRM / panneau | dégradé **[documenté]** | `docs/DISPLAY.md`, `docs/HARDWARE-STATUS.md` |
| Tactile | non détecté **[documenté]** | `docs/HARDWARE-STATUS.md` |
| Wi-Fi / Bluetooth | bloqué (drivers/firmware/userspace) **[documenté]** | `docs/WIFI.md`, `docs/EXPERIMENTAL-WIFI.md` |
| Audio | non fonctionnel **[documenté]** | `docs/AUDIO.md`, `docs/EXPERIMENTAL-AUDIO.md` |
| Modem / téléphonie | non testé | — |
| Batterie / charge / capteurs | non testé | `docs/HARDWARE-STATUS.md` |
| Caméra | non testé | — |
| GPU / GLES | contexte non validé (`eglChooseConfig`) **[documenté]** | `docs/GPU.md` |
| Retour Android | possible en reflashant un `boot.img` d'origine, **non testé dans ce dépôt** | `docs/FLASH-AND-ROLLBACK.md` |
| SSH / réseau USB | validé historiquement **[documenté]** | `docs/USB-SSH.md` |

## 4. Plan de correction de cette branche

| Commit | Contenu | Problèmes traités |
|---|---|---|
| 1 | Ce rapport seul (+ archivage de l'ancien audit) | F2 |
| 2 | Garde-fous disque partagés + `--dry-run` | C5, C6, C7, I16 |
| 3 | Robustesse : strict mode, traps, dépendances | I1, I2 |
| 4 | Validation des entrées de `a71-setup.sh` | C8, C10 |
| 5 | ShellCheck sur tout le dépôt | I13 |
| 6 | Reproductibilité : Alpine 3.22.8, SHA-256, `SOURCE_DATE_EPOCH`, doc de rebuild | I3, I4, I5, F3 |
| 7 | CI : ShellCheck, `bash -n`, `--dry-run`, build base arm64, détection de blobs | I14 |
| 8 | README, tableau matériel, `docs/A-TESTER.md` | F1, F4, F5, F6 |

Les décisions qui touchent la publication (`dist/`, `artifacts/android.dtb`)
sont signalées mais **non appliquées automatiquement** : supprimer des
artefacts versionnés casserait le quickstart actuel. Elles sont proposées dans
le README et la description de la pull request.
