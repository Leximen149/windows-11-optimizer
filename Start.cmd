@echo off
rem Opens the menu with administrator rights. Windows will ask you to approve.
set "W11OPT=%~dp0Optimize.ps1"
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList ('-NoProfile -NoExit -ExecutionPolicy Bypass -File \"' + $env:W11OPT + '\"')"
