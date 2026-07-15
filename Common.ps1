Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-MQMonitorRoot {
    Split-Path -Parent $PSScriptRoot
}

function Get-MQMonitorConfig {
    param([string]$Path = (Join-Path (Get-MQMonitorRoot) "Config\config.json"))
    if (-not (Test-Path $Path)) { throw "Configuration file not found: $Path" }
    Get-Content -Raw -Path $Path | ConvertFrom-Json
}

function Write-MQLog {
    param(
        [ValidateSet("INFO","WARN","ERROR","DEBUG")][string]$Level = "INFO",
        [Parameter(Mandatory)][string]$Message
    )
    $root = Get-MQMonitorRoot
    $logDir = Join-Path $root "Logs"
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"), $Level, $Message
    Add-Content -Path (Join-Path $logDir "mqmonitor.log") -Value $line -Encoding UTF8
    Write-Host $line
}

function Get-SqliteExe {
    $path = Join-Path (Get-MQMonitorRoot) "Tools\sqlite3.exe"
    if (-not (Test-Path $path)) {
        throw "sqlite3.exe is missing. Copy the official SQLite sqlite3.exe to: $path"
    }
    $path
}

function ConvertTo-SqlLiteral {
    param($Value)
    if ($null -eq $Value) { return "NULL" }
    if ($Value -is [bool]) { return $(if ($Value) {"1"} else {"0"}) }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal]) {
        return ([string]$Value).Replace(",", ".")
    }
    return "'" + ([string]$Value).Replace("'", "''") + "'"
}

function Invoke-Sqlite {
    param(
        [Parameter(Mandatory)][string]$Sql,
        [switch]$Json
    )
    $root = Get-MQMonitorRoot
    $db = Join-Path $root "Data\mqmonitor.db"
    $sqlite = Get-SqliteExe
    $args = @("-batch", "-bail")
    if ($Json) { $args += "-json" }
    $args += @($db, $Sql)
    $output = & $sqlite @args 2>&1
    if ($LASTEXITCODE -ne 0) { throw "SQLite failed: $($output -join [Environment]::NewLine)" }
    if ($Json) {
        $txt = ($output -join "`n").Trim()
        if ([string]::IsNullOrWhiteSpace($txt)) { return @() }
        return @($txt | ConvertFrom-Json)
    }
    $output
}

function Invoke-MQSC {
    param(
        [Parameter(Mandatory)]$QueueManagerConfig,
        [Parameter(Mandatory)][string[]]$Commands
    )
    $exe = Join-Path $QueueManagerConfig.MQBin "runmqsc.exe"
    if (-not (Test-Path $exe)) { throw "runmqsc.exe not found: $exe" }
    $inputText = ($Commands -join "`r`n") + "`r`n"
    $tmp = [IO.Path]::GetTempFileName()
    try {
        Set-Content -Path $tmp -Value $inputText -Encoding ASCII
        $output = Get-Content $tmp | & $exe $QueueManagerConfig.Name 2>&1
        [pscustomobject]@{
            ExitCode = $LASTEXITCODE
            Text = ($output -join "`n")
        }
    } finally {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    }
}

function ConvertFrom-MQSCBlocks {
    param(
        [Parameter(Mandatory)][string]$Text,
        [Parameter(Mandatory)][string]$PrimaryAttribute
    )
    $objects = New-Object System.Collections.Generic.List[object]
    $current = $null
    foreach ($line in ($Text -replace "`r","" -split "`n")) {
        if ($line -match "AMQ\d+I:") {
            if ($null -ne $current -and $current.Contains($PrimaryAttribute)) {
                $objects.Add([pscustomobject]$current)
            }
            $current = [ordered]@{}
        }
        if ($null -eq $current) { continue }
        foreach ($m in [regex]::Matches($line, "([A-Z][A-Z0-9_]*)\(([^)]*)\)")) {
            $current[$m.Groups[1].Value] = $m.Groups[2].Value.Trim()
        }
    }
    if ($null -ne $current -and $current.Contains($PrimaryAttribute)) {
        $objects.Add([pscustomobject]$current)
    }
    return @($objects)
}

function Test-NamePattern {
    param([string]$Name, [object[]]$Patterns)
    foreach ($p in @($Patterns)) {
        if ($Name -like [string]$p) { return $true }
    }
    return $false
}

function Get-IntValue {
    param($Object, [string]$Property, [int]$Default = 0)
    if ($null -eq $Object -or -not $Object.PSObject.Properties[$Property]) { return $Default }
    $v = 0
    if ([int]::TryParse([string]$Object.$Property, [ref]$v)) { return $v }
    $Default
}

function New-AlertKey {
    param([string]$QM, [string]$Type, [string]$ObjectName, [string]$Code)
    "$QM|$Type|$ObjectName|$Code"
}
