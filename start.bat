@echo off
rem Mar telepitett Windowson: rendszergazdakent elinditja a setup.ps1-et ebbol a mappabol.
powershell -NoProfile -Command "Start-Process powershell -ArgumentList '-NoProfile -NoExit -ExecutionPolicy Bypass -File ""%~dp0setup.ps1""' -Verb RunAs"
