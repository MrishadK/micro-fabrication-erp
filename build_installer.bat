@echo off
setlocal
echo ====================================================================
echo  MICRO Manager - Obfuscated Release & Professional Installer Build
echo ====================================================================
echo.

echo [1/3] Compiling obfuscated Windows release with stripped debug symbols...
set "OAUTH_DEFINES="
if exist "desktop_oauth.json" (
    for /f "usebackq delims=" %%I in (`powershell -NoProfile -Command "$j=Get-Content 'desktop_oauth.json' -Raw|ConvertFrom-Json; $o=if($j.installed){$j.installed}else{$j}; Write-Output ('--dart-define=DESKTOP_GOOGLE_CLIENT_ID='+$o.client_id+' --dart-define=DESKTOP_GOOGLE_CLIENT_SECRET='+$o.client_secret)"`) do set "OAUTH_DEFINES=%%I"
)
call flutter build windows --release --obfuscate --split-debug-info=build\windows\symbols %OAUTH_DEFINES%
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Flutter build failed!
    exit /b %errorlevel%
)

echo.
echo [2/3] Ensuring Microsoft Visual C++ Redistributable x64 is staged...
if not exist "installer\redist\vc_redist.x64.exe" (
    if not exist "installer\redist" mkdir "installer\redist"
    if exist "D:\Microsoft Visual Studio\18\Community\VC\Redist\MSVC\v145\vc_redist.x64.exe" (
        copy /Y "D:\Microsoft Visual Studio\18\Community\VC\Redist\MSVC\v145\vc_redist.x64.exe" "installer\redist\vc_redist.x64.exe" >nul
    )
)

echo.
echo [3/3] Packaging single .exe professional installer with Inno Setup...
"C:\Users\RISHAD\AppData\Local\Programs\Inno Setup 6\ISCC.exe" "installer\micro_setup.iss"
if %errorlevel% neq 0 (
    echo.
    echo [ERROR] Inno Setup compilation failed!
    exit /b %errorlevel%
)

echo.
echo ====================================================================
echo  SUCCESS! Single .exe installer created at:
echo  dist\MICRO_Manager_Setup_v0.2.6.exe
echo ====================================================================
pause
