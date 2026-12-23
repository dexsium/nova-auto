param([ValidateSet('S3_N16R8','CLASSIC')][string]$Board='S3_N16R8',[ValidateSet('4','8','16')][string]$Flash='16',[ValidateSet('DEVELOPMENT','HARDWARE','SIMULATION','PRODUCTION')][string]$Profile='DEVELOPMENT')
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $PSScriptRoot
if ($Board -eq 'S3_N16R8' -and $Flash -ne '16'){throw 'S3 N16R8 requires -Flash 16'}
$chip=if ($Board -eq 'CLASSIC'){'esp32'}else{'esp32s3'}
& "$PSScriptRoot\Setup_Environment.ps1" -Chip $chip
if($Profile -eq 'PRODUCTION'){Write-Warning 'Профиль для проверки сборки. Серийная инсталляция не разрешена.'}
$build="build-$Board-n$Flash-$Profile"
python "$env:IDF_PATH\tools\idf.py" -B $build "-DIDF_TARGET=$chip" "-DNOVA_BOARD=$Board" "-DNOVA_FLASH=$Flash" "-DNOVA_PROFILE=$Profile" build
if ($LASTEXITCODE){throw 'Ошибка компиляции ESP-IDF. Проверьте журнал и свободное место.'}
python "$env:IDF_PATH\tools\idf.py" -B $build size
if ($LASTEXITCODE){throw 'Размеры приложения не проверены'}
python tools/package.py $Flash $Profile $build
if ($LASTEXITCODE){throw 'Ошибка проверки таблицы разделов или упаковки'}
Write-Host "Комплект создан в $build\kit. Записи в контроллер не было."
