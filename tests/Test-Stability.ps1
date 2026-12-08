$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\src\StabilityCore.ps1')

$script:assertions = 0
function Assert([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "ASSERTION FAILED: $Message" }
    $script:assertions++
}

# 1. CPU detection tests
Assert (Test-IsIntelRaptorLakeK 'Intel(R) Core(TM) i9-14900KF') 'i9-14900KF must be detected as Raptor Lake K-series'
Assert (Test-IsIntelRaptorLakeK '13th Gen Intel(R) Core(TM) i9-13900KS') 'i9-13900KS must be detected'
Assert (Test-IsIntelRaptorLakeK 'Intel(R) Core(TM) i7-14700K') 'i7-14700K must be detected'
Assert (-not (Test-IsIntelRaptorLakeK 'AMD Ryzen 9 7950X3D')) 'AMD CPU must not match Intel Raptor Lake K'
Assert (-not (Test-IsIntelRaptorLakeK 'Intel(R) Core(TM) i5-12400F')) 'Alder Lake non-K i5-12400F must not match'

# 2. Microcode registry byte-array parser ({55, 1, 0, 0} -> 0x137)
Assert ((ConvertFrom-MicrocodeBytes ([byte[]]@(55, 1, 0, 0, 0, 0, 0, 0))) -eq '0x137') 'Little-endian {55,1,0,0} must decode to 0x137'
Assert ((ConvertFrom-MicrocodeBytes ([byte[]]@(0, 0, 0, 0, 43, 1, 0, 0))) -eq '0x12B') 'Upper-dword {43,1,0,0} must decode to 0x12B'
Assert ((ConvertFrom-MicrocodeBytes @()) -eq 'unknown') 'Empty array must return unknown'

# 2b. Language-independent powercfg /qh AC index parser
$sampleRangeQh = @(
    'Minimum Possible Setting: 0x00000000',
    'Maximum Possible Setting: 0xffffffff',
    'Possible Settings increment: 0x00000001',
    'Current AC Power Setting Index: 0x0000157c',
    'Current DC Power Setting Index: 0x0000157c'
)
Assert ((ConvertFrom-PowerCfgQueryAcValue -Lines $sampleRangeQh) -eq 5500) 'Must pick penultimate AC hex value (5500), not Minimum Possible Setting (0)'

# 2c. powercfg /list parser must return every scheme exactly once (any UI language)
$listSample = @(
    'Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced) *',
    'GUID схемы питания: 8C5E7FDA-E8BF-4A96-9A85-A6E23A8C635C  (Высокая производительность)',
    'Power Scheme GUID: a1841308-3541-4fab-bc81-f71556f20b4a  (Power saver)',
    'Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced) *'
)
$parsedSchemes = @(ConvertFrom-PowerCfgList -Lines $listSample)
Assert ($parsedSchemes.Count -eq 3 -and $parsedSchemes -contains '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') 'Must cap all power schemes (deduplicated, lowercase), not only the active one'

# 3. Pagefile formatting & validation
Assert ((Format-PagefileRegistryValue -DriveLetter 'c' -InitialSizeMB 32768 -MaximumSizeMB 65536) -eq 'C:\pagefile.sys 32768 65536') 'Pagefile value must format cleanly'
$pfThrew = $false
try { [void](Format-PagefileRegistryValue -DriveLetter 'C' -InitialSizeMB 65536 -MaximumSizeMB 32768) } catch { $pfThrew = $true }
Assert $pfThrew 'InitialSizeMB > MaximumSizeMB must throw'

# 4. Stability plan defaults & overrides
$plan = Get-StabilityPlan
Assert ($plan.PCoreMaxMHz -eq 5500 -and $plan.ECoreMaxMHz -eq 4400) 'Default plan must cap P-cores at 5500 MHz and E-cores at 4400 MHz'
Assert ($plan.PagefileSpec -eq 'C:\pagefile.sys 32768 65536') 'Default plan must bound pagefile to 32-64 GB'
Assert (($plan.ConflictingServices -contains 'XTU3SERVICE') -and ($plan.ConflictingServices -contains 'EasyTuneEngineService')) 'Default plan must disarm conflicting OC watchdog services'

$minimalPlan = Get-StabilityPlan -PCoreMaxMHz 5600 -KeepPagefileUnchanged -KeepOcServicesUnchanged
Assert ($minimalPlan.PCoreMaxMHz -eq 5600 -and $null -eq $minimalPlan.PagefileSpec -and @($minimalPlan.ConflictingServices).Count -eq 0) 'Optional flags must preserve pagefile and OC services when requested'

# 5. WSL2 Fatal Machine Check detector on temporary fixture
$tmpWsl = Join-Path ([IO.Path]::GetTempPath()) ('14900kf-wsl-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpWsl -Force | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $tmpWsl 'kernel-panic-1001.txt') -Value @(
        '[47477.788907] mce: [Hardware Error]: CPU 18: Machine Check Exception: 4 Bank 0: b200000080060001',
        '[47477.790235] Kernel panic - not syncing: Fatal machine check'
    ) -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $tmpWsl 'kernel-panic-benign.txt') -Value 'Out of memory: Killed process' -Encoding UTF8
    $mceHits = @(Find-WslMachineCheckLogs -CrashDirectory $tmpWsl)
    Assert ($mceHits.Count -eq 1 -and $mceHits[0].Details -match 'b200000080060001') 'Must detect fatal Machine Check Exception in WSL2 panic log'
} finally {
    Remove-Item -LiteralPath $tmpWsl -Recurse -Force -ErrorAction SilentlyContinue
}

# 6. USB BIOS kit staging test on temporary folder
$tmpUsb = Join-Path ([IO.Path]::GetTempPath()) ('14900kf-usb-test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpUsb -Force | Out-Null
try {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $kit = Write-BiosUsbKit -TargetRoot $tmpUsb -RepoRoot $repoRoot
    Assert ((Test-Path -LiteralPath (Join-Path $tmpUsb 'BIOS_PROFILES\README_Z790_14900KF_BIOS.txt')) -and
            (Test-Path -LiteralPath (Join-Path $tmpUsb 'BIOS_PROFILES\GIGABYTE-Z790-GAMING-X-AX-REV2-FJb-PROFILE.json'))) 'Write-BiosUsbKit must stage cheat-sheet and BIOS JSON profile'
} finally {
    Remove-Item -LiteralPath $tmpUsb -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Output "PASS: $script:assertions assertions verified. No system settings modified."
