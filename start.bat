@echo off
setlocal

set "VIDEO_HOK_LAUNCH_ROOT=%~dp0"
for /f "usebackq delims=" %%V in (`powershell -NoProfile -Command "(Get-Content -Raw -LiteralPath (Join-Path $env:VIDEO_HOK_LAUNCH_ROOT 'package.json') | ConvertFrom-Json).version"`) do set "APP_VERSION=%%V"

set "APP_DIR=%~dp0dist\%APP_VERSION%"
set "APP_EXE=%APP_DIR%\video-hok-Portable-%APP_VERSION%.exe"

if not exist "%APP_EXE%" (
  set "APP_EXE=%~dp0dist-preview\%APP_VERSION%\video-hok-Portable-%APP_VERSION%.exe"
  set "APP_DIR=%~dp0dist-preview\%APP_VERSION%"
)

if not exist "%APP_EXE%" (
  set "APP_EXE=%~dp0dist-unsigned\%APP_VERSION%\video-hok-Portable-%APP_VERSION%.exe"
  set "APP_DIR=%~dp0dist-unsigned\%APP_VERSION%"
)

if not exist "%APP_EXE%" (
  echo Portable EXE was not found.
  echo Run: npm run release:windows:unsigned
  pause
  exit /b 1
)

start "" /D "%APP_DIR%" "%APP_EXE%"
