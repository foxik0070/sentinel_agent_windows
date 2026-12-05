# sentinel_agent_windows

PowerShell agent pro Windows monitoring v ekosystému Sentinel.

## Co sbírá

| Zdroj | Event ID / Metrika | Popis |
|---|---|---|
| Security Event Log | 4624/4634 | Přihlášení / odhlášení |
| Security Event Log | 4625 | Selhání přihlášení (brute-force) |
| Security Event Log | 4648/4672 | Explicit logon / Special privileges |
| System Event Log | Level 1/2 | Critical + Error události (BSOD, driver crash) |
| WMI Performance | cpu_pct | Průměrné vytížení CPU |
| WMI Performance | ram_pct | Využití RAM |
| WMI Performance | disk_pct | Využití každého disku (DriveType=3) |

## Instalace

### 1. Požadavky

- Windows PowerShell 5.1+ nebo PowerShell 7+
- Spuštění jako `SYSTEM` nebo účet s právem číst Security Event Log
- Síťový přístup na Sentinel API (HTTPS)

### 2. Konfigurace Sentinelu

V `config.yaml` na Sentinel serveru:

```yaml
windows_ingest_key: "nahrad-silnym-heslem"

detectors:
  - plugin: detector_windows_it4i
    match_pattern: windows-*.log
    enabled: true
    params:
      failed_login_warn: 5     # >= N za interval → WARNING
      failed_login_crit: 20    # >= N za interval → CRITICAL
      cpu_warn: 90
      ram_warn: 90
      disk_warn: 90
      disk_crit: 97
```

### 3. Instalace Task Scheduleru (jako Administrator)

```powershell
.\install-task.ps1 -SentinelUrl "https://sentinel.example.com" -ApiKey "nahrad-silnym-heslem"
```

### 4. Manuální test

```powershell
$env:SENTINEL_URL     = "https://sentinel.example.com"
$env:SENTINEL_API_KEY = "nahrad-silnym-heslem"
.\sentinel-windows-agent.ps1 -Verbose
```

## Architektura

```
Windows (Task Scheduler / 5 min)
  sentinel-windows-agent.ps1
        ├── Event Log Security (4624/4634/4625/4648/4672)
        ├── Event Log System (Critical/Error)
        └── WMI: CPU / RAM / disk
              │
              │  POST /api/ingest/windows
              │  Authorization: Bearer <key>
              ▼
  Sentinel API (sentinel/routes/windows_ingest.py)
        └── /var/log/sentinel/logs/windows-{host}.log
              │
              │  watchdog FileModifiedEvent
              ▼
  detector_windows_it4i.py
        ├── SECURITY|WIN|{host}  brute-force
        ├── BSOD|{host}          system critical
        └── PERF|WIN|{host}      CPU/RAM/disk přes threshold
```

## Soubory

| Soubor | Popis |
|---|---|
| `sentinel-windows-agent.ps1` | Hlavní agent — Event Log + WMI sběr a odeslání |
| `install-task.ps1` | Instalace jako Windows Task Scheduler úloha |
| `../sentinel-plugins-it4i/detector_windows_it4i.py` | Sentinel plugin (zpracování na serveru) |
| `../Sentinel/sentinel/routes/windows_ingest.py` | Sentinel API endpoint |
