<#
.SYNOPSIS
  Registers (or replaces, or removes) the two overnight scheduled tasks. Idempotent. Preview by default.

.DESCRIPTION
  Creates ONLY these two tasks (nothing else is ever modified):
    \Portal Benvisi - Imagens Noturno Janela 1   daily 23:30   (window 23:30-01:45)
    \Portal Benvisi - Imagens Noturno Janela 2   daily 02:05   (window 02:05-08:30)
  Both run run-noturno.ps1 -Persist as the interactive user (LogonType Interactive: they run
  only while that user has a logon session, RDP disconnected is fine, logged off is not).
  MultipleInstances = IgnoreNew (an overlapping trigger is ignored), StartWhenAvailable = off
  (a missed start is NOT caught up outside its window), and an execution-time limit of the
  window length plus a short margin (148 and 400 minutes) as a last-resort backstop; the orchestrator ends each window
  by itself long before that.

  Without -Apply it only prints what it would do ("create", "replace" or "already up to date").
  Re-running with -Apply after a worker upgrade updates the script path. -Remove deletes only
  the two tasks above.

  The device clock is Manaus local time: triggers are local times.

.EXAMPLE
  .\Register-NoturnoTasks.ps1                  # preview
  .\Register-NoturnoTasks.ps1 -Apply           # create or update both tasks
  .\Register-NoturnoTasks.ps1 -Remove -Apply   # remove both tasks
#>
[CmdletBinding()]
param(
  [switch]$Apply,
  [switch]$Remove,
  [string]$RunAs = ('{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME),
  [string]$WrapperPath,
  [string]$ConfigPath = $(Join-Path $env:LOCALAPPDATA 'PortalBenvisi\secure\produto-imagens-worker.xml')
)

$ErrorActionPreference = 'Stop'
if (-not $WrapperPath) { $WrapperPath = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'run-noturno.ps1' }

$definitions = @(
  @{ Name = 'Portal Benvisi - Imagens Noturno Janela 1'; At = '23:30'; Janela = 1; LimitMinutes = 148 },
  @{ Name = 'Portal Benvisi - Imagens Noturno Janela 2'; At = '02:05'; Janela = 2; LimitMinutes = 400 }
)

function New-DesiredTask($def) {
  $arguments = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Persist -Janela {1} -Monitor -ConfigPath "{2}"' -f $WrapperPath, $def.Janela, $ConfigPath
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments -WorkingDirectory (Split-Path -Parent $WrapperPath)
  $trigger = New-ScheduledTaskTrigger -Daily -At $def.At
  $principal = New-ScheduledTaskPrincipal -UserId $RunAs -LogonType Interactive -RunLevel Limited
  $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes $def.LimitMinutes)
  $settings.StartWhenAvailable = $false
  New-ScheduledTask -Action $action -Trigger $trigger -Principal $principal -Settings $settings
}

function Get-Fingerprint($task) {
  $a = $task.Actions | Select-Object -First 1
  $t = $task.Triggers | Select-Object -First 1
  $time = if ($t.StartBoundary) { ([datetime]$t.StartBoundary).ToString('HH:mm') } else { '?' }
  '{0}|{1}|{2}|{3}|{4}|{5}|{6}' -f $a.Execute, $a.Arguments, $time, $task.Principal.UserId, $task.Principal.LogonType, $task.Settings.ExecutionTimeLimit, $task.Settings.MultipleInstances
}

if (-not (Test-Path -LiteralPath $WrapperPath)) { throw "launcher not found: $WrapperPath" }
$WrapperPath = (Resolve-Path -LiteralPath $WrapperPath).Path

Write-Host ("Mode: {0}" -f $(if ($Apply) { 'APPLY' } else { 'preview (nothing is changed; add -Apply)' }))
Write-Host ("Run as: {0} (interactive logon)" -f $RunAs)
Write-Host ("Launcher: {0}" -f $WrapperPath)
Write-Host ("Config:   {0}" -f $ConfigPath)

foreach ($def in $definitions) {
  $name = $def.Name
  $existing = Get-ScheduledTask -TaskPath '\' -TaskName $name -ErrorAction SilentlyContinue
  if ($Remove) {
    if (-not $existing) { Write-Host "[$name] not present"; continue }
    if ($Apply) { Unregister-ScheduledTask -TaskPath '\' -TaskName $name -Confirm:$false; Write-Host "[$name] removed" }
    else { Write-Host "[$name] would be removed" }
    continue
  }
  $desired = New-DesiredTask $def
  $action = if (-not $existing) { 'create' } elseif ((Get-Fingerprint $existing) -eq (Get-Fingerprint $desired)) { 'already up to date' } else { 'replace' }
  Write-Host ("[{0}] daily {1}, time limit {2} min -> {3}" -f $name, $def.At, $def.LimitMinutes, $action)
  if ($Apply -and $action -ne 'already up to date') {
    Register-ScheduledTask -TaskPath '\' -TaskName $name -InputObject $desired -Force | Out-Null
    Write-Host "[$name] registered"
  }
}
