[CmdletBinding()]
param([string]$ConfigPath)

. "$PSScriptRoot\Common.ps1"
$config = if ($ConfigPath) { Get-MQMonitorConfig -Path $ConfigPath } else { Get-MQMonitorConfig }
$started = Get-Date
$now = $started.ToString("yyyy-MM-dd HH:mm:ss")
$allAlerts = New-Object System.Collections.Generic.List[object]

function Add-AlertCandidate {
    param([string]$QM,[string]$Type,[string]$Name,[string]$Code,[string]$Severity,[string]$Message)
    $allAlerts.Add([pscustomobject]@{
        Key = New-AlertKey $QM $Type $Name $Code
        QueueManager=$QM; ObjectType=$Type; ObjectName=$Name
        Code=$Code; Severity=$Severity; Message=$Message
    })
}

function Add-QueueSample {
    param($qm,$q)
    $name = [string]$q.QUEUE
    if (Test-NamePattern $name $qm.ExcludeQueues) { return }
    if (@($qm.IncludeQueues).Count -gt 0 -and -not (Test-NamePattern $name $qm.IncludeQueues)) { return }

    $cur = Get-IntValue $q "CURDEPTH"
    $max = Get-IntValue $q "MAXDEPTH"
    $ip = Get-IntValue $q "IPPROCS"
    $op = Get-IntValue $q "OPPROCS"
    $age = Get-IntValue $q "MSGAGE"
    $pct = if ($max -gt 0) { [math]::Round(($cur * 100.0 / $max),2) } else { 0 }

    $prev = @(Invoke-Sqlite -Json -Sql ("SELECT current_depth FROM queue_samples WHERE queue_manager={0} AND queue_name={1} ORDER BY id DESC LIMIT {2};" -f
       (ConvertTo-SqlLiteral $qm.Name),(ConvertTo-SqlLiteral $name),([int]$config.Thresholds.GrowingIntervals)))
    $trend = "STABLE"
    if ($prev.Count -gt 0) {
        $depths = @($prev | ForEach-Object {[int]$_.current_depth})
        if ($cur -gt $depths[0]) { $trend = "GROWING" }
        elseif ($cur -lt $depths[0]) { $trend = "DRAINING" }
        if ($depths.Count -ge [int]$config.Thresholds.GrowingIntervals) {
            $ascending = $true
            $seq = @($cur) + $depths
            for ($i=0; $i -lt $seq.Count-1; $i++) {
                if ($seq[$i] -le $seq[$i+1]) { $ascending=$false; break }
            }
            if ($ascending) { $trend = "GROWING_CONTINUOUSLY" }
        }
    }

    $status="OK"; $reason="Queue is healthy"
    if ($pct -ge [double]$config.Thresholds.QueueFullPercent) {
        $status="CRITICAL"; $reason="Queue is at least $($config.Thresholds.QueueFullPercent)% full"
        Add-AlertCandidate $qm.Name "QUEUE" $name "QUEUE_FULL" "CRITICAL" "$name is $pct% full ($cur/$max)"
    } elseif ($pct -ge [double]$config.Thresholds.QueueCriticalPercent) {
        $status="CRITICAL"; $reason="Queue depth is above critical threshold"
        Add-AlertCandidate $qm.Name "QUEUE" $name "QUEUE_DEPTH_CRITICAL" "CRITICAL" "$name is $pct% full ($cur/$max)"
    } elseif ($pct -ge [double]$config.Thresholds.QueueWarningPercent) {
        $status="WARNING"; $reason="Queue depth is above warning threshold"
        Add-AlertCandidate $qm.Name "QUEUE" $name "QUEUE_DEPTH_WARNING" "WARNING" "$name is $pct% full ($cur/$max)"
    } elseif ($config.Thresholds.NoConsumerAlert -and $cur -ge [int]$config.Thresholds.NoConsumerMinimumDepth -and $ip -eq 0 -and [string]$q.USAGE -ne "XMITQ") {
        $status="WARNING"; $reason="Messages exist but no input application is connected"
        Add-AlertCandidate $qm.Name "QUEUE" $name "NO_CONSUMER" "WARNING" "$name has $cur messages and IPPROCS=0"
    } elseif ($trend -eq "GROWING_CONTINUOUSLY" -and $cur -gt 0) {
        $status="WARNING"; $reason="Queue depth is growing in consecutive samples"
        Add-AlertCandidate $qm.Name "QUEUE" $name "QUEUE_GROWING" "WARNING" "$name is growing continuously; current depth $cur"
    }

    $sql = "INSERT INTO queue_samples(collected_at,queue_manager,queue_name,queue_type,usage,current_depth,maximum_depth,usage_percent,input_processes,output_processes,put_enabled,get_enabled,last_put_date,last_put_time,last_get_date,last_get_time,oldest_message_age,trend,status,reason) VALUES({0});" -f
      ((@($now,$qm.Name,$name,$q.TYPE,$q.USAGE,$cur,$max,$pct,$ip,$op,$q.PUT,$q.GET,$q.LPUTDATE,$q.LPUTTIME,$q.LGETDATE,$q.LGETTIME,$age,$trend,$status,$reason) | ForEach-Object {ConvertTo-SqlLiteral $_}) -join ",")
    Invoke-Sqlite -Sql $sql | Out-Null
}

function Add-ChannelSample {
    param($qm,$c)
    $name=[string]$c.CHANNEL
    $st=[string]$c.STATUS
    $health="OK"; $reason="Channel status is normal"
    switch ($st) {
        "RUNNING" {}
        "INACTIVE" { $health="INFO"; $reason="Inactive can be normal for an on-demand channel" }
        "RETRYING" { $health="CRITICAL"; $reason="Channel is retrying"; Add-AlertCandidate $qm.Name "CHANNEL" $name "CHANNEL_RETRYING" "CRITICAL" "$name is RETRYING" }
        "STOPPED"  { $health="CRITICAL"; $reason="Channel is stopped"; Add-AlertCandidate $qm.Name "CHANNEL" $name "CHANNEL_STOPPED" "CRITICAL" "$name is STOPPED" }
        "PAUSED"   { $health="CRITICAL"; $reason="Channel is paused"; Add-AlertCandidate $qm.Name "CHANNEL" $name "CHANNEL_PAUSED" "CRITICAL" "$name is PAUSED" }
        "BINDING"  { $health="WARNING"; $reason="Channel is binding" }
        "INITIALIZING" { $health="WARNING"; $reason="Channel is initializing" }
        "STARTING" { $health="WARNING"; $reason="Channel is starting" }
        default { $health="WARNING"; $reason="Unexpected channel state: $st" }
    }
    $vals=@($now,$qm.Name,$name,$c.CHlTYPE,$st,$c.SUBSTATE,$c.CONNAME,$c.RQMNAME,$c.XMITQ,
      (Get-IntValue $c "MSGS"),(Get-IntValue $c "BYTSSENT"),(Get-IntValue $c "BYTSRCVD"),
      $c.LSTMSGDA,$c.LSTMSGTI,$c.CHSTADA,$c.CHSTATI,$health,$reason)
    $sql="INSERT INTO channel_samples(collected_at,queue_manager,channel_name,channel_type,status,substate,connection_name,remote_qm,xmit_queue,messages,bytes_sent,bytes_received,last_message_date,last_message_time,status_start_date,status_start_time,health,reason) VALUES({0});" -f (($vals|%{ConvertTo-SqlLiteral $_}) -join ",")
    Invoke-Sqlite -Sql $sql | Out-Null
}

$success=$true; $collectionMessage="OK"
foreach ($qm in @($config.QueueManagers | Where-Object Enabled)) {
    try {
        $dspmq = Join-Path $qm.MQBin "dspmq.exe"
        $qmgrText = (& $dspmq -m $qm.Name 2>&1) -join " "
        $qmgrRunning = $qmgrText -match "STATUS\(Running"
        $qHealth = if ($qmgrRunning) {"OK"} else {"CRITICAL"}
        $qReason = $qmgrText
        Invoke-Sqlite -Sql ("INSERT INTO qmgr_samples(collected_at,queue_manager,status,health,reason) VALUES({0},{1},{2},{3},{4});" -f
          (ConvertTo-SqlLiteral $now),(ConvertTo-SqlLiteral $qm.Name),(ConvertTo-SqlLiteral $qmgrText),(ConvertTo-SqlLiteral $qHealth),(ConvertTo-SqlLiteral $qReason)) | Out-Null
        if (-not $qmgrRunning) {
            Add-AlertCandidate $qm.Name "QMGR" $qm.Name "QMGR_DOWN" "CRITICAL" "Queue manager is not running: $qmgrText"
            continue
        }

        $queueResult = Invoke-MQSC $qm @(
          "DISPLAY QLOCAL(*) TYPE USAGE CURDEPTH MAXDEPTH IPPROCS OPPROCS PUT GET",
          "DISPLAY QSTATUS(*) TYPE(QUEUE) CURDEPTH IPPROCS OPPROCS LPUTDATE LPUTTIME LGETDATE LGETTIME MSGAGE"
        )
        $defs = ConvertFrom-MQSCBlocks $queueResult.Text "QUEUE"
        # Merge definitions and status records by queue name.
        $merged=@{}
        foreach($x in $defs) {
            $n=[string]$x.QUEUE
            if(-not $merged.ContainsKey($n)){ $merged[$n]=[ordered]@{QUEUE=$n} }
            foreach($p in $x.PSObject.Properties){ $merged[$n][$p.Name]=$p.Value }
        }
        foreach($entry in $merged.Values){ Add-QueueSample $qm ([pscustomobject]$entry) }

        $channelResult = Invoke-MQSC $qm @("DISPLAY CHSTATUS(*) ALL")
        $channels = ConvertFrom-MQSCBlocks $channelResult.Text "CHANNEL"
        foreach($c in $channels){ Add-ChannelSample $qm $c }

        $listenerResult = Invoke-MQSC $qm @("DISPLAY LSSTATUS(*) ALL")
        $listeners = ConvertFrom-MQSCBlocks $listenerResult.Text "LISTENER"
        foreach($l in $listeners){
            $hst=if([string]$l.STATUS -eq "RUNNING"){"OK"}else{"CRITICAL"}
            $rsn=if($hst -eq "OK"){"Listener is running"}else{"Listener is not running"}
            if($hst -eq "CRITICAL"){ Add-AlertCandidate $qm.Name "LISTENER" ([string]$l.LISTENER) "LISTENER_DOWN" "CRITICAL" $rsn }
            $vals=@($now,$qm.Name,$l.LISTENER,$l.STATUS,(Get-IntValue $l "PORT"),(Get-IntValue $l "PID"),$hst,$rsn)
            Invoke-Sqlite -Sql ("INSERT INTO listener_samples(collected_at,queue_manager,listener_name,status,port,pid,health,reason) VALUES({0});" -f (($vals|%{ConvertTo-SqlLiteral $_})-join ",")) | Out-Null
        }
    } catch {
        $success=$false
        $collectionMessage=$_.Exception.Message
        Write-MQLog ERROR "Collection failed for $($qm.Name): $collectionMessage"
        Add-AlertCandidate $qm.Name "COLLECTOR" $qm.Name "COLLECTION_FAILED" "CRITICAL" $collectionMessage
    }
}

# End-to-end link evaluation from latest samples.
foreach($link in @($config.Links | Where-Object Enabled)){
    $sender=@(Invoke-Sqlite -Json -Sql ("SELECT status FROM channel_samples WHERE queue_manager={0} AND channel_name={1} ORDER BY id DESC LIMIT 1;" -f (ConvertTo-SqlLiteral $link.LocalQueueManager),(ConvertTo-SqlLiteral $link.SenderChannel))) | Select-Object -First 1
    $xmit=@(Invoke-Sqlite -Json -Sql ("SELECT current_depth FROM queue_samples WHERE queue_manager={0} AND queue_name={1} ORDER BY id DESC LIMIT 1;" -f (ConvertTo-SqlLiteral $link.LocalQueueManager),(ConvertTo-SqlLiteral $link.TransmissionQueue))) | Select-Object -First 1
    $sst=if($sender){[string]$sender.status}else{"NO_STATUS"}
    $xd=if($xmit){[int]$xmit.current_depth}else{0}
    $tcp=$false
    try { $tcp=(Test-NetConnection -ComputerName $link.RemoteHost -Port ([int]$link.RemotePort) -InformationLevel Quiet -WarningAction SilentlyContinue) } catch {}
    $health="OK"; $reason="Communication link is healthy"
    if(-not $tcp){$health="CRITICAL";$reason="Remote listener TCP port is unreachable"}
    elseif($sst -in @("RETRYING","STOPPED","PAUSED")){$health="CRITICAL";$reason="Sender channel is $sst"}
    elseif($sst -in @("INACTIVE","NO_STATUS") -and $xd -gt 0){$health="CRITICAL";$reason="Messages wait on XMITQ while sender is $sst"}
    elseif($sst -eq "INACTIVE" -and $xd -eq 0 -and $link.Mode -eq "OnDemand"){$health="OK";$reason="On-demand sender is inactive and XMITQ is empty"}
    if($health -eq "CRITICAL"){Add-AlertCandidate $link.LocalQueueManager "LINK" $link.Name "LINK_FAILED" "CRITICAL" $reason}
    $vals=@($now,$link.Name,$link.LocalQueueManager,$link.RemoteQueueManager,$link.SenderChannel,$sst,$link.ReceiverChannel,$link.TransmissionQueue,$xd,$tcp,$health,$reason)
    Invoke-Sqlite -Sql ("INSERT INTO link_samples(collected_at,link_name,local_qm,remote_qm,sender_channel,sender_status,receiver_channel,xmit_queue,xmit_depth,tcp_reachable,health,reason) VALUES({0});" -f (($vals|%{ConvertTo-SqlLiteral $_})-join ","))|Out-Null
}

# Upsert active alerts and resolve disappeared alerts.
$keys=@($allAlerts | ForEach-Object Key | Select-Object -Unique)
foreach($a in $allAlerts){
    $sql=@"
INSERT INTO alerts(alert_key,first_seen,last_seen,active,severity,queue_manager,object_type,object_name,code,message,occurrence_count)
VALUES($(ConvertTo-SqlLiteral $a.Key),$(ConvertTo-SqlLiteral $now),$(ConvertTo-SqlLiteral $now),1,$(ConvertTo-SqlLiteral $a.Severity),$(ConvertTo-SqlLiteral $a.QueueManager),$(ConvertTo-SqlLiteral $a.ObjectType),$(ConvertTo-SqlLiteral $a.ObjectName),$(ConvertTo-SqlLiteral $a.Code),$(ConvertTo-SqlLiteral $a.Message),1)
ON CONFLICT(alert_key) DO UPDATE SET last_seen=excluded.last_seen,active=1,resolved_at=NULL,severity=excluded.severity,message=excluded.message,occurrence_count=alerts.occurrence_count+1;
"@
    Invoke-Sqlite -Sql $sql|Out-Null
}
if($keys.Count -gt 0){
    $notIn=($keys|%{ConvertTo-SqlLiteral $_}) -join ","
    Invoke-Sqlite -Sql "UPDATE alerts SET active=0,resolved_at=$((ConvertTo-SqlLiteral $now)) WHERE active=1 AND alert_key NOT IN ($notIn);"|Out-Null
}else{
    Invoke-Sqlite -Sql "UPDATE alerts SET active=0,resolved_at=$((ConvertTo-SqlLiteral $now)) WHERE active=1;"|Out-Null
}

$duration=[int]((Get-Date)-$started).TotalMilliseconds
Invoke-Sqlite -Sql ("INSERT INTO collections(collected_at,duration_ms,success,message) VALUES({0},{1},{2},{3});" -f
 (ConvertTo-SqlLiteral $now),$duration,$(if($success){1}else{0}),(ConvertTo-SqlLiteral $collectionMessage))|Out-Null

# Retention
$days=[int]$config.General.HistoryRetentionDays
Invoke-Sqlite -Sql @"
DELETE FROM queue_samples WHERE collected_at < datetime('now','-$days days');
DELETE FROM channel_samples WHERE collected_at < datetime('now','-$days days');
DELETE FROM qmgr_samples WHERE collected_at < datetime('now','-$days days');
DELETE FROM listener_samples WHERE collected_at < datetime('now','-$days days');
DELETE FROM link_samples WHERE collected_at < datetime('now','-$days days');
DELETE FROM collections WHERE collected_at < datetime('now','-$days days');
"@ | Out-Null

& "$PSScriptRoot\Send-Alerts.ps1" -ConfigPath $ConfigPath
Write-MQLog INFO "Collection completed in $duration ms; alert candidates: $($allAlerts.Count)"
