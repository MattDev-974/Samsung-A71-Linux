# Changelog

## 0.2.0 — 2026-12-17 (promotion `sdboot`)

### Ajouté

- `./build.sh` unique : noyau, U-Boot, Heimdall, rootfs Alpine 3.22.8,
  initramfs, DTB, image ext4 et image SD ;
- `./install.sh` unique : `sd`, `flash`, `all`, menu ; options
  `--root-password`, `--root-password-file`, `--boot-backup`, `--verify-only`,
  `--dry-run` ;
- console USB-C authentifiée par `getty`/`login` (mot de passe root) ;
- validation de l'image avant écriture (`/boot/Image-embedded`,
  `/boot/a71-headless.dtb`, label `A71ROOT`) et relecture SHA-256 après `dd` ;
- Heimdall compilé depuis les sources épinglées avec patchs versionnés ;
- `scripts/check-sd-image.py` (cohérence `mmc 2:1` / partition / label) ;
- `scripts/repro-check.sh`, marqueurs d'entrée, contrôle vermagic,
  `out/BUILDINFO.txt` ;
- tests e2e sur périphérique loop ;
- `docs/BASELINE-2026-12-17.md`, `docs/HISTORIQUE.md`,
  `docs/ROADMAP-PROMOTION-MAIN.md`, `docs/A-TESTER.md`.

### Modifié

- `artifacts/android.dtb` est le seul binaire versionné (exigé par `sboot`
  jusqu'au test T-J) ;
- l'image U-Boot s'appelle `boot-uboot-sdboot.img` et son statut est dans
  `STATUS.txt` ;
- le workflow CI de référence est `ci/github-actions.yml` (à copier dans
  `.github/workflows/ci.yml` avec la permission `workflows`).

### Retiré

- `installer.py`, `scripts/a71-install.sh`, `scripts/a71-setup.sh`,
  `scripts/a71-openrc-setup.sh`, `profiles/` ;
- la chaîne de build uniLoader/boot Android, le format `A71BOOT` et
  `bootloader/` ;
- `dist/` (binaires), `rootfs-cache/` versionné, `base/lib/modules/` ;
- les tests et documents actifs de l'ancien chemin.

### Validation

- boot à froid validé sur SM-A715F le 2026-12-17 (baseline) ;
- tests locaux : hardening 28/28, uboot 15/15, shellcheck/`bash -n`/
  `py_compile` OK, `check-no-blobs` OK ;
- les tests T-A à T-K restent à exécuter sur appareil.

## 0.1.0 — ancien chemin (archivé)

Ancien installateur uniLoader et images `boot.img`. Conservé sous
`archive/main-uniloader` et le tag `v0.1-uniloader`. Voir
`docs/HISTORIQUE.md`.
