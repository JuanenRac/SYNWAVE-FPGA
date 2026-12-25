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
  <b>日本語</b> |
  <a href="README_zho.md">简体中文</a> |
  <a href="README_por.md">Português</a>
</p>

**FPGA 設計。信号経路のリアルタイム部分とハードウェア保護を担当します。**

<p align="center">
  <img src="https://img.shields.io/badge/License-CERN--OHL--S%202.0-D90429.svg" alt="CERN-OHL-S-2.0">
  <img src="https://img.shields.io/badge/Language-SystemVerilog-5E656E.svg" alt="Language: SystemVerilog">
  <img src="https://img.shields.io/badge/Version-0.0.3-D90429.svg" alt="Version: 0.0.3">
  <img src="https://img.shields.io/badge/Maturity-scaffolding-0B0B0D.svg" alt="Maturity: scaffolding">
</p>

---

**現状の正直な説明:** このリポジトリは初期段階です。実装されているのは以下に挙げる内容だけで、SYNWAVE の実機で動かしたものもありません。

---

## 📋 概要

| | |
|---|---|
| バージョン | `0.0.3` |
| 成熟度 | 初期段階 |
| 技術構成 | SystemVerilog |
| 対象 | Artix-7 クラスの FPGA |
| ライセンス | CERN-OHL-S-2.0 |
| テスト | 29 (`iverilog`, `unittest`) |

## 📡 これは何か

FPGA 設計。信号経路のリアルタイム部分とハードウェア保護を担当します。

SYNWAVE は、外部増幅器向けの小信号 RF 出力を持つデジタル FM（87-108 MHz）と DAB（174-230 MHz）の送信機・励振器のプロジェクトです。数値は設計目標であり、実測値ではありません。

## 🧩 アーキテクチャ

<p align="center">
  <img src="images/architecture.svg" alt="アーキテクチャ" width="100%">
</p>

SYNWAVE-CONTROL からレジスタを受け取ります。ピン制約もビットストリームもなく、選定したリンクの実現性は未実証です。

### FM/MPX：参照用ベンチのみ

この FPGA 設計の FM/MPX 系統は、シミュレーション上の参照用ベンチにすぎません。機器では FM/MPX をソフトウェア（SYNWAVE-ENCODER と SYNWAVE-MUX）で処理し、このロジックは機器の信号経路には含まれません。

## 🔧 現時点の内容

リセット後はオフになる SystemVerilog の送信ガードと、シミュレーションで動くテストベンチがあります。さらに、最初のFM系統（プリエンファシス、パイロット付きステレオ多重、RDS注入、任意の音声リミッター付き偏移制限、複素ベースバンドのFM変調器）と、DABモードIのOFDM変調器があります。どちらもコンピューター上のモデルと比較していますが、シミュレーションのみです。論理合成もタイミング解析もしておらず、送信ガードには接続せず、ピンもありません。ミュートの検査、読み取り専用のレジスタバンク、外部基準の測定、ホールドオーバー保護もあります。送信ガードはラッチし、武装だけでは出力は有効になりません。いずれもシミュレーションのみです。単一周波数ネットワーク用のフレーム送出ブロックもシミュレーションしています（送信ガードには未接続）。バスのリセットでは消えない安全故障のラッチ、ホストとのリンク用のフレームメールボックス、時間制限付きの DMA リーダーもシミュレーションしています。これらは一つのトップレベルにはまとめていません。ETI(NI) またはバイト列から I/Q までの DAB モード I の系統もシミュレーションしています。通信路符号化（均一および不均一の誤り保護）、時間インターリーブ、フレーム組み立てを含み、TII とコンバーターのレートへの補間はありません。ゲイン、ランプ、ミュートを持つ搬送波の合成、小型版のパラレル出力、JESD204B のトランスポート層とリンク層（コンバーターやベンダーのコアとの照合はしていません）、デジタルレベルの上限もシミュレーションしています。搬送波の合成とレベル上限は、送信ガード、故障ラッチ、ホストのハートビートとサンプルクロックの監視とともに、送出ゲート（`rtl/synwave_rf_gate.sv`）にまとめています。送信許可がない場合や上限を超える場合、サンプルはゼロになります。このゲートはまだ出力に接続していません。`docs/REGISTER_MAP.md` の「Emission gate」を参照してください。

## 📊 プロジェクトの状況

| 項目 | 状態 |
|---|---|
| 構成、テスト、CI | 🟡 |
| 機能 | 🟡 |
| 実機での検証 | 🔴 |

🟡 着手済み、💡 予定、🔴 未実施。

## 📂 リポジトリ構成

```text
SYNWAVE-FPGA/
├── .github/
│       # ワークフローとテンプレート
├── constraints/
│       # 制約（未作成）
├── docs/
│       # ドキュメントと図の元データ
├── images/
│       # バナー、アイコン、図
├── rtl/
│       # ハードウェア記述
├── tb/
│       # テストベンチ
├── tools/
│       # ツールと検証スクリプト
├── README.md, README_deu.md, README_fra.md, README_ita.md
│   README_jpn.md, README_por.md, README_spa.md, README_zho.md
│       # この文書の 8 言語版
├── CODE_OF_CONDUCT.md, CONTRIBUTING.md, SECURITY.md
│   SUPPORT.md
│       # 貢献、行動規範、セキュリティ、サポート
├── .gitattributes, .gitignore
│       # Git の設定
├── build-test.bat, build-test.sh, build.bat, build.sh
│   test.bat, test.sh
│       # ビルド・テスト・実行用スクリプト
├── CHANGELOG.md
│       # 変更履歴
├── LICENSE
│       # ライセンス本文
└── synwave.project.json
        # プロジェクトマニフェスト
```

<p align="center">
  <img src="images/repository-structure.svg" alt="リポジトリ構成" width="100%">
</p>

## 🚀 はじめに

リポジトリを検査してから、ビルドとテストを行います。ビルドは GitHub Actions でも実行されます。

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

既定では何も送信しません。アームは設定とは別の操作で、独立したハードウェアの RF 禁止が最終決定権を持ちます。古い値や欠けた値は不明であり、正常とは扱いません。多くの国で送信には免許が必要です。

## 🔗 関連リポジトリ

**SYNWAVE** は独立したリポジトリで構成されています。それぞれに固有のバージョン、テスト、README があります。全体は次のとおりです。

* **[SYNWAVE-CORE](https://github.com/JuanenRac/SYNWAVE-CORE)** - SYNWAVE の共通モデル。他のリポジトリが土台にする契約と定義です。
* **[SYNWAVE-DOCS](https://github.com/JuanenRac/SYNWAVE-DOCS)** - SYNWAVE の公開ドキュメントと、ブランド画像と全リポジトリの README を生成するツールです。
* **[SYNWAVE-SERVER](https://github.com/JuanenRac/SYNWAVE-SERVER)** - SYNWAVE のサーバー。API、状態、オーケストレーションについてクライアントが接続する唯一の窓口です。
* **[SYNWAVE-STUDIO](https://github.com/JuanenRac/SYNWAVE-STUDIO)** - コンピューターから SYNWAVE を設定・操作する Web アプリケーションです。
* **[SYNWAVE-HMI](https://github.com/JuanenRac/SYNWAVE-HMI)** - ESP32-P4 タッチディスプレイ上の、装置のローカル操作卓です。
* **[SYNWAVE-ANDROID](https://github.com/JuanenRac/SYNWAVE-ANDROID)** - スマートフォンやタブレットから SYNWAVE を監視・操作する Android アプリです。
* **[SYNWAVE-IOS](https://github.com/JuanenRac/SYNWAVE-IOS)** - SYNWAVE を監視・操作する iPhone アプリです。Android 版を移植したものです。
* **[SYNWAVE-WATCH-ANDROID](https://github.com/JuanenRac/SYNWAVE-WATCH-ANDROID)** - 手首でアラートと簡単な状態を確認する Wear OS アプリです。
* **[SYNWAVE-MEDIA](https://github.com/JuanenRac/SYNWAVE-MEDIA)** - メディアの取り込み。符号化の前段となる入力、バッファ、リサンプリング、メタデータを担当します。
* **[SYNWAVE-ENCODER](https://github.com/JuanenRac/SYNWAVE-ENCODER)** - プロジェクトで独自開発する SYNWAVE の符号化エンジンです。
* **[SYNWAVE-MUX](https://github.com/JuanenRac/SYNWAVE-MUX)** - 放送方式ごとの多重化を担当します。対象は FM と DAB です。
* **[SYNWAVE-BROADCAST](https://github.com/JuanenRac/SYNWAVE-BROADCAST)** - 放送サービスの編成と調整。プロファイル、継続性、切り替えを扱います。
* **[SYNWAVE-CONTROL](https://github.com/JuanenRac/SYNWAVE-CONTROL)** - サービスとハードウェアの境界。抽象化、ドライバー、監視を担当します。
* **SYNWAVE-FPGA** (このリポジトリ) - FPGA 設計。信号経路のリアルタイム部分とハードウェア保護を担当します。
* **[SYNWAVE-RF](https://github.com/JuanenRac/SYNWAVE-RF)** - RF 制御。プロファイル、送信許可、校正データ、テレメトリを扱います。
* **[SYNWAVE-RF-ANALYZER](https://github.com/JuanenRac/SYNWAVE-RF-ANALYZER)** - 出力信号から結合して取り出したサンプルの取得と測定を担当します。
* **[SYNWAVE-HARDWARE](https://github.com/JuanenRac/SYNWAVE-HARDWARE)** - キャリア基板の設計ファイル。変換器、クロック、小信号 RF、インターロックを含みます。
* **[SYNWAVE-PA](https://github.com/JuanenRac/SYNWAVE-PA)** - FM と DAB を分けた電力増幅段と、そのフィルター・冷却の設計です。
* **[SYNWAVE-POWER](https://github.com/JuanenRac/SYNWAVE-POWER)** - 電源、直流配電、保護、電源投入順序の設計です。
* **[SYNWAVE-FIRMWARE](https://github.com/JuanenRac/SYNWAVE-FIRMWARE)** - モジュール内のコントローラー用ファームウェアです。増幅段、電源、補助監視を対象とします。
* **[SYNWAVE-OS](https://github.com/JuanenRac/SYNWAVE-OS)** - 演算モジュール用の Linux イメージ。サービス、更新、復旧を含みます。
* **[SYNWAVE-INFRA](https://github.com/JuanenRac/SYNWAVE-INFRA)** - 配布まわり。パッケージ化、署名、構成部品一覧、展開、切り戻しを担当します。
* **[SYNWAVE-TOOLS](https://github.com/JuanenRac/SYNWAVE-TOOLS)** - 開発ツール。検証、診断、ログ解析、実験室向けの補助を提供します。
* **[SYNWAVE-TEST](https://github.com/JuanenRac/SYNWAVE-TEST)** - エコシステム全体向けのシミュレーター、適合性テストベクトル、試験ベンチです。
* **[SYNWAVE-SDK](https://github.com/JuanenRac/SYNWAVE-SDK)** - SYNWAVE の公開 API を使うプログラム向けのクライアントライブラリです。
* **[SYNWAVE-UPDATER](https://github.com/JuanenRac/SYNWAVE-UPDATER)** - コンピューター上の SYNWAVE リポジトリを、コマンドラインまたは 8 言語のウィンドウから、1 プロジェクトずつ検出・インストール・更新します。

## 👤 作者

**JuanenRac (Electro Hobby 3D)** · electrohobby3d@gmail.com

## 📄 ライセンス

詳細は [LICENSE](LICENSE) (CERN-OHL-S-2.0).
