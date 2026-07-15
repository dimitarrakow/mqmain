. "$PSScriptRoot\Common.ps1"
$config=Get-MQMonitorConfig
$errors=@()
try{Get-SqliteExe|Out-Null;Write-Host "[OK] sqlite3.exe"}catch{$errors+=$_.Exception.Message;Write-Host "[FAIL] $($_.Exception.Message)"}
foreach($qm in @($config.QueueManagers|? Enabled)){
 $run=Join-Path $qm.MQBin "runmqsc.exe";$dsp=Join-Path $qm.MQBin "dspmq.exe"
 foreach($x in @($run,$dsp)){if(Test-Path $x){Write-Host "[OK] $x"}else{$errors+="Missing $x";Write-Host "[FAIL] Missing $x"}}
 try{$r=Invoke-MQSC $qm @("DISPLAY QMGR QMNAME");if($r.Text -match "QMNAME"){Write-Host "[OK] MQSC access to $($qm.Name)"}else{throw $r.Text}}catch{$errors+="MQSC $($qm.Name): $($_.Exception.Message)";Write-Host "[FAIL] MQSC $($qm.Name)"}
}
try{
 $prefix=[string]$config.General.WebBindAddress
 Write-Host "[INFO] Dashboard prefix: $prefix"
}catch{}
if($errors.Count){Write-Host "`nPrerequisite errors:";$errors|%{Write-Host " - $_"};exit 1}
Write-Host "`nAll prerequisites passed."
