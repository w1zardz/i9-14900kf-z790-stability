#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z]$')][string]$DriveLetter
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'src\StabilityCore.ps1')

$letter = $DriveLetter.ToUpperInvariant()
$vol = Get-Volume -DriveLetter $letter -ErrorAction Stop
if ($vol.FileSystem -ne 'FAT32') {
    throw ("Drive {0}: is formatted as {1}. Gigabyte UEFI Save/Load Profiles requires a FAT32 USB flash drive." -f $letter, $vol.FileSystem)
}

$kit = Write-BiosUsbKit -TargetRoot ('{0}:\' -f $letter) -RepoRoot $PSScriptRoot
Write-Output ("Prepared Gigabyte BIOS profile folder on {0}:\ -> {1} ({2} files copied)." -f $letter, $kit.ProfilesDirectory, @($kit.Files).Count)
