# Chargeur de disque A71 — code noyau

Ce dossier contient le socle **testable hors appareil** du futur chargeur de
disque. Il ne remplace pas encore uniLoader et ne produit aucune image
flashable.

## Contenu

```text
bootloader/
  common/
    a71boot.h/.c   lecteur du format A71BOOT1 (en-tête, entrées, bornes)
    sha256.h/.c    SHA-256 minimal, sans libc ni allocation
  host/
    main.c         testeur hôte : --selftest, --verify IMAGE
    Makefile
    run-tests.sh   tests de bout en bout avec le packer Python
```

## Ce qui est déjà vrai

- le format écrit par `scripts/a71boot-pack.py` est relu par du C ;
- les SHA-256 de l'en-tête et de chaque fichier sont vérifiés ;
- les entrées hors image, non alignées, dupliquées ou aux noms invalides sont
  refusées ;
- aucun malloc, aucun appel libc dans le code commun ;
- un seul buffer statique de 4 Kio est réutilisé (contrainte uniLoader :
  pile de 4 Kio).

## Ce qui n'est pas encore fait

- pilote MMC/SDHCI du SM7150 ;
- intégration dans uniLoader (le code n'est pas encore lié au chargeur) ;
- lecture FAT32 (le format brut est volontairement utilisé pour M0/M1) ;
- menu, A/B, secours ;
- tout test sur appareil.

## Build et tests

```bash
make -C bootloader/host test
```

ou directement :

```bash
bootloader/host/run-tests.sh
```

## Intégration future dans uniLoader

Le module commun est prévu pour recevoir un callback de lecture :

```c
int (*read)(void *ctx, uint64_t offset, void *buf, size_t len);
```

Le pilote MMC fournira ce callback. Le code d'intégration (board, linker,
commande de boot) fera l'objet d'un patch séparé contre uniLoader au commit
épinglé, avec les adresses matérielles validées depuis le DTS.
