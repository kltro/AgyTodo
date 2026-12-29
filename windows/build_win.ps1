param(
    [string]$Version = "2.0.5"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$WinDir = Join-Path $RepoRoot "windows"

Set-Location $RepoRoot

$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) { $pythonCmd = Get-Command python3 -ErrorAction SilentlyContinue }
if (-not $pythonCmd) {
    Write-Host "未找到 Python 3，请先安装 Python 3.11+。" -ForegroundColor Red
    exit 1
}

Write-Host "=== 1. 安装/检查打包依赖 ===" -ForegroundColor Cyan
& $pythonCmd.Source -m pip install -r (Join-Path $WinDir "requirements.txt")

Write-Host "=== 2. 生成 Windows 应用图标 ===" -ForegroundColor Cyan
$IconPath = Join-Path $WinDir "app.ico"
& $pythonCmd.Source (Join-Path $WinDir "gen_icon.py") $IconPath

Write-Host "=== 3. PyInstaller 打包 AgyDock.exe ===" -ForegroundColor Cyan
& $pythonCmd.Source -m PyInstaller `
    --noconfirm `
    --clean `
    --windowed `
    --onedir `
    --name AgyDock `
    --icon $IconPath `
    --add-data "windows\ui;ui" `
    --add-data "windows\app.ico;." `
    --add-data "scripts\agy_sync.py;scripts" `
    --collect-all webview `
    --collect-all pythonnet `
    --collect-all clr_loader `
    --hidden-import pystray._win32 `
    --hidden-import PIL._tkinter_finder `
    (Join-Path $WinDir "agydock_win.py")

Write-Host "=== 4. 运行 AgyDock.exe --self-test 冒烟验证 ===" -ForegroundColor Cyan
$ExePath = Join-Path $RepoRoot "dist\AgyDock\AgyDock.exe"
& $ExePath --self-test
if ($LASTEXITCODE -ne 0) {
    Write-Host "自检失败，中止打包。" -ForegroundColor Red
    exit $LASTEXITCODE
}

Write-Host "=== 5. 生成 ZIP 交付包与 SHA-256 校验文件 ===" -ForegroundColor Cyan
$ZipName = "AgyDock-v$Version-Windows-x64.zip"
$ZipPath = Join-Path $RepoRoot "dist\$ZipName"
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
Compress-Archive -Path (Join-Path $RepoRoot "dist\AgyDock") -DestinationPath $ZipPath -Force
$Hash = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
"$Hash  $ZipName" | Set-Content -Path "$ZipPath.sha256" -Encoding Ascii

Write-Host "打包完成：$ZipPath" -ForegroundColor Green
Write-Host "SHA256：$Hash" -ForegroundColor Green
