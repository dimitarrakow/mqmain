[CmdletBinding()]
param([string]$ConfigPath)
. "$PSScriptRoot\Common.ps1"
$config=if($ConfigPath){Get-MQMonitorConfig -Path $ConfigPath}else{Get-MQMonitorConfig}
$root=Get-MQMonitorRoot
$web=Join-Path $root "Web"
$listener=[Net.HttpListener]::new()
$listener.Prefixes.Add([string]$config.General.WebBindAddress)
$listener.Start()
Write-MQLog INFO "Dashboard started at $($config.General.WebBindAddress)"

function Send-Bytes($ctx,[byte[]]$bytes,[string]$type,[int]$status=200){
    $ctx.Response.StatusCode=$status
    $ctx.Response.ContentType=$type
    $ctx.Response.ContentLength64=$bytes.Length
    $ctx.Response.OutputStream.Write($bytes,0,$bytes.Length)
    $ctx.Response.Close()
}
function Send-Json($ctx,$obj){
    $json=$obj|ConvertTo-Json -Depth 8 -Compress
    Send-Bytes $ctx ([Text.Encoding]::UTF8.GetBytes($json)) "application/json; charset=utf-8"
}
function LatestQuery($table,$partition){
@"
SELECT * FROM $table t
WHERE id=(SELECT id FROM $table x WHERE $partition ORDER BY id DESC LIMIT 1)
"@
}

try{
while($listener.IsListening){
    $ctx=$listener.GetContext()
    try{
        $path=$ctx.Request.Url.AbsolutePath.ToLowerInvariant()
        if($path -eq "/api/overview"){
            $q=@(Invoke-Sqlite -Json -Sql @"
SELECT q.* FROM queue_samples q
JOIN (SELECT queue_manager,queue_name,MAX(id) id FROM queue_samples GROUP BY queue_manager,queue_name) x ON q.id=x.id
ORDER BY CASE q.status WHEN 'CRITICAL' THEN 1 WHEN 'WARNING' THEN 2 ELSE 3 END, q.usage_percent DESC;
"@)
            $c=@(Invoke-Sqlite -Json -Sql @"
SELECT c.* FROM channel_samples c
JOIN (SELECT queue_manager,channel_name,MAX(id) id FROM channel_samples GROUP BY queue_manager,channel_name) x ON c.id=x.id
ORDER BY CASE c.health WHEN 'CRITICAL' THEN 1 WHEN 'WARNING' THEN 2 ELSE 3 END, c.channel_name;
"@)
            $qm=@(Invoke-Sqlite -Json -Sql "SELECT s.* FROM qmgr_samples s JOIN (SELECT queue_manager,MAX(id) id FROM qmgr_samples GROUP BY queue_manager)x ON s.id=x.id;")
            $links=@(Invoke-Sqlite -Json -Sql "SELECT s.* FROM link_samples s JOIN (SELECT link_name,MAX(id) id FROM link_samples GROUP BY link_name)x ON s.id=x.id;")
            $alerts=@(Invoke-Sqlite -Json -Sql "SELECT * FROM alerts WHERE active=1 ORDER BY CASE severity WHEN 'CRITICAL' THEN 1 ELSE 2 END,last_seen DESC;")
            $last=@(Invoke-Sqlite -Json -Sql "SELECT * FROM collections ORDER BY id DESC LIMIT 1;")|Select-Object -First 1
            Send-Json $ctx @{queues=$q;channels=$c;qmgrs=$qm;links=$links;alerts=$alerts;lastCollection=$last;refreshSeconds=$config.General.WebRefreshSeconds}
        } elseif($path -eq "/api/history"){
            $qm=$ctx.Request.QueryString["qm"];$queue=$ctx.Request.QueryString["queue"]
            $hoursText=$ctx.Request.QueryString["hours"]
            if([string]::IsNullOrWhiteSpace($hoursText)){$hours=24}else{$hours=[int]$hoursText}
            $sql="SELECT collected_at,current_depth,maximum_depth,usage_percent,status FROM queue_samples WHERE queue_manager=$(ConvertTo-SqlLiteral $qm) AND queue_name=$(ConvertTo-SqlLiteral $queue) AND collected_at >= datetime('now','-$hours hours') ORDER BY id;"
            Send-Json $ctx @(Invoke-Sqlite -Json -Sql $sql)
        } else {
            $relative=if($path -eq "/"){"index.html"}else{$path.TrimStart("/")}
            $file=Join-Path $web $relative
            if(-not (Test-Path $file)){Send-Bytes $ctx ([Text.Encoding]::UTF8.GetBytes("Not found")) "text/plain" 404;continue}
            $ext=[IO.Path]::GetExtension($file).ToLower()
            $type=switch($ext){".html"{"text/html; charset=utf-8"}".js"{"application/javascript; charset=utf-8"}".css"{"text/css; charset=utf-8"}default{"application/octet-stream"}}
            Send-Bytes $ctx ([IO.File]::ReadAllBytes($file)) $type
        }
    }catch{
        Write-MQLog ERROR "Dashboard request error: $($_.Exception.Message)"
        try{Send-Bytes $ctx ([Text.Encoding]::UTF8.GetBytes($_.Exception.Message)) "text/plain" 500}catch{}
    }
}
}finally{$listener.Stop();$listener.Close()}
