<!-- =============================================================================
SYNWAVE-FPGA
Copyright (C) JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
CERN-OHL-S-2.0 - see LICENSE
============================================================================= -->

<p align="center">
  <img src="images/SYNWAVE_BANNER.svg" alt="SYNWAVE-FPGA banner" width="100%">
</p>

# SYNWAVE-FPGA

<p align="center">
  <a href="README.md">English</a> |
  <a href="README_spa.md">Español</a> |
  <a href="README_deu.md">Deutsch</a> |
  <a href="README_fra.md">Français</a> |
  <a href="README_ita.md">Italiano</a> |
  <a href="README_jpn.md">日本語</a> |
  <b>简体中文</b> |
  <a href="README_por.md">Português</a>
</p>

**FPGA 设计：信号通路的实时部分及其硬件保护。**

<p align="center">
  <img src="https://img.shields.io/badge/License-CERN--OHL--S%202.0-D90429.svg" alt="CERN-OHL-S-2.0">
  <img src="https://img.shields.io/badge/Language-SystemVerilog-5E656E.svg" alt="Language: SystemVerilog">
  <img src="https://img.shields.io/badge/Version-0.0.3-D90429.svg" alt="Version: 0.0.3">
  <img src="https://img.shields.io/badge/Maturity-scaffolding-0B0B0D.svg" alt="Maturity: scaffolding">
</p>

---

**真实状态:** 本仓库处于初期阶段。仅实现了下列内容，也未在任何 SYNWAVE 实体硬件上运行过。

---

## 📋 概览

| | |
|---|---|
| 版本 | `0.0.3` |
| 成熟度 | 初期阶段 |
| 技术栈 | SystemVerilog |
| 目标环境 | Artix-7 级 FPGA |
| 许可证 | CERN-OHL-S-2.0 |
| 测试 | 29 (`iverilog`, `unittest`) |

## 📡 项目简介

FPGA 设计：信号通路的实时部分及其硬件保护。

SYNWAVE 是一个数字 FM（87-108 MHz）与 DAB（174-230 MHz）发射机/激励器项目，提供用于外部功放的低电平射频输出。以上为设计目标，并非实测数据。

## 🧩 架构

<p align="center">
  <img src="images/architecture.svg" alt="架构" width="100%">
</p>

它从 SYNWAVE-CONTROL 接收寄存器配置。目前没有引脚约束和比特流，所选链路的可行性尚未得到证明。

### FM/MPX：仅作参考测试台

本 FPGA 设计中的 FM/MPX 链路仅是仿真中的参考测试台。在设备中，FM/MPX 由软件实现（SYNWAVE-ENCODER 和 SYNWAVE-MUX）；该逻辑不属于设备的信号通路。

## 🔧 当前内容

一个复位后处于关闭状态的 SystemVerilog 发射保护模块，附带在仿真中运行的测试平台。另有首个 FM 链路（预加重、带导频的立体声复合、RDS 注入、带可选音频限幅器的频偏限制，以及复基带 FM 调制器）和 DAB 模式 I 的 OFDM 调制器。两者都与计算机上的模型比对，且仅存在于仿真中：未综合、未做时序分析、未接到发射保护模块，也没有引脚。另有静音检查、只读寄存器组、外部基准测量和保持保护。发射保护会锁存，仅使能待发并不打开输出。以上均仅在仿真中。还仿真了用于单频网的帧释放模块，未接入发射保护。同样在仿真中的还有总线复位无法清除的安全故障锁存器、用于主机链路的帧邮箱以及带时限的 DMA 读取器，尚未合并到同一个顶层。另外还仿真了从 ETI(NI) 或字节到 I/Q 的 DAB 模式 I 链路：信道编码（均等与非均等差错保护）、时间交织和帧组装，不含 TII，也没有向转换器采样率的插值。同样仿真的还有带增益、斜坡和静音的载波合成、较小型号的并行输出、JESD204B 的传输层和链路层（未与转换器或厂商 IP 核比对）以及数字电平上限。载波合成和电平上限已与发射保护、故障锁存以及对主机心跳和采样时钟的监视一起接入发射门控（`rtl/synwave_rf_gate.sv`）：没有发射许可或超过上限时，采样值为零。该门控尚未接到输出端；见 `docs/REGISTER_MAP.md` 的“Emission gate”。

## 📊 项目状态

| 项目 | 状态 |
|---|---|
| 结构、测试与 CI | 🟡 |
| 功能 | 🟡 |
| 实体硬件验证 | 🔴 |

🟡 已开始，💡 计划中，🔴 未进行。

## 📂 仓库结构

```text
SYNWAVE-FPGA/
├── .github/
│       # 工作流与模板
├── constraints/
│       # 约束（暂无）
├── docs/
│       # 文档与插图来源
├── images/
│       # 横幅、图标和插图
├── rtl/
│       # 硬件描述
├── tb/
│       # 测试平台
├── tools/
│       # 仓库工具与校验器
├── README.md, README_deu.md, README_fra.md, README_ita.md
│   README_jpn.md, README_por.md, README_spa.md, README_zho.md
│       # 本文档的八种语言版本
├── CODE_OF_CONDUCT.md, CONTRIBUTING.md, SECURITY.md
│   SUPPORT.md
│       # 贡献、行为准则、安全与支持
├── .gitattributes, .gitignore
│       # Git 设置
├── build-test.bat, build-test.sh, build.bat, build.sh
│   test.bat, test.sh
│       # 构建、测试和运行脚本
├── CHANGELOG.md
│       # 变更记录
├── LICENSE
│       # 许可证全文
└── synwave.project.json
        # 项目清单
```

<p align="center">
  <img src="images/repository-structure.svg" alt="仓库结构" width="100%">
</p>

## 🚀 快速开始

先校验仓库，再构建和测试。构建也会在 GitHub Actions 中运行。

```bash
python tools/synwave_ci_validate.py
iverilog -g2012 -Wall -o tx_guard_tb.vvp rtl/synwave_tx_guard.sv tb/synwave_tx_guard_tb.sv
iverilog -g2012 -Wall -o status_regs_tb.vvp rtl/synwave_ref_meter.sv rtl/synwave_status_regs.sv tb/synwave_status_regs_tb.sv
iverilog -g2012 -Wall -o mute_check_tb.vvp rtl/synwave_mute_check.sv tb/synwave_mute_check_tb.sv
iverilog -g2012 -Wall -o swctrl_regs_tb.vvp rtl/synwave_swctrl_regs.sv tb/synwave_swctrl_regs_tb.sv
iverilog -g2012 -Wall -o holdover_guard_tb.vvp rtl/synwave_holdover_guard.sv tb/synwave_holdover_guard_tb.sv
vvp -N tx_guard_tb.vvp
vvp -N status_regs_tb.vvp
vvp -N mute_check_tb.vvp
vvp -N swctrl_regs_tb.vvp
vvp -N holdover_guard_tb.vvp
```

## 🛡️ 安全

默认不发射任何信号。解除保险与配置相互独立，独立的硬件射频禁止具有最终决定权；过期或缺失的数据视为未知，绝不视为正常。在大多数国家，发射需要许可证。

## 🔗 相关仓库

**SYNWAVE** 由相互独立的仓库组成。每个仓库有自己的版本、测试和 README，完整列表如下：

* **[SYNWAVE-CORE](https://github.com/JuanenRac/SYNWAVE-CORE)** - SYNWAVE 的共享模型：其他仓库所依赖的契约和定义。
* **[SYNWAVE-DOCS](https://github.com/JuanenRac/SYNWAVE-DOCS)** - SYNWAVE 的公开文档，以及绘制品牌图形并生成所有仓库 README 的工具。
* **[SYNWAVE-SERVER](https://github.com/JuanenRac/SYNWAVE-SERVER)** - SYNWAVE 的服务器：客户端获取 API、状态和编排功能的唯一入口。
* **[SYNWAVE-STUDIO](https://github.com/JuanenRac/SYNWAVE-STUDIO)** - 用于在电脑上配置和操作 SYNWAVE 的 Web 应用。
* **[SYNWAVE-HMI](https://github.com/JuanenRac/SYNWAVE-HMI)** - 设备的本地控制台，运行在 ESP32-P4 触摸屏上。
* **[SYNWAVE-ANDROID](https://github.com/JuanenRac/SYNWAVE-ANDROID)** - 用手机或平板监控和控制 SYNWAVE 的 Android 应用。
* **[SYNWAVE-IOS](https://github.com/JuanenRac/SYNWAVE-IOS)** - 用于监控和控制 SYNWAVE 的 iPhone 应用，移植自 Android 版。
* **[SYNWAVE-WATCH-ANDROID](https://github.com/JuanenRac/SYNWAVE-WATCH-ANDROID)** - 在手腕上查看警报和简要状态的 Wear OS 应用。
* **[SYNWAVE-MEDIA](https://github.com/JuanenRac/SYNWAVE-MEDIA)** - 媒体接入：编码之前的信号源、缓冲、重采样和元数据。
* **[SYNWAVE-ENCODER](https://github.com/JuanenRac/SYNWAVE-ENCODER)** - SYNWAVE 项目自主开发的编码引擎。
* **[SYNWAVE-MUX](https://github.com/JuanenRac/SYNWAVE-MUX)** - 按广播标准进行复用，面向 FM 和 DAB。
* **[SYNWAVE-BROADCAST](https://github.com/JuanenRac/SYNWAVE-BROADCAST)** - 播出业务的排期与协调：配置档、连续性和故障切换。
* **[SYNWAVE-CONTROL](https://github.com/JuanenRac/SYNWAVE-CONTROL)** - 服务与硬件之间的边界：抽象层、驱动和监督。
* **SYNWAVE-FPGA** (本仓库) - FPGA 设计：信号通路的实时部分及其硬件保护。
* **[SYNWAVE-RF](https://github.com/JuanenRac/SYNWAVE-RF)** - 射频控制：配置档、发射许可、校准数据和遥测。
* **[SYNWAVE-RF-ANALYZER](https://github.com/JuanenRac/SYNWAVE-RF-ANALYZER)** - 对从输出信号耦合出的采样进行采集和测量。
* **[SYNWAVE-HARDWARE](https://github.com/JuanenRac/SYNWAVE-HARDWARE)** - 载板设计文件：转换器、时钟、低电平射频和联锁。
* **[SYNWAVE-PA](https://github.com/JuanenRac/SYNWAVE-PA)** - FM 与 DAB 独立功放级及其滤波和散热的设计。
* **[SYNWAVE-POWER](https://github.com/JuanenRac/SYNWAVE-POWER)** - 电源、直流配电、保护和上电时序的设计。
* **[SYNWAVE-FIRMWARE](https://github.com/JuanenRac/SYNWAVE-FIRMWARE)** - 模块内控制器的固件：功放模块、电源和辅助监督器。
* **[SYNWAVE-OS](https://github.com/JuanenRac/SYNWAVE-OS)** - 计算模块的 Linux 镜像，包含服务、更新和恢复功能。
* **[SYNWAVE-INFRA](https://github.com/JuanenRac/SYNWAVE-INFRA)** - 交付：打包、签名、组件清单、部署和回滚。
* **[SYNWAVE-TOOLS](https://github.com/JuanenRac/SYNWAVE-TOOLS)** - 开发工具：校验器、诊断、日志分析和实验室辅助工具。
* **[SYNWAVE-TEST](https://github.com/JuanenRac/SYNWAVE-TEST)** - 面向整个生态系统的模拟器、一致性向量和测试台。
* **[SYNWAVE-SDK](https://github.com/JuanenRac/SYNWAVE-SDK)** - 供调用 SYNWAVE 公共 API 的程序使用的客户端库。
* **[SYNWAVE-UPDATER](https://github.com/JuanenRac/SYNWAVE-UPDATER)** - 在计算机上逐个查找、安装和更新 SYNWAVE 仓库，可使用命令行或支持八种语言的窗口。

## 👤 作者

**JuanenRac (Electro Hobby 3D)** · electrohobby3d@gmail.com

## 📄 许可证

参见 [LICENSE](LICENSE) (CERN-OHL-S-2.0).
