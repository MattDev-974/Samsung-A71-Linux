#!/usr/bin/env python3
"""setup-wizard.py - assistant d'installation A71 proche de setup-alpine.

Le script tourne sur l'hote, monte la carte via install-disk.sh et applique
une configuration Alpine standard. Seules trois etapes sont specifiques A71 :
le reseau USB ECM, la console serie ACM et l'ecriture de l'image SD.
"""

from __future__ import annotations

import argparse
import getpass
import json
import os
import pwd
import re
import shlex
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
INSTALL_DISK = REPO / "scripts/internal/install-disk.sh"
MANIFEST = REPO / "out/a71-build.json"
DEFAULT_IMAGE = REPO / "work/sdcard/a71-sd.img"
DEFAULT_KEY_NAMES = ("id_ed25519.pub", "id_rsa.pub")


def say(message: str) -> None:
    print("setup: %s" % message, file=sys.stderr)


def die(message: str, code: int = 2) -> "NoReturn":
    print("setup: %s" % message, file=sys.stderr)
    raise SystemExit(code)


def ask(prompt: str, default: str | None = None, secret: bool = False,
        allow_empty: bool = False) -> str:
    suffix = " [%s]" % default if default is not None else ""
    while True:
        if secret:
            value = getpass.getpass("%s%s : " % (prompt, suffix))
        else:
            value = input("%s%s : " % (prompt, suffix))
        if not value and default is not None:
            value = str(default)
        if not value and not allow_empty:
            print("  valeur obligatoire", file=sys.stderr)
            continue
        return value


def ask_yes_no(prompt: str, default: bool = True) -> bool:
    hint = "O/n" if default else "o/N"
    while True:
        value = input("%s [%s] : " % (prompt, hint)).strip().lower()
        if not value:
            return default
        if value in ("o", "oui", "y", "yes"):
            return True
        if value in ("n", "non", "no"):
            return False
        print("  reponse attendue : oui ou non", file=sys.stderr)


def ask_choice(prompt: str, choices: list[str], default: int = 1) -> str:
    for idx, choice in enumerate(choices, 1):
        print("  %d) %s" % (idx, choice), file=sys.stderr)
    while True:
        value = input("%s [%d] : " % (prompt, default)).strip()
        if not value:
            return choices[default - 1]
        if value.isdigit() and 1 <= int(value) <= len(choices):
            return choices[int(value) - 1]
        print("  choix invalide", file=sys.stderr)


def ask_password(prompt: str) -> str:
    while True:
        first = getpass.getpass("%s : " % prompt)
        if not first:
            print("  mot de passe vide refuse", file=sys.stderr)
            continue
        second = getpass.getpass("Confirmation : ")
        if first != second:
            print("  les mots de passe ne correspondent pas", file=sys.stderr)
            continue
        return first


def valid_hostname(value: str) -> str | None:
    if not re.fullmatch(r"[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?", value):
        return "nom d'hote invalide"
    return None


def valid_ipv4_cidr(value: str) -> str | None:
    match = re.fullmatch(r"(\d{1,3}(?:\.\d{1,3}){3})/(\d{1,2})", value)
    if not match:
        return "adresse attendue : 172.16.42.1/24"
    addr, prefix = match.group(1), int(match.group(2))
    if prefix < 1 or prefix > 32:
        return "prefixe CIDR invalide"
    for part in addr.split("."):
        if int(part) > 255:
            return "adresse IPv4 invalide"
    return None


def valid_port(value: str) -> str | None:
    if not value.isdigit() or not (1 <= int(value) <= 65535):
        return "port invalide"
    return None


def valid_timezone(value: str) -> str | None:
    if not (Path("/usr/share/zoneinfo") / value).is_file():
        return "fuseau inconnu : %s" % value
    return None


def ask_valid(prompt: str, default: str, validator) -> str:
    while True:
        value = ask(prompt, default)
        error = validator(value)
        if not error:
            return value
        print("  %s" % error, file=sys.stderr)


def default_key() -> str:
    user = os.environ.get("SUDO_USER")
    if user and user != "root":
        try:
            home = Path(pwd.getpwnam(user).pw_dir)
        except KeyError:
            home = Path.home()
    else:
        home = Path.home()
    for name in DEFAULT_KEY_NAMES:
        candidate = home / ".ssh" / name
        if candidate.is_file():
            return str(candidate)
    return ""


def write_secret(value: str, cleanup: list[Path]) -> Path:
    fd, path = tempfile.mkstemp(prefix="a71-secret-", dir="/tmp")
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(value + "\n")
    result = Path(path)
    cleanup.append(result)
    return result


def load_manifest() -> dict:
    if not MANIFEST.is_file():
        die("manifeste absent : lance ./build.sh all")
    try:
        return json.loads(MANIFEST.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        die("manifeste illisible : %s" % MANIFEST)


def image_info(manifest: dict) -> tuple[Path, str | None]:
    artifact = manifest.get("artifacts", {}).get("sd_image", {})
    rel = artifact.get("path")
    expected = artifact.get("sha256")
    if not rel:
        die("manifeste sans image SD : lance ./build.sh all")
    image = REPO / rel
    if not image.is_file():
        die("image absente : %s (lance ./build.sh all)" % image)
    if expected:
        import hashlib
        digest = hashlib.sha256()
        with image.open("rb") as fh:
            for block in iter(lambda: fh.read(1024 * 1024), b""):
                digest.update(block)
        if digest.hexdigest() != expected:
            die("image differente du manifeste : %s" % image)
    return image, expected


def detect_disks() -> list[tuple[str, str]]:
    try:
        out = subprocess.check_output(
            ["lsblk", "-dn", "-P", "-o", "NAME,RM,TRAN,SIZE,MODEL"],
            text=True, stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.SubprocessError):
        return []
    disks = []
    for line in out.splitlines():
        try:
            fields = dict(part.split("=", 1) for part in shlex.split(line))
        except ValueError:
            continue
        if fields.get("RM") != "1":
            continue
        name = fields.get("NAME", "")
        if not name:
            continue
        model = fields.get("MODEL", "").strip()
        size = fields.get("SIZE", "")
        tran = fields.get("TRAN", "")
        disks.append(("/dev/%s" % name, "%s %s %s" % (size, tran, model)))
    return disks


def pick_device() -> str:
    disks = detect_disks()
    if disks:
        print("Cartes/disques amovibles :", file=sys.stderr)
        for idx, (dev, desc) in enumerate(disks, 1):
            print("  %d) %s  %s" % (idx, dev, desc), file=sys.stderr)
        default = 1
        value = input("Choix [%d] : " % default).strip()
        if not value:
            return disks[default - 1][0]
        if value.isdigit() and 1 <= int(value) <= len(disks):
            return disks[int(value) - 1][0]
        die("choix invalide")
    return ask("Chemin de la carte SD", "/dev/sdX")


def ask_key() -> str:
    auto = default_key()
    choice = ask_choice(
        "Cle SSH publique (1 auto, 2 fichier, 3 aucune)",
        ["auto", "fichier", "aucune"], 1,
    )
    if choice == "aucune":
        return ""
    if choice == "auto":
        if auto:
            say("cle SSH : %s" % auto)
            return auto
        say("aucune cle automatique trouvee")
    while True:
        path = ask("Fichier de cle publique")
        if Path(path).is_file():
            return path
        print("  fichier absent", file=sys.stderr)


def answers_text(values: dict) -> str:
    interfaces = """auto lo
iface lo inet loopback

auto usb0
iface usb0 inet static
    address %s
""" % values["usb0"].split("/")[0]
    return """# Reponses generees par setup.sh (sans secret)
KEYMAPOPTS=\"%s\"
HOSTNAMEOPTS=\"-n %s\"
INTERFACESOPTS=\"%s\"
DNSOPTS=\"%s\"
TIMEZONEOPTS=\"%s\"
PROXYOPTS=\"none\"
APKREPOSOPTS=\"-1\"
USEROPTS=\"%s\"
SSHDOPTS=\"%s\"
NTPOPTS=\"%s\"
DISKOPTS=\"none\"
A71USBOPTS=\"-e %s -a %s -d %s -i %s\"
A71SERIALOPTS=\"-e %s -b %s\"
A71BOOTOPTS=\"-w yes -x %s -f no -b none\"
""" % (
        values["keymap"], values["hostname"], interfaces.replace('"', '\\"'),
        values["dns"], values["timezone"],
        ("-a -u -g %s %s" % (values["user_groups"], values["user"]))
        if values["user"] else "none",
        values["ssh_server"], "chrony" if values["ntp"] else "none",
        "yes" if values["usb"] else "no", values["usb0"],
        "yes" if values["dhcp"] else "no", "yes" if values["internet"] else "no",
        "yes" if values["serial"] else "no", values["baud"],
        "yes" if values["expand"] else "no",
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plan", action="store_true",
                        help="afficher les operations, ne rien ecrire")
    args = parser.parse_args()

    if not args.plan and os.geteuid() != 0:
        die("root requis : sudo ./setup.sh")

    manifest = load_manifest()
    image, _ = image_info(manifest)

    print("", file=sys.stderr)
    print("=== Installation A71 - setup Alpine ===", file=sys.stderr)
    print("Image : %s" % image, file=sys.stderr)

    device = pick_device()
    keymap = ask("Keymap console", "us")
    hostname = ask_valid("Nom d'hote", "a71", valid_hostname)
    usb = ask_yes_no("Reseau USB ECM (usb0)", True)
    if usb:
        usb0 = ask_valid("Adresse usb0", "172.16.42.1/24", valid_ipv4_cidr)
        dhcp = ask_yes_no("Serveur DHCP dnsmasq pour le PC", True)
        internet = ask_yes_no("Partage Internet via le PC", True)
    else:
        usb0, dhcp, internet = "172.16.42.1/24", False, False
    dns = ask("Serveur(s) DNS", "1.1.1.1 9.9.9.9")
    root_password = ask_password("Mot de passe root")
    timezone = ask_valid("Fuseau horaire", "UTC", valid_timezone)
    ntp = ask_yes_no("NTP chrony", True)

    create_user = ask_yes_no("Creer un utilisateur", True)
    user = ""
    user_groups = "wheel"
    user_password = ""
    if create_user:
        while True:
            user = ask("Nom d'utilisateur", "a71")
            if re.fullmatch(r"[a-z_][a-z0-9_-]*", user):
                break
            print("  nom invalide", file=sys.stderr)
        user_groups = ask("Groupes", "wheel")
        user_password = ask_password("Mot de passe utilisateur")

    ssh = ask_choice("Serveur SSH", ["openssh", "none"], 1)
    ssh_port = "22"
    ssh_root = "key"
    ssh_password_auth = False
    ssh_key = ""
    if ssh == "openssh":
        ssh_port = ask_valid("Port SSH", "22", valid_port)
        ssh_root = ask_choice(
            "Connexion root SSH (1 cle, 2 interdite, 3 mot de passe)",
            ["key", "no", "yes"], 1,
        )
        ssh_password_auth = ask_yes_no("Autoriser SSH par mot de passe", False)
        ssh_key = ask_key()

    serial = ask_yes_no("Console serie ACM (ttyGS0)", True)
    baud = ask_valid("Debit serie", "115200",
                     lambda v: None if v.isdigit() and int(v) >= 1200
                     else "debit invalide")
    expand = ask_yes_no("Etendre A71ROOT a toute la carte", True)

    force_no_access = False
    if not serial and ssh == "none":
        print("ATTENTION : ni serie ni SSH, aucun acces apres installation.",
              file=sys.stderr)
        if not ask_yes_no("Continuer quand meme", False):
            die("installation annulee")
        force_no_access = True
    if not usb and ssh == "openssh":
        print("ATTENTION : SSH est active mais le reseau USB est desactive.",
              file=sys.stderr)
        if not ask_yes_no("Continuer", False):
            die("installation annulee")
    if ssh == "openssh" and ssh_root == "no" and not user:
        print("ATTENTION : root SSH interdit et aucun utilisateur cree.",
              file=sys.stderr)

    print("", file=sys.stderr)
    print("=== Resume ===", file=sys.stderr)
    print("  carte        : %s" % device, file=sys.stderr)
    print("  image        : %s" % image, file=sys.stderr)
    print("  hostname     : %s" % hostname, file=sys.stderr)
    print("  timezone     : %s" % timezone, file=sys.stderr)
    print("  usb0         : %s" % (usb0 if usb else "desactive"), file=sys.stderr)
    print("  serie ACM    : %s" % ("oui (%s)" % baud if serial else "non"),
          file=sys.stderr)
    print("  SSH          : %s" % (ssh if ssh == "openssh" else "desactive"),
          file=sys.stderr)
    if ssh == "openssh":
        print("  SSH port     : %s" % ssh_port, file=sys.stderr)
        print("  root SSH     : %s" % ssh_root, file=sys.stderr)
        print("  SSH mot de passe : %s" % ("oui" if ssh_password_auth else "non"),
              file=sys.stderr)
        print("  cle SSH      : %s" % (ssh_key or "aucune"), file=sys.stderr)
    print("  utilisateur  : %s" % (user or "aucun"), file=sys.stderr)
    print("  etendre      : %s" % ("oui" if expand else "non"), file=sys.stderr)
    if args.plan:
        print("  mode         : PLAN (aucune ecriture)", file=sys.stderr)
    if not ask_yes_no("Appliquer", False):
        die("installation annulee")

    cleanup: list[Path] = []
    root_pw_file = write_secret(root_password, cleanup)
    user_pw_file = write_secret(user_password, cleanup) if user else None

    cmd = [
        str(INSTALL_DISK),
        "--device", device,
        "--image", str(image),
        "--hostname", hostname,
        "--keymap", keymap,
        "--timezone", timezone,
        "--dns", dns,
        "--ntp", "yes" if ntp else "no",
        "--usb-net", "yes" if usb else "no",
        "--usb-internet", "yes" if internet else "no",
        "--usb0-addr", usb0,
        "--serial-console", "yes" if serial else "no",
        "--serial-baud", baud,
        "--ssh-server", ssh,
        "--ssh-port", ssh_port,
        "--ssh-root-login", ssh_root,
        "--root-password-file", str(root_pw_file),
        "--yes",
    ]
    if ssh == "openssh":
        if ssh_password_auth:
            cmd.append("--password-auth")
        if ssh_key:
            cmd += ["--ssh-key", ssh_key]
    if user:
        cmd += ["--user", user, "--user-groups", user_groups,
                "--user-password-file", str(user_pw_file)]
    if not expand:
        cmd.append("--no-expand")
    if force_no_access:
        cmd.append("--force-no-access")
    if args.plan:
        cmd.append("--dry-run")

    try:
        proc = subprocess.run(cmd, check=False)
    finally:
        for path in cleanup:
            try:
                path.unlink()
            except OSError:
                pass

    if proc.returncode != 0:
        die("install-disk a echoue (code %d)" % proc.returncode, proc.returncode)

    answers = {
        "keymap": keymap,
        "hostname": hostname,
        "usb": usb,
        "usb0": usb0,
        "dhcp": dhcp,
        "internet": internet,
        "dns": dns,
        "timezone": timezone,
        "ntp": ntp,
        "user": user,
        "user_groups": user_groups,
        "ssh_server": ssh,
        "serial": serial,
        "baud": baud,
        "expand": expand,
    }
    answers_path = REPO / "out/a71-answers.conf"
    answers_path.parent.mkdir(parents=True, exist_ok=True)
    answers_path.write_text(answers_text(answers), encoding="utf-8")
    say("reponses enregistrees : %s" % answers_path)
    say("pour flasher U-Boot : sudo ./flash-uboot.sh --boot-backup FILE")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
