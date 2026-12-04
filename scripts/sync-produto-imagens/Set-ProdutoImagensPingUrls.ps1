<#
.SYNOPSIS
  Stores the two Healthchecks.io ping URLs in the DPAPI-protected worker configuration, without
  ever showing them.

.DESCRIPTION
  Prompts (masked) for the ping URL of each window and saves them as the secrets
  HEALTHCHECKS_PING_URL_JANELA_1 / HEALTHCHECKS_PING_URL_JANELA_2. Press Enter at a prompt to keep
  the current value. Each URL must be https, without credentials or query string. Nothing is
  printed except which keys are configured. The file is backed up first and verified after writing.
  Run it in an interactive PowerShell session of the same Windows user (DPAPI).

.EXAMPLE
  .\Set-ProdutoImagensPingUrls.ps1            # asks for both URLs
  .\Set-ProdutoImagensPingUrls.ps1 -Remove    # removes both (monitoring disabled)
#>
[CmdletBinding()]
param(
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml'),
  [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$names = @{ 1 = 'HEALTHCHECKS_PING_URL_JANELA_1'; 2 = 'HEALTHCHECKS_PING_URL_JANELA_2' }

if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "configuration file not found: $ConfigPath" }
$cfg = Import-Clixml -LiteralPath $ConfigPath
foreach ($key in 'WorkerDirectory', 'NodeDirectory', 'Secrets', 'Settings') {
  if ($null -eq $cfg[$key]) { throw "configuration is missing '$key'" }
}
$secretNamesBefore = @($cfg.Secrets.Keys | Sort-Object)

function Test-PingUrl([System.Security.SecureString]$Secure) {
  $plain = (New-Object System.Management.Automation.PSCredential('x', $Secure)).GetNetworkCredential().Password
  $uri = $null
  if (-not [Uri]::TryCreate($plain.Trim(), [UriKind]::Absolute, [ref]$uri)) { return 'not a valid URL' }
  if ($uri.Scheme -ne 'https') { return 'must be https' }
  if ($uri.UserInfo -or $uri.Query -or $uri.Fragment) { return 'must be the plain ping URL (no credentials, query or fragment)' }
  return $null
}

$changed = $false
foreach ($n in 1, 2) {
  $key = $names[$n]
  if ($Remove) {
    if ($cfg.Secrets.ContainsKey($key)) { $cfg.Secrets.Remove($key); $changed = $true; Write-Host "$key removed" }
    continue
  }
  $state = if ($cfg.Secrets.ContainsKey($key)) { 'configured' } else { 'not set' }
  $secure = Read-Host -AsSecureString -Prompt ("Ping URL for window {0} ({1}; Enter keeps it)" -f $n, $state)
  if ($secure.Length -eq 0) { continue }
  $problem = Test-PingUrl $secure
  if ($problem) { throw "window ${n}: $problem" }
  $cfg.Secrets[$key] = $secure
  $changed = $true
}

if (-not $changed) { Write-Host 'Nothing changed.'; return }

$backup = '{0}.bak-{1}' -f $ConfigPath, (Get-Date).ToString('yyyyMMddHHmmss')
Copy-Item -LiteralPath $ConfigPath -Destination $backup
$tmp = '{0}.new' -f $ConfigPath
Export-Clixml -InputObject $cfg -LiteralPath $tmp -Depth 5
$check = Import-Clixml -LiteralPath $tmp
$allSecure = -not (@($check.Secrets.Values) | Where-Object { $_ -isnot [System.Security.SecureString] })
$keptOthers = -not ($secretNamesBefore | Where-Object { ($_ -notin $names.Values) -and (-not $check.Secrets.ContainsKey($_)) })
if (-not ($allSecure -and $keptOthers)) { Remove-Item -LiteralPath $tmp -Force; throw 'verification failed; the original configuration was not changed' }
Move-Item -LiteralPath $tmp -Destination $ConfigPath -Force
Write-Host ("Updated. Previous file kept as {0}" -f $backup)
foreach ($n in 1, 2) { Write-Host ("Window {0}: {1}" -f $n, $(if ($check.Secrets.ContainsKey($names[$n])) { 'ping URL configured' } else { 'monitoring off' })) }
