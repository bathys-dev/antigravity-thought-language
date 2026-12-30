<#
.SYNOPSIS
    以本機獨立模式預覽「思維鏈翻譯」側邊欄面板（不安裝到全域插件目錄）。
.PARAMETER Port
    本機監聽埠號，預設 17395。
.PARAMETER NoOpen
    僅啟動伺服器，不自動開啟系統瀏覽器。
.EXAMPLE
    .\preview.ps1
    .\preview.ps1 -Port 18000 -NoOpen
#>
[CmdletBinding()]
param(
    [int]$Port = 17395,
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'

$projectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$entryScript = Join-Path $projectRoot 'sidecars\thought_panel\main.mjs'

if (-not (Test-Path $entryScript)) {
    throw "找不到側邊欄入口檔：$entryScript"
}

$url = "http://127.0.0.1:$Port/"
Write-Host "正在啟動獨立預覽伺服器：$url" -ForegroundColor Cyan
Write-Host "（此模式完全不會修改全域插件目錄，按 Ctrl+C 即可停止）" -ForegroundColor Gray

if (-not $NoOpen) {
    Start-Job -ScriptBlock {
        param($u)
        Start-Sleep -Milliseconds 800
        Start-Process $u
    } -ArgumentList $url | Out-Null
}

& node $entryScript --standalone "--port=$Port"
