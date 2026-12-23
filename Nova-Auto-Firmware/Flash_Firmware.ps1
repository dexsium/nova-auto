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
$chip=$m.target
if ($chip -eq 'esp32s3' -and $m.controller -eq 'ESP32-S3-DevKitC-1-N16R8' -and $m.flashMB -eq 16 -and $m.psramMB -eq 8 -and $m.bootOffset -eq 0){$offset=0;$chipId=9}
elseif ($chip -eq 'esp32' -and $m.controller -eq "ESP32-WROOM-32E-N$($m.flashMB)" -and $m.bootOffset -eq 4096){$offset=4096;$chipId=0}
else{throw 'Board or flash profile mismatch'}
$raw=[IO.File]::ReadAllBytes((Resolve-Path -LiteralPath 'merged-firmware.bin').Path)
foreach($pos in $offset,0x20000){
 if($raw[$pos] -ne 0xe9 -or [BitConverter]::ToUInt16($raw, $pos+12) -ne $chipId){throw 'Wrong CPU in image'}
}
Write-Host "Nova Auto $($m.controller) $($m.profile)"
$ports=[System.IO.Ports.SerialPort]::GetPortNames()
Write-Host "Доступны $ports"
if(!$Port){$Port=Read-Host 'COM-порт новой платы Nova Auto'}
if($Port -notmatch '^COM[0-9]+$' -or $Port -notin $ports){throw 'Неизвестный порт'}
if((Read-Host "Отключите платы других проектов. Для проверки пустой платы введите CHECK $Port") -cne "CHECK $Port"){return}
$env:PYTHONUTF8='1'
$probe=python -m esptool --chip $chip --port $Port flash_id
$probe | Write-Output
if($LASTEXITCODE -ne 0 -or ($probe -join ' ') -notmatch ('Detected flash size:\s*'+$m.flashMB+'MB\b')){throw 'Тип ESP32 или объём Flash не совпадает. Запись запрещена.'}
$temp=[IO.Path]::GetTempFileName()
try {
 $bytes=[int]$m.flashMB * 1MB
 if($m.flashMB -notin 4,8,16){throw 'Неподдерживаемый объём памяти'}
 python -m esptool --chip $chip --port $Port --baud 460800 read_flash 0x0 $bytes $temp
 if($LASTEXITCODE -ne 0){throw 'Невозможно проверить содержимое памяти'}
 python -c "import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes();sys.exit(0 if len(b)==int(sys.argv[2]) and b.count(255)==len(b) else 1)" $temp $bytes
 if($LASTEXITCODE -ne 0){throw 'Обнаружены существующие данные, загрузчик или таблица разделов. Запись отменена.'}
} finally {Remove-Item -LiteralPath $temp}
if((Read-Host "Для первой записи на отдельную чистую плату введите NOVA $Port $($m.controller)") -cne "NOVA $Port $($m.controller)"){return}
python -m esptool --chip $chip --port $Port write_flash 0x0 merged-firmware.bin
if($LASTEXITCODE){throw 'Ошибка записи, проверьте питание и USB'}
Write-Host 'Запись завершена. Откройте Monitor_Device.bat.'
