# Intégration continue

Le workflow est versionné ici sous `ci/github-actions.yml` et non dans
`.github/workflows/ci.yml` : le jeton utilisé pour pousser cette branche n'a
pas la permission GitHub `workflows`.

Un mainteneur disposant de cette permission (ou un jeton classique avec la
portée `workflow`) active la CI avec :

```bash
./scripts/install-ci-workflow.sh
git add .github/workflows/ci.yml
git commit -m "ci: activer le workflow GitHub Actions"
git push
```

Le contenu est identique à `ci/github-actions.yml` (seul l'en-tête de
commentaire diffère). Les contrôles exécutés sont : ShellCheck sans diagnostic,
`bash -n` / `sh -n`, syntaxe Python, absence de blobs Samsung, tests du
contrat CLI et des garde-fous `--dry-run`, build reproductible de
`out/a71-base.tar.gz` sur x86_64, et build dans un conteneur arm64 via QEMU.
