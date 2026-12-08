# Intel Core i9-14900KF / 14900K Stability Guide & Kernel Cap Toolkit (Gigabyte Z790)

[![Windows tests](https://github.com/w1zardz/i9-14900kf-z790-stability/actions/workflows/test.yml/badge.svg)](https://github.com/w1zardz/i9-14900kf-z790-stability/actions/workflows/test.yml)

[Русская документация](README.md) · [BIOS Reference Profile (JSON)](bios/GIGABYTE-Z790-GAMING-X-AX-REV2-FJb-PROFILE.json) · [MIT License](LICENSE)

Battle-tested diagnostic & stabilization toolkit for **`Intel Core i9-14900KF` / `14900K` / `13900K`** systems (specifically documented on **`GIGABYTE Z790 GAMING X AX (rev. 2.0)`** with **`64 GB (2×32 GB Dual-Rank) DDR5-6000`**), designed for chips affected by **Raptor Lake Vmin Shift** when RMA replacement is unavailable.

## Root Problems Solved

1. **`5.7–6.0 GHz` Vmin Shift crashes without RMA:**
   - Degraded P-cores throw `WHEA-Logger Event ID 19` (`Internal parity error`), hidden **WSL2 / Hyper-V `Fatal machine check` kernel panics** (`%TEMP%\wsl-crashes\kernel-panic-*.txt`, `Bank 0: 0xb200000080060001`), DirectX 12 shader crashes (`D3D12Core.dll`, `0xC0000005`), and `BSOD 0xFC / 0x1E`.
   - Capping P-cores to **`5.5 GHz` (`55x` / `5500 MHz`)** while keeping microcode **`0x137`** and Intel `Performance` limits (`253W PL1/PL2`, `307A IccMax`) drops peak Vcore demand by **~130–160 mV**, restores 100% rock-solid stability, halts further degradation, and loses **0% multi-core** / **~1% gaming** performance (E-cores remain at full `4.4 GHz`).
2. **Breaking the `Intel XTU Watchdog` + `Gigabyte Boot Failure Detected` reset loop:**
   - Running `XTU3SERVICE` (`Watchdog OS Load Coverage = True`) alongside Gigabyte `EasyTuneEngineService` arms the PCH hardware OC watchdog on every boot. Any unrelated Windows hang or forced power-button shutdown latches `Aux Wdt Recovery Flag = True`, triggers Gigabyte's **`Boot Failure Detected`** dialog on the next POST, shifts boot register snapshots, and causes XTU to silently drop your protective ratio cap (`Proposed setting changes failed validation; settings will not be re-applied`).
   - **`Apply-14900KF-Stability.ps1`** enforces the `5500 MHz` P-core ceiling directly inside the **native Windows 11 kernel PPM (`intelppm.sys` → `PROCFREQMAX1` / `IA32_HWP_REQUEST`)** — zero third-party drivers, and **it never resets even if BIOS is reset to factory defaults** — while cleanly disarming `XTU3SERVICE` and disabling `EasyTuneEngineService`.
3. **Preventing runaway memory leaks from crashing `dwm.exe` (`0xC00001AD`):**
   - Bounds `C:\pagefile.sys` (`32–64 GB` instead of unbounded `3 × RAM = 192 GB` auto-growth on 64 GB systems) so runaway scripts hit `MemoryError` early instead of starving `dwm.exe` and corrupting/freezing desktop composition.

## Quick Start

```powershell
# 1. Read-only health & log audit (no changes made)
powershell -NoProfile -ExecutionPolicy Bypass -File .\Check-14900KF-Health.ps1

# 2. Apply Windows kernel 5500 MHz P-core cap, disarm OC watchdogs, and bound pagefile (Admin)
powershell -NoProfile -ExecutionPolicy Bypass -File .\Apply-14900KF-Stability.ps1

# 3. Stage BIOS backup folder & offline cheat-sheet onto a FAT32 USB stick (e.g. G:)
powershell -NoProfile -ExecutionPolicy Bypass -File .\Prepare-BiosUsbBackup.ps1 -DriveLetter G

# 4. Run unit tests
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Stability.ps1
```

To revert all Windows-side settings back to your saved backup (`C:\ProgramData\HardwareStabilityBackup`), run **`restore.bat`** (`Restore-Defaults.ps1`).

## Gigabyte Z790 (`BIOS FJb`, Microcode `0x137`) Exact Settings

- **`Tweaker`**:
  - `Intel Default Settings` = **`Performance`** (`PL1 = 253W`, `PL2 = 253W`, `IccMax = 307A`)
  - `Extreme Memory Profile (X.M.P.)` = **`XMP 1`**
  - `Low Latency Support` = **`Disabled`** *(prevents Dual-Rank `2×32 GB DDR5-6000` cold-boot training failures)*
  - `XMP/EXPO High Bandwidth` = **`Disabled`**
  - `Performance CPU Clock Ratio` = **`55`**
- **`Tweaker` → `Advanced CPU Settings`**:
  - `Active Turbo Ratios` = **`Manual`** → `1-Core Active` .. `8-Core Active` = **`55`**
  - `Thermal Velocity Boost` → `Enhanced Thermal Velocity Boost` = **`Disabled`**, `TVB Ratio Clipping` = **`Enabled`**, `TVB Voltage Optimizations` = **`Enabled`**
  - `Turbo Power Limits` → `253 W / 253 W / 307 A`
- **`Settings` / `Boot` / `Save & Exit`**:
  - `Above 4G Decoding` = **`Enabled`**, `Re-Size BAR Support` = **`Enabled`**, `Gigabyte Utilities Downloader` = **`Disabled`**, `Fast Boot` = **`Disabled`**
  - `Save & Exit` → `Save Profiles`: save both to **`Profile 1`** and **`Select File in HDD/FDD/USB` → `BIOS_PROFILES\Z790_FJb_14900KF_55X`** on your `FAT32` flash drive.
