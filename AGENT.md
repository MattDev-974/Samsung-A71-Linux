# AGENT — état du projet (2026-12-18)

Ce fichier est le point d'entrée pour un agent ou un mainteneur qui reprend le
dépôt. Il décrit **l'état courant**, pas l'historique des essais.

## En une phrase

Le Galaxy A71 (SM-A715F) démarre Alpine Linux 3.22.8 depuis une carte SD via
U-Boot `sdboot`, avec console USB-C authentifiée, réseau USB et SSH. Le chemin
uniLoader est archivé. La promotion en `main` est décrite dans
[`ROADMAP-PROMOTION-MAIN.md`](docs/ROADMAP-PROMOTION-MAIN.md).

## Références

| Élément | Valeur |
|---|---|
| Branche de travail | `feature/disk-bootloader` |
| PR de promotion | #6 (vers `main`) |
| Ancien `main` archivé | branche `archive/main-uniloader`, tag `v0.1-uniloader` (`d599476`) |
| Image validée | tag `sdboot-validated-2026-12-17` (`eae1813`) |
| Baseline | [`BASELINE-2026-12-17.md`](docs/BASELINE-2026-12-17.md) |
| Journal matériel | [`TESTLOG.md`](docs/TESTLOG.md), [`DECOUVERTES.md`](docs/DECOUVERTES.md) |

## Commandes

```bash
./build.sh --install-deps        # dependances hote (root/sudo)
./build.sh all                   # noyau, U-Boot, Heimdall, rootfs, SD
./build.sh kernel                # noyau + modules seulement
./build.sh uboot                 # U-Boot sdboot seulement
./build.sh --only sd --force     # une etape
./setup.sh                       # assistant setup Alpine + specifics A71
./flash-uboot.sh --boot-backup FILE
./install.sh                     # menu vers les trois scripts
```

Détail : [`docs/SCRIPTS.md`](docs/SCRIPTS.md).

Tout est construit et testé sans flasher ni monter de disque réel. Les scripts
internes sont dans `scripts/internal/` ; les garde-fous disque dans
`scripts/lib/disk-guard.sh`.

## Ce qui a été validé sur appareil (2026-12-17)

- U-Boot `sdboot` flashé sur `BOOT` (`496cb675…`) ;
- lecture SD (SA32G, 28,9 Gio, 50 MHz, 4-bit) ;
- boot à froid de `/boot/Image-embedded` + `/boot/a71-headless.dtb` ;
- Alpine 3.22.8, 581 modules, `modules.dep` ;
- console `/dev/ttyACM0` (optionnelle), `usb0` 172.16.42.1/24 (ECM).

Voir `docs/BASELINE-2026-12-17.md` pour les hash « flashé » et « reconstruit ».
## Régression et correctif du 2026-12-18

Une carte reconstruite proprement ne bootait pas (U-Boot charge, puis rien).
Quatre causes, corrigées dans `feature/disk-bootloader` :

1. `CONFIG_INITRAMFS_SOURCE` pointait sur le répertoire de publication
   (`build-a/`, `build-b/`, rapports) au lieu de `build-a/` → initramfs sans
   `/init`. Contrôlé par `scripts/check-embedded-initramfs.py`.
2. `apk --no-scripts` supprimait les liens BusyBox et les runlevels OpenRC ;
   restaurés dans `build-rootfs-functional.sh`, validés par 126 contrôles.
3. L'init `LABEL/blkid` montait la racine en `ro` et le stage minimal n'avait
   pas `/etc/mtab` ; remplacé par `initramfs/init` (scan MMC, rw) + mtab.
4. Le DTB headless désactivait le PHY USB3/DP ; le gadget ne marchait qu'avec
   le DTB baseline. Le DTB Linux garde maintenant USB2+USB3 (`7b4aa541…`) ;
   le DTB U-Boot séparé reste USB2-only (D-023).

Image C7 validée appareil : `Image c28a0da4…`, DTB `7b4aa541…`, ext4
`0a9f25a8…`, SD `a94aba7b…` ; gadget/SSH et `crond` démarrés. L'image
reproductible courante est `Image 17a4f7d8…` (même code, `a71-builder@a71-build`),
DTB `7b4aa541…` ; cette Image a booté en SSH lors de l'expérience WiFi W1.
`main` n'a pas bougé ; T-C (console ACM avec mot de passe) et T-E (SD absente →
fastboot) restent à faire.

## Invariants à ne pas casser

| Invariant | Raison |
|---|---|
| `boot.img` v2, page 4096, offsets `0x8000 / 0x1000000 / 0x100 / 0x1f00000`, 64 Mio, sans AVB | contrat `sboot` |
| `artifacts/android.dtb` dans l'en-tête, jamais le DTB mainline | `sboot` le refuse |
| Mémoire `safe`/`sdboot` en deux banques (`0x80000000` + 2 Gio, `0x100000000` + ~3,95 Gio) | ne pas fusionner |
| `uboot/patches/0001` (DWC3) et `0002` (pinctrl `sdc2_data`) | `oem console` et SD |
| `uboot/patches/0003` (OpenSSL 4, outils hôte uniquement) | ne change pas `u-boot.bin` ; Evite les références `ENGINE_*` supprimées |
| `CONFIG_INITRAMFS_SOURCE` pointe sur `build/initramfs-root/build-a`, jamais sur le répertoire de publication | sinon l'image n'a pas `/init` et le noyau ne démarre pas (régression 2026-12-18) ; contrôlé par `scripts/check-embedded-initramfs.py` |
| Initramfs : `initramfs/init` (scan MMC, montage rw) + `/etc/mtab -> /proc/mounts` | le nouvel init LABEL/blkid et le stage sans mtab ne bootaient pas ; validé carte C5/C6 |
| DTB headless Linux : `phys = <usb2 usb3>`, `phy-names` les deux, `phy@88e8000 status = "okay"` | le DTB USB2-only casse le gadget (F2 échoue, C6 boote) ; le DTB U-Boot séparé garde USB2-only (D-023) |
| Le rootfs restaure les liens BusyBox et les runlevels après `apk --no-scripts` | sinon commandes de base et services manquent (même régression) |
| `uboot/env/a71-sdboot.env` : `mmc 2:1`, `ext4load`, repli fastboot | couplé à la table de partition |
| Scripts overlay en `0755` (`configs/rootfs-mode-policy.txt`) | gadget USB muet sinon (D-032) |
| Commits pinnés de `manifest.yaml` | reproductibilité |

## Tests locaux

```bash
bash tests/hardening/run-tests.sh       # 28 tests
bash tests/uboot/run-tests.sh           # 15 tests (+ skip si images absentes)
bash tests/installer-e2e/run-tests.sh   # loop + root/sudo, sinon skip
./tests/build-chain/run-tests.sh        # etapes 1-17, work/ vierge (CI manuel)
python3 scripts/check-embedded-initramfs.py --image out/Image-embedded \
    --staging build/initramfs-root/build-a
./tests/device/make-isolation-images.sh --help   # cartes A/B noyau vs rootfs
./scripts/check-no-blobs.sh
./scripts/repro-check.sh                # dtb/base identiques, ext4/SD diffèrent
```

ShellCheck, `bash -n` et `py_compile` sont dans `ci/github-actions.yml`.

## Limites connues

- `artifacts/android.dtb` reste le seul binaire versionné jusqu'au test T-J.
- Le build complet noyau/U-Boot/Heimdall n'a pas été exécuté sur une machine
  vierge dans cet environnement (bison/flex/libusb absents) ; le job CI
  `full-build` est prévu pour cela.
- La console ACM exige désormais un `login` root (changement par rapport au
  journal du 2026-12-17) : le test T-C doit être refait.
- Le rollback Android (T-H) et le flash avec Heimdall compilé (T-K) restent à
  valider sur appareil.
- **Un seul réseau USB** : `usb0` ECM ; plus de `usb1` ni de RNDIS. La console
  ACM est activable/désactivable à l'installation.
- Les anciens scripts non référencés sont dans `trash/` (voir
  `trash/README.md`) ; ils seront supprimés plus tard.
- **WiFi/BT/modem interne non supportés en v0.2.0** : `ath10k_snoc` est compilé
  mais le nœud DT reste `disabled`. Aucun firmware Samsung/Qualcomm n'est
  versionné ni livré. L'expérience W1 (2026-12-18) a montré que le pilote se lie
  mais attend le service QMI WLFW du sous-système modem, absent. Voir
  `docs/WIFI.md` (M9D).
- L'image SD et `A71ROOT.ext4` ne sont pas bit-identiques entre deux builds
  (horodatages ext4) ; le contenu logique l'est.

## Prochaines actions

1. Tester `./setup.sh` sur une carte réelle (ECM, série oui/non, SSH).
2. Faire relire la PR #6 par Matt, puis la passer de *draft* à *ready*.
3. Exécuter les tests T-A à T-K de [`A-TESTER.md`](docs/A-TESTER.md).
4. Mettre à jour `TESTLOG.md` avec les résultats réels, puis fusionner en
   `main` (fast-forward, tag `v0.2.0`).

## Règles

1. Aucun flash, aucun `dd` sur un périphérique réel sans validation humaine.
2. Une phase = une branche + une PR ; pas de commit fourre-tout.
3. Ne jamais inventer un résultat de test ni un hash « flashé ».
4. En cas de doute sur un invariant : s'arrêter et demander.
