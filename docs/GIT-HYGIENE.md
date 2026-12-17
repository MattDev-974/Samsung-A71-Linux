# Hygiène de l'historique Git

## Mesure

```text
git count-objects -vH
```

Au 2026-12-17, après retrait des binaires du suivi :

| Mesure | Valeur |
|---|---|
| Taille du pack | **172,34 MiB** |
| Objets | 520 |
| Objets dans le pack | 636 |
| Objets non empaquetés | 6,46 MiB |

L'historique est volumineux parce que des binaires ont été versionnés dans le
passé. Ils ne sont **plus dans l'arbre de travail**, mais restent dans les
commits anciens.

## 20 plus gros blobs de l'historique

| Taille | Chemin |
|---:|---|
| 67 108 864 | `dist/boot.img` (plusieurs versions) |
| 21 245 194 | `dist/a71-base.tar.gz` (plusieurs versions) |
| 3 971 704 | `rootfs-cache/downloads/sha256/36091efa…` |
| 837 344 | `base/lib/modules/.../mac80211.ko` |
| 745 112 | `base/lib/modules/.../ath10k_core.ko` |
| 590 048 | `base/lib/modules/.../cfg80211.ko` |
| 388 050 | `artifacts/android.dtb` (exception T-J) |
| 296 894 | `base/lib/modules/.../modules.builtin.modinfo` |
| 235 444 | `configs/a71-kernel.config` |
| 230 430 | `artifacts/kernel.config` |
| 219 110 | `configs/upstream/pmaports-sm7150.config` |
| 185 311 | `base/etc/ssl/certs/ca-certificates.crt` |
| 173 054 | `base/lib/modules/.../modules.builtin.alias.bin` |
| 151 488 | `dist/heimdall` |

## Décision

**Aucune réécriture d'historique.** Réécrire changerait les hash de `main`, du
tag `v0.1-uniloader` et de la branche d'archive, et casserait la promesse
« l'historique n'est jamais réécrit ».

Conséquences pratiques :

- les nouveaux clones peuvent utiliser `git clone --depth 1` (documenté dans
  le README) ;
- plus aucun binaire n'est ajouté (voir `scripts/check-no-blobs.sh`) ;
- la taille du `.git` ne diminuera pas sans opération explicite et risquée,
  laissée à la décision de Matt.

## Vérification

```bash
git count-objects -vH
git rev-list --objects --all \
  | git cat-file --batch-check='%(objecttype) %(objectsize) %(rest)' \
  | awk '$1=="blob"{print $2, $3}' | sort -nr | head -20
./scripts/check-no-blobs.sh
```
