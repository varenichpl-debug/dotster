@echo off
setlocal EnableExtensions DisableDelayedExpansion
chcp 65001 >nul
title Dotster - Windows setup
set "SMOKE="
if /i "%~1"=="--smoke" set "SMOKE=1"
echo Dotster 1.1.0-beta.1 - local setup - Windows BETA
echo No network, no administrator privileges, no external installations.
echo.
if "%LOCALAPPDATA%"=="" goto profile_missing
if not exist "%~dp0src\Core.cs" goto source_missing
if not exist "%~dp0src\Gui.cs" goto source_missing
if not exist "%~dp0src\Cli.cs" goto source_missing
if not exist "%~dp0src\Dotster.ico" goto source_missing

set "FRAME=%SystemRoot%\Microsoft.NET\Framework64\v4.0.30319"
if not exist "%FRAME%\csc.exe" set "FRAME=%SystemRoot%\Microsoft.NET\Framework\v4.0.30319"
set "CSC=%FRAME%\csc.exe"
if not exist "%CSC%" goto compiler_missing

set "APPDIR=%LOCALAPPDATA%\Programs\Dotster"
set "BUILD=%TEMP%\Dotster-build-%RANDOM%-%RANDOM%-%RANDOM%"
if exist "%BUILD%" goto build_missing
mkdir "%BUILD%" || goto build_missing

echo [1/4] Building the desktop application locally...
"%CSC%" /nologo /target:winexe /platform:anycpu /optimize+ /codepage:65001 /utf8output /out:"%BUILD%\Dotster.exe" /win32icon:"%~dp0src\Dotster.ico" /r:System.dll /r:System.Core.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll /r:System.Web.Extensions.dll "%~dp0src\Core.cs" "%~dp0src\Gui.cs" > "%BUILD%\gui-build.log" 2>&1
if errorlevel 1 goto build_failed
echo [2/4] Building the local command-line interface...
"%CSC%" /nologo /target:exe /platform:anycpu /optimize+ /codepage:65001 /utf8output /out:"%BUILD%\DotsterCLI.exe" /r:System.dll /r:System.Core.dll /r:System.Web.Extensions.dll "%~dp0src\Core.cs" "%~dp0src\Cli.cs" > "%BUILD%\cli-build.log" 2>&1
if errorlevel 1 goto build_failed

echo [3/4] Testing the actual compiled command-line interface...
"%BUILD%\DotsterCLI.exe" --cli self-test > "%BUILD%\self-test.log" 2>&1
if errorlevel 1 goto test_failed
type "%BUILD%\self-test.log"
if defined SMOKE goto smoke

echo [4/4] Installing only into your personal application folder...
if not exist "%APPDIR%" mkdir "%APPDIR%" || goto install_failed
tasklist /FI "IMAGENAME eq Dotster.exe" /NH 2>nul | find /i "Dotster.exe" >nul
if not errorlevel 1 goto running
copy /y "%BUILD%\DotsterCLI.exe" "%APPDIR%\DotsterCLI.exe" >nul || goto install_failed
copy /y "%BUILD%\Dotster.exe" "%APPDIR%\Dotster.exe" >nul || goto install_failed
"%APPDIR%\DotsterCLI.exe" --cli bootstrap
if errorlevel 1 goto install_failed
echo.
echo Installation complete:
echo %APPDIR%
echo Your existing data was not reset.
echo.
start "" "%APPDIR%\Dotster.exe"
echo You can open the installed Dotster.exe again using Open Dotster.cmd.
echo Build log folder: %BUILD%
pause
exit /b 0

:smoke
echo [4/4] Testing the built GUI without opening the real profile...
start "" /wait "%BUILD%\Dotster.exe" --smoke "%BUILD%"
if errorlevel 1 goto smoke_failed
if not exist "%BUILD%\gui-smoke.txt" goto smoke_failed
type "%BUILD%\gui-smoke.txt"
if not "%~2"=="" (
    if not exist "%~2" mkdir "%~2" || goto smoke_failed
    copy /y "%BUILD%\*-*.png" "%~2\" >nul || goto smoke_failed
    copy /y "%BUILD%\self-test.log" "%~2\" >nul || goto smoke_failed
    copy /y "%BUILD%\gui-smoke.txt" "%~2\" >nul || goto smoke_failed
)
echo No install was performed. Test folder: %BUILD%
exit /b 0

:smoke_failed
echo ERROR: GUI smoke test failed.
if exist "%BUILD%\gui-smoke-error.txt" type "%BUILD%\gui-smoke-error.txt"
echo Logs: %BUILD%
goto failure

:profile_missing
echo ERROR: LOCALAPPDATA is missing. Run under a normal Windows user account.
goto failure
:source_missing
echo ERROR: Source files are missing. Fully extract the ZIP first.
goto failure
:compiler_missing
echo ERROR: Windows .NET Framework 4.x C# compiler csc.exe was not found.
echo This package requires the built-in .NET Framework on Windows 10/11.
echo Check with your system administrator if the component is disabled or absent.
echo Nothing was downloaded, no security settings were modified.
goto failure
:build_missing
echo ERROR: Could not create a temporary build folder.
goto failure
:build_failed
echo ERROR: C# compilation did not succeed. No new application installed.
if exist "%BUILD%\gui-build.log" type "%BUILD%\gui-build.log"
if exist "%BUILD%\cli-build.log" type "%BUILD%\cli-build.log"
echo Logs: %BUILD%
goto failure
:test_failed
echo ERROR: The actual compiled CLI failed its self-test. No new application installed.
type "%BUILD%\self-test.log"
echo Logs: %BUILD%
goto failure
:running
echo The application is still open. Close it yourself and run Setup.cmd again.
echo The existing local state was not touched.
goto failure
:install_failed
echo ERROR: Could not install or open the local data folder.
echo Close Dotster, check the permissions and try once again.
echo Logs: %BUILD%
goto failure
:failure
if not defined SMOKE pause
exit /b 1
