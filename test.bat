@echo off
REM SYNWAVE-FPGA - written by SYNWAVE-DOCS/tools/sync_ci_tools.py
REM Copyright (C) 2026 JuanenRac (Electro Hobby 3D) <electrohobby3d@gmail.com>
cd /d "%~dp0"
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
