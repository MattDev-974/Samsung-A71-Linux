# Migration depuis v0.1 (ancien chemin)

L'ancien installateur et le chargeur historique sont **archivés**, pas
supprimés de l'histoire Git :

- branche `archive/main-uniloader` ;
- tag `v0.1-uniloader` (commit `d599476`) ;
- tag `sdboot-validated-2026-12-17` (commit `eae1813`).

Pour consulter l'ancien code :

```bash
git show v0.1-uniloader:installer.py
git show v0.1-uniloader:scripts/a71-install.sh
git switch --detach v0.1-uniloader
```

Le nouveau chemin ne contient plus aucun de ces fichiers. Utiliser :

```bash
./build.sh
sudo ./install.sh sd /dev/sdX --root-password
sudo ./install.sh flash --boot-backup ~/boot-backup.img
```
