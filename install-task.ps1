#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Nainstaluje Sentinel Windows Agent jako naplánovanou úlohu (každých 5 minut).

.EXAMPLE
    .\install-task.ps1 -SentinelUrl "https://sentinel.example.com" -ApiKey "your-key-here"
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$SentinelUrl,

    [Parameter(Mandatory)]
    [string]$ApiKey,

    [string]$AgentScript = "$PSScriptRoot\sentinel-windows-agent.ps1",
    [string]$TaskName    = "SentinelWindowsAgent",
    [int]$IntervalMinutes = 5
)

$action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument "-NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$AgentScript`"" `

$envVars = [System.Environment]::GetEnvironmentVariables([System.EnvironmentVariableTarget]::Machine)

[System.Environment]::SetEnvironmentVariable("SENTINEL_URL",      $SentinelUrl, "Machine")
[System.Environment]::SetEnvironmentVariable("SENTINEL_API_KEY",  $ApiKey,      "Machine")
[System.Environment]::SetEnvironmentVariable("SENTINEL_INTERVAL", "$IntervalMinutes", "Machine")

$trigger   = New-ScheduledTaskTrigger -RepetitionInterval (New-TimeSpan -Minutes $IntervalMinutes) -Once -At (Get-Date)
$settings  = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Principal $principal -Description "Sentinel monitoring agent" | Out-Null

Write-Host "Uloha '$TaskName' nainstalova (interval: ${IntervalMinutes} min)."
Write-Host "Sentinel URL: $SentinelUrl"
Write-Host "Prvni beh: spust 'Start-ScheduledTask -TaskName $TaskName'"
