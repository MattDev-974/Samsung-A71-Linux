#!/usr/bin/env python3
"""setup-user.py - cree ou met a jour un utilisateur dans un rootfs monte.

Utilise par scripts/internal/install-disk.sh. Ne lit ni n'ecrit l'utilisateur
de l'hote : tout est confine dans --root.
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path


def die(message: str) -> "NoReturn":
    print("setup-user: %s" % message, file=sys.stderr)
    raise SystemExit(4)


def read_lines(path: Path) -> list[str]:
    try:
        return path.read_text(encoding="utf-8").splitlines()
    except FileNotFoundError:
        return []


def write_lines(path: Path, lines: list[str]) -> None:
    path.write_text("\n".join(lines).rstrip("\n") + "\n", encoding="utf-8")


def hash_password(password: str) -> str:
    proc = subprocess.run(
        ["openssl", "passwd", "-6", "-stdin"],
        input=password + "\n",
        text=True,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0 or not proc.stdout.strip():
        die("openssl passwd -6 a echoue")
    return proc.stdout.strip()


def parse_groups(value: str) -> list[str]:
    return [g for g in value.replace(",", " ").split() if g]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True, help="racine du rootfs monte")
    parser.add_argument("--name", required=True, help="nom de l'utilisateur")
    parser.add_argument("--groups", default="wheel", help="groupes supplementaires")
    parser.add_argument("--password-file", help="fichier contenant le mot de passe")
    parser.add_argument("--ssh-key", help="cle publique a installer")
    args = parser.parse_args()

    root = Path(args.root)
    if not (root / "etc/passwd").is_file():
        die("rootfs invalide : etc/passwd absent")
    name = args.name
    if not name or name.startswith("-") or ":" in name or "/" in name:
        die("nom d'utilisateur invalide")
    if not all(c.isalnum() or c in "_-." for c in name):
        die("nom d'utilisateur invalide")

    passwd_path = root / "etc/passwd"
    shadow_path = root / "etc/shadow"
    group_path = root / "etc/group"
    passwd = read_lines(passwd_path)
    shadow = read_lines(shadow_path)
    groups = read_lines(group_path)

    existing = None
    used_uids = set()
    for line in passwd:
        parts = line.split(":")
        if len(parts) >= 7:
            try:
                used_uids.add(int(parts[2]))
            except ValueError:
                pass
            if parts[0] == name:
                existing = parts
    if existing:
        uid = int(existing[2])
        gid = int(existing[3])
        home = existing[5]
        shell = existing[6]
    else:
        uid = 1000
        while uid in used_uids:
            uid += 1
        gid = uid
        home = "/home/%s" % name
        shell = "/bin/ash"

    # Groupe principal
    group_names = {line.split(":")[0] for line in groups if line.split(":")}
    if name not in group_names:
        groups.append("%s:x:%d:" % (name, gid))
    extra = parse_groups(args.groups)
    for group in extra:
        found = False
        for idx, line in enumerate(groups):
            parts = line.split(":")
            if len(parts) < 4:
                continue
            if parts[0] == group:
                members = [m for m in parts[3].split(",") if m]
                if name not in members:
                    members.append(name)
                parts[3] = ",".join(members)
                groups[idx] = ":".join(parts)
                found = True
                break
        if not found:
            # Cree le groupe avec un gid libre.
            used_gids = set()
            for line in groups:
                try:
                    used_gids.add(int(line.split(":")[2]))
                except (IndexError, ValueError):
                    pass
            new_gid = 1000
            while new_gid in used_gids:
                new_gid += 1
            groups.append("%s:x:%d:%s" % (group, new_gid, name))

    if not existing:
        passwd.append("%s:x:%d:%d:%s:%s:%s" % (name, uid, gid, name, home, shell))
        shadow.append("%s:!:0:0:99999:7:::" % name)

    password = ""
    if args.password_file:
        try:
            password = Path(args.password_file).read_text(encoding="utf-8").splitlines()[0]
        except (OSError, IndexError):
            die("fichier de mot de passe illisible ou vide")
        if not password:
            die("mot de passe vide refuse")
    if password:
        digest = hash_password(password)
        new_shadow = []
        found = False
        for line in shadow:
            parts = line.split(":")
            if parts and parts[0] == name:
                parts[1] = digest
                line = ":".join(parts)
                found = True
            new_shadow.append(line)
        if not found:
            new_shadow.append("%s:%s:0:0:99999:7:::" % (name, digest))
        shadow = new_shadow

    write_lines(passwd_path, passwd)
    write_lines(shadow_path, shadow)
    write_lines(group_path, groups)
    os.chmod(passwd_path, 0o644)
    os.chmod(group_path, 0o644)
    os.chmod(shadow_path, 0o600)

    home_path = root / home.lstrip("/")
    if not home_path.exists():
        home_path.mkdir(parents=True, mode=0o755)
        skel = root / "etc/skel"
        if skel.is_dir():
            for item in skel.iterdir():
                dest = home_path / item.name
                if item.is_dir():
                    shutil.copytree(item, dest, dirs_exist_ok=True)
                else:
                    shutil.copy2(item, dest)
    os.chown(home_path, uid, gid)
    os.chmod(home_path, 0o755)

    if args.ssh_key:
        key_path = Path(args.ssh_key)
        if not key_path.is_file():
            die("cle SSH absente : %s" % key_path)
        key = key_path.read_text(encoding="utf-8").strip()
        if not key.startswith(("ssh-", "ecdsa-", "sk-ssh-", "sk-ecdsa-")):
            die("cle SSH invalide : %s" % key_path)
        ssh_dir = home_path / ".ssh"
        ssh_dir.mkdir(mode=0o700, exist_ok=True)
        auth = ssh_dir / "authorized_keys"
        lines = read_lines(auth)
        if key not in lines:
            lines.append(key)
        write_lines(auth, lines)
        os.chown(ssh_dir, uid, gid)
        os.chmod(ssh_dir, 0o700)
        os.chown(auth, uid, gid)
        os.chmod(auth, 0o600)

    print("setup-user: %s uid=%d gid=%d home=%s" % (name, uid, gid, home))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
