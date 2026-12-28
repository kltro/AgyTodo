param(
    [string]$Remote = "gdrive:AgyDockSync",
    [string]$DeviceName = $env:COMPUTERNAME,
    [switch]$RegisterScheduledTask,
    [switch]$NoSyncTodos
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SyncPy = Join-Path $ScriptDir "agy_sync.py"

Write-Host "=== AgyDock Windows 多机同步向导 ===" -ForegroundColor Cyan

# 1. 检查 Python
$pythonCmd = Get-Command python -ErrorAction SilentlyContinue
if (-not $pythonCmd) {
    $pythonCmd = Get-Command python3 -ErrorAction SilentlyContinue
}
if (-not $pythonCmd) {
    Write-Host "未检测到 Python 3，请先安装 Python 3（例如：winget install Python.Python.3.12）" -ForegroundColor Red
    exit 1
}
Write-Host "Python: $($pythonCmd.Source)"

# 2. 检查 rclone
$rcloneCmd = Get-Command rclone -ErrorAction SilentlyContinue
if (-not $rcloneCmd) {
    Write-Host "未检测到 rclone，请先在终端执行：winget install Rclone.Rclone" -ForegroundColor Yellow
    Write-Host "安装完成后重新打开终端再运行本脚本。" -ForegroundColor Yellow
    exit 1
}
Write-Host "rclone: $($rcloneCmd.Source)"

# 3. 检查远端是否已授权
$remotePrefix = ($Remote -split ":")[0] + ":"
$remotes = & $rcloneCmd.Source listremotes
if ($remotes -notcontains $remotePrefix) {
    Write-Host "尚未检测到 rclone 远端 '$remotePrefix'，现在启动 rclone config 进行 Google Drive 授权..." -ForegroundColor Yellow
    Write-Host "提示：选择 n (New remote) -> 名称填 $($remotePrefix.TrimEnd(':')) -> 类型选 drive (Google Drive) -> 其余回车默认并在浏览器完成授权。" -ForegroundColor Gray
    & $rcloneCmd.Source config
}

# 4. 初始化配置并执行首次同步
$syncArgs = @("--remote", $Remote, "--name", $DeviceName, "--enable")
if ($NoSyncTodos) {
    $syncArgs += "--no-sync-todos"
}
& $pythonCmd.Source $SyncPy init @syncArgs
& $pythonCmd.Source $SyncPy sync @syncArgs

# 5. 可选：仅当显式传入 -RegisterScheduledTask 时才注册 Windows 定时同步任务
if ($RegisterScheduledTask) {
    $taskName = "AgyDockCloudSync"
    $action = New-ScheduledTaskAction -Execute $pythonCmd.Source -Argument "`"$SyncPy`" sync"
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -Hidden
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Write-Host "已注册 Windows 计划任务 '$taskName'（每 5 分钟自动同步一次）。" -ForegroundColor Green
} else {
    Write-Host "同步已完成。可随时运行：`"$($pythonCmd.Source)`" `"$SyncPy`" sync / todos [--local-only] / stats" -ForegroundColor Green
    Write-Host "启动 Windows 桌面图形界面：powershell -ExecutionPolicy Bypass -File windows\launch.ps1（或直接下载 Release 中的 AgyDock.exe）" -ForegroundColor Cyan
    Write-Host "如需仅同步 Token（不同步待办），可加参数 -NoSyncTodos 或运行 agy_sync.py sync --no-sync-todos。" -ForegroundColor Gray
    Write-Host "如需开启每 5 分钟后台定时同步，可附加参数 -RegisterScheduledTask 重新运行本脚本。" -ForegroundColor Gray
}
