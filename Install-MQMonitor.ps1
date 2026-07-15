[CmdletBinding()]
param(
 [string]$Target="C:\MQMonitor",
 [string]$ServiceAccount="SYSTEM",
 [switch]$SkipTasks
)
$ErrorActionPreference="Stop"
$source=Split-Path -Parent $PSScriptRoot
if($source.TrimEnd("\") -ne $Target.TrimEnd("\")){
  New-Item -ItemType Directory -Path $Target -Force|Out-Null
  Copy-Item "$source\*" $Target -Recurse -Force
}
$sqlite=Join-Path $Target "Tools\sqlite3.exe"
if(-not(Test-Path $sqlite)){
 throw "Place the official sqlite3.exe in $sqlite and run the installer again."
}
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$Target\Scripts\Initialize-Database.ps1"
if(-not $SkipTasks){
  $collectAction=New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Target\Scripts\Collect-MQ.ps1`""
  $collectTrigger=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
  $settings=New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
  Register-ScheduledTask -TaskName "IBM MQ Monitor Collector" -Action $collectAction -Trigger $collectTrigger -Settings $settings -User $ServiceAccount -RunLevel Highest -Force|Out-Null

  $dashAction=New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$Target\Scripts\Start-Dashboard.ps1`""
  $dashTrigger=New-ScheduledTaskTrigger -AtStartup
  Register-ScheduledTask -TaskName "IBM MQ Monitor Dashboard" -Action $dashAction -Trigger $dashTrigger -Settings $settings -User $ServiceAccount -RunLevel Highest -Force|Out-Null
}
Write-Host "Installed in $Target"
Write-Host "Edit $Target\Config\config.json, then run:"
Write-Host "  powershell -File $Target\Scripts\Collect-MQ.ps1"
Write-Host "  powershell -File $Target\Scripts\Start-Dashboard.ps1"
