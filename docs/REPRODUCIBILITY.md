# Reproductibilité de la base (`out/a71-base.tar.gz`)

## Versions figées

| Élément | Valeur | Où |
|---|---|---|
| Série Alpine | `v3.22` | `configs/alpine-tools.lock` |
| Release Alpine | `3.22.8` | `configs/alpine-tools.lock`, `manifest.yaml` |
| `apk-tools-static` | `2.14.14-r0` + SHA-256 | `configs/alpine-tools.lock` |
| `alpine-keys` | `2.5-r0` + SHA-256 | `configs/alpine-tools.lock` |
| Paquets installés | 63 paquets, versions exactes | `configs/alpine-packages.lock` |
| Noyau | commit `5d80fcdbbb3fbf399d3db66b0f14497d11c9489a` | `manifest.yaml` |
| Config noyau amont | SHA-256 `bdc55960…` | `manifest.yaml`, vérifiée par `build-kernel.sh` |
| `bc` (build noyau) | `1.08.2-1` + SHA-256 | `configs/build-tools.lock` |

`scripts/build-kernel.sh` vérifie désormais :

- que `src/kernel` est bien au commit du manifeste (si l'arbre est un dépôt
  Git) ;
- que `configs/upstream/pmaports-sm7150.config` a le SHA-256 attendu ;
- que l'archive `bc` téléchargée a le SHA-256 attendu.

`scripts/build-base.sh` vérifie le SHA-256 de chaque archive d'outil
téléchargée (`curl --fail`) et refuse une release Alpine différente de celle du
verrou. Il installe exactement les versions listées dans
`configs/alpine-packages.lock` ; pas de version flottante par défaut.

## Reconstruire à l'identique

Depuis la racine du dépôt, sur un hôte Linux x86_64 ou aarch64, sans root :

```bash
SOURCE_DATE_EPOCH=1767225600 ./scripts/build-base.sh out/a71-base.tar.gz
sha256sum out/a71-base.tar.gz
```

Attendu (mesuré dans l'environnement de CI le 2026-12-12, avec GNU tar/gzip) :

```text
942d50786cb74e9eee5261e7c531cdfa31a706d6841192dbb6b61daa0656b2df  out/a71-base.tar.gz
```

Pour vérifier qu'un rebuild est identique :

```bash
./scripts/build-base.sh /tmp/base-a.tar.gz
./scripts/build-base.sh /tmp/base-b.tar.gz
cmp /tmp/base-a.tar.gz /tmp/base-b.tar.gz && echo identique
```

Le hash exact peut dépendre de la version de `tar` et `gzip` de l'hôte : c'est
la comparaison de deux builds sur la même machine qui prouve la
reproductibilité locale. Le contenu logique (paquets, modes, propriétaires 0:0)
est identique.

## Ce qui est fixé dans l'archive

- propriétaires `0:0` et mtimes `2026-01-01T00:00:00Z` (`tar --owner`,
  `--group`, `--mtime`, `--sort=name`) ;
- `gzip -9n` : pas d'horodatage dans l'en-tête gzip ;
- `/etc/a71-version` utilise `SOURCE_DATE_EPOCH` (défaut `1767225600`) et non
  l'heure du build ;
- `/bin/bbsuid` est en `04111` : le fichier est temporairement rendu lisible
  pour `tar`, puis le mode exact est forcé dans l'archive. Sans cette étape,
  un build sans root ne peut pas lire ce binaire et l'archive est incomplète.

## Mettre à jour les versions

1. Modifier `ALPINE_VERSION`, les versions d'outils et leurs SHA-256 dans
   `configs/alpine-tools.lock`.
2. Lancer une construction volontairement non figée :

   ```bash
   A71_ALLOW_FLOATING=1 ./scripts/build-base.sh /tmp/base-new.tar.gz
   ```

3. Régénérer le verrou de paquets depuis le rootfs produit :

   ```bash
   awk '/^P:/{p=substr($0,3)} /^V:/{print p"="substr($0,3)}' \
       build/base-aarch64/lib/apk/db/installed | sort \
       > configs/alpine-packages.lock
   ```

4. Relancer deux builds figés et vérifier `cmp`.
5. Mettre à jour `manifest.yaml` (minirootfs officiel, SHA-256/SHA-512,
   taille) et `docs/PROVENANCE.md`.

## Résultats `repro-check.sh` (2026-12-17)

Commande exécutée sur l'hôte de développement :

```text
./scripts/repro-check.sh
```

Deux builds consécutifs de chaque étape (`--force`), même `SOURCE_DATE_EPOCH`
(`1760369959`), mêmes sources et même toolchain. Rapport complet dans
`work/reports/repro-check-*.txt`.

| Étape | Artefact | Résultat |
|---|---|---|
| `dtb` | `out/a71-headless.dtb` | **identique** |
| `base` | `out/a71-base.tar.gz` | **identique** |
| `ext4` | `work/sdcard/A71ROOT.ext4` | **différent** — horodatages/checksums ext4 (`s_wtime`, tables d'inodes) |
| `sd` | `work/sdcard/a71-sd.img` | **différent** — l'image SD reconstruit son `A71ROOT.ext4` ; même cause |
| `image` | `out/Image-embedded` | **non exécuté ici** — `bison`/`flex` absents de l'hôte, le build noyau refuse de démarrer |
| `initramfs` | `build/initramfs-root/initramfs.img` | **non exécuté ici** — dépend du noyau construit |
| `uboot` | `boot-uboot-sdboot.img` / `u-boot.bin` | **non exécuté ici** — `bison`/`flex`/`xxd` absents |

Le contenu logique de `A71ROOT.ext4` et de l'image SD reste identique (mêmes
chemins, contenus, modes, UID/GID, label, UUID) ; seul le binaire diffère.
C'est l'exception documentée de D-031, pas une régression.

### Ce qui a été ajouté pour rendre la preuve possible

- **R3 — marqueurs d'entrée** : `build.sh` écrit `work/markers/<etape>.sha256`
  (hash des scripts, configs, manifeste, overlays). Une sortie existante n'est
  réutilisée que si le marqueur correspond ; sinon l'étape et les suivantes
  sont relancées. `--skip-existing --only ext4` permet de le vérifier.
- **R4 — vermagic** : après `modules`, `build.sh` vérifie **chaque** module de
  `rootfs-with-modules` ; après `rootfs` et `finalize`, il vérifie
  `rootfs-functional`. Tous doivent porter `6.18.0-rc1-a71+` ; échec sinon
  (repli `grep -a` si `modinfo` est absent).
- **R7 — `BUILDINFO.txt`** : généré dans `out/` à chaque build (commit Git,
  commits noyau/U-Boot, Alpine, toolchain, GCC, Python, e2fsprogs, hash des
  artefacts).
- **Correction `set -e`** : les étapes sont exécutées dans un sous-shell
  autonome ; auparavant, un appel dans un `||` désactivait `errexit` et
  `step_image` pouvait « réussir » après l'échec de `build-kernel.sh`.

### Non fait / à faire

- **R5** (`make olddefconfig` sans diff) : script non ajouté ; la config
  `configs/a71-kernel.config` reste celle extraite de l'ancien `boot.img`
  (tag `v0.1-uniloader`).
- **R6** (`Dockerfile.build` + `--docker`) : non ajouté.
- **R8** (test DTS vs DTB historique) : non ajouté ; les invariants mémoire/SD
  restent couverts par `tests/uboot` et `check-uboot-image.py`.
- **Deux répertoires propres** : `repro-check.sh` construit deux fois dans le
  même arbre. La comparaison dans deux conteneurs/répertoires distincts reste
  à faire (R6).

## Limites connues

- **`dist/a71-base.tar.gz` a été retiré du dépôt.** C'était un instantané
  construit quand Alpine 3.22.7 était courant ; Alpine retire les anciennes
  révisions du CDN, donc un rebuild actuel produit 3.22.8 et un hash
  différent. Il reste accessible via le tag `v0.1-uniloader` et n'est plus
  une source de vérité.
- **`--allow-untrusted` reste nécessaire** : l'index `v3.22` est signé par une
  clé absente du paquet `alpine-keys` `2.5-r0`. Les archives d'outils sont donc
  vérifiées par SHA-256, les paquets sont téléchargés en HTTPS depuis le CDN
  officiel, et le verrou fige leurs versions. Ce n'est pas une vérification
  cryptographique complète de l'index ; c'est documenté et volontaire.
### Pourquoi `ERROR: N errors updating directory permissions` (apk)

`build-base.sh` lance `apk.static` **sans root** avec `--no-chown`, dans un
rootfs (`$R`) qui appartient à l'utilisateur courant. apk tente quand même de
réconcilier les modes/propriétaires des répertoires avec les métadonnées des
paquets ; pour les répertoires dont le propriétaire cible est `0:0` (ou dont
le mode diffère), il ne peut pas le faire sans privilèges et affiche
`ERROR: N errors updating directory permissions` (165 sur un clone vierge,
le nombre dépend de la révision Alpine). **Ce n'est pas un échec** :
`apk` rend un code 0, la version Alpine est vérifiée juste après, et le
projet ne fait jamais confiance aux modes visibles sur l'hôte.

Les modes sont rétablis à trois endroits :

1. `scripts/build-base.sh` :
   - `chmod 1777 "$R/tmp"` ;
   - boucle de contrôle `/root` 0700, `/tmp` 1777, `/etc/shadow` 0640
     (échec si un mode est faux) ;
   - `chmod 0755` des scripts init/local.d et binaires du projet ;
   - archive finale avec `--owner=0 --group=0`, et `--mode=04111` pour
     `bin/bbsuid`.
2. `scripts/build-rootfs-functional.sh` :
   - `rootfs-modes.py build-db` lit les métadonnées tar de l'archive
     minirootfs **et** des paquets `.apk` signés ;
   - `rootfs-modes.py apply` applique `configs/rootfs-mode-policy.txt` et les
     modes des paquets chemin par chemin (jamais de `chmod -R`), puis écrit
     `reports/ownership-manifest.txt`, `mode-application.txt`,
     `mode-changes.txt` et `mode-policy.txt` ;
   - vérifications finales : `bin/bbsuid` 4111, `bin/busybox` 0755, modes
     prouvés par les paquets, 581 modules.
3. `scripts/build-rootfs-image.sh` : `debugfs sif` applique le manifeste
   logique (UID/GID/mode/type) à l'image ext4, indépendamment des
   propriétaires de l'hôte.

Une construction avec `sudo` n'est donc jamais nécessaire.

### Avertissement `tar` sur les `.apk`

GNU tar signale `Ignoring unknown extended header keyword
'APK-TOOLS.checksum.SHA1'` en extrayant `apk-tools-static.apk` ou
`alpine-keys.apk`. C'est un en-tête pax propre à apk, sans effet sur le
contenu. `build-base.sh`, `prepare-rootfs.sh` et
`prepare-apk-bootstrap.sh` ajoutent `--warning=no-unknown-keyword` quand
GNU tar est détecté : **seul ce message** est filtré, les autres erreurs
restent visibles.
- La toolchain Bootlin n'est pas téléchargée par `build-base.sh` (elle ne sert
  qu'à la chaîne noyau).
