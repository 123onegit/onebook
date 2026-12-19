@echo off
set ELECTRON_RUN_AS_NODE=
set ELECTRON_ENABLE_LOGGING=1
cd /d "D:\tool\ONEBOOK\app-windows"
node_modules\electron\dist\electron.exe "D:\tool\ONEBOOK\app-windows\test\mini-app" --no-sandbox --disable-gpu > "D:\tool\ONEBOOK\app-windows\test\mini-app\out.log" 2>&1
