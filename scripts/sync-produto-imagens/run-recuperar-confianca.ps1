<#
.SYNOPSIS
  Launcher for the bounded confidence recovery (`node src\recuperar-confianca.mjs`).

.DESCRIPTION
  Loads the DPAPI-protected worker configuration into process-only environment variables (read-only:
  the file is never written, WorkerDirectory and the scheduled tasks are never touched) and runs the
  recovery FROM THE FOLDER THIS SCRIPT LIVES IN.

  SAFE BY DEFAULT: without -Persist it is a read-only PREVIEW (database SELECT only). With -Persist it
  reopens the scoring of up to -Limite candidates that were stopped only by "confidence-not-high" (RPC
  reabrir_pontuacao_candidato_imagem; the previous evaluation is archived, each candidate at most once).
  It makes no Anthropic call and approves nothing: the nightly pipeline scores the reopened candidates
  within the shared AI budget and the automatic-approval RPC decides.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\run-recuperar-confianca.ps1                       # preview
  powershell -NoProfile -ExecutionPolicy Bypass -File .\run-recuperar-confianca.ps1 -Persist -Limite 40
#>
[CmdletBinding()]
param(
  [switch]$Persist,
  [ValidateRange(1, 120)][int]$Limite = 40,
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml')
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

try {
  if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "configuration file not found: $ConfigPath" }
  $worker = Split-Path -Parent $MyInvocation.MyCommand.Path
  foreach ($required in 'src\recuperar-confianca.mjs', 'node_modules') {
    if (-not (Test-Path -LiteralPath (Join-Path $worker $required))) {
      throw "not a prepared worker folder: missing $required in $worker"
    }
  }

  $cfg = Import-Clixml -LiteralPath $ConfigPath
  foreach ($key in 'NodeDirectory', 'Secrets', 'Settings') {
    if ($null -eq $cfg[$key]) { throw "configuration is missing '$key'" }
  }
  $nodeExe = Join-Path ([string]$cfg.NodeDirectory) 'node.exe'
  if (-not (Test-Path -LiteralPath $nodeExe)) { throw "node.exe not found in NodeDirectory ($($cfg.NodeDirectory))" }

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

  $nodeArgs = @('src\recuperar-confianca.mjs', "--limite=$Limite")
  if ($Persist) { $nodeArgs += '--persist' }

  Write-Host "worker folder    : $worker"
  Write-Host "scheduled worker : $($cfg.WorkerDirectory)  (unchanged)"
  Write-Host ("mode             : " + $(if ($Persist) { "PERSIST (reopen up to $Limite)" } else { 'preview (read-only)' }))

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
