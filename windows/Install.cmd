@echo off
rem Double-click this. It asks for administrator rights once.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
