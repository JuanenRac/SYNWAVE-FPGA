@echo off
REM SYNWAVE-FPGA - written by SYNWAVE-DOCS/tools/sync_ci_tools.py
cd /d "%~dp0"
python tools/synwave_ci_validate.py
if errorlevel 1 exit /b 1
iverilog -g2012 -Wall -o tx_guard_tb.vvp rtl/synwave_tx_guard.sv tb/synwave_tx_guard_tb.sv
if errorlevel 1 exit /b 1
vvp -N tx_guard_tb.vvp
if errorlevel 1 exit /b 1
