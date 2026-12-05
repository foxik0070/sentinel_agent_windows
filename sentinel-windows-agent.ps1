#Requires -Version 5.1
<#
.SYNOPSIS
    Sentinel Windows Agent — sbírá události z Event Log + WMI metriky a odesílá na Sentinel API.

.DESCRIPTION
    Spouštět přes Task Scheduler každých 5 minut (viz install-task.ps1).
    Konfigurace přes proměnné prostředí nebo přímé hodnoty níže.

.EXAMPLE
    .\sentinel-windows-agent.ps1
    .\sentinel-windows-agent.ps1 -SentinelUrl "https://sentinel.example.com" -ApiKey "secret"
#>

[CmdletBinding()]
param(
    [string]$SentinelUrl  = $env:SENTINEL_URL,
    [string]$ApiKey       = $env:SENTINEL_API_KEY,
    [int]$IntervalMinutes = [int]($env:SENTINEL_INTERVAL ?? "5"),
    [string]$StateFile    = "$env:TEMP\sentinel-agent-state.json"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# --- Validace ---
if (-not $SentinelUrl) { Write-Error "SENTINEL_URL není nastaven."; exit 1 }
if (-not $ApiKey)       { Write-Error "SENTINEL_API_KEY není nastaven."; exit 1 }
$SentinelUrl = $SentinelUrl.TrimEnd('/')

# --- Stav (pamatuje si čas posledního běhu) ---
function Get-State {
    if (Test-Path $StateFile) {
        try { return Get-Content $StateFile -Raw | ConvertFrom-Json } catch {}
    }
    return [PSCustomObject]@{ last_run = (Get-Date).AddMinutes(-$IntervalMinutes).ToUniversalTime().ToString("o") }
}

function Save-State($state) {
    $state | ConvertTo-Json | Set-Content $StateFile -Encoding UTF8
}

# --- Sběr událostí ---
function Get-SecurityEvents($since) {
    $events = @()
    try {
        $raw = Get-WinEvent -FilterHashtable @{
            LogName   = 'Security'
            Id        = @(4624, 4634, 4625, 4648, 4672)
            StartTime = $since
        } -ErrorAction SilentlyContinue

        foreach ($e in $raw) {
            $xml  = [xml]$e.ToXml()
            $data = @{}
            foreach ($d in $xml.Event.EventData.Data) {
                if ($d.Name) { $data[$d.Name] = $d.'#text' }
            }
            $events += [PSCustomObject]@{
                ts         = $e.TimeCreated.ToUniversalTime().ToString("o")
                event_id   = $e.Id
                source     = "Security"
                level      = $e.LevelDisplayName
                message    = ($e.Message -split "`n")[0].Trim()
                data       = $data
            }
        }
    } catch { Write-Verbose "SecurityEvents: $($_.Exception.Message)" }
    return $events
}

function Get-SystemEvents($since) {
    $events = @()
    try {
        $raw = Get-WinEvent -FilterHashtable @{
            LogName   = 'System'
            Level     = @(1, 2)   # 1=Critical, 2=Error
            StartTime = $since
        } -ErrorAction SilentlyContinue

        foreach ($e in ($raw | Select-Object -First 50)) {
            $events += [PSCustomObject]@{
                ts       = $e.TimeCreated.ToUniversalTime().ToString("o")
                event_id = $e.Id
                source   = $e.ProviderName
                level    = $e.LevelDisplayName
                message  = ($e.Message -split "`n")[0].Trim()
                data     = @{}
            }
        }
    } catch { Write-Verbose "SystemEvents: $($_.Exception.Message)" }
    return $events
}

function Get-PerfEvents {
    $events = @()
    $ts = (Get-Date).ToUniversalTime().ToString("o")

    # CPU
    try {
        $cpu = (Get-CimInstance Win32_Processor | Measure-Object -Property LoadPercentage -Average).Average
        $events += [PSCustomObject]@{
            ts = $ts; event_id = 9001; source = "Performance"; level = "Info"
            message = "CPU utilization: $cpu%"
            data = @{ metric = "cpu_pct"; value = $cpu }
        }
    } catch {}

    # RAM
    try {
        $os  = Get-CimInstance Win32_OperatingSystem
        $pct = [math]::Round(($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize * 100, 1)
        $events += [PSCustomObject]@{
            ts = $ts; event_id = 9002; source = "Performance"; level = "Info"
            message = "RAM utilization: $pct%"
            data = @{ metric = "ram_pct"; value = $pct; total_mb = [math]::Round($os.TotalVisibleMemorySize / 1024) }
        }
    } catch {}

    # Disky
    try {
        foreach ($disk in (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3")) {
            if ($disk.Size -gt 0) {
                $pct = [math]::Round(($disk.Size - $disk.FreeSpace) / $disk.Size * 100, 1)
                $events += [PSCustomObject]@{
                    ts = $ts; event_id = 9003; source = "Performance"; level = "Info"
                    message = "Disk $($disk.DeviceID) utilization: $pct%"
                    data = @{ metric = "disk_pct"; drive = $disk.DeviceID; value = $pct; total_gb = [math]::Round($disk.Size / 1GB, 1) }
                }
            }
        }
    } catch {}

    return $events
}

# --- Odeslání na API ---
function Send-ToSentinel($events) {
    if ($events.Count -eq 0) { return }

    $payload = @{
        host   = $env:COMPUTERNAME.ToLower()
        agent  = "sentinel-windows-agent/1.0"
        events = $events
    } | ConvertTo-Json -Depth 5 -Compress

    $headers = @{
        "Authorization" = "Bearer $ApiKey"
        "Content-Type"  = "application/json"
    }

    try {
        $resp = Invoke-RestMethod -Uri "$SentinelUrl/api/ingest/windows" `
            -Method POST -Headers $headers -Body ([System.Text.Encoding]::UTF8.GetBytes($payload)) `
            -TimeoutSec 15
        Write-Verbose "Odesláno $($events.Count) událostí. Přijato: $($resp.accepted)"
    } catch {
        Write-Warning "Sentinel API chyba: $($_.Exception.Message)"
        exit 1
    }
}

# --- Hlavní smyčka ---
$state = Get-State
$since = [datetime]::Parse($state.last_run)
Write-Verbose "Sbírám od $since (UTC)"

$allEvents  = @()
$allEvents += Get-SecurityEvents $since
$allEvents += Get-SystemEvents   $since
$allEvents += Get-PerfEvents

Send-ToSentinel $allEvents

$state.last_run = (Get-Date).ToUniversalTime().ToString("o")
Save-State $state

Write-Verbose "Hotovo. Odesláno: $($allEvents.Count) událostí."
