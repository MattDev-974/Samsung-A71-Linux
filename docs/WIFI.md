# Wi-Fi WCN3990 — M9A

> **État v0.2.0 (2026-12-18) : non supporté, non activé.**
> `ath10k_snoc` est compilé, mais le nœud DT `wifi@18800000` reste
> `disabled` dans le DTB livré. Aucun firmware Samsung/Qualcomm n'est
> versionné dans le dépôt ni livré dans l'image. Le WiFi interne est hors
> périmètre de la v0.2.0 ; voir « M9D — décision ».

## Contrat matériel

```text
plateforme   18800000.wifi
compatible   qcom,wcn3990-wifi
DT status    disabled dans le DTB mainline livre
             (le DTB Android/stock le decrit "okay")
module       ath10k_snoc
vermagic     6.18.0-rc1-a71+ SMP preempt mod_unload aarch64
interface    non créée
```

Le DTB stock/Android active le nœud ; le DTS mainline du dépôt le laisse
`disabled`. L'expérience W1 (M9D) l'a activé localement : le pilote se lie,
mais reste bloqué faute de service QMI WLFW. Les clocks/resets/interconnects ne
sont pas exposés ; le pilote utilise des clocks optionnelles.

## Firmware exact

```text
lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin
lib/firmware/ath10k/WCN3990/hw1.0/board-2.bin
lib/firmware/ath10k/WCN3990/hw1.0/wlanmdsp.mbn
lib/firmware/ath10k/WCN3990/hw1.0/notice.txt_wlanmdsp
```

Provenance des fichiers génériques : paquet officiel
`linux-firmware-atheros 1:20260916-1`, source
`https://gitlab.com/kernel-firmware/linux-firmware`. Hash et tailles sont dans
`manifest.yaml`. Le `board-2.bin` officiel ne contient pas la calibration A71 :
le fichier A71 vient d'un dump du téléphone et n'est pas distribuable.

Ces fichiers ne sont **pas** versionnés dans ce dépôt et ne sont **pas** livrés
dans l'image. Ils restent un input local fourni par l'utilisateur (voir M9D).

`firmware-5.bin` est un blob WCN3990 de 60 octets avec en-tête `QCA-ATH10K`.
Aucun fichier de calibration A71 séparé n'est identifié ; `board-2.bin` est la
base board officielle. Ne pas substituer un board générique d'un autre appareil.

## Installation

```text
root:root, 0644
répertoires 0755
installation atomique + sync
sauvegarde /root/a71-backups/m9a/firmware-before
```

L'installation locale (expérience W1) se faisait sous
`work/rootfs/rootfs-functional/lib/firmware/ath10k/WCN3990/hw1.0/`, chemin
ignoré par git. Ces fichiers ne sont **pas** ajoutés à l'initramfs : le probe
ath10k arrive après le montage du rootfs.

## Runtime observé

```text
ath10k_snoc chargé et lié
phy80211 absent
wlan absent
rfkill vide
aucune requête firmware observée
aucun service QMI WCN3990 observé
aucune nouvelle faute SMMU
SSH ECM/RNDIS stable
```

Verdicts :

```text
wifi_kernel_support       pass
wifi_module_compatibility pass
wifi_device_tree          degraded
wifi_firmware_provenance  pass
wifi_firmware_install     pass
wifi_remoteproc           blocked
wifi_phy                  blocked
wifi_interface            blocked
wifi_rfkill               not_tested
wifi_runtime              blocked
```

## Userspace

`rfkill` déjà présent ; `iw` absent. Aucun `wpa_supplicant`, profil, SSID,
clé ou scan n'a été créé. Aucune interface n'a été mise UP.

## Décision v0.2.0 (choix A)

Le WiFi interne n'est pas supporté dans la v0.2.0. Le pilote et le DT sont
documentés, mais non activés ; aucun firmware n'est embarqué. Le chemin de
bring-up (modem + QRTR + rmtfs) est décrit en M9D comme travail futur.

## M9B — blocage QMI

```text
ath10k_snoc lié              oui
/sys/class/remoteproc        vide
ADSP/CDSP/MPSS DT            okay mais non liés
qcom_q6v5_pas                module présent, non chargé
firmware adsp/cdsp/modem     absent
QRTR endpoint                absent
QMI WLFW service             absent
phy80211 / wlan              absent
```

Premier événement manquant : service **QMI WLFW** (`WLFW_SERVICE_ID_V01`),
faute d’endpoint QRTR/remoteproc. `qcom_q6v5_pas` n’a pas été chargé : il
pilote des DSP critiques et les firmwares board-specific sont absents.
Aucun scan, aucune association, aucune modification DT/boot.

## M9C — analyse Android hors appareil

Le DTB Android `work/lin.dtb` décrit `qcom,icnss@18800000` avec
`qcom,wlan-msa-fixed-region` et `smp2p-wlan`; le DTB mainline décrit
`qcom,wcn3990-wifi` sans ICNSS. Le loader exact de `wlanmdsp.mbn` n’est pas
prouvé.

Identité locale : bootloader `A715FXXSBDXB1`, XEO, LineageOS 23.2. AP/CP/
baseband/build complets : **inconnus**. Aucun firmware stock n’est présent
dans le workspace.

`qcom_q6v5_pas` n’a pas été chargé : ADSP et CDSP seraient auto-démarrés,
MPSS enregistré sans auto-boot, et le nœud WLAN ne matche pas ce module.
M9D n’a pas été poursuivi à l’époque ; il a été rouvert le 2026-12-18 sous
forme d’expérience W1, sans firmware modem (voir ci-dessous).

## M9D — expérience W1 et décision v0.2.0

Image de test locale `a71-sd-W1-wifi.img` (non versionnée), construite avec :

- `&wifi` activé, rails `vreg_l9a_0p8`, `vreg_l1c_1p8`, `vreg_l2c_1p3`,
  `vreg_l10c_3p3`, `vreg_l11c_3p3`, variant `samsung_a71` ;
- `firmware-5.bin` officiel, `board-2.bin` reconstruit depuis le `bdwlan.bin`
  A71 et `wlanmdsp.mbn` A71, tous dans `work/` (ignorés par git).

Résultat sur appareil (2026-12-18) :

```text
ath10k_snoc lie a 18800000.wifi     oui
/sys/class/ieee80211                vide
wlan0                               absent
lignes ath10k dans dmesg            aucune (attente QMI, pas d'erreur)
adsp.mbn / cdsp.mbn                 absents
qca/crbtfw21.tlv                    absent
```

`ath10k_snoc_probe()` ne fait qu'enregistrer le client QMI ; il attend
l'événement `WLFW` avant d'appeler `ath10k_core_register()`. Sans firmware
modem/WLAN en execution, il n'y a ni `phy80211` ni `wlan0`. Le blocage n'est
donc pas dans le pilote WiFi mais dans le sous-système modem/WCN3990.

Prérequis pour reprendre plus tard :

1. firmware modem A71 fourni par l'utilisateur (`modem.mbn`/`NON-HLOS.bin`,
   `mba.mbn`), plus `adsp.mbn`/`cdsp.mbn` si nécessaires ;
2. pile QRTR/userspace (`rmtfs`, `pd-mapper`, `tqftpserv`) et démarrage MPSS ;
3. patch noyau versionné pour activer `&wifi` (le DTS amont est ignoré par git) ;
4. installation des firmwares par un script local, jamais dans le dépôt.

Décision : **choix A**. Le DTB livré garde `wifi@18800000` en `disabled`, aucun
firmware n'est ajouté à l'image, et la promotion v0.2.0 ne dépend pas du WiFi.
