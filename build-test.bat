@echo off
REM SYNWAVE-FPGA - written by SYNWAVE-DOCS/tools/sync_ci_tools.py
REM Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
cd /d "%~dp0"
python tools/synwave_ci_validate.py
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o tx_guard_tb.vvp rtl/synwave_tx_guard.sv tb/synwave_tx_guard_tb.sv
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o status_regs_tb.vvp rtl/synwave_ref_meter.sv rtl/synwave_status_regs.sv tb/synwave_status_regs_tb.sv
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o mute_check_tb.vvp rtl/synwave_mute_check.sv tb/synwave_mute_check_tb.sv
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o swctrl_regs_tb.vvp rtl/synwave_swctrl_regs.sv tb/synwave_swctrl_regs_tb.sv
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o holdover_guard_tb.vvp rtl/synwave_holdover_guard.sv tb/synwave_holdover_guard_tb.sv
if errorlevel 1 exit /b 1
vvp -N tx_guard_tb.vvp
if errorlevel 1 exit /b 1
vvp -N status_regs_tb.vvp
if errorlevel 1 exit /b 1
vvp -N mute_check_tb.vvp
if errorlevel 1 exit /b 1
vvp -N swctrl_regs_tb.vvp
if errorlevel 1 exit /b 1
vvp -N holdover_guard_tb.vvp
if errorlevel 1 exit /b 1
