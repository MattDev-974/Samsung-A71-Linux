# Données matérielles carte SD — SM7150 / SM-A715F

**Source :** DTS mainline au commit noyau épinglé
`5d80fcdbbb3fbf399d3db66b0f14497d11c9489a`, fichiers
`sm7150.dtsi`, `sm7150-samsung-a715f.dts`, `pm6150.dtsi`,
`pm6150l.dtsi`.
**Statut :** valeurs lues dans le DTS, **non mesurées sur appareil**.

## 1. Contrôleur SDHCI

```text
sdhc_2: mmc@8804000
  compatible = "qcom,sm7150-sdhci", "qcom,sdhci-msm-v5"
  reg        = <0x0 0x08804000 0x0 0x1000>
  interrupts = GIC_SPI 204 (hc_irq), GIC_SPI 222 (pwr_irq)
  bus-width  = 4
  qcom,dll-config = <0x0007642c>
  qcom,ddr-config = <0x80040868>
  iommus     = <&apps_smmu 0x2a0 0x0>
```

Le contrôleur est en **4 bits**. Le DTS ne donne pas directement la séquence
d'initialisation SDHCI v5 ; il faudra s'inspirer de `sdhci-msm.c` du noyau.

## 2. Horloges

```text
clocks = <&gcc GCC_SDCC2_AHB_CLK>,
         <&gcc GCC_SDCC2_APPS_CLK>,
         <&rpmhcc RPMH_CXO_CLK>;
clock-names = "iface", "core", "xo";
```

Le contrôleur de clocks GCC est à :

```text
gcc: clock-controller@100000
  reg = <0x0 0x00100000 0x0 0x1f0000>
  compatible = "qcom,sm7150-gcc"
```

Il faut activer `GCC_SDCC2_AHB_CLK` et `GCC_SDCC2_APPS_CLK`, et choisir une
fréquence de carte (400 kHz en identification, puis 50 MHz). Les offsets de
branche sont dans `drivers/clk/qcom/gcc-sm7150.c` du noyau ; ils ne sont pas
recopiés ici tant qu'ils ne sont pas vérifiés.

## 3. Alimentation de la carte

```text
vmmc-supply  = <&vreg_l9c_3p1>   /* PM6150L LDO9, 2.95–3.1 V */
vqmmc-supply = <&vreg_l6c_3p0>   /* PM6150L LDO6, 1.648–3.1 V */
```

Ces régulateurs sont des **RPMh regulators**, pas des registres PMIC directs.
Ils sont contrôlés via le bloc `apps_rsc` :

```text
apps_rsc: rsc@18200000
  reg = <0x0 0x18200000 0x0 0x10000>, ...
```

C'est le point le plus risqué de l'option C : un chargeur bare-metal doit soit
implémenter un client RPMh minimal, soit supposer que `sboot` a déjà laissé les
régulateurs allumés. Cette hypothèse n'est pas vérifiée.

## 4. Détection de carte et pinctrl

```text
cd-gpios = <&tlmm 69 GPIO_ACTIVE_HIGH>;
pinctrl-0 = <&sdc2_on>;
pinctrl-1 = <&sdc2_off>;
```

Le contrôleur TLMM est à :

```text
tlmm: pinctrl@3500000
  reg = <0x0 0x03500000 0x0 0x300000>,
        <0x0 0x03900000 0x0 0x300000>,
        <0x0 0x03d00000 0x0 0x300000>;
  reg-names = "west", "north", "south";
```

Fonctions des broches `sdc2_*` :

- `sdc2_clk` : bias-disable, drive-strength 16 ;
- `sdc2_cmd` : bias-pull-up, drive-strength 10 ;
- `sdc2_data` : bias-pull-up, drive-strength 10 ;
- `gpio69` : fonction GPIO, bias-pull-up, drive-strength 2.

Il faut donc aussi un minimum de pinctrl TLMM, ou vérifier que `sboot` a déjà
configuré ces broches.

## 5. Ce qui est encore inconnu

| Élément | Pourquoi c'est bloquant |
|---|---|
| protocole RPMh minimal | sans lui, `vmmc`/`vqmmc` peuvent rester éteints |
| offsets GCC SDCC2 | sans horloge, le contrôleur ne répond pas |
| offsets pinctrl sdc2 | sans pinctrl, Pas de clock/cmd/data |
| séquence SDHCI v5 + DLL | l'identification carte peut échouer |
| SMMU (`iommus`) | DMA peut nécessiter un bypass ou une config |
| carte détectée au boot | `gpio69`, ou polling si GPIO non câblé |

## 6. Conséquence sur le plan

L'option C n'est pas « ajouter un pilote SDHCI ». C'est un **bring-up de
plusieurs blocs** : RPMh, GCC, TLMM, SDHCI, carte SD. Chaque bloc peut bloquer
le suivant, et aucun n'est validable sans appareil.

L'option B (noyau Linux actuel + `kexec` du noyau SD) utilise déjà tous ces
pilotes, validés par le rootfs sur carte SD. Elle a donc une probabilité de
succès bien plus élevée pour obtenir « noyau sur SD ».

## 7. Premier test appareil recommandé (si on continue C)

Ne pas sauter dans Linux au premier essai. Construire une image de diagnostic
qui :

1. initialise `simplefb` et affiche `uniLoader-disk alive` ;
2. lit les registres SDHCI `VENDOR`, `SPEC`, `CAPABILITIES` et les affiche ;
3. s'arrête (boucle ou reboot), **sans charger de noyau**.

Si les registres se lisent, on ajoute les horloges. Si ce n'est pas le cas, il
faut d'abord RPMh/GCC. Chaque étape doit rester une image séparée, avec une
sauvegarde de `BOOT` prête à reflasher.
