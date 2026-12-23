@echo off
python -m serial.tools.list_ports
powershell.exe -NoProfile -Command "$p=Read-Host 'COM port'; if($p -match '^COM[0-9]+
pause -and $p -in [System.IO.Ports.SerialPort]::GetPortNames()){python -m serial.tools.miniterm --eol LF --raw $p 115200}"
pause
