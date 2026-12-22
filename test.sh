#!/usr/bin/env bash
# SYNWAVE-FPGA. Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>. CERN-OHL-S-2.0.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
vvp -N tx_guard_tb.vvp
vvp -N status_regs_tb.vvp
