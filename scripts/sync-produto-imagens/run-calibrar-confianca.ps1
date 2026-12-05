<#
.SYNOPSIS
  Launcher for the confidence calibration experiment (`node src\calibrar-confianca.mjs`).

.DESCRIPTION
  Loads the DPAPI-protected worker configuration into process-only environment variables (the same
  file and the same secrets the scheduled worker uses), then runs the experiment FROM THE FOLDER THIS
  SCRIPT LIVES IN. It never writes the configuration, never changes WorkerDirectory and never touches
  the scheduled tasks: the nightly worker keeps running from its own snapshot.

  SAFE BY DEFAULT: without -Execute it is a read-only PREVIEW (database SELECT only, no Anthropic call,
  no browser, no ledger entry). With -Execute it makes PAID calls (control + revised prompt for the 20
  sample candidates, at most 40 calls and US$2, counted in the shared Production AI-spending ledger).
  -Execute is refused while a nightly window is running or about to start (23:20 - 08:40), and the
  experiment also takes the batch lock, so it can never overlap the worker.

  Requires the interactive logon session of the account (headed Chromium), like the worker.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\run-calibrar-confianca.ps1                 # preview
  powershell -NoProfile -ExecutionPolicy Bypass -File .\run-calibrar-confianca.ps1 -Execute        # PAID
  powershell -NoProfile -ExecutionPolicy Bypass -File .\run-calibrar-confianca.ps1 -Report <saved .json>
#>
[CmdletBinding()]
param(
  [switch]$Execute,
  [switch]$SemControle,
  [string]$Report,
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml')
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

try {
  if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "configuration file not found: $ConfigPath" }
  $worker = Split-Path -Parent $MyInvocation.MyCommand.Path
  foreach ($required in 'src\calibrar-confianca.mjs', 'calibracao-confianca-amostra.json', 'node_modules') {
    if (-not (Test-Path -LiteralPath (Join-Path $worker $required))) {
      throw "not a prepared experiment folder: missing $required in $worker (run npm ci there first)"
    }
  }

  # Read-only use of the configuration: it is imported, never saved.
  $cfg = Import-Clixml -LiteralPath $ConfigPath
  foreach ($key in 'NodeDirectory', 'Secrets', 'Settings') {
    if ($null -eq $cfg[$key]) { throw "configuration is missing '$key'" }
  }
  $nodeExe = Join-Path ([string]$cfg.NodeDirectory) 'node.exe'
  if (-not (Test-Path -LiteralPath $nodeExe)) { throw "node.exe not found in NodeDirectory ($($cfg.NodeDirectory))" }

  if ($Execute) {
    $mins = (Get-Date).Hour * 60 + (Get-Date).Minute
    if ($mins -ge (23 * 60 + 20) -or $mins -lt (8 * 60 + 40)) {
      throw 'paid run refused: a nightly window is running or about to start (23:20 - 08:40). Run it in the daytime.'
    }
    foreach ($name in 'Portal Benvisi - Imagens Noturno Janela 1', 'Portal Benvisi - Imagens Noturno Janela 2') {
      $task = Get-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue
      if ($task -and $task.State -eq 'Running') { throw "paid run refused: scheduled task '$name' is running" }
    }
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

  $nodeArgs = @('src\calibrar-confianca.mjs')
  if ($Report) { $nodeArgs += "--report=$Report" }
  else {
    if ($Execute) { $nodeArgs += '--execute' }
    if ($SemControle) { $nodeArgs += '--sem-controle' }
  }

  Write-Host "experiment folder : $worker"
  Write-Host "scheduled worker  : $($cfg.WorkerDirectory)  (unchanged)"
  Write-Host ("mode              : " + $(if ($Report) { 'report' } elseif ($Execute) { 'PAID EXECUTION' } else { 'preview (read-only)' }))

  Push-Location -LiteralPath $worker
  try {
    & $nodeExe @nodeArgs
    $code = $LASTEXITCODE
  } finally {
    Pop-Location
  }
  if ($null -eq $code) { $code = 1 }
  exit $code
} catch {
  Write-Host "LAUNCHER ERROR: $($_.Exception.Message)"
  exit 3
}
