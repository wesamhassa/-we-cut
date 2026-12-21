@echo off
setlocal
cd /d "%~dp0"
set "PYTHONUTF8=1"
set "PATH=%USERPROFILE%\ADB\platform-tools;%LOCALAPPDATA%\Android\Sdk\platform-tools;%PATH%"
echo WE CUT 4K - USB test - 5 minutes of footage, two exports.
echo A temporary test app will be built locally and removed after testing.
echo No APK upload. Your existing WE CUT application stays installed.
echo Keep the phone unlocked. Rendering may take longer than the video.
echo Requirements: Python 3.11+, Flutter, Android SDK, Git and FFmpeg.
echo See docs\usb_4k.md for setup and optional 10 minute mode.
where py >nul 2>nul
if errorlevel 1 (
  python -X utf8 scripts\phone_4k.py
) else (
  py -3 -X utf8 scripts\phone_4k.py
)
if errorlevel 1 echo Test incomplete. Check the message above.
pause
