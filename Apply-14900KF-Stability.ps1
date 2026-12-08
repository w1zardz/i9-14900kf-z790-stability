#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidateRange(3200, 6000)][int]$PCoreMaxMHz = 5500,
    [ValidateRange(2400, 4600)][int]$ECoreMaxMHz = 4400,
    [ValidatePattern('^[A-Za-z]$')][string]$PagefileDrive = 'C',
    [ValidateRange(4096, 262144)][int]$PagefileInitialMB = 32768,
    [ValidateRange(4096, 524288)][int]$PagefileMaxMB = 65536,
    [switch]$KeepPagefileUnchanged,
    [switch]$KeepOcServicesUnchanged,
    [string]$BackupDirectory = 'C:\ProgramData\HardwareStabilityBackup'
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'src\StabilityCore.ps1')

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) {
    throw 'Administrator privileges are required. Run apply.bat or start PowerShell as Administrator.'
}

$plan = Get-StabilityPlan -PCoreMaxMHz $PCoreMaxMHz -ECoreMaxMHz $ECoreMaxMHz `
    -PagefileDrive $PagefileDrive -PagefileInitialMB $PagefileInitialMB -PagefileMaxMB $PagefileMaxMB `
    -KeepPagefileUnchanged:$KeepPagefileUnchanged -KeepOcServicesUnchanged:$KeepOcServicesUnchanged

New-Item -ItemType Directory -Path $BackupDirectory -Force | Out-Null
$schemeGuid = Get-ActivePowerSchemeGuid
$powBackup = Join-Path $BackupDirectory 'powerplan-before.pow'
if (-not (Test-Path -LiteralPath $powBackup)) {
    & powercfg.exe /export $powBackup $schemeGuid | Out-Null
}

$mmPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
$origPaging = @((Get-ItemProperty -LiteralPath $mmPath -Name PagingFiles).PagingFiles)

$svcSnapshot = @()
foreach ($sName in @('XTU3SERVICE', 'EasyTuneEngineService', 'GBTECService')) {
    $svc = Get-CimInstance Win32_Service -Filter "Name='$sName'" -ErrorAction SilentlyContinue
    if ($svc) {
        $svcSnapshot += [pscustomobject]@{
            Name = [string]$svc.Name
            StartMode = [string]$svc.StartMode
            State = [string]$svc.State
        }
    }
}

$metaPath = Join-Path $BackupDirectory 'original-settings.json'
if (-not (Test-Path -LiteralPath $metaPath)) {
    [pscustomobject]@{
        savedAt = (Get-Date -Format o)
        schemeGuid = $schemeGuid
        originalPagingFiles = $origPaging
        services = $svcSnapshot
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $metaPath -Encoding UTF8
}

# 0. Gigabyte Control Center (GCC.exe) logon task relaunches the EasyTune stack; disable its autostart (reversible via Restore-Defaults.ps1)
$gccTask = Get-ScheduledTask -TaskName 'GCC' -TaskPath '\' -ErrorAction SilentlyContinue
if ($gccTask -and -not $KeepOcServicesUnchanged -and $gccTask.State -ne 'Disabled') {
    Disable-ScheduledTask -TaskName 'GCC' -TaskPath '\' | Out-Null
}

# 1. Cleanly stop XTU3SERVICE (disarms Intel PCH Hardware Watchdog) & disable conflicting Gigabyte EasyTune services
foreach ($sName in $plan.ConflictingServices) {
    $s = Get-Service -Name $sName -ErrorAction SilentlyContinue
    if ($s) {
        if ($s.Status -ne 'Stopped') {
            Stop-Service -Name $sName -Force -ErrorAction SilentlyContinue
        }
        Set-Service -Name $sName -StartupType Disabled
    }
}

# 2. Unhide processor max frequency controls & enforce P-core / E-core ceilings via Windows kernel PPM (intelppm.sys)
& powercfg.exe -attributes SUB_PROCESSOR $script:ProcFreqMaxECoreGuid -ATTRIB_HIDE
& powercfg.exe -attributes SUB_PROCESSOR $script:ProcFreqMaxPCoreGuid -ATTRIB_HIDE
# Apply to EVERY power scheme, so switching to High performance / Power saver (by a game, app, or user) never lifts the cap.
foreach ($g in @(Get-AllPowerSchemeGuids)) {
    & powercfg.exe /setacvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxPCoreGuid $plan.PCoreMaxMHz
    & powercfg.exe /setdcvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxPCoreGuid $plan.PCoreMaxMHz
    & powercfg.exe /setacvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxECoreGuid $plan.ECoreMaxMHz
    & powercfg.exe /setdcvalueindex $g SUB_PROCESSOR $script:ProcFreqMaxECoreGuid $plan.ECoreMaxMHz
    if ($plan.DisablePcieAspmOnAc) {
        & powercfg.exe /setacvalueindex $g SUB_PCIEXPRESS ASPM 0
    }
}
& powercfg.exe /setactive $schemeGuid

# 3. Bound pagefile.sys so runaway memory leaks fail in the leaking process instead of exhausting 256 GB commit & killing dwm.exe
if ($plan.PagefileSpec) {
    Set-ItemProperty -LiteralPath $mmPath -Name 'PagingFiles' -Value @($plan.PagefileSpec) -Type MultiString
}

Write-Output ("Applied i9-14900KF stability protection (P-Cores <= {0} MHz, E-Cores <= {1} MHz). Backup: {2}" -f $plan.PCoreMaxMHz, $plan.ECoreMaxMHz, $BackupDirectory)
