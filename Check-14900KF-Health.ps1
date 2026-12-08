#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateRange(1, 365)][int]$LookbackDays = 30,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'src\StabilityCore.ps1')

$audit = Get-CpuHealthAudit -WheaLookbackDays $LookbackDays
if ($Json) {
    $audit | ConvertTo-Json -Depth 5
    exit 0
}

Write-Output '=== Intel Core i9-14900KF / Z790 Stability Audit ==='
Write-Output ("CPU               : {0} (Microcode: {1})" -f $audit.Processor, $audit.Microcode)
Write-Output ("Motherboard / BIOS: {0} | BIOS {1}" -f $audit.Motherboard, $audit.BiosVersion)
Write-Output ("Memory            : {0} GB @ {1} MT/s" -f $audit.MemoryTotalGB, $audit.MemoryConfiguredMTs)
Write-Output ("P-Core Cap (Win)  : {0}" -f $(if ($audit.WindowsPCoreCapMHz -gt 0) { "$($audit.WindowsPCoreCapMHz) MHz (PROTECTED)" } else { '0 (UNLIMITED - 5.7-6.0 GHz spike risk!)' }))
Write-Output ("E-Core Cap (Win)  : {0}" -f $(if ($audit.WindowsECoreCapMHz -gt 0) { "$($audit.WindowsECoreCapMHz) MHz" } else { '0 (Unlimited)' }))
Write-Output ("PCIe ASPM (AC)    : {0}" -f $audit.PcieAspmAc)
Write-Output ("Pagefile Config   : {0}" -f ($audit.PagingFiles -join '; '))
Write-Output ("WHEA ID 19 ({0}d) : {1}{2}" -f $LookbackDays, $audit.Whea19LastNDays, $(if ($audit.NewestWhea19) { " (latest: $($audit.NewestWhea19))" } else { '' }))
Write-Output ("WSL2 Fatal MCEs   : {0}" -f $audit.WslFatalMceCount)
if (@($audit.OcWatchdogServices).Count -gt 0) {
    foreach ($s in $audit.OcWatchdogServices) {
        Write-Output ("Service [{0}] : {1} / {2}" -f $s.Name, $s.State, $s.StartMode)
    }
}
