# Fiche de route — promouvoir `feature/disk-bootloader` en `main`

**Dépôt :** `MattDev-974/Samsung-A71-Linux`
**Destinataire :** l'agent IA qui travaille en autonomie sur le dépôt
**Objectif :** que `feature/disk-bootloader` devienne `main`, avec un installateur **fiable, testé et reproductible** par quelqu'un qui n'a que le README et une carte SD vierge.

---

## Décision prise (Matt)

**L'ancien `main` est archivé, uniLoader est abandonné.** Conséquences :

- l'ancien `main` reste accessible (branche + tag, section Phase 0) ; son historique n'est jamais réécrit ;
- le nouveau `main` ne contient **plus aucun code, test, doc active ni binaire uniLoader** ;
- il n'y a **pas** de dossier `legacy/` dans `main` : ce qui est supprimé se retrouve dans l'archive ;
- U-Boot `sdboot` est le seul chemin de boot, `install.sh` + `build.sh` les seuls outils ;
- le format `A71BOOT` et `bootloader/` sont **retirés** ;
- **« Un `git clone` + `./build.sh` doit suffire. Pas de binaire magique. »** Aucun binaire n'est versionné ; les releases GitHub ne sont qu'un confort, jamais une source de vérité (Phase 5) ;
- la console ACM doit demander le **mot de passe root** (voir 2.4 : le code actuel ne le fait pas) ;
- historique Git (177 Mo) et sauvegarde/hash de la baseline : **au mieux**, non bloquants (Phases 0 et 5).

---

## 0. Ce qui est acquis et ce qui ne doit pas bouger

Le nouveau bootloader **fonctionne** (validé sur SM-A715F le 2026-12-17, voir `docs/TESTLOG.md` et `AGENT.md`) :

- U-Boot (commit `496cb675…`) flashé sur `BOOT`, variante `sdboot`
- lecture de la SD (SA32G, 28,9 Gio, 50 MHz, 4-bit)
- boot à froid de `/boot/Image-embedded` + `/boot/a71-headless.dtb`
- Alpine 3.22.8, console ACM (`/dev/ttyACM0`), `usb0` 172.16.42.1, `usb1` 172.16.43.1

**Le travail restant porte sur la chaîne qui entoure ce bootloader** (installateur, build, tests, docs), pas sur le bootloader lui-même.

### Invariants — ne pas modifier sans accord explicite de Matt

| Invariant | Raison |
|---|---|
| `boot.img` v2, page 4096, offsets `0x8000 / 0x1000000 / 0x100 / 0x1f00000`, 64 Mio, sans AVB | contrat exigé par `sboot` |
| `artifacts/android.dtb` dans l'en-tête `boot.img`, **jamais** le DTB mainline | `sboot` le refuse sinon |
| Variante `safe`/`sdboot` : mémoire en **deux banques** (`0x80000000` + 2 Gio, `0x100000000` + ~3,95 Gio) | ne jamais fusionner en une plage |
| `uboot/patches/0001` (DWC3) et `0002` (pinctrl `sdc2_data`) | sans eux : `oem console` cassé / SD illisible |
| `uboot/env/a71-sdboot.env` : `mmc 2:1`, `ext4load`, repli `fastboot` | couplé à la table de partitions de l'image SD |
| Scripts overlay du rootfs en mode `0755` (`configs/rootfs-mode-policy.txt`) | en 0644 le gadget USB reste muet (D-032) |
| Commits pinnés dans `manifest.yaml` (noyau `5d80fcdb…`, U-Boot `496cb675…`, Alpine 3.22.8) | base de la reproductibilité |

### Règles de travail pour l'agent

1. **Aucun flash, aucun `dd` sur un périphérique réel.** Tests uniquement sur fichiers image / `losetup`.
2. Une phase = une branche `chore/…` ou `fix/…` issue de `feature/disk-bootloader` + une PR vers elle. Pas de gros commit fourre-tout.
3. Chaque livrable a une **commande de validation** : elle doit passer avant de cocher la case.
4. Ne rien écrire dans `docs/TESTLOG.md` qui n'a pas été exécuté. Tout ce qui n'est pas prouvé reste marqué « non testé ».
5. Une validation sur téléphone est une **tâche humaine** (section 5). L'agent prépare la fiche, ne la déclare jamais réussie.
6. En cas de doute sur un invariant : s'arrêter et poser la question.

---

## 1. État constaté lors de l'audit

### Vérifié

- `main` n'a **pas bougé** depuis la base de la branche (`d599476`) : la promotion est un **fast-forward**, sans conflit.
- La branche : 84 commits, +15 458 / −230 lignes sur 65 fichiers par rapport à `main`. `dist/` n'est pas modifié.
- Tests exécutés : `tests/hardening` **22/22**, `tests/uboot` **9 OK / 6 ignorés** (les images ne sont pas construites ici), `tests/installer` **5/5**.
- ShellCheck n'était pas installé dans mon environnement : **non vérifié**. Le build complet (noyau, U-Boot, rootfs) n'a **pas** été relancé.

### Problèmes identifiés

**P1. Deux installateurs superposés, chemin ambigu.**
`install.sh` est maintenant un aiguilleur : `sd`, `flash`, `all` vont vers `scripts/internal/*`, mais **tout argument commençant par `-`** part vers `installer.py` (560 lignes, ancien chemin uniLoader). Donc `./install.sh --dry-run` ou `--check` exécute l'**ancien** installateur. Coexistent aussi `scripts/a71-install.sh`, `a71-setup.sh`, `a71-openrc-setup.sh`. La CI teste surtout l'ancien chemin (`install.sh --check`, `--dry-run --profile server`) ; le vrai chemin (`install.sh sd`) n'a qu'un test `--dry-run` dans `tests/hardening`.

**P2. `install-disk.sh` : écriture avant validation, peu de vérification après.**
- Les contrôles du contenu (`/boot/Image-embedded`, `/boot/a71-headless.dtb`, `alpine-release`) se font **après** le `dd` : échec = carte déjà effacée.
- Aucune relecture de la carte après `dd` (pas de comparaison de hash).
- Clé SSH par défaut `$HOME/.ssh/id_ed25519.pub` : sous `sudo`, `$HOME` peut valoir `/root`. Sans clé, l'installation **continue** avec un simple avertissement.
- Fallback `dist/boot-uboot-sdboot.img` : ce fichier n'existe pas dans le dépôt.
- L'en-tête du script porte encore l'ancien nom `a71-disk-install.sh`.
- Le couplage « partition 1 = A71ROOT » avec l'environnement U-Boot (`mmc 2:1`) n'est vérifié nulle part.

**P3. Le flash de `BOOT` n'a aucun filet.**
`flash-uboot.sh` et `--flash-sdboot` demandent « FLASH » puis lancent `heimdall flash --BOOT`. Je n'y ai trouvé **ni** exigence de sauvegarde de `BOOT`, **ni** appel à `scripts/check-uboot-image.py` avant flash. Le rollback Android est « documenté, non testé » (`README`, `TESTLOG`).

**P4. Reproductibilité non démontrée.**
- Seul le rootfs/image SD a une preuve (D-031). Noyau, initramfs intégré, DTB, U-Boot : **jamais comparés sur deux builds**. `AGENT.md` reconnaît que le hash U-Boot dépend de la date de compilation.
- `build.sh` réutilise par défaut les sorties existantes (`--skip-existing`) : un `work/` périmé est réutilisé en silence. Un « build » n'est donc pas une preuve.
- `configs/a71-kernel.config` (8 675 lignes) a été **extraite du noyau de `dist/boot.img`**, pas régénérée.
- Le patch DTS d'origine « fait avec une autre IA » est introuvable ; l'overlay a été reconstruit par diff sémantique (`AGENT.md` §2).
- Les modules vendorés `base/lib/modules/6.18.0-rc1-a71+/…` doivent correspondre au vermagic du noyau construit : aucun contrôle automatique à la fin du build.
- Aucun build complet en CI.

**P5. Hygiène du dépôt.**
- Binaires versionnés malgré `.gitignore` : `bootloader/host/a71boot-host` (ELF), `rootfs-cache/downloads/sha256/36091efa…` (3,9 Mo, le minirootfs).
- `.git` pèse 177 Mo.
- ShellCheck de la CI vise `scripts/*.sh install.sh build.sh` : les scripts de `scripts/internal/` et `scripts/lib/` (donc `install-disk.sh`, `flash-uboot.sh`, `finalize-rootfs-boot.sh`, `disk-guard.sh`) **ne sont pas couverts** par ce glob. Idem `py_compile` pour `scripts/internal/*.py`.
- Nommage `…-UNTESTED.img` alors que la variante a été validée sur appareil.

**P7. Console ACM : shell root sans authentification.**
`base/etc/init.d/a71-console` lance `setsid sh -i </dev/ttyGS0` : **aucun `login`**, donc aucun mot de passe. De plus, le mot de passe root de l'image est verrouillé (`root:*`, `build-base.sh:208`, `build-rootfs-functional.sh:308`) et n'est défini que si on passe `--root-password` à l'installateur. L'intention (« même mot de passe que root ») n'est donc pas ce que fait le code.

**P8. Binaires versionnés sans source reproductible.**
`dist/heimdall` (ELF x86-64, pas de provenance dans `PROVENANCE.md` ; `SOURCES.md` indique « Heimdall v1.4.2 + PR #478 + handshake 5 s » mais ces patchs ne sont pas dans le dépôt) ; `artifacts/android.dtb` (388 Ko, SHA-256 `451e5946…`, extrait d'une image Android) ; `base/lib/modules/6.18.0-rc1-a71+/` (12 modules `.ko` + fichiers `modules.*`, **copiés dans le rootfs** par `cp -a base/. $R/` dans `build-base.sh:187`) ; `dist/boot.img` (64 Mio), `dist/a71-base.tar.gz` (21 Mo) ; `rootfs-cache/downloads/…` ; `bootloader/host/a71boot-host`. `docs/DECOUVERTES.md` D-014 laissait déjà cette décision ouverte.

**P6. Documentation contradictoire.**
- `AGENT.md` (« dernière mise à jour 2026-12-14 ») dit « Ne pas merger sur `main` », « Test appareil impossible », alors que le journal du 12-17 prouve le contraire.
- `manifest.yaml` : `status: phase-3-increment-3a2`, `boot_image.validated.*` tout en `TODO_VERIFIER`, `unsupported_note: aucune restauration Android`.
- ~100 marqueurs `TODO`/`FIXME`/`UNTESTED` dans les scripts et docs.
- `dist/` (sur `main`) contient toujours l'ancien chemin uniLoader (`boot.img`, `a71-base.tar.gz`, `SHA256SUMS`) alors que le README décrit U-Boot/sdboot.

---

## 2. Vue d'ensemble

| Phase | Titre | Qui | Bloque le merge ? |
|---|---|---|---|
| 0 | Archive de l'ancien `main` et référence « connue bonne » | humain + agent | 0.1 et 0.2 oui ; 0.3 à 0.5 au mieux |
| 1 | Retirer uniLoader, un seul installateur | agent | oui |
| 2 | Durcir `install-disk.sh` et `flash-uboot.sh` | agent | oui |
| 3 | Tests hermétiques de l'installateur | agent | oui |
| 4 | Build reproductible et prouvé | agent | oui (au moins R1–R4) |
| 5 | **Zéro binaire versionné**, hygiène dépôt et CI | agent | oui |
| 6 | Documentation et manifeste | agent | oui |
| 7 | Validation sur appareil | **humain** | oui pour la release, pas pour le merge de code |
| 8 | Promotion en `main` | agent + humain | — |

Ordre conseillé : 0 → 1 → 2 → 3 en série ; 4 et 5 en parallèle ; 6 ensuite ; 7 pendant 4–6 ; 8 à la fin.

---

## Phase 0 — Gel et référence « connue bonne »

But : pouvoir toujours revenir à ce qui a marché le 2026-12-17.

| ID | Livrable | Validation |
|---|---|---|
| 0.1 | **Archiver l'ancien `main`** : `git branch archive/main-uniloader origin/main` + `git tag v0.1-uniloader origin/main`, puis `git push origin archive/main-uniloader v0.1-uniloader`. Protéger la branche d'archive (pas de push, pas de suppression) | `git ls-remote origin 'refs/heads/archive/*' 'refs/tags/v0.1-uniloader'` renvoie `d599476…` |
| 0.2 | Tag `sdboot-validated-2026-12-17` sur le commit qui a produit l'image flashée | idem |
| 0.3 | **Au mieux.** `docs/BASELINE-2026-12-17.md` : si Matt fournit les hash de l'image flashée, les consigner. Sinon, **reconstruire** (`build.sh`) et consigner les hash obtenus avec la mention « référence reconstruite le `<date>`, non prouvée identique à l'image flashée ». Inclure versions (noyau, U-Boot, Alpine, toolchain) et modèle de la SD | fichier présent ; chaque hash fait 64 hex et est étiqueté « flashé » ou « reconstruit » |
| 0.4 | **Au mieux.** Sauvegarde de `BOOT` d'origine (Android) : écrire la procédure dans `docs/FLASH-AND-ROLLBACK.md` ; si Matt la fait, noter le hash. Non bloquant pour le merge, mais le flash sans sauvegarde devient un acte explicite (2.5) | procédure présente ; hash noté si disponible |
| 0.5 | Triage des autres branches (`fix/i1-confirmation-timeout`) : fusionnée, obsolète ou à reprendre | une ligne par branche dans le document |

**Règle :** l'agent n'invente jamais un hash « flashé ». Faute de donnée fournie par Matt, il consigne un hash « reconstruit » et le dit.

---

## Phase 1 — Retirer uniLoader et garder un seul installateur

Tout ce qui suit est supprimé **dans `feature/disk-bootloader`**, en commits séparés, après la Phase 0 (l'archive doit exister d'abord).

> ⚠️ **Ne pas faire un `git rm` en bloc.** Plusieurs fichiers uniLoader sont encore utilisés par le nouveau chemin. Chaque suppression est précédée de `grep -rn <fichier>` et suivie de `tests/hardening/run-tests.sh` + `bash -n` sur les scripts restants.

### 1A. Pièges de dépendance (à traiter avant de supprimer)

| Fichier à supprimer | Ce qui en dépend encore | Action préalable |
|---|---|---|
| `scripts/a71-install.sh` | `tests/hardening/run-tests.sh` l'appelle pour tester les garde-fous disque (lignes ~81, 94, 109) | réécrire ces tests contre `install.sh sd` / `install-disk.sh` **avant** de supprimer |
| `scripts/a71-setup.sh` | cité par `scripts/build-rootfs.sh` et la CI | supprimer `build-rootfs.sh` aussi (remplacé par `build-rootfs-functional.sh`, qui le dit en en-tête) |
| `dist/boot.img` | `scripts/extract-linux-boot.py` (source de l'initramfs/noyau de secours), provenance de `configs/a71-kernel.config` dans `manifest.yaml` et `docs/KERNEL_CONFIG.md` | supprimer `extract-linux-boot.py` ; reformuler la provenance : « extraite d'un ancien `boot.img`, archivé sous le tag `v0.1-uniloader` », **en gardant** `a71_sha256` |
| `dist/heimdall` | `flash-uboot.sh`, `install-disk.sh`, README | **supprimer**, mais seulement après la Phase 5 (Z1) : le flash doit d'abord disposer d'un `heimdall` construit depuis les sources |
| `artifacts/android.dtb` | `build-uboot.sh`, `check-uboot-image.py`, tests | **conserver provisoirement** : ce n'est pas uniLoader, `sboot` l'exige (invariant). Il sera remplacé par une source (Phase 5, Z3) |
| `bootloader/`, `scripts/a71boot-pack.py`, `tests/disk-bootloader/`, `docs/DISK-BOOTLOADER.md` | appelés par `tests/hardening/run-tests.sh` et la CI | retirer les deux appels (lignes « Format de boot A71BOOT ») dans `tests/hardening` et la CI **dans le même commit** |

### 1B. Liste de suppression (à valider par `grep` avant chaque `git rm`)

| Catégorie | Fichiers |
|---|---|
| Ancien installateur | `installer.py`, `scripts/a71-install.sh`, `scripts/a71-setup.sh`, `scripts/a71-openrc-setup.sh`, `scripts/install-ci-workflow.sh` (le workflow est déjà actif), `profiles/` (seul `installer.py` s'en sert — à confirmer) |
| Tests de l'ancien chemin | `tests/installer/`, `tests/run-i2.sh`, `tests/test_i2.py`, `tests/legacy/`, `tests/phase1/` (nombreux tests qui visent `build-boot`/`uniloader` : relire `run-tests.sh` pour garder ceux qui testent des scripts conservés) |
| Build uniLoader / boot Android | `scripts/build-uniloader.sh`, `build-test-uni.sh`, `build-boot.sh`, `build-rootfs.sh`, `package-boot-candidate.sh`, `package_boot.py`, `patch-dtb-mem.py`, `audit-boot-artifacts.sh`, `check-boot-contract.sh`, `reproduce-historical-boot.sh`, `extract-linux-boot.py` |
| Binaires | `dist/boot.img`, `dist/a71-base.tar.gz`, `dist/SHA256SUMS`, `rootfs-cache/downloads/…`, `bootloader/host/a71boot-host` ; `dist/heimdall` et `base/lib/modules/**` suivent en Phase 5 |
| Docs du chemin uniLoader | `docs/HISTORICAL-BOOT-CONTRACT.md`, `HISTORICAL-RUNTIME.md`, `BOOT-MODES.md`, `BOOT-PROGRESS.md`, `SDCARD-WRITE-RESULT.md`, `GPU-FIRMWARE-EARLY-BOOT.md`, `docs/archive/`, `docs/probes/` (sondes `probe_*.S` pour uniLoader) |
| Manifeste | sections `uniloader:` et `boot_image.legacy_observed`, `usb_policy` si périmée |

**À ne pas supprimer sans examen individuel** (scripts non référencés par `build.sh`, mais probablement utiles à l'exploitation) : `host-nat.sh`, `host-usb-internet.sh`, `install-a71-host-*persistence.sh`, `sync-a71-time.sh`, `provision-ssh-key.sh`, `write-sdcard.sh`, `make-sd-ext4.sh`, `preflight.sh`, `validate-rootfs.*`, `compare-*.sh`, `collect-*.sh`, `analyze-*.py`. Pour chacun : garder + documenter dans `docs/`, ou supprimer avec justification dans le message de commit. `docs/DECOUVERTES.md` (journal D-001…) est **conservé tel quel**, même s'il cite uniLoader : c'est l'historique des découvertes matérielles.

### 1C. Format A71BOOT — décidé : retiré

`bootloader/` (lecteur C, SHA-256, testeur hôte), `scripts/a71boot-pack.py`, `tests/disk-bootloader/`, `docs/DISK-BOOTLOADER.md` sont supprimés (ils servaient à étendre uniLoader, option C1 abandonnée). Le binaire versionné `a71boot-host` part avec. Conserver `docs/DISK-BOOTLOADER-HW.md` (données matérielles de la SD), en retirant ses mentions d'uniLoader ; `docs/UBOOT-PORT.md` devient le document de référence du chargeur.

### 1D. Livrables

| ID | Livrable | Validation |
|---|---|---|
| 1.1 | Suppressions de 1B/1C, en **un commit par catégorie** | à chaque commit : `bash tests/hardening/run-tests.sh` et `bash tests/uboot/run-tests.sh` OK |
| 1.2 | `tests/hardening` réécrit pour tester `install-disk.sh` (mêmes cas : cible non amovible, montée, swap, disque système, `--dry-run`) | mêmes scénarios, 0 échec |
| 1.3 | `install.sh` : **plus de redirection** vers `installer.py`. Tout argument inconnu → code 2 + message ; `--help-legacy` supprimé | `./install.sh --dry-run` retourne 2 avec un message clair |
| 1.4 | CI (`.github/workflows/ci.yml`, `ci/github-actions.yml`) : retirer les étapes `installer.py`, `a71-install.sh`, `a71-setup.sh`, `install.sh --check` ; ajouter l'appel à `install.sh --help`, `install.sh sd --dry-run` | CI verte |
| 1.5 | `.gitignore`, `docs/INSTALL.md`, `docs/INSTALLER.md`, `docs/BUILD.md`, `docs/QUICKSTART.md` : supprimer toute référence à uniLoader (hors `DECOUVERTES.md`) ; `docs/INSTALLER-MIGRATION.md` remplacé par une page « Migration depuis v0.1 » de 10 lignes renvoyant au tag `v0.1-uniloader` | `grep -rli uniloader . --exclude-dir=.git` ne renvoie que `docs/DECOUVERTES.md`, `docs/PROVENANCE.md`, `docs/HISTORIQUE.md` |
| 1.6 | `docs/HISTORIQUE.md` : une page qui explique l'abandon d'uniLoader (pourquoi : aucun pilote MMC/FS, voir D-019), où retrouver le code (tag + branche d'archive) | lien depuis le README |
| 1.7 | `LICENSE` : vérifier pourquoi il mentionne uniLoader (`grep -in uniloader LICENSE`) ; si c'est une attribution de code repris, la conserver ou la justifier | décision notée dans le commit |
| 1.8 | Reste de l'historique `uniloader` dans `scripts/build-kernel.sh`, `build-uboot.sh`, `check-uboot-image.py`, `merge-kernel-config.sh`, `extract-dtb.py`, `a71-uboot-safe.dtsi` : relire chaque occurrence, supprimer le code mort, garder les commentaires qui expliquent une valeur (ex. mémoire en deux banques « reprise du DTB uniLoader », D-020/D-021) | tests U-Boot inchangés |

---

## Phase 2 — Durcir `install-disk.sh` et `flash-uboot.sh`

Chaque point = un commit + un test (phase 3).

| ID | Correction | Critère d'acceptation |
|---|---|---|
| 2.1 | **Valider l'image avant d'écrire** : sans montage, via `debugfs -R "stat /boot/Image-embedded"` sur la partition de l'image (ou `losetup -r`) : présence de `/boot/Image-embedded`, `/boot/a71-headless.dtb`, `/etc/alpine-release`, partition 1 = ext4 label `A71ROOT` | image sans `/boot/Image-embedded` → code 4, **aucune écriture** |
| 2.2 | **Relire après `dd`** : `head -c <taille image> <périphérique> \| sha256sum` == hash de l'image, avant extension | corruption simulée → code 5 |
| 2.3 | **Mot de passe root obligatoire à l'installation** (la console en dépend, voir 2.4) : saisie interactive ou `--root-password-file FILE` pour le non-interactif ; refus (code 6) si absent. La clé SSH reste recommandée mais facultative ; son chemin par défaut doit résoudre le `$HOME` de `SUDO_USER` (`getent passwd`), pas celui de root | installation sans mot de passe → code 6 ; test avec `HOME=/root` simulé |
| 2.4 | **Console ACM avec authentification.** Remplacer `sh -i` sur `/dev/ttyGS0` par un vrai `login` (BusyBox `getty -L 115200 ttyGS0 vt100`, relancé par OpenRC ou `inittab`). Vérifier que `ttyGS0` est autorisé par `/etc/securetty` s'il existe (non vérifié). Vérifier aussi que ni l'initramfs embarqué ni `a71-usb` n'ouvrent un second shell non authentifié en boot normal (l'image `acm-debug` reste un outil séparé, non installé). Documenter dans `docs/SERVER.md` | test statique : aucun `sh -i` lié à `ttyGS0` dans le rootfs ; test e2e : `/etc/shadow` de la carte installée contient un hash pour `root` ; **T-C refait sur appareil** (le comportement change par rapport au journal du 2026-12-17) |
| 2.5 | **Flash de `BOOT` : sauvegarde au mieux, mais jamais implicite.** `flash` demande `--boot-backup FILE` (fichier existant, hash affiché). Sans cette option : avertissement rouge, et confirmation en tapant `SANS-SAUVEGARDE` (en plus de `FLASH`) ; jamais d'option silencieuse | sans option ni confirmation → code 7 |
| 2.6 | `flash-uboot.sh` et `--flash-sdboot` appellent `scripts/check-uboot-image.py --variant sdboot` **avant** `heimdall` | image corrompue → refus, `heimdall` non lancé |
| 2.7 | Supprimer le fallback fantôme `dist/boot-uboot-sdboot.img` ; message d'erreur « lance `./build.sh` » (la release n'est qu'une alternative de confort) | grep : plus de référence |
| 2.8 | Renommer `…-UNTESTED.img` → `boot-uboot-sdboot.img` ; `UNTESTED.txt` → `STATUS.txt` indiquant « validé appareil le 2026-12-17, SM-A715F » (avec lien vers `BASELINE`) ; adapter `check-uboot-image.py` et les tests | `tests/uboot/run-tests.sh` OK |
| 2.9 | Test de cohérence : le numéro de partition et le contrôleur `mmc 2:1` de `a71-sdboot.env` correspondent à l'image SD (script `scripts/check-sd-image.py`) | CI |
| 2.10 | Nettoyer : en-tête de script (`a71-disk-install.sh` → bon nom), `lsusb` ajouté aux outils requis uniquement pour le flash, `sed` du `PasswordAuthentication` rendu robuste | ShellCheck propre |

---

## Phase 3 — Tests hermétiques de l'installateur

Rien ne doit toucher un vrai disque. Utiliser `truncate` + `losetup` (la CI GitHub fournit `sudo`).

| ID | Livrable | Validation |
|---|---|---|
| 3.1 | `tests/installer-e2e/run-tests.sh` : crée un faux disque (`truncate -s 4G` + `losetup`), construit une **mini-image de test** (rootfs minimal avec `/boot/Image-embedded` factices) et exécute `install.sh sd` pour de vrai | exécuté en CI ; démonte et détache toujours (`trap`) |
| 3.2 | Scénarios : nominal ; `--no-expand` ; `--root-password` (via stdin) ; clé SSH absente ; hostname/fuseau invalides ; image sans hash `.sha256` ; hash faux ; disque non amovible simulé ; disque monté | un test par scénario, résultat attendu = code de sortie documenté |
| 3.3 | Faux `heimdall` (script qui journalise ses arguments) + faux `lsusb` pour tester `flash` : sauvegarde absente, image invalide, appareil absent, nominal | le faux `heimdall` n'est jamais appelé dans les cas d'échec |
| 3.4 | Test d'**idempotence** : deux `install.sh sd` successifs donnent la même `/etc/a71-install` (hors date) et des `authorized_keys` sans doublon | comparaison automatique |
| 3.5 | Étendre ShellCheck et `py_compile` à `scripts/internal/*`, `scripts/lib/*`, `tests/**/*.sh` | CI : glob récursif |

---

## Phase 4 — Build reproductible et prouvé

| ID | Livrable | Validation |
|---|---|---|
| R1 | `scripts/repro-check.sh` : deux builds dans deux répertoires propres (`--force`, `SOURCE_DATE_EPOCH` identique), compare les SHA-256 de : `Image-embedded`, initramfs, `a71-headless.dtb`, `u-boot.bin`, `boot-uboot-sdboot.img`, `A71ROOT.ext4`, `a71-sd.img`. Sortie : tableau `identique / différent` | exécuté, résultat committé dans `docs/REPRODUCIBILITY.md` |
| R2 | Pour chaque artefact **différent**, cause identifiée et corrigée (horodatages noyau/U-Boot, tri des fichiers cpio, UUID, `uname`, chemins absolus). U-Boot : vérifier si `SOURCE_DATE_EPOCH` est respecté, sinon fixer les variables de date de son build | tableau R1 tout « identique », ou exception documentée avec justification |
| R3 | Remplacer `--skip-existing` par des **marqueurs d'entrée** : chaque étape écrit un hash de ses entrées (commits, configs, scripts) ; sortie réutilisée seulement si le hash est identique | modifier un script → l'étape concernée et les suivantes se relancent |
| R4 | Contrôle de fin de build : vermagic du noyau construit == vermagic des modules de `base/lib/modules/…` ; `modules.dep` cohérent ; échec sinon | test négatif avec un faux module |
| R5 | Régénération de `configs/a71-kernel.config` : `make olddefconfig` sur la config doit ne produire **aucun diff** ; documenter la provenance (extraite de `dist/boot.img`) dans `docs/KERNEL_CONFIG.md` | diff vide |
| R6 | `Dockerfile.build` (image Debian épinglée par digest) + `./build.sh --docker`. Objectif : même résultat sur un autre PC | R1 refait dans le conteneur : hashes identiques à R1 hors conteneur |
| R7 | `BUILDINFO.txt` généré par `build.sh` : commits, versions des outils, epoch, hôte | présent à côté des artefacts |
| R8 | Réconstruire l'overlay DTS : comparer `uboot/dts/a71-uboot-*.dtsi` au DTB uniLoader (D-020) et consigner dans `DECOUVERTES.md` ce qui est vérifié par test (ex. `dtc` + `fdtget` sur mémoire, SD, USB) | script `tests/uboot/test_dts.sh` |

**Contrainte réseau :** `build.sh` télécharge toolchain (84 Mo), noyau, U-Boot, Alpine. Tous doivent être vérifiés par SHA ou commit. Ajouter un test qui échoue si un téléchargement n'est pas vérifié.

---

## Phase 5 — Hygiène du dépôt et CI

| ID | Livrable | Validation |
|---|---|---|
| 5.1 | Zéro binaire versionné : voir le bloc « 5A » ci-dessous (Z1 à Z7) | `git ls-files --eol` : aucun `i/-text` |
| 5.2 | `scripts/check-no-blobs.sh` : **liste blanche vide**. Échec si un fichier suivi est binaire (`git ls-files --eol` → `i/-text`), ELF, `.ko`, `.dtb`, `.img`, `.gz/.xz/.zst`, `.apk`, `.bin` | test positif et négatif en CI |
| 5.3 | CI : jobs `lint` (ShellCheck récursif), `unit` (hardening, uboot, disk-bootloader, `bootloader/host`), `installer-e2e`, `build-rootfs` (reproductibilité rootfs) | tous verts sur la PR |
| 5.4 | CI : job `full-build` **manuel + nocturne** (`workflow_dispatch`, `schedule`), avec cache du noyau et de la toolchain, publie les artefacts + `SHA256SUMS` + `BUILDINFO.txt` | dernier run vert référencé dans le README |
| 5.5 | **Au mieux, non bloquant.** `.git` (177 Mo) : mesurer (`git count-objects -vH`), lister les 20 plus gros blobs d'historique, noter le rapport dans `docs/`. La suppression des binaires (5A) évite que ça grossisse. Documenter `git clone --depth 1` dans le README. **Aucune réécriture d'historique** : elle changerait les hash de `main`, du tag et de l'archive | rapport présent ; historique inchangé |
| 5.6 | `dist/` supprimé. Les releases GitHub (image `sdboot`, `a71-sd.img`, `SHA256SUMS`, `BUILDINFO.txt`) sont **facultatives** : chaque asset doit être reproductible par `build.sh` avec le même hash, et le README décrit d'abord le chemin « je compile » | `ls dist` absent ; README : `git clone` → `./build.sh` → `install.sh` sans télécharger autre chose que les sources épinglées |


### 5A. Zéro binaire versionné

| ID | Binaire actuel | Remplacement par une source | Validation |
|---|---|---|---|
| Z1 | `dist/heimdall` | `scripts/build-heimdall.sh` (étape `heimdall` de `build.sh`) : clone Heimdall à un **commit épinglé** dans `manifest.yaml`, applique les patchs versionnés sous `tools/heimdall/patches/` (PR #478 reset USB, handshake 5 s — **ces patchs ne sont pas dans le dépôt** : les retrouver ou les réécrire, puis le noter en clair), compile sans interface graphique (CMake + libusb) dans `build/tools/heimdall`. Les scripts de flash utilisent d'abord ce binaire, sinon le `heimdall` du système avec un avertissement. L'agent **ne devine pas** le commit : il le vérifie via l'API GitHub | build propre depuis un clone vierge ; `heimdall version` ; T-D sur appareil |
| Z2 | `base/lib/modules/6.18.0-rc1-a71+/**` (12 `.ko` + `modules.*`) | Supprimés du dépôt. Les modules viennent **uniquement** de l'étape `modules` (`integrate-kernel-modules.sh`). Vérifier d'abord si ces fichiers se retrouvent dans le rootfs final à cause de `cp -a base/. $R/` (`build-base.sh:187`) et si leur vermagic correspond (R4) | `find base -name '*.ko'` vide ; le rootfs construit contient les 581 modules attendus, tous issus du build |
| Z3 | `artifacts/android.dtb` (SHA-256 `451e5946…`) | **Étape A :** décompiler (`dtc -I dtb -O dts`) pour obtenir un `.dts` lisible, et chercher le même DTB dans les sources Lineage/Samsung du noyau (pin dans `manifest.yaml`). **Étape B :** compiler en `dtc` au build et comparer au hash actuel. Bit-identique → supprimer le binaire. Sinon → ne garder que ce que `sboot` lit réellement, **mais le dépôt ne documente pas ce que `sboot` vérifie** : l'équivalence ne se prouve que sur appareil | binaire conservé **tant que le test appareil (T-J) n'est pas passé** ; ensuite supprimé |
| Z4 | `dist/boot.img`, `dist/a71-base.tar.gz`, `dist/SHA256SUMS` | supprimés en Phase 1 ; `a71-base.tar.gz` est régénéré par `build-base.sh` | `build.sh` seul les produit |
| Z5 | `rootfs-cache/downloads/…` (minirootfs Alpine) | téléchargé et vérifié par SHA-256 (`manifest.yaml`), jamais versionné | `.gitignore` + `git ls-files` |
| Z6 | `bootloader/host/a71boot-host` | supprimé avec `bootloader/` (Phase 1) | idem |
| Z7 | — | **Test « clone vierge »** : job CI et script `scripts/clean-clone-build.sh` : `git clone` dans un répertoire vide, `./build.sh`, aucun fichier lu hors du dépôt et des téléchargements épinglés | image SD produite ; hashes comparés à R1 |

Les certificats `base/etc/ssl/*` sont du texte : conservés, mais à terme issus du paquet Alpine `ca-certificates` (facultatif).

---

## Phase 6 — Documentation et manifeste

| ID | Livrable | Validation |
|---|---|---|
| 6.1 | `AGENT.md` réécrit : état au jour du merge, **supprimer** « Ne pas merger sur main » et « Test appareil impossible », lier `BASELINE` et cette fiche | relecture |
| 6.2 | `README.md` : un seul parcours (« Je veux installer » : release + `install.sh` ; « Je veux reconstruire » : `build.sh`), tableau d'état aligné sur `HARDWARE-STATUS.md` | un lecteur neuf suit le README sans ouvrir d'autre fichier (test humain, phase 7) |
| 6.3 | `manifest.yaml` : `status` à jour, `boot_image.validated.*` remplis depuis la baseline (ou supprimés s'ils ne servent plus), retirer `unsupported_note` s'il est faux | `scripts/` qui lisent le manifeste passent |
| 6.4 | Réduire les `TODO`/`UNTESTED` : chacun est soit résolu, soit transformé en entrée de `docs/A-TESTER.md` avec un identifiant | `grep -rn TODO` limité à une liste justifiée |
| 6.5 | Vérifier qu'aucun lien interne ne pointe vers un document supprimé en Phase 1 | script de vérification des liens Markdown, 0 lien mort |
| 6.6 | `docs/FLASH-AND-ROLLBACK.md` : procédure de retour à Android **pas à pas**, avec la sauvegarde de `BOOT` de la phase 0 | validée en phase 7 |
| 6.7 | `CHANGELOG.md` et numéro de version (ex. `0.2.0`) | présent |

---

## Phase 7 — Validation sur appareil (tâches humaines)

L'agent écrit la fiche dans `docs/A-TESTER.md` ; **Matt exécute** et consigne le résultat dans `docs/TESTLOG.md` avec la date, la SD utilisée et le hash de l'image.

Matériel : **autre carte SD** que celle de la baseline, câble USB de données, `BOOT` Android sauvegardé.

| ID | Test | Résultat attendu |
|---|---|---|
| T-A | Installation depuis zéro avec **uniquement** le README et la release | boot à froid OK, ACM + SSH |
| T-B | `install.sh sd --no-expand` | partition non étendue, boot OK |
| T-C | `install.sh sd` (mot de passe root obligatoire) | la console ACM affiche `login:` ; mot de passe correct → shell root ; mauvais → refus. **Aucun shell sans mot de passe** |
| T-D | `--flash-sdboot` en une seule passe | installation + flash sans intervention manuelle supplémentaire |
| T-E | SD **absente** au démarrage | repli `fastboot` (`18d1:4ee0`) |
| T-F | SD présente mais `/boot/Image-embedded` supprimé | repli `fastboot`, pas de boucle |
| T-G | 10 redémarrages à froid consécutifs | 10 / 10 réussis |
| T-H | **Rollback Android** avec la sauvegarde de `BOOT` (`heimdall flash --BOOT`) | Android redémarre |
| T-I | Reflasher `sdboot` après le rollback | retour à T-A |
| T-J | `boot.img` construit avec le DTB d'en-tête issu des sources (Z3) | `sboot` l'accepte, U-Boot démarre (`18d1:4ee0` ou boot SD) |
| T-K | `heimdall` construit par `build.sh` (Z1) : flash complet | flash réussi, sans interruption USB |

Tant que T-A, T-C, T-D, T-E, T-H ne sont pas faits, la release reste **« expérimentale »** dans le README. Le **merge du code** n'attend pas ces tests ; seul le retrait définitif de `artifacts/android.dtb` (Z3) attend T-J.

---

## Phase 8 — Promotion en `main`

| ID | Étape | Validation |
|---|---|---|
| 8.1 | Prérequis : phases 1–6 terminées, CI verte, `docs/BASELINE` rempli, PR #6 passée de *draft* à *ready* | liste de cases cochée |
| 8.2 | Relecture humaine de la PR (Matt) | approbation |
| 8.3 | Vérifier que `main` n'a pas bougé : `git fetch && git merge-base --is-ancestor origin/main origin/feature/disk-bootloader` | code 0 |
| 8.4 | `git checkout main && git merge --ff-only feature/disk-bootloader` (ou *Rebase and merge* sur GitHub). **Pas de squash** : l'historique documente les découvertes matérielles | `git log` identique à la branche |
| 8.5 | Tag `v0.2.0` ; release GitHub **facultative** (`boot-uboot-sdboot.img`, `a71-sd.img`, `SHA256SUMS`, `BUILDINFO.txt`) | hashes de la release == ceux de `repro-check.sh` |
| 8.6 | Protéger `main` (CI obligatoire, pas de push direct) ; garder `feature/disk-bootloader` quelques jours puis la supprimer | réglages GitHub |

---

## 3. Registre des risques

| Risque | Mitigation |
|---|---|
| Build non reproductible → l'utilisateur n'obtient pas l'image validée | Phase 4 (R1–R3, R6), publication des hashes |
| Installateur efface le mauvais disque | `disk-guard.sh` existant + 2.1–2.3 + tests e2e sur loop |
| Flash de `BOOT` raté, téléphone inutilisable | 2.5, 2.6, T-H ; Heimdall ne sait pas lire une partition : la sauvegarde passe par TWRP/root ou par le Linux déjà installé (nom exact de la partition à vérifier) |
| Régression silencieuse du bootloader | invariants de la section 0 + `tests/uboot` + baseline |
| Perte de l'unique téléphone de test | ne jamais enchaîner deux changements de `BOOT` sans retour à une image connue bonne |
| Suppression de `base/lib/modules` ou de `android.dtb` qui casse le rootfs ou `sboot` | Z2 vérifie d'abord l'usage réel ; Z3 garde le binaire jusqu'à T-J |
| Console ACM sans authentification en production | 2.4 + test statique + T-C |
| Suppression d'un fichier uniLoader encore utilisé (ex. `a71-install.sh` dans `tests/hardening`, `dist/heimdall`) | tableau 1A, `grep` avant chaque `git rm`, tests après chaque commit |
| Dérive de la documentation | 6.1–6.4 + règle « tout `UNTESTED` renvoie à un identifiant `A-TESTER` » |

---

## 4. Définition de « terminé »

- [ ] `main` == `feature/disk-bootloader` (fast-forward), CI verte
- [ ] `./build.sh` puis `repro-check.sh` : tous les artefacts identiques (ou exceptions justifiées)
- [ ] `./install.sh sd` testé en e2e sur périphérique loop dans la CI
- [ ] `install.sh flash` impossible sans sauvegarde de `BOOT` ni image validée
- [ ] un seul installateur ; l'ancien `main` archivé (`archive/main-uniloader`, tag `v0.1-uniloader`) ; plus aucune référence à uniLoader hors historique
- [ ] README suivi sans aide extérieure (T-A)
- [ ] rollback Android testé (T-H)
- [ ] **aucun binaire versionné** (`check-no-blobs.sh`, liste blanche vide), sauf `artifacts/android.dtb` tant que T-J n'est pas passé
- [ ] `git clone` + `./build.sh` + `./install.sh sd` suffisent (test « clone vierge » en CI)
- [ ] la console ACM demande un mot de passe (T-C)
- [ ] (facultatif) release GitHub avec `SHA256SUMS` et `BUILDINFO.txt`, hashes identiques au build local

## 5. Points restants pour Matt

Tranché : archive de l'ancien `main`, abandon d'uniLoader, retrait de `A71BOOT`/`bootloader/`, zéro binaire versionné, console avec mot de passe root, historique et baseline « au mieux ».

Réponses du 2026-12-17 :

1. **Mot de passe root obligatoire à l'installation (2.3)** : **oui**, obligatoire (`--root-password` ou `--root-password-file`), refus code 6 sinon.
2. **`artifacts/android.dtb` (Z3)** : **oui**, conservé jusqu'à T-J ; documenté comme unique exception binaire.
3. **Patchs Heimdall (Z1)** : **non**, l'agent réécrit les patchs (PR #478 + handshake 5 s), les versionne sous `tools/heimdall/patches/` et les fait valider par T-K.
