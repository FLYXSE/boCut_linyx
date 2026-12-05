<#
.SYNOPSIS
    Терминальный установщик boCut Studio (open-source, без Nuitka/PyInstaller).
.DESCRIPTION
    Ставит uv, Python 3.12, зависимости, бинарники (ffmpeg/yt-dlp/deno) и ярлыки.
    Работает в Windows PowerShell 5.1 и PowerShell 7. Код отдельно от данных:
    обновления (bocut update) не затирают проекты и настройки.
.PARAMETER InstallDir
    Папка программы (по умолчанию %LOCALAPPDATA%\boCut\app).
.PARAMETER DataDir
    Папка данных пользователя (по умолчанию %LOCALAPPDATA%\boCut\data).
.PARAMETER Branch
    Ветка GitHub для удалённой установки (по умолчанию main).
.PARAMETER Update
    Быстрое обновление поверх существующей установки.
.PARAMETER Uninstall
    Аккуратное удаление программы и ярлыков.
#>
[CmdletBinding()]
param(
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA "boCut\app"),
    [string]$DataDir = (Join-Path $env:LOCALAPPDATA "boCut\data"),
    [string]$Branch = "main",
    [switch]$Update,
    [switch]$Uninstall
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = "SilentlyContinue"
$env:PYTHONIOENCODING = "utf-8"
$env:PYTHONUTF8 = "1"

function Write-Step($msg)  { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)    { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-Warn2($msg) { Write-Host "  [!] $msg" -ForegroundColor Yellow }
function Write-Err2($msg)  { Write-Host "  [X] $msg" -ForegroundColor Red }
function Fail($msg)        { Write-Err2 $msg; exit 1 }

$RepoUrl = "https://github.com/JAGUARWR/boCut_"

# Автоподхват системного прокси Windows для uv/загрузок (uv не читает системный прокси сам).
if (-not $env:HTTPS_PROXY -and -not $env:HTTP_PROXY) {
    try {
        $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction Stop
        if ($reg.ProxyEnable -eq 1 -and $reg.ProxyServer) {
            $ps = [string]$reg.ProxyServer
            if ($ps -match "=") {
                $parts = @{}
                foreach ($kv in ($ps -split ";")) {
                    if ($kv -match "=") { $k, $v = $kv -split "=", 2; $parts[$k] = $v }
                }
                if ($parts["https"]) { $ps = $parts["https"] } elseif ($parts["http"]) { $ps = $parts["http"] }
            }
            if ($ps -and $ps -notmatch "://") { $ps = "http://$ps" }
            if ($ps) {
                $env:HTTP_PROXY = $ps; $env:HTTPS_PROXY = $ps
                Write-Ok "Системный прокси подхвачен: $ps"
            }
        }
    } catch { }
}

# ---------------------------------------------------------------- Uninstall
if ($Uninstall) {
    Write-Step "Удаление boCut Studio"
    $shell = New-Object -ComObject WScript.Shell
    foreach ($lnk in @(
        (Join-Path ([Environment]::GetFolderPath("Desktop")) "boCut Studio.lnk"),
        (Join-Path ([Environment]::GetFolderPath("Programs")) "boCut Studio.lnk")
    )) {
        if (Test-Path $lnk) { Remove-Item $lnk -Force; Write-Ok "Ярлык удалён: $lnk" }
    }
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if ($userPath -and ($userPath -split ";" | Where-Object { $_ -eq $InstallDir })) {
        $newPath = (($userPath -split ";") | Where-Object { $_ -and $_ -ne $InstallDir }) -join ";"
        [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
        Write-Ok "InstallDir убран из PATH"
    }
    $removeData = Read-Host "Удалить также проекты и настройки ($DataDir)? [y/N]"
    if ($removeData -eq "y" -or $removeData -eq "Y") {
        if (Test-Path $DataDir) { Remove-Item $DataDir -Recurse -Force; Write-Ok "Данные удалены" }
    } else {
        Write-Warn2 "Данные сохранены: $DataDir"
    }
    if (Test-Path $InstallDir) {
        Remove-Item $InstallDir -Recurse -Force
        Write-Ok "Программа удалена: $InstallDir"
    }
    Write-Host "boCut Studio удалён." -ForegroundColor Green
    exit 0
}

Write-Host ""
Write-Host "  boCut Studio — установка через терминал (uv)" -ForegroundColor Magenta
Write-Host "  Код: $InstallDir" -ForegroundColor DarkGray
Write-Host "  Данные: $DataDir" -ForegroundColor DarkGray
Write-Host ""

# ---------------------------------------------------------------- Этап 1: uv
Write-Step "Этап 1/5: проверка uv"
$uvCmd = Get-Command uv -ErrorAction SilentlyContinue
$uvLocal = Join-Path $env:USERPROFILE ".local\bin\uv.exe"
if (-not $uvCmd -and (Test-Path $uvLocal)) {
    $env:PATH = (Join-Path $env:USERPROFILE ".local\bin") + ";" + $env:PATH
    $uvCmd = Get-Command uv -ErrorAction SilentlyContinue
}
if (-not $uvCmd) {
    Write-Warn2 "uv не найден — устанавливаю официальный uv"
    try {
        Invoke-RestMethod -Uri "https://astral.sh/uv/install.ps1" | Invoke-Expression
    } catch {
        Fail "Не удалось установить uv: $($_.Exception.Message)"
    }
    $env:PATH = (Join-Path $env:USERPROFILE ".local\bin") + ";" + $env:PATH
    $uvCmd = Get-Command uv -ErrorAction SilentlyContinue
    if (-not $uvCmd) { Fail "uv не появился в PATH после установки" }
}
Write-Ok ("uv: " + (& uv --version))

# ---------------------------------------------------------------- Этап 2: исходники
Write-Step "Этап 2/5: исходники boCut"
$localSource = $null
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot "pyproject.toml")) -and (Test-Path (Join-Path $PSScriptRoot "studio\desktop.py"))) {
    $localSource = $PSScriptRoot
}

if ($localSource -and ((Resolve-Path $localSource).Path -eq (Resolve-Path $InstallDir -ErrorAction SilentlyContinue).Path)) {
    Write-Ok "Запуск из уже установленной папки — копирую не требуется"
} elseif ($localSource) {
    Write-Ok "Локальный источник: $localSource"
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $rc = (Start-Process robocopy -ArgumentList @(
        "`"$localSource`"", "`"$InstallDir`"", "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NP",
        "/XD", ".git", ".venv", "node_modules", "__pycache__", "data", "logs", "temp", "output",
        "projects", "models_cache", "tools", "bin", ".qwen", "desktop.build", "desktop.dist", "staged_app",
        "/XF", "*.mp4", "*.mkv", "*.wav", "*.db", "*.db-wal", "*.db-shm", "*.log", "*.map",
        ".env", "config.local.json", "bot_last_settings.json", "presets_webcams.json",
        "youtube_cookies.txt", "hardware_probe.json", "nuitka-crash-report.xml", ".bocut_install.json"
    ) -Wait -NoNewWindow -PassThru).ExitCode
    if ($rc -ge 8) { Fail "robocopy завершился с ошибкой (код $rc)" }
    Write-Ok "Исходники скопированы в $InstallDir"
} else {
    Write-Warn2 "Удалённая установка: скачиваю архив $RepoUrl ($Branch)"
    $tmpZip = Join-Path $env:TEMP "bocut-$Branch.zip"
    $tmpExtract = Join-Path $env:TEMP "bocut-extract-$([guid]::NewGuid().ToString('N'))"
    try {
        Invoke-WebRequest -Uri "$RepoUrl/archive/refs/heads/$Branch.zip" -OutFile $tmpZip -UseBasicParsing
    } catch {
        Fail "Не удалось скачать архив (проверьте сеть/прокси): $($_.Exception.Message)"
    }
    Expand-Archive -Path $tmpZip -DestinationPath $tmpExtract -Force
    $inner = Get-ChildItem -Path $tmpExtract -Directory | Select-Object -First 1
    if (-not $inner) { Fail "Архив пуст" }
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $rc = (Start-Process robocopy -ArgumentList @(
        "`"$($inner.FullName)`"", "`"$InstallDir`"", "/E", "/NFL", "/NDL", "/NJH", "/NJS", "/NP",
        "/XD", ".venv", "data", "bin",
        "/XF", ".bocut_install.json"
    ) -Wait -NoNewWindow -PassThru).ExitCode
    if ($rc -ge 8) { Fail "robocopy архива завершился с ошибкой (код $rc)" }
    Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
    Remove-Item $tmpExtract -Recurse -Force -ErrorAction SilentlyContinue
    Write-Ok "Исходники распакованы в $InstallDir"
}

if (-not (Test-Path (Join-Path $InstallDir "studio\desktop.py"))) {
    Fail "В $InstallDir нет studio\desktop.py — установка невозможна"
}

# ---------------------------------------------------------------- Этап 3: Python + зависимости
Write-Step "Этап 3/5: Python 3.12 и зависимости (uv)"
$venvDir = Join-Path $InstallDir ".venv"
$venvPy = Join-Path $venvDir "Scripts\python.exe"
if (-not (Test-Path $venvPy)) {
    & uv venv --python 3.12 $venvDir
    if ($LASTEXITCODE -ne 0) { Fail "uv venv не создал окружение Python 3.12" }
}
Write-Ok "venv: $venvDir"
$reqFile = Join-Path $InstallDir "requirements.txt"
& uv pip install --python $venvPy -r $reqFile
if ($LASTEXITCODE -ne 0) { Fail "uv pip install завершился с ошибкой" }
Write-Ok "Зависимости установлены"

# ---------------------------------------------------------------- Этап 4: бинарники
Write-Step "Этап 4/5: бинарники ffmpeg/ffprobe/yt-dlp/deno"
$binDir = Join-Path $InstallDir "bin"
$modelsDir = Join-Path $InstallDir "assets\models"
& $venvPy (Join-Path $InstallDir "build\prepare_vendor.py") --bin-dir $binDir --models-dir $modelsDir
if ($LASTEXITCODE -ne 0) { Fail "prepare_vendor не подготовил бинарники" }
Write-Ok "Бинарники готовы: $binDir"

# ---------------------------------------------------------------- Этап 5: запуск, PATH, ярлыки
Write-Step "Этап 5/5: команда bocut, PATH и ярлыки"
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null

# Маркер установки: код отдельно от данных (обновления не затирают DataDir).
$marker = @{
    install_dir = $InstallDir
    data_dir    = $DataDir
    branch      = $Branch
    version     = "1.1.4"
} | ConvertTo-Json
[System.IO.File]::WriteAllText((Join-Path $InstallDir ".bocut_install.json"), $marker, (New-Object System.Text.UTF8Encoding $false))

# bocut.cmd
$cmdPath = Join-Path $InstallDir "bocut.cmd"
$cmdContent = @'
@echo off
setlocal
set "BOCUT_HOME=%~dp0"
if "%~1"=="" goto run
if /i "%~1"=="update" goto update
if /i "%~1"=="doctor" goto doctor
if /i "%~1"=="uninstall" goto uninstall
echo Unknown command: %~1  (use: bocut ^| update ^| doctor ^| uninstall)
exit /b 1
:run
start "" "%BOCUT_HOME%.venv\Scripts\pythonw.exe" "%BOCUT_HOME%studio\desktop.py"
exit /b 0
:update
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOCUT_HOME%install.ps1" -Update -InstallDir "%BOCUT_HOME%."
exit /b 0
:doctor
"%BOCUT_HOME%.venv\Scripts\python.exe" "%BOCUT_HOME%studio\desktop.py" --doctor
exit /b 0
:uninstall
powershell -NoProfile -ExecutionPolicy Bypass -File "%BOCUT_HOME%install.ps1" -Uninstall -InstallDir "%BOCUT_HOME%."
exit /b 0
'@
[System.IO.File]::WriteAllText($cmdPath, $cmdContent, (New-Object System.Text.UTF8Encoding $false))
Write-Ok "bocut.cmd создан"

# PATH (HKCU\Environment)
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (-not $userPath) { $userPath = "" }
if (-not (($userPath -split ";") | Where-Object { $_ -eq $InstallDir })) {
    $newPath = if ($userPath.TrimEnd(";")) { $userPath.TrimEnd(";") + ";" + $InstallDir } else { $InstallDir }
    [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
    Write-Ok "InstallDir добавлен в пользовательский PATH (новые окна терминала)"
} else {
    Write-Ok "InstallDir уже в PATH"
}

# Ярлыки (Рабочий стол + Пуск), запуск через pythonw.exe без консоли.
$shell = New-Object -ComObject WScript.Shell
$pythonw = Join-Path $venvDir "Scripts\pythonw.exe"
$icon = Join-Path $InstallDir "assets\icon.ico"
foreach ($folder in @([Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("Programs"))) {
    $lnk = Join-Path $folder "boCut Studio.lnk"
    $sc = $shell.CreateShortcut($lnk)
    $sc.TargetPath = $pythonw
    $sc.Arguments = "`"$(Join-Path $InstallDir 'studio\desktop.py')`""
    $sc.WorkingDirectory = $InstallDir
    if (Test-Path $icon) { $sc.IconLocation = $icon }
    $sc.Description = "boCut Studio — нарезка видео в Shorts/Reels"
    $sc.Save()
}
Write-Ok "Ярлыки созданы (Рабочий стол и меню Пуск)"

Write-Host ""
Write-Host "  Готово! boCut Studio установлен." -ForegroundColor Green
Write-Host ""
Write-Host "  Запуск:    bocut   (или ярлык 'boCut Studio' на рабочем столе)" -ForegroundColor White
Write-Host "  Обновление: bocut update" -ForegroundColor White
Write-Host "  Диагностика: bocut doctor" -ForegroundColor White
Write-Host "  Удаление:  bocut uninstall" -ForegroundColor White
Write-Host ""
Write-Host "  Откройте НОВОЕ окно терминала, чтобы команда bocut появилась в PATH." -ForegroundColor DarkGray
Write-Host "  Данные и проекты: $DataDir" -ForegroundColor DarkGray
Write-Host ""
