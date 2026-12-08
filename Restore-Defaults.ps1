#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$BackupDirectory = 'C:\ProgramData\HardwareStabilityBackup'
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'src\StabilityCore.ps1')

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    throw 'Administrator privileges are required. Run restore.bat or start PowerShell as Administrator.'
}

$metaPath = Join-Path $BackupDirectory 'original-settings.json'
$schemeGuid = Get-ActivePowerSchemeGuid
foreach ($g in @(Get-AllPowerSchemeGuids)) {
    & powercfg.exe /setacvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxPCoreGuid 0
    & powercfg.exe /setdcvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxPCoreGuid 0
    & powercfg.exe /setacvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxECoreGuid 0
    & powercfg.exe /setdcvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxECoreGuid 0
}
& powercfg.exe /setactive $schemeGuid
if (Get-ScheduledTask -TaskName 'GCC' -TaskPath '\' -ErrorAction SilentlyContinue) {
    Enable-ScheduledTask -TaskName 'GCC' -TaskPath '\' -ErrorAction SilentlyContinue | Out-Null
}

$mmPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
if (Test-Path -LiteralPath $metaPath) {
    $meta = Get-Content -LiteralPath $metaPath -Raw | ConvertFrom-Json
    if ($meta.originalPagingFiles) {
        Set-ItemProperty -LiteralPath $mmPath -Name 'PagingFiles' -Value ([string[]]@($meta.originalPagingFiles)) -Type MultiString
    }
    foreach ($svc in @($meta.services)) {
        $startType = switch ([string]$svc.StartMode) {
            'Auto' { 'Automatic' }
            'Manual' { 'Manual' }
            'Disabled' { 'Disabled' }
            default { 'Manual' }
        }
        if (Get-Service -Name $svc.Name -ErrorAction SilentlyContinue) {
            Set-Service -Name $svc.Name -StartupType $startType -ErrorAction SilentlyContinue
            if ($svc.State -eq 'Running' -and $startType -ne 'Disabled') {
                Start-Service -Name $svc.Name -ErrorAction SilentlyContinue
            }
        }
    }
} else {
    Set-ItemProperty -LiteralPath $mmPath -Name 'PagingFiles' -Value @('?:\pagefile.sys') -Type MultiString
}

Write-Output 'Original Windows power plan frequency caps, pagefile, and service states restored.'
