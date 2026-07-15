[CmdletBinding()]
param([string]$ConfigPath)
. "$PSScriptRoot\Common.ps1"
$config = if ($ConfigPath) { Get-MQMonitorConfig -Path $ConfigPath } else { Get-MQMonitorConfig }
if (-not $config.Email.Enabled) { return }

$repeat=[int]$config.Email.AlertRepeatMinutes
$alerts=@(Invoke-Sqlite -Json -Sql "SELECT * FROM alerts WHERE active=1 AND (last_notified IS NULL OR last_notified < datetime('now','-$repeat minutes')) ORDER BY CASE severity WHEN 'CRITICAL' THEN 1 ELSE 2 END, first_seen;")
if($alerts.Count -eq 0){ return }

$rows=$alerts|ForEach-Object{
"<tr><td>$([System.Web.HttpUtility]::HtmlEncode($_.severity))</td><td>$([System.Web.HttpUtility]::HtmlEncode($_.queue_manager))</td><td>$([System.Web.HttpUtility]::HtmlEncode($_.object_type))</td><td>$([System.Web.HttpUtility]::HtmlEncode($_.object_name))</td><td>$([System.Web.HttpUtility]::HtmlEncode($_.message))</td><td>$($_.first_seen)</td></tr>"
}
$body=@"
<html><body><h2>IBM MQ active alerts</h2><table border='1' cellpadding='5' cellspacing='0'>
<tr><th>Severity</th><th>QM</th><th>Type</th><th>Object</th><th>Message</th><th>First seen</th></tr>
$($rows -join "`n")
</table></body></html>
"@
$params=@{
  SmtpServer=[string]$config.Email.SmtpServer; Port=[int]$config.Email.Port
  From=[string]$config.Email.From; To=@($config.Email.To)
  Subject="$($config.Email.SubjectPrefix) $($alerts.Count) active alert(s)"
  Body=$body; BodyAsHtml=$true
}
if($config.Email.UseSsl){$params.UseSsl=$true}
Send-MailMessage @params
$now=Get-Date -Format "yyyy-MM-dd HH:mm:ss"
$keys=($alerts|%{ConvertTo-SqlLiteral $_.alert_key}) -join ","
Invoke-Sqlite -Sql "UPDATE alerts SET last_notified=$(ConvertTo-SqlLiteral $now) WHERE alert_key IN ($keys);"|Out-Null
Write-MQLog INFO "Alert email sent for $($alerts.Count) alert(s)"
