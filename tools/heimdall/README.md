# Heimdall compilé depuis les sources

`scripts/build-heimdall.sh` clone
[`Benjamin-Dobell/Heimdall`](https://github.com/Benjamin-Dobell/Heimdall) au
commit épinglé dans `manifest.yaml` :

```text
v1.4.2 = 699549e3c661e868656147cdad35189469198f4d
```

Deux patchs sont versionnés et appliqués dans l'ordre :

| Patch | Contenu | Provenance |
|---|---|---|
| `0001-reset-usb-before-handshake.patch` | `libusb_reset_device()` avant l'envoi de `ODIN` | PR amont #478, **non fusionnée** ; patch reconstruit depuis le diff public |
| `0002-handshake-timeout-5s.patch` | handshake 1000 ms → 5000 ms | correctif du projet (le téléphone répond lentement après un flash) |

Aucun binaire n'est versionné. Sortie :

```text
build/tools/heimdall/bin/heimdall
```

Construction :

```bash
./build.sh --only heimdall
# ou
./scripts/build-heimdall.sh --force
```

Prérequis : `git cmake make g++ pkg-config` et `libusb-1.0` (devel). Sur
Debian/Ubuntu : `sudo ./build.sh --install-deps`.

Le binaire produit n'a **pas** encore été validé par un flash réel sur
l'appareil : c'est le test **T-K** de `docs/A-TESTER.md`. Tant qu'il n'est pas
fait, `install.sh flash` accepte aussi le `heimdall` du système avec un
avertissement.
