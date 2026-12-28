@echo off
setlocal
title FlightpathTouhou Data Installer
set "DIR=%~dp0"

set "PY="
where py >nul 2>nul
if not errorlevel 1 (
    py -3 --version >nul 2>nul
    if not errorlevel 1 set "PY=py -3"
)
if not defined PY (
    where python >nul 2>nul
    if not errorlevel 1 (
        python --version >nul 2>nul
        if not errorlevel 1 set "PY=python"
    )
)
if not defined PY (
    echo.
    echo Python 3 was not found on this computer.
    echo Please install Python 3 from https://www.python.org/downloads/
    echo During setup, tick "Add python.exe to PATH", then run this file again.
    echo.
    pause
    exit /b 1
)

%PY% "%DIR%tools\install_data.py" %*
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    echo The installer did not finish. Read the message above, then try again.
    echo.
    pause
    exit /b %RC%
)

echo.
echo Restart World of Warcraft if it is open, then enable FlightpathTouhou_Data
echo in the AddOns list.
echo.
pause
exit /b 0
