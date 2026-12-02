# Usage (elevated): powershell -ExecutionPolicy Bypass -File simulate.ps1
$ErrorActionPreference = "Continue"

Write-Host "[benign] normal admin activity"
whoami /all | Out-Null
ipconfig /all | Out-Null
Get-Process | Out-Null
Get-Service | Out-Null
schtasks /query | Out-Null

Write-Host "[D1/D2] 6 failed logons over SMB to this machine"
1..6 | ForEach-Object {
  net use \\127.0.0.1\IPC$ /user:labattacker "WrongPass$_" 2>&1 | Out-Null
  Start-Sleep -Seconds 2
}

Write-Host "[D5/D6/D7] create a local user and add it to Administrators"
$pw = ConvertTo-SecureString "Lab-Only-$(Get-Random)!aA1" -AsPlainText -Force
New-LocalUser -Name labadmin -Password $pw -Description "CYB3801 SIEM lab test account" | Out-Null
Add-LocalGroupMember -SID "S-1-5-32-544" -Member labadmin

Start-Sleep -Seconds 10
Remove-LocalUser -Name labadmin
Write-Host "Done. Check the dashboard in ~1 minute. Run ubuntu/simulate.sh for D3, D4, D8."
