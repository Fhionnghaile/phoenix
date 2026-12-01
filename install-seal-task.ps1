# phoenix: install the daily "phoenix-seal" task for the current user (no admin rights needed).
# Runs seal-nightly.cmd at 09:30 every day; if the PC was off at 09:30, it runs as soon as it can.
$cmd = Join-Path $PSScriptRoot 'seal-nightly.cmd'
$action   = New-ScheduledTaskAction -Execute $cmd -WorkingDirectory $PSScriptRoot
$trigger  = New-ScheduledTaskTrigger -Daily -At 9:30am
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 30)
Register-ScheduledTask -TaskName 'phoenix-seal' -Description 'phoenix n20_13: seal the newest nightly Derry backups' -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
Write-Host "Installed: phoenix-seal, daily 09:30 (runs at next start-up if missed). Test it now with:  schtasks /Run /TN phoenix-seal"
