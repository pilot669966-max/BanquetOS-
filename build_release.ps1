# Релизная сборка BanquetOS: проверки окружения, тесты, AAB, split-APK и символы обфускации.
# Запуск: powershell -ExecutionPolicy Bypass -File .\build_release.ps1
# Скрипт не печатает пароли и значения из .env; keystore и пароли не должны лежать в репозитории.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Invoke-Flutter {
    param([Parameter(Mandatory = $true)][string[]]$FlutterArgs)
    Write-Host "> flutter $($FlutterArgs -join ' ')" -ForegroundColor Cyan
    & flutter @FlutterArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Команда flutter $($FlutterArgs -join ' ') завершилась с кодом $LASTEXITCODE"
    }
}

function Get-EnvValue {
    param([Parameter(Mandatory = $true)][string[]]$Names)
    foreach ($name in $Names) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            return $value.Trim()
        }
    }
    return $null
}

function Test-ReleaseEnvironment {
    # 1. Flutter в PATH
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        throw "Flutter SDK не найден в PATH. Установите Flutter и добавьте каталог bin в PATH, затем повторите запуск."
    }

    # 2. Версия из pubspec.yaml
    $pubspecPath = Join-Path $PSScriptRoot 'pubspec.yaml'
    if (-not (Test-Path -LiteralPath $pubspecPath -PathType Leaf)) {
        throw "Не найден pubspec.yaml в корне проекта: $pubspecPath"
    }
    $pubspecText = Get-Content -LiteralPath $pubspecPath -Raw -Encoding UTF8
    $versionMatch = [regex]::Match($pubspecText, '(?m)^\s*version:\s*([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)(?:\+([0-9]+))?\s*(?:#.*)?$')
    if (-not $versionMatch.Success) {
        throw "Не удалось разобрать строку version в pubspec.yaml (ожидается формат X.Y.Z+N)."
    }
    $appVersion = $versionMatch.Groups[1].Value
    $appBuildNumber = if ($versionMatch.Groups[2].Success) { $versionMatch.Groups[2].Value } else { '1' }
    Write-Host "Версия из pubspec.yaml: APP_VERSION=$appVersion, APP_BUILD_NUMBER=$appBuildNumber" -ForegroundColor Cyan

    # 3. .env: только публичные переменные, без запрещённых секретов
    $envPath = Join-Path $PSScriptRoot '.env'
    if (-not (Test-Path -LiteralPath $envPath -PathType Leaf)) {
        throw "Не найден файл .env. Скопируйте .env.example в .env и заполните публичные SUPABASE_URL, SUPABASE_ANON_KEY, WORKER_URL. Секреты (Gemini, service_role и т.п.) в .env хранить нельзя."
    }
    $allowedEnvKeys = @('SUPABASE_URL', 'SUPABASE_ANON_KEY', 'WORKER_URL', 'SYNC_WORKER_URL')
    $forbiddenKeyPattern = '(?i)(SECRET|PRIVATE|SERVICE_ROLE|PASSWORD|PASSWD|TOKEN|GEMINI|API_KEY|ACCESS_KEY|AUTH_KEY)'
    $forbiddenValuePattern = '(?i)(service_role|-----BEGIN|sk-[A-Za-z0-9_-]{16,}|AIza[0-9A-Za-z_-]{20,}|ghp_[A-Za-z0-9]{20,}|xox[baprs]-)'
    $envLines = Get-Content -LiteralPath $envPath -Encoding UTF8
    $lineNumber = 0
    foreach ($rawLine in $envLines) {
        $lineNumber++
        $line = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($line) -or $line.StartsWith('#')) { continue }
        $eqIndex = $line.IndexOf('=')
        if ($eqIndex -lt 1) {
            throw "Некорректная строка $lineNumber в .env: ожидается KEY=VALUE."
        }
        $key = $line.Substring(0, $eqIndex).Trim()
        $value = $line.Substring($eqIndex + 1).Trim()
        # Значения не выводим — только имя ключа и номер строки.
        if ($key -match $forbiddenKeyPattern) {
            throw "В .env найдена запрещённая секретная переменная '$key' (строка $lineNumber). В .env допускаются только публичные ключи: $($allowedEnvKeys -join ', '). Секреты задавайте на сервере/в Cloudflare Worker Secret."
        }
        if ($allowedEnvKeys -notcontains $key) {
            throw "В .env найдена неизвестная переменная '$key' (строка $lineNumber). Допустимы только публичные ключи: $($allowedEnvKeys -join ', ')."
        }
        if ($value -match $forbiddenValuePattern) {
            throw "Значение переменной '$key' (строка $lineNumber) похоже на секретный ключ. В .env допускаются только публичные ключи; секреты не должны попадать в приложение."
        }
    }
    Write-Host 'Проверка .env пройдена: только публичные переменные.' -ForegroundColor Green

    # 4. Подпись Android: android/key.properties или переменные окружения (без вывода паролей)
    $keyPropertiesPath = Join-Path $PSScriptRoot 'android\key.properties'
    $envKeystorePath = Get-EnvValue -Names @('ANDROID_KEYSTORE_PATH', 'KEYSTORE_PATH')
    $envStorePassword = Get-EnvValue -Names @('ANDROID_KEYSTORE_PASSWORD', 'KEYSTORE_PASSWORD')
    $envKeyAlias = Get-EnvValue -Names @('ANDROID_KEY_ALIAS', 'KEY_ALIAS')
    $envKeyPassword = Get-EnvValue -Names @('ANDROID_KEY_PASSWORD', 'KEY_PASSWORD')
    $hasAnySigningEnv = @($envKeystorePath, $envStorePassword, $envKeyAlias, $envKeyPassword) | Where-Object { $_ }

    if ($hasAnySigningEnv) {
        $missing = @()
        if (-not $envKeystorePath) { $missing += 'ANDROID_KEYSTORE_PATH (или KEYSTORE_PATH)' }
        if (-not $envStorePassword) { $missing += 'ANDROID_KEYSTORE_PASSWORD (или KEYSTORE_PASSWORD)' }
        if (-not $envKeyAlias) { $missing += 'ANDROID_KEY_ALIAS (или KEY_ALIAS)' }
        if (-not $envKeyPassword) { $missing += 'ANDROID_KEY_PASSWORD (или KEY_PASSWORD)' }
        if ($missing.Count -gt 0) {
            throw "Настройка подписи через переменные окружения неполная. Не заданы: $($missing -join ', '). Пароли в чат/логи не выводятся."
        }
        if (-not (Test-Path -LiteralPath $envKeystorePath -PathType Leaf)) {
            throw "Файл keystore не найден по пути из ANDROID_KEYSTORE_PATH/KEYSTORE_PATH: $envKeystorePath. Проверьте путь; сам keystore не должен храниться в репозитории."
        }
        Write-Host 'Подпись: используется keystore из переменных окружения.' -ForegroundColor Green
    }
    elseif (Test-Path -LiteralPath $keyPropertiesPath -PathType Leaf) {
        if ((Get-Item -LiteralPath $keyPropertiesPath).Length -eq 0) {
            throw "Файл android\key.properties пуст. Укажите в нём storeFile, storePassword, keyAlias, keyPassword."
        }
        Write-Host 'Подпись: используется android\key.properties (содержимое не выводится).' -ForegroundColor Green
    }
    else {
        throw @"
Подпись Android не настроена. Сборка остановлена до запуска flutter.
Вариант 1: создайте android\key.properties (не коммитить!) с полями:
  storeFile=<путь к .jks/.keystore вне репозитория>
  storePassword=<пароль>
  keyAlias=<алиас ключа>
  keyPassword=<пароль>
Вариант 2: задайте переменные окружения ANDROID_KEYSTORE_PATH, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD
  (также поддерживаются KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD).
Keystore (*.jks/*.keystore) и пароли не храните в репозитории; пароли скрипт не печатает.
"@
    }

    return @{ AppVersion = $appVersion; AppBuildNumber = $appBuildNumber }
}

try {
    $releaseInfo = Test-ReleaseEnvironment
    $dartDefines = @(
        "--dart-define=APP_VERSION=$($releaseInfo.AppVersion)",
        "--dart-define=APP_BUILD_NUMBER=$($releaseInfo.AppBuildNumber)"
    )
    $symbolsPath = 'build/app/outputs/symbols'
    $commonBuildArgs = @('--release', '--obfuscate', "--split-debug-info=$symbolsPath") + $dartDefines

    Invoke-Flutter -FlutterArgs @('analyze', '--no-pub')
    Invoke-Flutter -FlutterArgs @('test')
    Invoke-Flutter -FlutterArgs @('clean')
    Invoke-Flutter -FlutterArgs @('pub', 'get')

    Invoke-Flutter -FlutterArgs (@('build', 'appbundle') + $commonBuildArgs)
    Invoke-Flutter -FlutterArgs (@('build', 'apk', '--split-per-abi') + $commonBuildArgs)

    $aabPath = Join-Path $PSScriptRoot 'build\app\outputs\bundle\release\app-release.aab'
    $apkDir = Join-Path $PSScriptRoot 'build\app\outputs\flutter-apk'
    $symbolsDir = Join-Path $PSScriptRoot $symbolsPath

    if (-not (Test-Path -LiteralPath $aabPath -PathType Leaf)) {
        throw "AAB не найден после сборки: $aabPath"
    }
    $apkFiles = @(Get-ChildItem -LiteralPath $apkDir -Filter 'app-*-release.apk' -File -ErrorAction SilentlyContinue)
    if ($apkFiles.Count -eq 0) {
        throw "Split-APK не найдены после сборки в каталоге: $apkDir"
    }
    if (-not (Test-Path -LiteralPath $symbolsDir -PathType Container)) {
        throw "Каталог символов обфускации не найден: $symbolsDir"
    }

    Write-Host ''
    Write-Host 'Готово. Артефакты релизной сборки:' -ForegroundColor Green
    Write-Host "AAB: $aabPath"
    foreach ($apk in $apkFiles) {
        Write-Host "APK: $($apk.FullName)"
    }
    Write-Host "Символы обфускации: $symbolsDir"
}
catch {
    Write-Host "ОШИБКА: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
