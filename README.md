# Стабилизация Intel Core i9-14900KF / 14900K на платах Gigabyte Z790 (без замены процессора и без слётов BIOS)

[![Windows tests](https://github.com/w1zardz/i9-14900kf-z790-stability/actions/workflows/test.yml/badge.svg)](https://github.com/w1zardz/i9-14900kf-z790-stability/actions/workflows/test.yml)

[English documentation](README.en.md) · [Шпаргалка BIOS (TXT)](bios/BIOS-CHEATSHEET-RU.txt) · [Эталонный профиль (JSON)](bios/GIGABYTE-Z790-GAMING-X-AX-REV2-FJb-PROFILE.json) · [MIT License](LICENSE)

Полный инженерный гайд и автоматический набор скриптов для владельцев **`Intel Core i9-14900KF` / `14900K` / `13900K`** (особенно в связке с **`GIGABYTE Z790 GAMING X AX (rev. 2.0)`** и двухранговой памятью **`64 ГБ = 2×32 ГБ DDR5-6000`**), когда гарантийная замена (RMA Intel) недоступна, игры на D3D12/UE5/Unity вылетают с `0xC0000005`, WSL2 падает в `Fatal machine check`, а плата регулярно выкидывает окно **`Boot Failure Detected` (сбросить BIOS к стандартным настройкам)**.

---

## 1. Из-за чего именно падает `i9-14900KF` и почему постоянно слетают настройки

По реальным системным дампам на этой платформе складываются сразу **три дефекта**:

### 1) Деградация верхнего пика буста `5.7–6.0 ГГц` (`Vmin Shift`)
- На старых прошивках платы Z790 годами держали `PL2 = 4095 Вт` и безлимитный ток `IccMax`, из-за чего у бустовых P-ядер (`APIC ID 32/33/48/56` и соседних) смещается минимально стабильный порог напряжения (`Vmin`) на частотах **`5.7–6.0 ГГц`**.
- **Как это выглядит в логах:**
  - В журнале `System` → `Microsoft-Windows-WHEA-Logger` копится **`Event ID 19`** (`Reported by component: Processor Core`, `Error Type: Internal parity error`, `MciStat = 0x8000004000050005`).
  - **Скрытый краш внутри WSL2 / Hyper-V:** ошибка ядра процессора может вообще **не попасть** в Windows Event Viewer, потому что бьёт прямо по виртуальному процессору Linux и кладёт WSL2 в панику (`%TEMP%\wsl-crashes\kernel-panic-*.txt`):
    ```text
    mce: [Hardware Error]: CPU 18: Machine Check Exception: 4 Bank 0: b200000080060001
    mce: [Hardware Error]: PROCESSOR 0:b0671 SOCKET 0 APIC 12
    mce: [Hardware Error]: Machine check: Processor context corrupt
    Kernel panic - not syncing: Fatal machine check
    ```
  - Игры и движки на DirectX 12 (`D3D12Core.dll`, компиляция/распаковка шейдеров UE5 и Unity) вылетают с `0xC0000005`, либо проскакивают BSOD `0xFC` (`ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY`) и `0x1E`.

> [!IMPORTANT]
> **Как отличить вылет из-за процессора от бага самой программы:** смотрите `Fault offset` в `Application Error 1000`. Аппаратная нестабильность CPU даёт **случайные** смещения в разных модулях. Если одно и то же приложение сотни раз падает **ровно на одном и том же смещении** (например, `D3D12Core.dll + 0x2646ab`) — даже после ограничения частоты — это детерминированный баг программы/сборки, а не деградация процессора.

### 2) Порочный круг `Intel XTU Watchdog` + `Gigabyte EasyTune` → сброс защиты после любого зависания
Многие пытаются зажать множитель `14900KF` через **Intel Extreme Tuning Utility (XTU)** из-под Windows, но попадают в ловушку:
1. Служба `XTU3SERVICE` при каждом старте Windows взводит аппаратный сторожевой таймер чипсета (`WDT: Arming Watchdog Timer`, `Watchdog OS Load Coverage = True`). Параллельно с ней в те же регистры платы лезет служба **`EasyTuneEngineService`** от Gigabyte (периодически падая с `System.AccessViolationException` в `IT8689ECMMIOeSPI`).
2. Стоит Windows хотя бы раз зависнуть по **чисто программной** причине (например, утечка памяти) и быть выключенной удержанием кнопки питания — аппаратный Watchdog XTU защёлкивает аварийный флаг `Aux Wdt Recovery Flag = True`.
3. На следующем старте BIOS Gigabyte видит флаг аварии разгона и выбрасывает окно **`Boot Failure Detected` (предложение сбросить BIOS)**.
4. После прохождения через это окно стартовые значения регистров (`System Agent Voltage`, `AVX2 Negative Offset`) минимально меняются, и на загрузке Windows Intel XTU пишет в `C:\ProgramData\Intel\Intel Extreme Tuning Utility\Logs\XtuCore.*.log`:
   ```text
   WARN] Application Persistence - Proposed setting changes failed validation; settings will not be re-applied.
   ```
   **В итоге XTU молча снимает ваш защитный даунклок**, оставляя деградировавший `14900KF` жариться на полных `6.0 ГГц` до следующего вылета.

### 3) Почему «плывёт картинка» при 100% исправной видеокарте
При настройке `pagefile.sys` «По выбору системы» на ПК с `64 ГБ` ОЗУ Windows разрешает раздувать файл подкачки до `3 × RAM = 192 ГБ` (суммарный потолок `256 ГБ`). Если скрипт (`python.exe`, рендер, локальная модель) течёт по памяти до `230+ ГБ`, в момент исчерпания последнего байта commit-лимита **4 раза подряд за минуту падает системный композитор экрана `dwm.exe` (`dwmcore.dll`) с кодом `0xC00001AD` (`STATUS_NO_MEMORY`)** — изображение на мониторе буквально «плывёт» и замирает, хотя в драйвере GPU (`nvlddmkm`) **0 аппаратных ошибок**.

---

## 2. Почему потолок `5.5 ГГц` (`55x`) решает проблему навсегда без замены CPU

У `i9-14900KF` кривая напряжения `V/F` после `5.5 ГГц` уходит почти вертикально вверх:
- Снижение пикового одноядерного потолка с `5.8–6.0 ГГц` до **`5.5 ГГц` (`55x`)** срезает требуемое напряжение кристалла сразу на **`~130–160 мВ`**, выводя чип далеко из зоны ошибки `Vmin Shift`.
- В паре со свежим микрокодом **`0x137`** (BIOS `FJb`, который отрезает опасные пики `> 1.55 В`) и лимитами **`253 Вт / 307 А`** дальнейшая деградация кристалла полностью прекращается.
- **Потери производительности:** **`0%` в многопотоке** (под штатным лимитом `253 Вт` все P-ядра даже у нового `14900KF` работают на `5.2–5.4 ГГц`) и **`~0–1.5%` в играх** (где упор идёт в видеокарту, а E-ядра остаются на полных `4.4 ГГц`).

---

## 3. Быстрый старт: автоматическая диагностика и защита в Windows (Эшелон 1)

### Шаг 1. Проверить текущее состояние ПК (только чтение, ничего не меняет)
Запустите **`check.bat`** или в PowerShell:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Check-14900KF-Health.ps1
```
Скрипт покажет версию микрокода CPU, текущие лимиты частот P/E-ядер в Windows, статус `WHEA-Logger Event 19`, наличие скрытых `Fatal machine check` в дампах WSL2, конфликтующие службы `XTU`/`EasyTune` и настройки `pagefile.sys`.

### Шаг 2. Применить несбрасываемую защиту в Windows в 1 клик
Запустите **`apply.bat`** (запросит права администратора) или:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Apply-14900KF-Stability.ps1
```
Что делает скрипт (предварительно сохраняя полный бэкап в `C:\ProgramData\HardwareStabilityBackup`):
1. **Включает ядерный потолок частоты в самой Windows (`intelppm.sys` → `IA32_HWP_REQUEST`):**
   - P-ядра (`PROCFREQMAX1`) ≤ **`5500 МГц`** (`5.5 ГГц`), E-ядра (`PROCFREQMAX`) ≤ **`4400 МГц`** (`4.4 ГГц`), плюс открывает эти скрытые пункты в стандартной Панели управления Windows.
   - **Главное преимущество:** настройка хранится в схеме питания самой ОС, не требует сторонних ring-0 драйверов и **не слетает даже после полного сброса BIOS или вынимания батарейки CMOS**.
2. **Штатно снимает с охраны аппаратный Watchdog `XTU3SERVICE`** (`Watchdog Disarmed`) и отключает автозапуск конфликтующих `EasyTuneEngineService` / `GBTECService`, чтобы зависания ОС больше не вызывали ложное окно `Boot Failure Detected`.
3. **Отключает `PCIe ASPM` при питании от сети** (защита от отвалов сетевой карты Realtek 2.5GbE и NVMe на шине PCIe).
4. **Ограничивает `C:\pagefile.sys` диапазоном `32 768 – 65 536 МБ`** (`32–64 ГБ`), чтобы утечка памяти в одном процессе убивала сам процесс (`MemoryError`), а не композитор экрана `dwm.exe`.

Откатить все изменения Windows к исходным в любой момент: **`restore.bat`** (`Restore-Defaults.ps1`).

### Шаг 3. Подготовить FAT32-флешку для вечного бэкапа профилей BIOS
Вставьте USB-флешку в формате **`FAT32`** (например, диск `G:`) и выполните:
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Prepare-BiosUsbBackup.ps1 -DriveLetter G
```
На флешке создастся папка `G:\BIOS_PROFILES` с офлайн-шпаргалкой `README_Z790_14900KF_BIOS.txt` и эталонным JSON-профилем.

---

## 4. Точные настройки BIOS `Gigabyte Z790 GAMING X AX (rev. 2.0)` (Эшелон 2, BIOS `FJb` / микрокод `0x137`)

При перезагрузке нажмите **`Del`** → нажмите **`F2`** (**`Advanced Mode`**).

### Вкладка `Tweaker`

| Параметр | Значение | Комментарий |
| :--- | :--- | :--- |
| **`Intel Default Settings`** | **`Performance`** | Фиксирует безопасные `PL1 = 253W`, `PL2 = 253W`, `IccMax = 307A` (не ставьте `Extreme` на `400A`). |
| **`Extreme Memory Profile (X.M.P.)`** | **`XMP 1`** | Штатный профиль памяти (`DDR5-6000 CL30 @ 1.35V`). |
| **`Low Latency Support`** | **`Disabled`** | На двухранговых `2×32 ГБ (64 ГБ)` авто-ужимка вторичных таймингов от Gigabyte часто срывает тренировку памяти при холодном старте. |
| **`XMP/EXPO High Bandwidth`** | **`Disabled`** | Отключить по той же причине для 100% стабильного прохождения POST на `64 ГБ`. |
| **`Performance CPU Clock Ratio`** | **`55`** | Базовый потолок P-ядер `5.50 ГГц`. |

### Подменю `Tweaker` → `Advanced CPU Settings`

1. **`Active Turbo Ratios`** → **`Manual`**:
   - Выставить **`Turbo Ratio (1-Core Active)` .. `Turbo Ratio (8-Core Active)` = `55`** (все 8 строк по `55`).
2. Подменю **`Thermal Velocity Boost`**:
   - **`Enhanced Thermal Velocity Boost`** → **`Disabled`**
   - **`Thermal Velocity Boost Ratio Clipping`** → **`Enabled`**
   - **`Thermal Velocity Boost Voltage Optimizations`** → **`Enabled`**
3. Подменю **`Turbo Power Limits`**:
   - **`Package Power Limit1 - TDP (Watts)`** = **`253`**
   - **`Package Power Limit2 (Watts)`** = **`253`**
   - **`Core Current Limit (Amps)`** = **`307`**

### Вкладки `Settings` и `Boot`

- **`Settings` → `IO Ports` → `Above 4G Decoding`** = **`Enabled`**
- **`Settings` → `IO Ports` → `Re-Size BAR Support`** = **`Enabled`** (`Auto`)
- **`Settings` → `IO Ports` → `Gigabyte Utilities Downloader Configuration` → `Gigabyte Utilities Downloader`** = **`Disabled`** *(чтобы BIOS никогда сам не пропихивал установщик GCC / EasyTune в Windows)*
- **`Boot` → `Fast Boot`** = **`Disabled`** *(чистая тренировка двухранговой DDR5 при холодном старте без ложных `Boot Failure Detected`)*

---

## 5. Вечный бэкап и восстановление BIOS за 10 секунд с флешки (Эшелон 3)

Перейдите на вкладку **`Save & Exit` → `Save Profiles`**:
1. **Во внутреннюю память платы:** выберите **`Profile 1`** → введите `STABLE_14900KF_55X` → `Enter` → `Yes`.
2. **На подготовленную FAT32-флешку:** выберите **`Select File in HDD/FDD/USB`** → ваша USB-флешка → папка **`BIOS_PROFILES`** → имя файла **`Z790_FJb_14900KF_55X`** → `Enter` → `Yes`.
3. Нажмите **`F10` (`Save & Exit Setup`) → `Yes`**.

**Если когда-нибудь выскочит окно `Boot Failure Detected`:**
- Нажмите **`Enter BIOS`** (не нажимайте `Load optimized defaults`),
- Зайдите в **`Save & Exit` → `Load Profiles`** → выберите `Profile 1` или файл `BIOS_PROFILES\Z790_FJb_14900KF_55X` с флешки → нажмите **`F10` → `Yes`**.
- *Важно:* бинарный файл профиля загружайте только на **ту же версию прошивки (`FJb`)**, на которой он был сохранён. После обновления BIOS на новую версию выставьте пункты заново по текстовой шпаргалке на флешке и пересохраните профиль под новую прошивку.

---

## Тесты

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Stability.ps1
```
