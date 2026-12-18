# Trash — fichiers conservés temporairement

Ce dossier contient des fichiers qui ne sont plus utilisés par le build,
l'installateur, les tests ou la CI. Ils sont conservés pour référence et
seront supprimés dans un lot ultérieur.

Règle : ne rien remettre ici sans avoir vérifié qu'aucun script, test, doc ou
workflow ne le référence.

## Contenu

- `scripts/audit-wifi-firmware.sh` : audit M9A, WiFi hors périmètre v0.2.0.
- `scripts/check-runtime-contract.sh` : ancien contrat runtime, plus appelé.
- `scripts/collect-a71-runtime-logs.sh` : collecte M9, plus appelée.
- `scripts/collect-sd-hardware.sh` : collecte matérielle historique.
- `scripts/compare-rootfs-builds.sh` : comparaison remplacée par les tests
  de reproductibilité courants.
- `scripts/provision-ssh-key.sh` : provisionnement manuel remplacé par
  `install-disk.sh --ssh-key`.

## Docs

- `docs/USB-INTERNET.md` : ancien plan d'accès Internet par ECM 10.71.0.0/30,
  remplacé par le réseau usb0 172.16.42.1/24.
- `docs/LOCAL-SAMSUNG-FIRMWARE.md` : notes de firmware Samsung local, hors
  périmètre v0.2.0 (WiFi désactivé).
