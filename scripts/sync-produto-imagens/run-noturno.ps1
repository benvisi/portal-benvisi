<#
.SYNOPSIS
  Overnight orchestrator launcher: loads the DPAPI-protected worker configuration into
  process-only environment variables and runs `node src\noturno.mjs`.

.DESCRIPTION
  SAFE BY DEFAULT: without -Persist it prints a read-only preview (current/next window,
  deadlines, scheduled-task preconditions, first batch size) and changes nothing.
  With -Persist it runs the processing window the clock is in (never outside one); the
  scheduled tasks created by Register-NoturnoTasks.ps1 call it that way. -Monitor (scheduled
  tasks only; needs -Persist and -Janela) enables the optional Healthchecks.io pings; never
  use it for manual runs.

  The configuration file (Export-Clixml hashtable, encrypted by DPAPI for THIS Windows user
  on THIS machine) holds WorkerDirectory, NodeDirectory, Secrets (SecureString values) and
  Settings (plain environment variables). Secrets are decrypted in memory only, placed in
  this process's environment (inherited by node and its children) and never written or logged.

  Exit codes: node's own (0 nothing to fix / 1 needs attention / 3 invalid arguments) or
  3 for a launcher problem (see the wrapper log in the log folder).

  Requires the interactive logon session of the account (headed Chromium): see the README
  section "Overnight orchestration".

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File run-noturno.ps1                 # preview
  powershell -NoProfile -ExecutionPolicy Bypass -File run-noturno.ps1 -Persist -Janela 1
#>
[CmdletBinding()]
param(
  [switch]$Persist,
  [switch]$Monitor,
  [ValidateRange(0, 2)][int]$Janela = 0,
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml'),
  [string]$LogDir = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\logs')
)

$ErrorActionPreference = 'Stop'
# Node writes UTF-8; make the console (and any redirection) read it as UTF-8 too.
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

function Write-WrapperLog([string]$Message) {
  try {
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    $line = '{0} [run-noturno] {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message
    [System.IO.File]::AppendAllText((Join-Path $LogDir 'noturno-wrapper.log'), $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

try {
  if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "configuration file not found: $ConfigPath" }
  $cfg = Import-Clixml -LiteralPath $ConfigPath
  foreach ($key in 'WorkerDirectory', 'NodeDirectory', 'Secrets', 'Settings') {
    if ($null -eq $cfg[$key]) { throw "configuration is missing '$key'" }
  }
  $worker = [string]$cfg.WorkerDirectory
  $nodeExe = Join-Path ([string]$cfg.NodeDirectory) 'node.exe'
  if (-not (Test-Path -LiteralPath $nodeExe)) { throw "node.exe not found in NodeDirectory ($($cfg.NodeDirectory))" }
  if (-not (Test-Path -LiteralPath (Join-Path $worker 'src\noturno.mjs'))) {
    throw "worker directory has no src\noturno.mjs ($worker). Install the new worker snapshot and run Set-ProdutoImagensWorkerDirectory.ps1."
  }

  $namePattern = '^[A-Za-z_][A-Za-z0-9_]*$'
  foreach ($name in @($cfg.Settings.Keys)) {
    if ($name -notmatch $namePattern) { throw "invalid setting name '$name'" }
    [Environment]::SetEnvironmentVariable($name, [string]$cfg.Settings[$name], 'Process')
  }
  foreach ($name in @($cfg.Secrets.Keys)) {
    if ($name -notmatch $namePattern) { throw "invalid secret name '$name'" }
    $secure = $cfg.Secrets[$name]
    if ($secure -isnot [System.Security.SecureString]) { throw "secret '$name' is not a SecureString" }
    $plain = (New-Object System.Management.Automation.PSCredential('x', $secure)).GetNetworkCredential().Password
    [Environment]::SetEnvironmentVariable($name, $plain, 'Process')
  }
  $env:PATH = '{0};{1}' -f $cfg.NodeDirectory, $env:PATH

  if ($Monitor -and (-not $Persist -or $Janela -eq 0)) { throw '-Monitor requires -Persist and -Janela (scheduled tasks only)' }
  $nodeArgs = @('src\noturno.mjs')
  if ($Persist) { $nodeArgs += '--persist' }
  if ($Janela -gt 0) { $nodeArgs += "--janela=$Janela" }
  if ($Monitor) { $nodeArgs += '--monitorar' }
  $nodeArgs += "--log-dir=$LogDir"

  Push-Location -LiteralPath $worker
  try {
    & $nodeExe @nodeArgs
    $code = $LASTEXITCODE
  } finally {
    Pop-Location
  }
  if ($null -eq $code) { $code = 1 }
  if ($code -ne 0) { Write-WrapperLog "node exited with code $code (mode=$(if ($Persist) { 'persist' } else { 'preview' }) janela=$Janela)" }
  exit $code
} catch {
  Write-WrapperLog "LAUNCHER ERROR: $($_.Exception.Message)"
  Write-Host "LAUNCHER ERROR: $($_.Exception.Message)"
  exit 3
}
