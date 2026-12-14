@echo off
rem ------------------------------------------------------------------
rem  Find-UnlistedCommands.ps1 launcher
rem  Put this file, Find-UnlistedCommands.ps1 and unique.txt in the same folder.
rem  Input files (same folder):  procedure.txt  teraterm.log
rem  Output file (same folder):  out.txt   (APPENDED, never overwritten)
rem  To use other file names:    Run-FindUnlistedCommands.bat proc.txt log.log out.txt
rem ------------------------------------------------------------------
setlocal
pushd "%~dp0"

set "PS1=%~dp0Find-UnlistedCommands.ps1"
if not exist "%PS1%" (
    echo [ERROR] Find-UnlistedCommands.ps1 was not found in this folder.
    goto :end
)

rem -ExecutionPolicy Bypass applies to this PowerShell process only (nothing is saved).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
    echo Done.
) else (
    echo [ERROR] Failed. exit code = %RC%
    echo If a message says scripts are disabled, a Group Policy may be enforcing the execution policy.
)

:end
echo.
pause
popd
endlocal
