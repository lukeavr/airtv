@echo off
setlocal
cd /d "%~dp0"
set /p TV=TV address: 
if "%TV%"=="" goto end
echo Copying AirTV to the TV. It may ask for your SSH password twice.
ssh root@%TV% "cat > /tmp/airtv.ipk" < airtv.ipk
if errorlevel 1 goto failed
ssh root@%TV% "sh -s" < install.sh
if errorlevel 1 goto failed
echo.
echo If you see AIRTV-INSTALLED above, open AirTV on the TV.
goto end
:failed
echo The SSH connection to the TV failed.
:end
pause
