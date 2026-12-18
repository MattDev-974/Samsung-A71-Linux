# Intégration continue

Le workflow de référence est `ci/github-actions.yml`. Il doit être copié dans
`.github/workflows/ci.yml` par un mainteneur :

```bash
cp ci/github-actions.yml .github/workflows/ci.yml
git add .github/workflows/ci.yml
git commit -m "ci: workflow du nouveau chemin sdboot"
git push
```

Raison : le jeton utilisé par l'agent n'a pas la permission GitHub
`Workflows` ; GitHub rejette toute mise à jour de `.github/workflows/` avec
`refusing to allow a Personal Access Token to create or update workflow`.
Ajouter la permission « Workflows: Read and write » au jeton fine-grained (ou
utiliser un jeton classique avec la portée `workflow`) débloque le push.

Contrôles exécutés par le workflow de référence :

- ShellCheck sans diagnostic sur tous les `*.sh` suivis, `install.sh` et
  `build.sh` ;
- `bash -n` / `sh -n` sur les scripts embarqués et l'initramfs ;
- `py_compile` sur `scripts/*.py` et `scripts/internal/*.py` ;
- absence de blobs Samsung/Qualcomm (`check-no-blobs.sh`) ;
- `install.sh`, `install.sh sd`, `install.sh flash`, `build.sh --help` ;
- tests hermétiques des garde-fous disque et de l'installateur ;
- tests e2e de `install.sh sd` / `install.sh flash` sur périphérique loop ;
- validateur d'image U-Boot ;
- compilation de Heimdall depuis les sources épinglées + patchs ;
- outils hôte U-Boot avec OpenSSL 4+ dans un conteneur Arch (job
  `uboot-openssl4`) ;
- build depuis un clone vierge (`clean-clone-build.sh --quick`) ;
- base Alpine x86_64 reproductible et base arm64 via QEMU ;
- job `build-chain` manuel/nocturne : étapes 1 à 17 sur un `work/` vierge,
  avec validation E1 du rootfs et vérification de l'image SD sur loop
  (`tests/build-chain/run-tests.sh --with-loop`) ;
- job `full-build` manuel/nocturne avec artefacts, `SHA256SUMS` et
  `BUILDINFO.txt`.
