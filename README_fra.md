<p align="center">
  <img src="images/SYNWAVE_BANNER.svg" alt="SYNWAVE-FPGA banner" width="100%">
</p>

# SYNWAVE-FPGA

<p align="center">
  <a href="README.md">English</a> |
  <a href="README_spa.md">Español</a> |
  <a href="README_deu.md">Deutsch</a> |
  <b>Français</b> |
  <a href="README_ita.md">Italiano</a> |
  <a href="README_jpn.md">日本語</a> |
  <a href="README_zho.md">简体中文</a> |
  <a href="README_por.md">Português</a>
</p>

**La conception FPGA : la partie temps réel du trajet du signal et ses protections matérielles.**

<p align="center">
  <img src="https://img.shields.io/badge/License-CERN--OHL--S%202.0-D90429.svg" alt="CERN-OHL-S-2.0">
  <img src="https://img.shields.io/badge/Language-SystemVerilog-5E656E.svg" alt="Language: SystemVerilog">
  <img src="https://img.shields.io/badge/Version-0.0.1-D90429.svg" alt="Version: 0.0.1">
  <img src="https://img.shields.io/badge/Maturity-scaffolding-0B0B0D.svg" alt="Maturity: scaffolding">
</p>

---

**État réel:** Ce dépôt est une ossature. Rien n'est implémenté au-delà de ce qui est indiqué ci-dessous, et rien n'a fonctionné sur du matériel SYNWAVE réel.

---

## 📋 En un coup d'œil

| | |
|---|---|
| Version | `0.0.1` |
| Maturité | Ossature |
| Technologies | SystemVerilog |
| Cible | FPGA de classe Artix-7 |
| Licence | CERN-OHL-S-2.0 |

## 📡 De quoi il s'agit

La conception FPGA : la partie temps réel du trajet du signal et ses protections matérielles.

SYNWAVE est un projet d'émetteur-excitateur numérique FM (87-108 MHz) et DAB (174-230 MHz) avec une sortie RF bas niveau pour amplificateurs externes. Ce sont des objectifs de conception, non des mesures.

## 🧩 Architecture

<p align="center">
  <img src="images/architecture.svg" alt="Architecture" width="100%">
</p>

Elle reçoit des registres de SYNWAVE-CONTROL. Il n'y a ni contraintes de broches ni bitstreams, et la faisabilité des liaisons choisies n'est pas démontrée.

## 🔧 Ce qui existe aujourd'hui

Un garde d'émission en SystemVerilog désactivé après réinitialisation, avec un banc d'essai exécuté en simulation.

## 📊 État du projet

| Élément | État |
|---|---|
| Ossature, tests et CI | 🟡 |
| Fonctions | 💡 |
| Validation sur matériel réel | 🔴 |

🟡 commencé, 💡 prévu, 🔴 non fait.

## 📂 Structure du dépôt

```text
SYNWAVE-FPGA/
├── .github/
│       # Flux de travail et modèles
├── constraints/
│       # Contraintes (aucune pour l'instant)
├── docs/
│       # Documentation et sources des figures
├── images/
│       # Bannière, icône et figures
├── rtl/
│       # Description matérielle
├── tb/
│       # Bancs d'essai
├── tools/
│       # Outils et validateur du dépôt
├── README.md, README_deu.md, README_fra.md, README_ita.md
│   README_jpn.md, README_por.md, README_spa.md, README_zho.md
│       # Ce document en huit langues
├── CODE_OF_CONDUCT.md, CONTRIBUTING.md, SECURITY.md
│   SUPPORT.md
│       # Contribution, conduite, sécurité et assistance
├── .gitattributes, .gitignore
│       # Réglages Git
├── build-test.bat, build-test.sh, build.bat, build.sh
│   test.bat, test.sh
│       # Lanceurs de compilation, test et exécution
├── CHANGELOG.md
│       # Historique des changements
├── LICENSE
│       # Texte de la licence
└── synwave.project.json
        # Manifeste du projet
```

<p align="center">
  <img src="images/repository-structure.svg" alt="Structure du dépôt" width="100%">
</p>

## 🚀 Prise en main

Vérifiez le dépôt, puis compilez et testez. Les compilations s'exécutent aussi sur GitHub Actions.

```bash
python tools/synwave_ci_validate.py
iverilog -g2012 -Wall -o tx_guard_tb.vvp rtl/synwave_tx_guard.sv tb/synwave_tx_guard_tb.sv
vvp -N tx_guard_tb.vvp
```

## 🛡️ Sécurité

Rien n'émet par défaut. L'armement est distinct de la configuration, l'inhibition RF matérielle indépendante a le dernier mot, et une valeur périmée ou absente est inconnue, jamais valide. Émettre exige une autorisation dans la plupart des pays.

## 🔗 Dépôts liés

[SYNWAVE-CORE](https://github.com/JuanenRac/SYNWAVE-CORE), [SYNWAVE-DOCS](https://github.com/JuanenRac/SYNWAVE-DOCS), [SYNWAVE-SERVER](https://github.com/JuanenRac/SYNWAVE-SERVER), [SYNWAVE-STUDIO](https://github.com/JuanenRac/SYNWAVE-STUDIO), [SYNWAVE-HMI](https://github.com/JuanenRac/SYNWAVE-HMI), [SYNWAVE-ANDROID](https://github.com/JuanenRac/SYNWAVE-ANDROID), [SYNWAVE-WATCH-ANDROID](https://github.com/JuanenRac/SYNWAVE-WATCH-ANDROID), [SYNWAVE-MEDIA](https://github.com/JuanenRac/SYNWAVE-MEDIA), [SYNWAVE-ENCODER](https://github.com/JuanenRac/SYNWAVE-ENCODER), [SYNWAVE-MUX](https://github.com/JuanenRac/SYNWAVE-MUX), [SYNWAVE-BROADCAST](https://github.com/JuanenRac/SYNWAVE-BROADCAST), [SYNWAVE-CONTROL](https://github.com/JuanenRac/SYNWAVE-CONTROL), [SYNWAVE-RF](https://github.com/JuanenRac/SYNWAVE-RF), [SYNWAVE-RF-ANALYZER](https://github.com/JuanenRac/SYNWAVE-RF-ANALYZER), [SYNWAVE-HARDWARE](https://github.com/JuanenRac/SYNWAVE-HARDWARE), [SYNWAVE-PA](https://github.com/JuanenRac/SYNWAVE-PA), [SYNWAVE-POWER](https://github.com/JuanenRac/SYNWAVE-POWER), [SYNWAVE-FIRMWARE](https://github.com/JuanenRac/SYNWAVE-FIRMWARE), [SYNWAVE-OS](https://github.com/JuanenRac/SYNWAVE-OS), [SYNWAVE-INFRA](https://github.com/JuanenRac/SYNWAVE-INFRA), [SYNWAVE-TOOLS](https://github.com/JuanenRac/SYNWAVE-TOOLS), [SYNWAVE-TEST](https://github.com/JuanenRac/SYNWAVE-TEST), [SYNWAVE-SDK](https://github.com/JuanenRac/SYNWAVE-SDK), [SYNWAVE-UPDATER](https://github.com/JuanenRac/SYNWAVE-UPDATER)

## 📄 Licence

Voir [LICENSE](LICENSE) (CERN-OHL-S-2.0).
