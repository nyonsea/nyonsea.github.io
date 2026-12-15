@echo off
rem ------------------------------------------------------------------
rem  Check-ProcedureChanges.ps1 launcher
rem  Put this file and Check-ProcedureChanges.ps1 in the same folder as the input files.
rem  Input files (same folder):
rem     original : 1.txt 2.txt          changed : 1A.txt 2A.txt
rem     added    : 3.txt 4.txt 7.txt 8.txt         log : T.log
rem  Output files (same folder): out.txt and out.html  (APPENDED, never overwritten)
rem  To use other file names:
rem     Run-CheckProcedureChanges.bat -Original a.txt,b.txt -Changed a2.txt,b2.txt -Added c.txt -LogPath run.log
rem ------------------------------------------------------------------
setlocal
pushd "%~dp0"

set "PS1=%~dp0Check-ProcedureChanges.ps1"
if not exist "%PS1%" (
    echo [ERROR] Check-ProcedureChanges.ps1 was not found in this folder.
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
