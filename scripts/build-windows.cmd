@echo off
rem Build Lumiere on Windows (MSVC target).
rem vcvars64 sets INCLUDE/LIB for MSVC + Windows SDK; SDKROOT points Swift at
rem its bundled Windows SDK overlay. Both are session-local to this script.
setlocal
if /i "%~1"=="reviewed-whisper" goto :reviewed_whisper
set "VCVARS="
if exist "%ProgramFiles(x86)%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles(x86)%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS if exist "%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat" set "VCVARS=%ProgramFiles%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
if not defined VCVARS (
  echo vcvars64.bat not found - install Visual Studio 2022 Build Tools ^(C++ workload^).
  exit /b 1
)
call "%VCVARS%" >nul
if errorlevel 1 (
  echo Visual Studio failed to initialize the x64 toolchain.
  exit /b 1
)
rem The Windows SDK selected by vcvars64 provides the C++/WinRT local voice API.
rem Use only its own headers and import library, no downloads or foreign SDK.
if not defined WindowsSdkDir (
  echo Windows SDK directory not initialized by vcvars64.
  exit /b 1
)
if not defined WindowsSDKVersion (
  echo Windows SDK version not initialized by vcvars64.
  exit /b 1
)
for %%P in ("%WindowsSdkDir%\Include\%WindowsSDKVersion%\cppwinrt") do set "CPPWINRT=%%~fP"
if not exist "%CPPWINRT%\winrt\Windows.Media.SpeechSynthesis.h" (
  echo Missing C++/WinRT speech synthesis header for the selected Windows SDK.
  exit /b 1
)
if not exist "%WindowsSdkDir%\Lib\%WindowsSDKVersion%\um\x64\windowsapp.lib" (
  echo Missing windowsapp.lib for the selected Windows SDK.
  exit /b 1
)
set "INCLUDE=%CPPWINRT%;%INCLUDE%"
rem Discover the installed Swift toolchain/SDK instead of hardcoding a version.
rem (for /d only expands a wildcard in the final component, so iterate the
rem version level and append the rest.)
rem CI images (swift-actions/setup-swift) have no %LOCALAPPDATA% toolchain
rem tree: swift.exe is already on PATH and SDKROOT is already set, so skip
rem discovery entirely and use the environment as-is.
set "USE_PATH_SWIFT="
if not exist "%LOCALAPPDATA%\Programs\Swift\Toolchains" (
  where swift.exe >nul 2>nul
  if not errorlevel 1 if defined SDKROOT set "USE_PATH_SWIFT=1"
)
if defined USE_PATH_SWIFT goto :swift_ready
set "SWIFT_BIN="
for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Toolchains\*") do if exist "%%V\usr\bin\swift.exe" set "SWIFT_BIN=%%V\usr\bin"
set "SWIFT_RT="
for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Runtimes\*") do if exist "%%V\usr\bin\Foundation.dll" set "SWIFT_RT=%%V\usr\bin"
set "SDKROOT="
for /d %%V in ("%LOCALAPPDATA%\Programs\Swift\Platforms\*") do if exist "%%V\Windows.platform\Developer\SDKs\Windows.sdk" set "SDKROOT=%%V\Windows.platform\Developer\SDKs\Windows.sdk\"
if not defined SWIFT_BIN (
  echo Swift toolchain not found under %LOCALAPPDATA%\Programs\Swift\Toolchains - install it with: winget install --id Swift.Toolchain
  exit /b 1
)
if not defined SWIFT_RT (
  echo Swift runtimes not found under %LOCALAPPDATA%\Programs\Swift\Runtimes
  exit /b 1
)
if not defined SDKROOT (
  echo Swift Windows SDK not found under %LOCALAPPDATA%\Programs\Swift\Platforms
  exit /b 1
)
set "PATH=%SWIFT_BIN%;%SWIFT_RT%;%PATH%"
:swift_ready
pushd "%~dp0.."
if /i "%~1"=="reviewed-dual-resource" goto :reviewed_dual_resource
echo CD=%CD%
echo swift %*
swift %*
set RC=%ERRORLEVEL%
popd
endlocal & exit /b %RC%

:reviewed_dual_resource
rc.exe /nologo /fo "%~3" "%~2"
set RC=%ERRORLEVEL%
popd
endlocal & exit /b %RC%

:reviewed_whisper
set "SCRIPT_DIR=%~dp0"
set "MANIFEST_SHA=%~2"
if not defined MANIFEST_SHA goto :whisper_bad_sha
powershell.exe -NoProfile -NonInteractive -Command "if ($env:MANIFEST_SHA -cnotmatch '^[0-9a-f]{64}$' -or $env:MANIFEST_SHA -match '^0+$') { exit 1 }"
if errorlevel 1 goto :whisper_bad_sha
shift
shift
set "WHISPER_ARGS="
:whisper_arg_loop
if "%~1"=="" goto :whisper_arg_done
set "WHISPER_ARGS=%WHISPER_ARGS% %1"
shift
goto :whisper_arg_loop
:whisper_arg_done
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%SCRIPT_DIR%build-reviewed-whisper-windows.ps1" -ExpectedManifestSHA256 "%MANIFEST_SHA%"%WHISPER_ARGS%
set RC=%ERRORLEVEL%
endlocal & exit /b %RC%

:whisper_bad_sha
echo ERROR: Invalid or missing reviewed Whisper approval manifest SHA-256 (expected 64 lowercase non-zero hex characters).
echo Usage: scripts\build-windows.cmd reviewed-whisper ^<64-hex-sha256^> -Bundle ^<path^> -ReviewedManifest ^<path^> -ExpectedCommit ^<40-hex-sha^> [-Build]
endlocal & exit /b 2
