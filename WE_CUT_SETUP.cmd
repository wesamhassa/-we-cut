@echo off
setlocal
cd /d "%~dp0"
set "PYTHONUTF8=1"
set "PATH=%USERPROFILE%\ADB\platform-tools;%PATH%"
echo WE CUT - Prepare Windows SDK and run a 5-minute 4K USB test
echo Git, Python, FFmpeg, Java and the connected phone must be ready.
echo The first setup downloads several GB to WE-CUT-SDK in your user folder.
echo Review Android SDK licenses when prompted.
echo Your installed WE CUT and its projects will not be replaced.
echo The test application is built locally, never uploaded.
py -3.12 -X utf8 scripts\setup_windows_qa.py %*
if errorlevel 1 echo Setup or test incomplete. Send the last error message for diagnosis.
pause
