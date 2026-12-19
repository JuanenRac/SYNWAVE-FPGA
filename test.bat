@echo off
REM SYNWAVE-FPGA - written by SYNWAVE-DOCS/tools/sync_ci_tools.py
cd /d "%~dp0"
vvp -N tx_guard_tb.vvp
if errorlevel 1 exit /b 1
