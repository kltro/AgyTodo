$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$WinDir = Join-Path $RepoRoot "windows"

$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) { $pythonCmd = Get-Command python3 -ErrorAction SilentlyContinue }
if (-not $pythonCmd) {
    Write-Host "未检测到 Python 3，请先安装 Python 3（winget install Python.Python.3.12）。" -ForegroundColor Red
    exit 1
}

& $pythonCmd.Source -c "import webview, pystray, PIL" 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "首次运行，正在安装 AgyDock Windows 界面依赖 (pywebview / pystray / Pillow)..." -ForegroundColor Yellow
    & $pythonCmd.Source -m pip install -r (Join-Path $WinDir "requirements.txt")
}

$Entry = Join-Path $WinDir "agydock_win.py"
$pythonw = Get-Command pythonw -ErrorAction SilentlyContinue
if ($pythonw) {
    Start-Process -FilePath $pythonw.Source -ArgumentList "`"$Entry`"" -WorkingDirectory $RepoRoot
    Write-Host "已启动 AgyDock Windows 桌面浮窗（后台托盘运行）。" -ForegroundColor Green
} else {
    & $pythonCmd.Source $Entry
}
