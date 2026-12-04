<#
.SYNOPSIS
  Points the DPAPI-protected worker configuration at a new worker snapshot, keeping every
  secret and setting. Preview by default.

.DESCRIPTION
  Only the WorkerDirectory entry changes. Secrets (SecureString), Settings and NodeDirectory are
  carried over untouched, and the AI budget ledger lives outside the snapshot (AI_BUDGET_DIR /
  default C:\PortalBenvisi\state\orcamento-ia), so it is not affected.
  With -Apply it first copies the configuration to <file>.bak-<timestamp>, writes the new file
  to a temporary name, verifies it (same keys, secrets still SecureStrings, new directory) and
  only then replaces the original. Secret values are never read into the output.

.EXAMPLE
  .\Set-ProdutoImagensWorkerDirectory.ps1 -WorkerDirectory C:\PortalBenvisi\workers\produto-imagens\snapshot-XXXX\scripts\sync-produto-imagens
  .\Set-ProdutoImagensWorkerDirectory.ps1 -WorkerDirectory <same> -Apply
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$WorkerDirectory,
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml'),
  [switch]$Apply
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "configuration file not found: $ConfigPath" }
$new = (Resolve-Path -LiteralPath $WorkerDirectory).Path
foreach ($required in 'package.json', 'src\noturno.mjs', 'run-noturno.ps1', 'node_modules') {
  if (-not (Test-Path -LiteralPath (Join-Path $new $required))) { throw "not a prepared worker snapshot: missing $required in $new" }
}

$cfg = Import-Clixml -LiteralPath $ConfigPath
foreach ($key in 'WorkerDirectory', 'NodeDirectory', 'Secrets', 'Settings') {
  if ($null -eq $cfg[$key]) { throw "configuration is missing '$key'" }
}
$secretNames = @($cfg.Secrets.Keys | Sort-Object)
$settingNames = @($cfg.Settings.Keys | Sort-Object)
Write-Host ("Configuration: {0}" -f $ConfigPath)
Write-Host ("Current WorkerDirectory: {0}" -f $cfg.WorkerDirectory)
Write-Host ("New WorkerDirectory:     {0}" -f $new)
Write-Host ("Kept: {0} secret(s), {1} setting(s), NodeDirectory {2}" -f $secretNames.Count, $settingNames.Count, $cfg.NodeDirectory)

if ([string]$cfg.WorkerDirectory -eq $new) { Write-Host 'Already pointing at this snapshot. Nothing to do.'; return }
if (-not $Apply) { Write-Host 'Preview only. Re-run with -Apply to update the file.'; return }

$backup = '{0}.bak-{1}' -f $ConfigPath, (Get-Date).ToString('yyyyMMddHHmmss')
Copy-Item -LiteralPath $ConfigPath -Destination $backup
$cfg.WorkerDirectory = $new
$tmp = '{0}.new' -f $ConfigPath
Export-Clixml -InputObject $cfg -LiteralPath $tmp -Depth 5

$check = Import-Clixml -LiteralPath $tmp
$ok = ([string]$check.WorkerDirectory -eq $new) -and
  (@($check.Secrets.Keys | Sort-Object) -join ',') -eq ($secretNames -join ',') -and
  (@($check.Settings.Keys | Sort-Object) -join ',') -eq ($settingNames -join ',') -and
  (-not (@($check.Secrets.Values) | Where-Object { $_ -isnot [System.Security.SecureString] }))
if (-not $ok) { Remove-Item -LiteralPath $tmp -Force; throw 'verification of the new configuration failed; the original was not changed' }
Move-Item -LiteralPath $tmp -Destination $ConfigPath -Force
Write-Host ("Updated. Previous file kept as {0}" -f $backup)
