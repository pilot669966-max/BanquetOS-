# Релизная сборка BanquetOS с обфускацией и split-per-abi.
# Запуск: powershell -ExecutionPolicy Bypass -File .\build_release.ps1
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Invoke-Flutter {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$FlutterArgs)
    & flutter @FlutterArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Команда flutter $($FlutterArgs -join ' ') завершилась с кодом $LASTEXITCODE"
    }
}

Invoke-Flutter clean
Invoke-Flutter pub get
Invoke-Flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols

Write-Host 'Готово. APK: build/app/outputs/flutter-apk/app-*-release.apk'
Write-Host 'Символы обфускации: build/app/outputs/symbols/'
