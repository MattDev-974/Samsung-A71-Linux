# Sources et versions épinglées

> Les entrées actives sont décrites dans [`PROVENANCE.md`](PROVENANCE.md) et
> verrouillées dans `manifest.yaml` (Alpine 3.22.8, toolchain Bootlin, noyau,
> U-Boot, Heimdall). Le tableau ci-dessous garde les références historiques de
> la mise au point ; l'ancien chargeur est archivé (tag `v0.1-uniloader`).

| Composant | Origine | Référence |
|---|---|---|
| Noyau (A71) | https://github.com/WiiPlayer2/linux-sm7150 | `device/samsung-a71` @ `a5cd6780b` (6.11), `2024-12-08` @ `d6fff7a3`, `2025-10-13-display` @ `5d80fcdbb` (6.18) |
| Ancien chargeur (archivé) | https://github.com/ivoszbg/uniLoader | PR #130 ; consulter le tag `v0.1-uniloader` |
| pmaports (config noyau) | https://gitlab.com/postmarketOS/pmaports | config `device/testing/linux-postmarketos-qcom-sm7150/config-postmarketos-qcom-sm7150.aarch64` |
| Heimdall | https://github.com/Benjamin-Dobell/Heimdall | `v1.4.2` = `699549e3c661e868656147cdad35189469198f4d`, patchs `tools/heimdall/patches/` (reset USB, handshake 5 s) |
| Toolchain | Bootlin | `aarch64--glibc--stable-2024.05-1.tar.xz` — gcc 13.3.0, binutils 2.41, glibc 2.39 (SHA-256 officiel publié) |
| Rootfs | Alpine Linux | **3.22.8** aarch64 (minirootfs officiel, SHA-256/SHA-512 publiés) |
| QEMU (validation) | paquets Arch | `qemu-system-aarch64` 11.1.2 |

Le fork pmaports du porteur (`git.web.home.dark-link.info/a71-pmos/pmaports-a71`)
n'est pas accessible publiquement et n'a pas été utilisé.
