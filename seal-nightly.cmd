@echo off
rem phoenix: runs seal-nightly.sh from Windows Task Scheduler. Uses Git Bash, or MSYS2's bash if Git Bash is absent.
set "B="
if exist "C:\Program Files\Git\bin\bash.exe" (
  set "B=C:\Program Files\Git\bin\bash.exe"
) else if exist "C:\msys64\usr\bin\bash.exe" (
  set "B=C:\msys64\usr\bin\bash.exe"
  set "MSYSTEM=UCRT64"
  set "CHERE_INVOKING=1"
)
if not defined B (
  echo No bash found
  exit /b 2
)
"%B%" -l "%~dp0seal-nightly.sh"
