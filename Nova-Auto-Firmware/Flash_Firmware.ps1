param([string]$Port,[string]$Kit=$PSScriptRoot)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $Kit
if(!(Test-Path -LiteralPath 'manifest.json')){throw 'Откройте распакованный комплект прошивки.'}
$m=Get-Content -Raw manifest.json | ConvertFrom-Json
if($m.profile -eq 'PRODUCTION'){throw 'Для серийного оборудования нужна отдельная процедура.'}
$verified=@()
foreach($line in Get-Content SHA256SUMS.txt){
 if($line -notmatch '^([0-9a-f]{64})  ([a-z0-9_\-./]+)$'){throw 'Неверный список файлов'}
 $expected=$Matches[1];$name=$Matches[2]
 if($name.Contains('..') -or $name.StartsWith('/') -or ((Get-FileHash -LiteralPath $name -Algorithm SHA256).Hash -ne $expected)){throw "Ошибка проверки $name"}
 $verified+=$name
}
if('manifest.json' -notin $verified -or 'merged-firmware.bin' -notin $verified){throw 'Неполный комплект'}
$ports=[System.IO.Ports.SerialPort]::GetPortNames()
Write-Host "Доступны $ports"
if(!$Port){$Port=Read-Host 'COM-порт новой платы Nova Auto'}
if($Port -notmatch '^COM[0-9]+$' -or $Port -notin $ports){throw 'Неизвестный порт'}
if((Read-Host "Отключите платы других проектов. Для проверки пустой платы введите CHECK $Port") -cne "CHECK $Port"){return}
$env:PYTHONUTF8='1'
$probe=python -m esptool --chip esp32 --port $Port flash_id
$probe | Write-Output
if($LASTEXITCODE -ne 0 -or ($probe -join ' ') -notmatch ('Detected flash size:\s*'+$m.flashMB+'MB\b')){throw 'Тип ESP32 или объём Flash не совпадает. Запись запрещена.'}
$temp=[IO.Path]::GetTempFileName()
try {
 $bytes=[int]$m.flashMB * 1MB
 if($m.flashMB -notin 4,8,16){throw 'Неподдерживаемый объём памяти'}
 python -m esptool --chip esp32 --port $Port --baud 460800 read_flash 0x0 $bytes $temp
 if($LASTEXITCODE -ne 0){throw 'Невозможно проверить содержимое памяти'}
 python -c "import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes();sys.exit(0 if len(b)==int(sys.argv[2]) and b.count(255)==len(b) else 1)" $temp $bytes
 if($LASTEXITCODE -ne 0){throw 'Обнаружены существующие данные, загрузчик или таблица разделов. Запись отменена.'}
} finally {Remove-Item -LiteralPath $temp}
if((Read-Host "Для первой записи на отдельную чистую плату введите NOVA $Port N$($m.flashMB)") -cne "NOVA $Port N$($m.flashMB)"){return}
python -m esptool --chip esp32 --port $Port write_flash 0x0 merged-firmware.bin
if($LASTEXITCODE){throw 'Ошибка записи, проверьте питание и USB'}
Write-Host 'Запись завершена. Откройте Monitor_Device.bat.'
