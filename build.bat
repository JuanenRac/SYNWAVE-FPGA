@echo off
REM SYNWAVE-FPGA - written by SYNWAVE-DOCS/tools/sync_ci_tools.py
cd /d "%~dp0"
iverilog -g2012 -Wall -o tx_guard_tb.vvp rtl/synwave_tx_guard.sv tb/synwave_tx_guard_tb.sv
if errorlevel 1 exit /b 1
