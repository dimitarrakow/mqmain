# IBM MQ Monitor за Windows — ръководство

## Какво получавате

Пакетът наблюдава:
- queue manager status;
- локални и transmission queues: CURDEPTH, MAXDEPTH, процент, IPPROCS, OPPROCS, last PUT/GET, MSGAGE и trend;
- message channels: RUNNING, INACTIVE, RETRYING, STOPPED, PAUSED и други;
- listeners;
- sender/XMITQ/TCP състояние като общ intercommunication link;
- активни и възстановени alerts;
- 90-дневна история в SQLite;
- web dashboard без IIS.

## 1. Изисквания

- Windows Server 2019/2022;
- IBM MQ Server 9.x;
- Windows PowerShell 5.1;
- локален достъп до `runmqsc.exe` и `dspmq.exe`;
- официалният `sqlite3.exe` за Windows x64.

Копирайте `sqlite3.exe` в:

```text
C:\MQMonitor\Tools\sqlite3.exe
```

Пакетът не включва чужд изпълним бинарен файл.

## 2. Копиране

Разархивирайте папката като:

```text
C:\MQMonitor
```

Проверете структурата:

```text
C:\MQMonitor\Config\config.json
C:\MQMonitor\Scripts
C:\MQMonitor\Web
C:\MQMonitor\Tools\sqlite3.exe
```

## 3. Конфигурация

Редактирайте `C:\MQMonitor\Config\config.json`.

За всеки локален queue manager:
- `Name`: точното MQ име;
- `Enabled`: true;
- `MQBin`: път към IBM MQ `bin64`;
- `ListenerPorts`: listener портове;
- `ExcludeQueues`: обикновено SYSTEM.* и AMQ.*;
- `CriticalQueues`: списък за документация; общите прагове важат за всички включени queues.

Пример за sender link:

```json
{
  "Name": "GLOBUSQM to T24EURQM",
  "LocalQueueManager": "GLOBUSQM",
  "RemoteQueueManager": "T24EURQM",
  "SenderChannel": "CH_GLOBUS_T24",
  "ReceiverChannel": "CH_GLOBUS_T24",
  "TransmissionQueue": "T24EURQM",
  "Mode": "OnDemand",
  "RemoteHost": "mq-t24.ad.example.bg",
  "RemotePort": 1414,
  "Enabled": true
}
```

`Mode=OnDemand` означава, че `INACTIVE` + празна XMITQ е нормално. `INACTIVE` + съобщения в XMITQ е критично.

## 4. Права на service account

Най-лесен старт е Scheduled Tasks да работят като `SYSTEM` на MQ сървъра. За отделен domain service account:
- Log on as a batch job;
- Read/Execute върху `C:\MQMonitor`;
- Modify върху `Data` и `Logs`;
- достъп за MQ administration според политиката ви.

За първи тест използвайте администраторски PowerShell. След потвърждение намалете правата.

## 5. URL reservation и firewall

При `WebBindAddress = http://+:8088/` изпълнете като Administrator:

```powershell
netsh http add urlacl url=http://+:8088/ user="NT AUTHORITY\SYSTEM"
New-NetFirewallRule -DisplayName "IBM MQ Monitor Dashboard 8088" -Direction Inbound -Protocol TCP -LocalPort 8088 -Action Allow
```

За domain account:

```powershell
netsh http add urlacl url=http://+:8088/ user="DOMAIN\svc_mqmonitor"
```

Ограничете firewall rule до администраторската мрежа:

```powershell
Set-NetFirewallRule -DisplayName "IBM MQ Monitor Dashboard 8088" -RemoteAddress 10.0.0.0/8
```

## 6. Инициализация и тест

```powershell
Set-ExecutionPolicy RemoteSigned -Scope LocalMachine
cd C:\MQMonitor
.\Scripts\Test-Prerequisites.ps1
.\Scripts\Initialize-Database.ps1
.\Scripts\Collect-MQ.ps1
```

Проверка:

```powershell
C:\MQMonitor\Tools\sqlite3.exe C:\MQMonitor\Data\mqmonitor.db "select * from collections order by id desc limit 5;"
C:\MQMonitor\Tools\sqlite3.exe C:\MQMonitor\Data\mqmonitor.db "select queue_manager,queue_name,current_depth,usage_percent,status from queue_samples order by id desc limit 20;"
```

## 7. Dashboard тест

```powershell
.\Scripts\Start-Dashboard.ps1
```

Отворете:

```text
http://SERVER_NAME:8088/
```

## 8. Автоматична инсталация

След успешен ръчен тест:

```powershell
.\Scripts\Install-MQMonitor.ps1 -Target C:\MQMonitor -ServiceAccount SYSTEM
Start-ScheduledTask -TaskName "IBM MQ Monitor Collector"
Start-ScheduledTask -TaskName "IBM MQ Monitor Dashboard"
```

Проверка:

```powershell
Get-ScheduledTask -TaskName "IBM MQ Monitor*"
Get-ScheduledTaskInfo -TaskName "IBM MQ Monitor Collector"
```

## 9. Email alerts

В `config.json` задайте:

```json
"Email": {
  "Enabled": true,
  "SmtpServer": "smtp.ad.ubb.bg",
  "Port": 25,
  "UseSsl": false,
  "From": "mqmonitor@ubb.bg",
  "To": ["mqadmins@ubb.bg"],
  "SubjectPrefix": "[IBM MQ PROD]",
  "AlertRepeatMinutes": 60,
  "SendRecovery": true
}
```

Текущата версия изпраща активни alerts и ги повтаря след `AlertRepeatMinutes`. Данните за recovery се пазят в SQLite/dashboard.

## 10. MQSC проверки

Ръчно:

```mqsc
DISPLAY QLOCAL(*) TYPE USAGE CURDEPTH MAXDEPTH IPPROCS OPPROCS PUT GET
DISPLAY QSTATUS(*) TYPE(QUEUE) CURDEPTH IPPROCS OPPROCS LPUTDATE LPUTTIME LGETDATE LGETTIME MSGAGE
DISPLAY CHSTATUS(*) ALL
DISPLAY LSSTATUS(*) ALL
```

## 11. Правила за alarms

Queue:
- WARNING при >=70%;
- CRITICAL при >=85%;
- FULL/CRITICAL при >=95%;
- NO_CONSUMER при depth >=10 и IPPROCS=0, без XMITQ;
- GROWING при последователно нарастване.

Channel:
- RUNNING = OK;
- INACTIVE = информационно, защото може да е нормално;
- RETRYING/STOPPED/PAUSED = CRITICAL.

Link:
- remote TCP port недостъпен = CRITICAL;
- sender RETRYING/STOPPED/PAUSED = CRITICAL;
- INACTIVE/NO_STATUS + XMITQ depth >0 = CRITICAL;
- OnDemand + INACTIVE + XMITQ=0 = OK.

## 12. Диагностика

Лог:

```text
C:\MQMonitor\Logs\mqmonitor.log
```

Последни collector записи:

```sql
select * from collections order by id desc limit 20;
```

Активни alerts:

```sql
select * from alerts where active=1 order by severity,last_seen desc;
```

Ако `DISPLAY CHSTATUS(*)` не връща receiver, това може да е нормално при липса на активна channel instance. Оценявайте връзката чрез sender status, XMITQ и TCP reachability.

Ако HttpListener дава Access Denied:
- изпълнете `netsh http add urlacl`;
- проверете account-а на Scheduled Task;
- проверете, че портът не се използва: `Get-NetTCPConnection -LocalPort 8088`.

## 13. Production hardening

- Dashboard достъп само от management VLAN;
- използвайте reverse proxy/TLS при чувствителна среда;
- service account с минимални права;
- backup на `Config` и SQLite DB;
- не публикувайте порт 8088 към internet;
- наблюдавайте размера на DB;
- тествайте alarm thresholds спрямо реалния traffic.
