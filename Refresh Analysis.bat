@echo off
cd /d "C:\Users\ADMIN\Desktop\Laser Automation"
powershell -ExecutionPolicy Bypass -File ".\scripts\analyze-samples.ps1" -RefreshFrames
