@echo off
rem Starts the SpaceMouse bridge with no window. Log: %TEMP%\spacemouse_bridge.log
set "PYW="
rem Folder names have no dot, so Python31* means 3.10 to 3.19 and skips 3.9 and older.
for /d %%D in ("%LOCALAPPDATA%\Programs\Python\Python31*") do if exist "%%D\pythonw.exe" set "PYW=%%D\pythonw.exe"
if not defined PYW for %%P in (pyw.exe pythonw.exe) do if not defined PYW if not "%%~$PATH:P"=="" set "PYW=%%~$PATH:P"
if not defined PYW (
  echo Python was not found. Install it from https://www.python.org/downloads/windows/
  pause
  exit /b 1
)
start "" "%PYW%" "%~dp0spacemouse_bridge.py"
