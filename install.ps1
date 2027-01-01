<#
.SYNOPSIS
    將 antigravity-thought-language 插件安裝或更新至 Antigravity 全域插件目錄（Windows 10 / 11）。
.DESCRIPTION
    會將本倉庫根目錄的插件檔案複製到 %USERPROFILE%\.gemini\config\plugins\antigravity-thought-language\。
.EXAMPLE
    .\install.ps1
    .\install.ps1 -Force
#>
[CmdletBinding()]
param(
    [switch]$Force,
    [string]$TargetName = 'antigravity-thought-language'
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$pluginsRoot = Join-Path $env:USERPROFILE '.gemini\config\plugins'
$targetDir   = Join-Path $pluginsRoot $TargetName

Write-Host "=== Antigravity Thought Language 插件安裝工具 ===" -ForegroundColor Cyan

if (-not (Test-Path (Join-Path $projectRoot 'plugin.json'))) {
    throw "找不到插件清單檔案：$projectRoot\plugin.json"
}

$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) {
    throw "系統 PATH 中找不到 node，請先安裝 Node.js 18+ 後再安裝。"
}
$nodeVer = & node -v
Write-Host "偵測到 Node.js：$nodeVer ($($nodeCmd.Source))" -ForegroundColor Gray

foreach ($rel in @('plugin.json', 'sidecars\thought_panel\sidecar.json', 'sidecars\thought_panel\package.json')) {
    $p = Join-Path $projectRoot $rel
    try {
        $null = Get-Content -Path $p -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw "JSON 格式驗證失敗 ($p)：$($_.Exception.Message)"
    }
}

if (-not (Test-Path $targetDir)) {
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
} elseif (-not $Force) {
    $reply = Read-Host "目標目錄已存在 ($targetDir)，確定覆蓋更新？(y/N)"
    if ($reply -notin @('y', 'Y', 'yes', 'YES')) {
        Write-Host "已取消安裝。" -ForegroundColor Yellow
        exit 0
    }
}

foreach ($item in @('plugin.json', 'README.md', 'LICENSE', 'docs', 'assets', 'lib', 'sidecars')) {
    $srcPath = Join-Path $projectRoot $item
    if (Test-Path $srcPath) {
        Copy-Item -Path $srcPath -Destination $targetDir -Recurse -Force
    }
}

Write-Host ""
Write-Host "Installed Thought Language successfully! / 安裝完成！" -ForegroundColor Green
Write-Host "Install path / 安裝路徑：$targetDir"
Write-Host ""
Write-Host "Quick Start / 使用方式：" -ForegroundColor Cyan
Write-Host "  1. In Antigravity -> Plugins, ensure 'Thought Language' is enabled (restart Antigravity once on first install)."
Write-Host "  2. Select any short phrase inside an expanded Thought block and press Ctrl+C (or right-click Copy) for in-place overlay translation!"
Write-Host "  3. Or open 'Thought Language' from the '+' button in the right auxiliary pane for latest-thought & free-form translation."
