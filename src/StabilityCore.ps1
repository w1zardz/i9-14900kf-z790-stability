#Requires -Version 5.1
Set-StrictMode -Version Latest

$script:SubProcessorGuid = '54533251-82be-4824-96c1-47b60b740d00'
$script:ProcFreqMaxECoreGuid = '75b0ae3f-bce0-45a7-8c89-c9611c25e100'
$script:ProcFreqMaxPCoreGuid = '75b0ae3f-bce0-45a7-8c89-c9611c25e101'
$script:SubPciExpressGuid = '501a4d13-42af-4429-9fd1-a8218c268e20'
$script:PcieAspmGuid = 'ee12f906-d277-404b-b6da-e5fa1a576df5'

function Test-IsIntelRaptorLakeK {
    param([string]$ProcessorName)
    if ([string]::IsNullOrWhiteSpace($ProcessorName)) { return $false }
    return ($ProcessorName -match 'Intel' -and $ProcessorName -match '\b1[34](?:600|700|900)K(?:F|S)?\b')
}

function ConvertFrom-MicrocodeBytes {
    param([byte[]]$Bytes)
    if (-not $Bytes -or $Bytes.Count -lt 4) { return 'unknown' }
    # Registry Update Revision stores 8 bytes where bytes 0..3 or 4..7 hold the revision depending on OS build.
    $low = [BitConverter]::ToUInt32($Bytes, 0)
    $high = if ($Bytes.Count -ge 8) { [BitConverter]::ToUInt32($Bytes, 4) } else { 0 }
    $rev = if ($low -gt 0) { $low } else { $high }
    if ($rev -eq 0) { return '0x0' }
    return ('0x{0:X}' -f $rev)
}

function Format-PagefileRegistryValue {
    param(
        [ValidatePattern('^[A-Za-z]$')][string]$DriveLetter = 'C',
        [ValidateRange(4096, 262144)][int]$InitialSizeMB = 32768,
        [ValidateRange(4096, 524288)][int]$MaximumSizeMB = 65536
    )
    if ($InitialSizeMB -gt $MaximumSizeMB) {
        throw "InitialSizeMB ($InitialSizeMB) cannot exceed MaximumSizeMB ($MaximumSizeMB)."
    }
    return ('{0}:\pagefile.sys {1} {2}' -f $DriveLetter.ToUpperInvariant(), $InitialSizeMB, $MaximumSizeMB)
}

function Get-StabilityPlan {
    param(
        [ValidateRange(3200, 6000)][int]$PCoreMaxMHz = 5500,
        [ValidateRange(2400, 4600)][int]$ECoreMaxMHz = 4400,
        [string]$PagefileDrive = 'C',
        [int]$PagefileInitialMB = 32768,
        [int]$PagefileMaxMB = 65536,
        [switch]$KeepPagefileUnchanged,
        [switch]$KeepOcServicesUnchanged
    )
    if ($ECoreMaxMHz -gt $PCoreMaxMHz) {
        throw "ECoreMaxMHz ($ECoreMaxMHz) cannot exceed PCoreMaxMHz ($PCoreMaxMHz)."
    }
    $pfSpec = if ($KeepPagefileUnchanged) { $null } else {
        Format-PagefileRegistryValue -DriveLetter $PagefileDrive -InitialSizeMB $PagefileInitialMB -MaximumSizeMB $PagefileMaxMB
    }
    $servicesToDisable = if ($KeepOcServicesUnchanged) { @() } else {
        @('XTU3SERVICE', 'EasyTuneEngineService', 'GBTECService')
    }
    return [pscustomobject]@{
        PCoreMaxMHz = $PCoreMaxMHz
        ECoreMaxMHz = $ECoreMaxMHz
        DisablePcieAspmOnAc = $true
        PagefileSpec = $pfSpec
        ConflictingServices = $servicesToDisable
    }
}

function Find-WslMachineCheckLogs {
    param([string]$CrashDirectory = (Join-Path $env:TEMP 'wsl-crashes'))
    if (-not $CrashDirectory -or -not (Test-Path -LiteralPath $CrashDirectory)) { return @() }
    $hits = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $CrashDirectory -Filter 'kernel-panic-*' -File -ErrorAction SilentlyContinue)) {
        $text = Get-Content -LiteralPath $file.FullName -Raw -ErrorAction SilentlyContinue
        if ($text -and $text -match 'Machine Check Exception|Fatal machine check') {
            $bankMatch = [regex]::Match($text, 'Machine Check Exception:\s*([^\r\n]+)')
            $hits += [pscustomobject]@{
                FileName = $file.Name
                LastWriteTime = $file.LastWriteTime
                Details = $(if ($bankMatch.Success) { $bankMatch.Groups[1].Value.Trim() } else { 'Fatal machine check' })
            }
        }
    }
    return @($hits)
}

function Write-BiosUsbKit {
    param(
        [Parameter(Mandatory = $true)][string]$TargetRoot,
        [Parameter(Mandatory = $true)][string]$RepoRoot
    )
    $profilesDir = Join-Path $TargetRoot 'BIOS_PROFILES'
    New-Item -ItemType Directory -Path $profilesDir -Force | Out-Null

    $cheatSrc = Join-Path $RepoRoot 'bios\BIOS-CHEATSHEET-RU.txt'
    $jsonSrc = Join-Path $RepoRoot 'bios\GIGABYTE-Z790-GAMING-X-AX-REV2-FJb-PROFILE.json'
    $readmeSrc = Join-Path $RepoRoot 'README.md'

    $copied = @()
    if (Test-Path -LiteralPath $cheatSrc) {
        $dst = Join-Path $profilesDir 'README_Z790_14900KF_BIOS.txt'
        Copy-Item -LiteralPath $cheatSrc -Destination $dst -Force
        $copied += $dst
    }
    if (Test-Path -LiteralPath $jsonSrc) {
        $dst = Join-Path $profilesDir 'GIGABYTE-Z790-GAMING-X-AX-REV2-FJb-PROFILE.json'
        Copy-Item -LiteralPath $jsonSrc -Destination $dst -Force
        $copied += $dst
    }
    if (Test-Path -LiteralPath $readmeSrc) {
        $dst = Join-Path $profilesDir 'GIGABYTE-Z790-14900KF-BIOS-GUIDE.md'
        Copy-Item -LiteralPath $readmeSrc -Destination $dst -Force
        $copied += $dst
    }
    return [pscustomobject]@{
        ProfilesDirectory = $profilesDir
        Files = $copied
    }
}

function ConvertFrom-PowerCfgList {
    param([string[]]$Lines)
    $guids = @()
    foreach ($line in @($Lines)) {
        $m = [regex]::Match([string]$line, '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})')
        if ($m.Success) {
            $g = $m.Groups[1].Value.ToLowerInvariant()
            if ($guids -notcontains $g) { $guids += $g }
        }
    }
    return @($guids)
}

function Get-AllPowerSchemeGuids {
    return @(ConvertFrom-PowerCfgList -Lines @(& powercfg.exe /list))
}

function Get-ActivePowerSchemeGuid {
    $raw = (& powercfg.exe /getactivescheme) -join ' '
    if ($raw -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') {
        return $Matches[1].ToLowerInvariant()
    }
    throw "Could not determine active power scheme GUID from: $raw"
}

function ConvertFrom-PowerCfgQueryAcValue {
    param([string[]]$Lines)
    if (-not $Lines) { return $null }
    $hexValues = @()
    foreach ($line in $Lines) {
        if ($line -match '0x([0-9a-fA-F]{8})') {
            $hexValues += [Convert]::ToInt32($Matches[1], 16)
        }
    }
    # In powercfg /qh (any UI language), the last two 8-digit hex values are always [Current AC, Current DC].
    if ($hexValues.Count -ge 2) {
        return $hexValues[$hexValues.Count - 2]
    }
    return $null
}

function Get-PowerSettingAcHex {
    param([string]$SubGroupGuid, [string]$SettingGuid)
    $lines = @(& powercfg.exe /qh SCHEME_CURRENT $SubGroupGuid $SettingGuid 2>$null)
    return (ConvertFrom-PowerCfgQueryAcValue -Lines $lines)
}

function Get-CpuHealthAudit {
    param([int]$WheaLookbackDays = 30)
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $bios = Get-CimInstance Win32_BIOS | Select-Object -First 1
    $board = Get-CimInstance Win32_BaseBoard | Select-Object -First 1
    $ram = @(Get-CimInstance Win32_PhysicalMemory)
    $regCpu = Get-ItemProperty -Path 'HKLM:\HARDWARE\DESCRIPTION\System\CentralProcessor\0' -ErrorAction SilentlyContinue
    $ucode = if ($regCpu -and $regCpu.PSObject.Properties['Update Revision']) {
        ConvertFrom-MicrocodeBytes ([byte[]]$regCpu.'Update Revision')
    } else { 'unknown' }

    $pCoreCap = Get-PowerSettingAcHex -SubGroupGuid $script:SubProcessorGuid -SettingGuid $script:ProcFreqMaxPCoreGuid
    $eCoreCap = Get-PowerSettingAcHex -SubGroupGuid $script:SubProcessorGuid -SettingGuid $script:ProcFreqMaxECoreGuid
    $aspmAc = Get-PowerSettingAcHex -SubGroupGuid $script:SubPciExpressGuid -SettingGuid $script:PcieAspmGuid

    $whea19 = @(Get-WinEvent -FilterHashtable @{
        LogName = 'System'
        ProviderName = 'Microsoft-Windows-WHEA-Logger'
        Id = 19
        StartTime = (Get-Date).AddDays(-$WheaLookbackDays)
    } -ErrorAction SilentlyContinue)

    $wslMce = @(Find-WslMachineCheckLogs)

    $ocServices = @()
    foreach ($sName in @('XTU3SERVICE', 'EasyTuneEngineService', 'GBTECService')) {
        $svc = Get-CimInstance Win32_Service -Filter "Name='$sName'" -ErrorAction SilentlyContinue
        if ($svc) {
            $ocServices += [pscustomobject]@{
                Name = $svc.Name
                State = $svc.State
                StartMode = $svc.StartMode
            }
        }
    }

    $mmPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management'
    $paging = (Get-ItemProperty -LiteralPath $mmPath -Name PagingFiles -ErrorAction SilentlyContinue).PagingFiles

    $totalRamGb = [math]::Round((($ram | Measure-Object -Property Capacity -Sum).Sum) / 1GB, 1)
    $ramSpeed = if ($ram.Count -gt 0) { ($ram | Select-Object -First 1).ConfiguredClockSpeed } else { 0 }

    return [pscustomobject]@{
        Processor = [string]$cpu.Name
        IsRaptorLakeK = (Test-IsIntelRaptorLakeK ([string]$cpu.Name))
        Microcode = $ucode
        Motherboard = ('{0} {1}' -f $board.Manufacturer, $board.Product).Trim()
        BiosVersion = [string]$bios.SMBIOSBIOSVersion
        MemoryTotalGB = $totalRamGb
        MemoryConfiguredMTs = $ramSpeed
        WindowsPCoreCapMHz = $pCoreCap
        WindowsECoreCapMHz = $eCoreCap
        PcieAspmAc = $aspmAc
        Whea19LastNDays = $whea19.Count
        NewestWhea19 = $(if ($whea19.Count -gt 0) { $whea19[0].TimeCreated.ToString('o') } else { $null })
        WslFatalMceCount = $wslMce.Count
        OcWatchdogServices = $ocServices
        PagingFiles = @($paging)
    }
}
