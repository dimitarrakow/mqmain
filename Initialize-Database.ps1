. "$PSScriptRoot\Common.ps1"
$root = Get-MQMonitorRoot
New-Item -ItemType Directory -Path (Join-Path $root "Data") -Force | Out-Null

$sql = @'
PRAGMA journal_mode=WAL;
PRAGMA synchronous=NORMAL;
PRAGMA foreign_keys=ON;

CREATE TABLE IF NOT EXISTS collections (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  success INTEGER NOT NULL,
  message TEXT
);

CREATE TABLE IF NOT EXISTS queue_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  queue_manager TEXT NOT NULL,
  queue_name TEXT NOT NULL,
  queue_type TEXT,
  usage TEXT,
  current_depth INTEGER NOT NULL,
  maximum_depth INTEGER NOT NULL,
  usage_percent REAL NOT NULL,
  input_processes INTEGER NOT NULL,
  output_processes INTEGER NOT NULL,
  put_enabled TEXT,
  get_enabled TEXT,
  last_put_date TEXT,
  last_put_time TEXT,
  last_get_date TEXT,
  last_get_time TEXT,
  oldest_message_age INTEGER,
  trend TEXT,
  status TEXT NOT NULL,
  reason TEXT
);

CREATE INDEX IF NOT EXISTS ix_queue_samples_qm_queue_time
ON queue_samples(queue_manager, queue_name, collected_at);

CREATE TABLE IF NOT EXISTS channel_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  queue_manager TEXT NOT NULL,
  channel_name TEXT NOT NULL,
  channel_type TEXT,
  status TEXT,
  substate TEXT,
  connection_name TEXT,
  remote_qm TEXT,
  xmit_queue TEXT,
  messages INTEGER,
  bytes_sent INTEGER,
  bytes_received INTEGER,
  last_message_date TEXT,
  last_message_time TEXT,
  status_start_date TEXT,
  status_start_time TEXT,
  health TEXT NOT NULL,
  reason TEXT
);

CREATE INDEX IF NOT EXISTS ix_channel_samples_qm_channel_time
ON channel_samples(queue_manager, channel_name, collected_at);

CREATE TABLE IF NOT EXISTS qmgr_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  queue_manager TEXT NOT NULL,
  status TEXT NOT NULL,
  health TEXT NOT NULL,
  reason TEXT
);

CREATE INDEX IF NOT EXISTS ix_qmgr_samples_qm_time
ON qmgr_samples(queue_manager, collected_at);

CREATE TABLE IF NOT EXISTS listener_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  queue_manager TEXT NOT NULL,
  listener_name TEXT,
  status TEXT,
  port INTEGER,
  pid INTEGER,
  health TEXT NOT NULL,
  reason TEXT
);

CREATE TABLE IF NOT EXISTS link_samples (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collected_at TEXT NOT NULL,
  link_name TEXT NOT NULL,
  local_qm TEXT NOT NULL,
  remote_qm TEXT,
  sender_channel TEXT,
  sender_status TEXT,
  receiver_channel TEXT,
  xmit_queue TEXT,
  xmit_depth INTEGER NOT NULL,
  tcp_reachable INTEGER,
  health TEXT NOT NULL,
  reason TEXT
);

CREATE INDEX IF NOT EXISTS ix_link_samples_name_time
ON link_samples(link_name, collected_at);

CREATE TABLE IF NOT EXISTS alerts (
  alert_key TEXT PRIMARY KEY,
  first_seen TEXT NOT NULL,
  last_seen TEXT NOT NULL,
  last_notified TEXT,
  resolved_at TEXT,
  active INTEGER NOT NULL,
  severity TEXT NOT NULL,
  queue_manager TEXT,
  object_type TEXT NOT NULL,
  object_name TEXT NOT NULL,
  code TEXT NOT NULL,
  message TEXT NOT NULL,
  occurrence_count INTEGER NOT NULL DEFAULT 1
);

CREATE INDEX IF NOT EXISTS ix_alerts_active_severity ON alerts(active, severity);

CREATE TABLE IF NOT EXISTS settings (
  key TEXT PRIMARY KEY,
  value TEXT
);
'@

Invoke-Sqlite -Sql $sql | Out-Null
Write-MQLog INFO "Database initialized: $(Join-Path $root 'Data\mqmonitor.db')"
