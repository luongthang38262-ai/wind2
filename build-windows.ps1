# build-windows.ps1 —— 在 Windows 上把 vcam-rootless 编成 .deb
#
# 用法（普通 PowerShell 即可，脚本里会用 sudo 提示 WSL 密码）：
#     powershell -ExecutionPolicy Bypass -File .\build-windows.ps1
#
# 没有 WSL 发行版时，先以【管理员】身份执行：
#     wsl --install -d Ubuntu     然后重启一次，再跑本脚本

$ErrorActionPreference = "Stop"
$proj = Split-Path -Parent $MyInvocation.MyCommand.Path

Write-Host ""
Write-Host "==> 工程目录: $proj" -ForegroundColor Cyan

# ---------- 1. WSL 检查 ----------
$raw = ""
try { $raw = (wsl -l -q 2>$null | Out-String) } catch { $raw = "" }
$hasDistro = $raw -match "[A-Za-z]"

if (-not $hasDistro) {
    Write-Host ""
    Write-Host "==> 没检测到 WSL 发行版，编不了。" -ForegroundColor Yellow
    Write-Host "    先以管理员身份执行（装完重启一次）：" -ForegroundColor Yellow
    Write-Host "        wsl --install -d Ubuntu" -ForegroundColor White
    Write-Host "    重启后再跑本脚本。" -ForegroundColor Yellow
    exit 1
}

# ---------- 2. 路径 ----------
$wslPath = (wsl wslpath -a "$proj" 2>$null | Out-String).Trim()
if (-not $wslPath) {
    Write-Host "==> wslpath 转换失败，确认 WSL 能正常启动：wsl -- uname -a" -ForegroundColor Red
    exit 1
}
Write-Host "==> WSL 路径: $wslPath" -ForegroundColor Cyan

# ---------- 3. 编译 ----------
Write-Host ""
Write-Host "==> 开始编译（首次约 5-15 分钟：装依赖 + 拉 theos + 拉 iOS SDK）" -ForegroundColor Cyan
Write-Host "    中途提示 [sudo] password 时，输入你 WSL 里那个用户密码（不回显）" -ForegroundColor DarkGray
Write-Host ""

wsl -- bash -lc "cd '$wslPath' && bash build.sh"
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "==> 编译失败，把上面最后 30 行发我" -ForegroundColor Red
    exit $LASTEXITCODE
}

# ---------- 4. 产物 ----------
$pkgDir = Join-Path $proj "packages"
$debs = @()
if (Test-Path $pkgDir) { $debs = @(Get-ChildItem $pkgDir -Filter *.deb) }

Write-Host ""
if ($debs.Count -gt 0) {
    foreach ($d in $debs) {
        Write-Host ("==> 出包成功: " + $d.FullName + "  (" + [math]::Round($d.Length / 1KB, 1) + " KB)") -ForegroundColor Green
    }
    Write-Host ""
    Write-Host "下一步：把这个 deb 传到手机 /var/mobile/Documents/，然后" -ForegroundColor Cyan
    Write-Host "    ssh root@<手机IP>" -ForegroundColor White
    Write-Host "    /var/jb/usr/bin/dpkg -i /var/mobile/Documents/<上面那个 deb>" -ForegroundColor White
    Write-Host "    killall -9 SpringBoard" -ForegroundColor White
} else {
    Write-Host "==> 没找到 deb，看上面的编译输出" -ForegroundColor Yellow
}
