<#
.SYNOPSIS
    從 Antigravity 全域插件目錄移除 antigravity-thought-language 插件。
.PARAMETER PurgeData
    同時刪除本機設定檔與翻譯快取。
.EXAMPLE
    .\uninstall.ps1
    .\uninstall.ps1 -PurgeData
#>
[CmdletBinding()]
param(
    [switch]$PurgeData
)

$ErrorActionPreference = 'Stop'

$targetDir = Join-Path $env:USERPROFILE '.gemini\config\plugins\antigravity-thought-language'
$dataDir   = Join-Path $env:LOCALAPPDATA 'antigravity-thought-language'

Write-Host "=== Antigravity Thought Language 插件卸載工具 ===" -ForegroundColor Cyan

if (Test-Path $targetDir) {
    Remove-Item -Path $targetDir -Recurse -Force
    Write-Host "已移除插件目錄：$targetDir" -ForegroundColor Green
} else {
    Write-Host "全域插件目錄不存在，無需移除：$targetDir" -ForegroundColor Yellow
}

if ($PurgeData) {
    if (Test-Path $dataDir) {
        Remove-Item -Path $dataDir -Recurse -Force
        Write-Host "已清除設定與快取目錄：$dataDir" -ForegroundColor Green
    } else {
        Write-Host "設定與快取目錄不存在：$dataDir" -ForegroundColor Yellow
    }
} else {
    Write-Host "已保留本機設定與快取目錄：$dataDir（如需一併清除請加 -PurgeData）" -ForegroundColor Gray
}
