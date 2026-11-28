@echo off
setlocal DisableDelayedExpansion
chcp 65001 >nul 2>&1

set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%merge-official-runtimes.ps1"

if not exist "%PS_SCRIPT%" goto missing_script

set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=powershell.exe"

if "%~1"=="" goto run_interactive

set "FIRST_ARG=%~1"
if "%FIRST_ARG:~0,1%"=="-" goto run_passthrough

set "OFFICIAL_DIR=%~1"
if not "%OFFICIAL_DIR:~-1%"=="\" goto strip_done
if not "%OFFICIAL_DIR:~1,2%"==":\" goto strip_trailing
if not "%OFFICIAL_DIR:~3%"=="" goto strip_trailing
set "OFFICIAL_DIR=%OFFICIAL_DIR%."
goto strip_done

:strip_trailing
set "OFFICIAL_DIR=%OFFICIAL_DIR:~0,-1%"

:strip_done
shift
set "EXTRA_ARGS="
:collect_args
if "%~1"=="" goto run_drag
set "EXTRA_ARGS=%EXTRA_ARGS% %1"
shift
goto collect_args

:missing_script
echo [ERROR] Missing required script: "%PS_SCRIPT%"
echo Please keep Merge-Official-GPU-Runtimes.cmd and merge-official-runtimes.ps1 in the same folder.
pause
endlocal & exit /b 1

:run_interactive
"%PS_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -File "%PS_SCRIPT%"
set "RC=%ERRORLEVEL%"
endlocal & exit /b %RC%

:run_passthrough
"%PS_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
set "RC=%ERRORLEVEL%"
endlocal & exit /b %RC%

:run_drag
"%PS_EXE%" -NoProfile -STA -ExecutionPolicy Bypass -File "%PS_SCRIPT%" -OfficialDir "%OFFICIAL_DIR%"%EXTRA_ARGS%
set "RC=%ERRORLEVEL%"
endlocal & exit /b %RC%
