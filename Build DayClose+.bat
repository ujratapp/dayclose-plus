@echo off
title Build a new DayClose+ version
REM Makes a NEW VERSION of DayClose+ (Windows + Android) in the "release" folder next to this file.
REM Then: DayClose+ - Settings - Options - Publish app update - choose the 2 new files.
taskkill /IM dayclose_plus.exe /F >nul 2>&1
cd /d "%~dp0"
if not exist D:\dev_cache mkdir D:\dev_cache
set GRADLE_USER_HOME=D:\dev_cache\gradle
set PUB_CACHE=D:\dev_cache\pub
powershell -NoProfile -Command "$p='pubspec.yaml'; $t=[IO.File]::ReadAllText((Resolve-Path $p)); $m=[regex]::Match($t,'(?m)^version:\s*[\d.]+\+(\d+)'); $b=[int]$m.Groups[1].Value+1; $t=$t.Remove($m.Index,$m.Length).Insert($m.Index,'version: 1.0.'+$b+'+'+$b); [IO.File]::WriteAllText((Resolve-Path $p),$t); [IO.File]::WriteAllText($env:TEMP+'\dcplus_ver.txt',[string]$b)"
set /p VER=<"%TEMP%\dcplus_ver.txt"
set LOG=%~dp0build-log.txt
echo DayClose+ build v%VER% > "%LOG%"
echo New version: v%VER%
echo.
echo Getting packages...
call flutter pub get >> "%LOG%" 2>&1
if errorlevel 1 goto fail
echo.
echo Step 1 of 3: Windows app...
echo (this takes a few minutes)
call flutter build windows --release >> "%LOG%" 2>&1
if errorlevel 1 goto fail
echo.
echo Step 2 of 3: Android app...
echo (the first time this takes 10-20 minutes)
call flutter build apk --release --target-platform android-arm64 >> "%LOG%" 2>&1
if errorlevel 1 goto fail
echo.
echo Step 3 of 3: Packing...
if not exist release mkdir release
robocopy build\windows\x64\runner\Release release\DayClosePlus_windows /MIR /NFL /NDL /NJH /NJS >nul
powershell -NoProfile -Command "$d=[Environment]::GetFolderPath('Desktop'); $f=(Resolve-Path 'release\DayClosePlus_windows').Path; $s=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $d 'DayClose+.lnk')); $s.TargetPath=(Join-Path $f 'dayclose_plus.exe'); $s.WorkingDirectory=$f; $s.IconLocation=(Join-Path $f 'dayclose_plus.exe')+',0'; $s.Save()" >nul 2>&1
copy /Y build\app\outputs\flutter-apk\app-release.apk release\DayClosePlus_phone_v%VER%.apk >nul
if exist release\DayClosePlus_windows_v%VER%.zip del release\DayClosePlus_windows_v%VER%.zip
tar -a -c -f "release\DayClosePlus_windows_v%VER%.zip" -C "build\windows\x64\runner\Release" .
if errorlevel 1 goto fail
echo.
echo BUILD OK >> "%LOG%"
echo Done! In the release folder:
echo   DayClosePlus_windows_v%VER%.zip and DayClosePlus_phone_v%VER%.apk  (choose these in "Publish app update")
echo   DayClosePlus_windows folder  (this computer: use the DayClose+ shortcut on the desktop)
start "" release
pause
exit /b 0
:fail
echo.
powershell -NoProfile -Command "Get-Content '%LOG%' -Tail 40"
echo.
echo Something went wrong. Tell Claude "build failed" - Claude can read build-log.txt.
pause
exit /b 1
