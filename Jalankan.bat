@echo off
title Troubleshoot Desktop Service
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0DS-Troubleshoot.ps1"
pause
