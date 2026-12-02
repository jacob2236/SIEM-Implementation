# Usage (elevated): powershell -ExecutionPolicy Bypass -File setup-agent.ps1 -Manager <wazuh-server-ip>
param(
  [Parameter(Mandatory)][string]$Manager,
  [string]$AgentName = "WIN-LAB"
)
$ErrorActionPreference = "Stop"

$msi = "$env:TEMP\wazuh-agent.msi"
Invoke-WebRequest "https://packages.wazuh.com/4.x/windows/wazuh-agent-4.14.9-1.msi" -OutFile $msi
Start-Process msiexec.exe -Wait -ArgumentList "/i `"$msi`" /q WAZUH_MANAGER=$Manager WAZUH_AGENT_NAME=$AgentName"

auditpol /set /subcategory:"Logon" /success:enable /failure:enable
auditpol /set /subcategory:"User Account Management" /success:enable /failure:enable
auditpol /set /subcategory:"Security Group Management" /success:enable
auditpol /set /subcategory:"Filtering Platform Packet Drop" /failure:enable
auditpol /set /subcategory:"Filtering Platform Connection" /failure:enable

# The agent's default Security query drops 5152/5157, which the port scan detection needs
$conf = "${env:ProgramFiles(x86)}\ossec-agent\ossec.conf"
(Get-Content $conf -Raw) -replace '\s+and\s+EventID != 515[27]', '' | Set-Content $conf -Encoding UTF8

Set-NetFirewallProfile -All -Enabled True

Restart-Service WazuhSvc
Get-Service WazuhSvc
