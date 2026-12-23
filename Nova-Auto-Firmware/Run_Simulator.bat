@echo off
cd /d "%~dp0"
if exist "nova-simulator.exe" (
  python tools\simulator\server.py --exe "%CD%\nova-simulator.exe" %*
  goto done
)
if not exist "build-host" mkdir "build-host"
g++ -std=c++17 -O2 -Wall -Icomponents/core components/core/state.cpp components/core/engine.cpp tools/simulator/host.cpp -static -s -o build-host\nova-simulator.exe
if errorlevel 1 goto done
python tools\simulator\server.py --exe "%CD%\build-host\nova-simulator.exe" %*
:done
pause
