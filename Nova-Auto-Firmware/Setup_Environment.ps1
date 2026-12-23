param([switch]$HostOnly,[ValidateSet("esp32","esp32s3")][string]$Chip="esp32s3")
$ErrorActionPreference='Stop'
function Require-NovaTool([string]$Tool) {
 if(!(Get-Command $Tool -ErrorAction SilentlyContinue)){throw "Не найден $Tool. Проверьте PATH и выбранную консоль."}
}
Require-NovaTool python
python -c "import sys;print(sys.version);sys.exit(sys.version_info<(3,10))"
if ($LASTEXITCODE){throw 'Нужен Python 3.10 или новее'}
if($HostOnly){Require-NovaTool g++; return}
if(!$env:IDF_PATH){throw 'Откройте ESP-IDF PowerShell 5.5.6 или выполните export.ps1 из установленного ESP-IDF.'}
Require-NovaTool cmake
Require-NovaTool ninja
if (!(Get-Command xtensa-esp-elf-gcc -ErrorAction SilentlyContinue)){Require-NovaTool "xtensa-$Chip-elf-gcc"}
$version=python "$env:IDF_PATH\tools\idf.py" --version
if($LASTEXITCODE -or $version -notmatch 'v5\.5\.6(\s|$)'){throw "Ожидается ESP-IDF v5.5.6. Обнаружено $version"}
Write-Host $version
Write-Host 'Последовательные порты (без открытия)' ([System.IO.Ports.SerialPort]::GetPortNames())
