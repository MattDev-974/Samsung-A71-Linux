> **Nouveau chemin U-Boot/sdboot (2026-12-17).** L'installation actuelle
> utilise une image disque (`work/sdcard/a71-sd.img`), U-Boot `sdboot` sur
> `BOOT`, et `scripts/a71-disk-install.sh` pour écrire/configurer la carte.
> Voir [README](../README.md) et [QUICKSTART](QUICKSTART.md). Les sections
> ci-dessous décrivent le chemin uniLoader historique, conservé dans le tag
> `archive/uniloader-2026-12-17`.

# Assistant d'installation (`scripts/a71-setup.sh`)

Tout est préparé **sur le PC** : la base (`dist/a71-base.tar.gz`) est un Alpine
déjà fonctionnel (OpenRC, `apk`, SSH, réseau USB, NTP, modules). L'assistant ne
fait que de la **configuration**, puis installe sur la cible. Après le flash du
noyau, il n'y a plus rien à faire sur le téléphone.

```bash
sudo ./scripts/a71-setup.sh                      # interactif
sudo ./scripts/a71-setup.sh --target /dev/sde    # cible explicite
sudo ./scripts/a71-setup.sh --defaults --target /dev/sde  # tout par défaut
sudo ./scripts/a71-setup.sh --flash --target /dev/sde     # installe puis flashe
./scripts/a71-setup.sh --dry-run --target /dev/sde        # aucune écriture
```

`--defaults` **exige** `--target` (ou `A71_TARGET_DEV`) : le script refuse
désormais de deviner un disque. La cible est validée (disque amovible, non
monté, différent du disque système), affichée avec modèle/taille, puis la
saisie exacte de son chemin est exigée.

## Questions posées

| Question | Défaut | Effet |
|---|---|---|
| Nom d'hôte | `a71` | `/etc/hostname`, `/etc/hosts` |
| Fuseau horaire | `UTC` | `/etc/timezone`, `/etc/localtime` (tzdata inclus) |
| Serveur SSH | OpenSSH | `sshd` dans le runlevel, ou **aucun** (service retiré) |
| Authentification SSH | clé | `PasswordAuthentication yes/no` |
| Clé publique | `~/.ssh/id_ed25519.pub` | `/root/.ssh/authorized_keys` |
| Connexion root | `prohibit-password` | `PermitRootLogin` : clé / mot de passe / interdit |
| Mot de passe root | aucun (`*`) | haché SHA-512 dans `/etc/shadow` |
| Utilisateur normal | aucun | compte + groupe `wheel` + `/etc/sudoers.d/` |
| Paquets supplémentaires | aucun | **optionnel** : installés au 1er démarrage si le réseau est là |
| Cible | carte SD | carte SD (ext4) ou `USERDATA` (écrase Android) |

Sans paquets supplémentaires, l'image est **autonome** : rien n'est téléchargé
au démarrage.

## Ce que produit l'assistant

Un rootfs personnalisé (`out/a71-custom-rootfs.tar.gz` par défaut, ou
`A71_OUT`) puis son installation :

- `/etc/ssh/sshd_config.d/10-a71.conf` généré selon les réponses ;
- `/root/.ssh/authorized_keys` et, si demandé, celui de l'utilisateur ;
- `/etc/shadow` : mot de passe haché ou `*` (verrouillé, clé uniquement) ;
- `/etc/sudoers.d/10-<utilisateur>` pour l'utilisateur créé ;
- `sshd` retiré de `/etc/runlevels/default` si « pas de serveur SSH » ;
- `/etc/a71-install` : trace de la configuration (hôte, fuseau, auth…).

## En ligne de commande, sans interaction

```bash
A71_BASE=dist/a71-base.tar.gz \
A71_OUT=/tmp/a71-rootfs.tar.gz \
  ./scripts/a71-setup.sh --defaults --target /dev/sde --flash
```

Variables utiles : `A71_BASE` (rootfs de base), `A71_OUT` (archive produite),
`A71_BOOT` (image noyau), `HEIMDALL` (binaire), `A71_TARGET_DEV`,
`A71_DRY_RUN=1`, `A71_NO_INSTALL=1` (générer sans installer).
