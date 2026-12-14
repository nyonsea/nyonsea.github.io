@echo off
rem ------------------------------------------------------------------
rem  Compare-TeraTermLog.ps1 launcher
rem  Put this file and Compare-TeraTermLog.ps1 in the same folder.
rem  Input files (same folder):  procedure.txt  teraterm.log
rem  Output file (same folder):  result.txt
rem  To use other file names:    Run-CompareTeraTermLog.bat proc.txt log.log out.txt
rem  Extra options are passed through, e.g. -Threshold 0.5 -ShowNotFound
rem ------------------------------------------------------------------
setlocal
pushd "%~dp0"

set "PS1=%~dp0Compare-TeraTermLog.ps1"
if not exist "%PS1%" (
    echo [ERROR] Compare-TeraTermLog.ps1 was not found in this folder.
    goto :end
)

rem -ShowExtra : also list commands that are not in the procedure. Remove it if not needed.
set "OPT=-ShowExtra"

rem -ExecutionPolicy Bypass applies to this PowerShell process only (nothing is saved).
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %* %OPT%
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
