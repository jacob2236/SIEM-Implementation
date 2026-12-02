# SIEM Implementation Lab (Wazuh)

An isolated two-VM lab where a Wazuh SIEM collects Windows and Linux logs, detects failed logins, new administrator accounts and port scans with custom rules, and shows the results as an alert timeline.

![LAB SIEM Overview dashboard](docs/screenshots/dashboard-overview.png)

## How it works

```
                lab network 192.168.56.0/24
 ┌───────────────────────────────┐            ┌──────────────────────────────┐
 │ Ubuntu Server  192.168.56.10  │   agent    │ Windows 11  192.168.56.20    │
 │ Wazuh manager + indexer +     │◄───────────│ Wazuh agent                  │
 │ dashboard                     │  1514/tcp  │ Security event log           │
 │ monitors its own SSH logs     │            │ Windows Firewall on          │
 │ attacker: SSH brute force,    │───────────►│                              │
 │ nmap scan                     │    scan    │                              │
 └───────────────────────────────┘            └──────────────────────────────┘
```

1. The Windows agent sends Security events to the Wazuh server. The server also reads its own SSH logs.
2. Every event goes through Wazuh's decoders and rules. The custom rules in `wazuh/local_rules.xml` build on Wazuh's built-in ones.
3. Matching events become alerts. They are stored in the indexer and shown on the **LAB SIEM Overview** dashboard.
4. The simulation scripts generate the activity. `scripts/timeline.sh` exports the incident timeline for reports.

### Detections

| ID | Rule | Level | Fires when | MITRE |
|---|---|---|---|---|
| D1 | 100100 | 5 | One failed Windows logon | T1110 |
| D2 | 100101 | 10 | 5 failed Windows logons from one IP within 2 min | T1110.001 |
| D3 | 100110 | 5 | One failed SSH logon on the Ubuntu server | T1110 |
| D4 | 100111 | 10 | 5 failed SSH logons from one IP within 2 min | T1110.001 |
| D5 | 100120 | 8 | A local Windows user is created | T1136.001 |
| D6 | 100121 | 12 | An account is added to the local Administrators group | T1098 |
| D7 | 100122 | 14 | The same user creates an account and adds it to Administrators within 5 min | T1136.001, T1098 |
| D8 | 100131 | 10 | One IP hits 15 different firewall-blocked ports within 60 s | T1046 |

### Repository layout

| Path | Purpose |
|---|---|
| `wazuh/install-server.sh` | Installs Wazuh on Ubuntu, deploys the rules, imports the dashboard |
| `wazuh/local_rules.xml` | The custom detections |
| `windows/setup-agent.ps1` | Installs the Wazuh agent and turns on the needed Windows audit events |
| `windows/simulate.ps1` | Windows activity: benign commands, failed logons, a temporary admin account |
| `ubuntu/simulate.sh` | Ubuntu activity: benign commands, SSH brute force, nmap scan of Windows |
| `dashboard/lab-dashboard.ndjson` | The LAB SIEM Overview dashboard |
| `scripts/timeline.sh` | Exports the incident timeline as a Markdown table |
| `scripts/run-lab.sh` | Optional: reruns the whole lab with one command from the host |
| `scripts/demo.sh` | Optional: previews the dashboard with sample data, no VMs needed (Docker) |
| `tests/` | Sample events and a test runner that checks every rule |

---

## Before you start: VM requirements

This walkthrough assumes two freshly installed VMs. The hypervisor doesn't matter: VirtualBox, VMware and KVM all work.

| VM | Operating system | CPUs | RAM | Disk | Lab IP |
|---|---|---|---|---|---|
| Ubuntu | Ubuntu Server 22.04 or 24.04, with **OpenSSH server** installed | 4 | **8 GB** | **50 GB or more** | 192.168.56.10 |
| Windows | Windows 11, **English (United States)**. The free Enterprise Evaluation works. | 2 | 4–6 GB | 64 GB | 192.168.56.20 |

- **Don't go below 8 GB RAM and 50 GB disk for Ubuntu.** On first start, Wazuh downloads a vulnerability database of more than 10 GB. A 25 GB disk fills up partway through the install.
- **Windows must be English (United States).** The audit commands in `setup-agent.ps1` only work on English Windows.

**Each VM needs two network adapters:**
1. **NAT / internet:** needed during setup to download software. You can remove it at the end.
2. **Lab network:** an isolated or host-only network, 192.168.56.0/24.
   - **VirtualBox:** use the default Host-Only adapter, which is already 192.168.56.1/24.
   - **KVM / virt-manager:** create an isolated network on the host:
     ```bash
     cat > /tmp/siemlab.xml <<'EOF'
     <network>
       <name>siemlab</name>
       <bridge name="virbr56"/>
       <ip address="192.168.56.1" netmask="255.255.255.0"/>
     </network>
     EOF
     sudo virsh net-define /tmp/siemlab.xml && sudo virsh net-start siemlab && sudo virsh net-autostart siemlab
     ```

take snapshots only while the VMs are shut off restoring a snapshot of a running VM brings back its old clock, and alerts end up filed under the wrong date

---

## Part 1: Set up the Ubuntu VM (Wazuh server)

Run everything in this part in the Ubuntu VM.

**1. Give the lab adapter its address.** Run `ip -br a`. If an interface already shows `192.168.56.10`, skip to step 2. Otherwise, find the lab interface: it's the one *without* an address, or without internet. Then:
```bash
sudo tee /etc/netplan/60-lab.yaml >/dev/null <<'EOF'
network:
  version: 2
  ethernets:
    enp2s0:
      addresses: [192.168.56.10/24]
EOF
sudo chmod 600 /etc/netplan/60-lab.yaml
sudo netplan apply
```
Replace `enp2s0` with your interface name. Check with `ip -br a`.

**2. Check the internet works:** `curl -sI https://packages.wazuh.com | head -1` should print an `HTTP` line.

**3. Get this repository:**
```bash
sudo apt-get update && sudo apt-get install -y git
git clone <repo-url> ~/siem-lab
cd ~/siem-lab
```

**4. Install Wazuh.** This takes 10–20 minutes:
```bash
sudo wazuh/install-server.sh
```
It installs the Wazuh manager, indexer and dashboard, deploys the lab rules, and imports the LAB SIEM Overview dashboard. At the end it prints:
```
Done. Dashboard: https://192.168.56.10
User: admin   Password: <long random password>
```
**Save that password.** You need it to log into the dashboard.

**5. Test the rules:**
```bash
sudo tests/run.sh
```
All 10 lines should say `PASS`. Each test replays sample log events through Wazuh's real rule engine and checks that the right detection fires.

**6. Install the attack tools** while Ubuntu still has internet:
```bash
sudo apt-get install -y nmap sshpass
```

---

## Part 2: Set up the Windows VM (monitored endpoint)

Run everything in this part in the Windows VM, in an **admin terminal**: right-click **Start → Terminal (Admin)**, then click **Yes**.

**1. Set the timezone and activate Windows.** Make sure the clock and timezone are right in **Settings → Time & language → Date & time**. If you use the Evaluation edition, activate it, which needs internet:
```powershell
slmgr /ato
```

**2. Rename the PC.** It restarts:
```powershell
Rename-Computer -NewName WIN-LAB -Restart
```

**3. Give the lab adapter its address.** Open the admin terminal again and run:
```powershell
Get-NetIPAddress -AddressFamily IPv4 | Format-Table ifIndex,InterfaceAlias,IPAddress
```
The row with a `169.254.x.x` address is the lab adapter. Use its `ifIndex` number in place of `6`:
```powershell
New-NetIPAddress -InterfaceIndex 6 -IPAddress 192.168.56.20 -PrefixLength 24
ping 192.168.56.10
```
The ping should get replies from Ubuntu.

**4. Copy the Windows scripts from Ubuntu.** Copy and paste between the host and a VM often doesn't work, so serve the files from Ubuntu.
- **In the Ubuntu VM:**
  ```bash
  cd ~/siem-lab && python3 -m http.server 8000
  ```
- **In the Windows admin terminal:**
  ```powershell
  mkdir C:\lab
  "setup-agent.ps1","simulate.ps1" | % { iwr "http://192.168.56.10:8000/windows/$_" -OutFile "C:\lab\$_" }
  ```
- **Back in Ubuntu,** stop the server with **Ctrl + C**.

**5. Install and connect the Wazuh agent:**
```powershell
powershell -ExecutionPolicy Bypass -File C:\lab\setup-agent.ps1 -Manager 192.168.56.10
```
This script:
- installs the agent;
- turns on auditing for logons, account changes, group changes and firewall blocks;
- removes the agent's default filter that drops firewall-block events, which the scan detection needs;
- makes sure Windows Firewall is on.

It should end by showing `WazuhSvc` as **Running**.

**6. Check the agent is connected.** In the Ubuntu VM, run `sudo /var/ossec/bin/agent_control -l`. Within a minute or two, `WIN-LAB` should show **Active**.

---

## Part 3: Open the dashboard

1. On your host, open **https://192.168.56.10** in a browser.
2. The certificate is self-signed, so click **Advanced → Accept the risk / Proceed**.
3. Log in as `admin` with the password from Part 1, step 4.
4. Open **☰ → Dashboards → LAB SIEM Overview**. It stays empty until you run the attack simulation.

| Panel | Shows |
|---|---|
| Alert timeline (by severity level) | Alerts over time, stacked by level |
| Alerts by severity level | Share of alerts per level |
| Affected hosts | Alert count, highest severity and distinct detections per host |
| Detections fired | Count and level per rule ID |
| Incident timeline | Every lab alert in order, with host, rule and description |

---

## Part 4: Run the attack simulation

The activity is lab-safe: it only targets the two lab VMs, and the temporary admin account is deleted again.

**1. Windows** (admin terminal):
```powershell
powershell -ExecutionPolicy Bypass -File C:\lab\simulate.ps1
```
It makes 6 failed logons (D1, D2), then creates `labadmin`, adds it to Administrators (D5, D7) and deletes it.

**2. Ubuntu:**
```bash
sudo ~/siem-lab/ubuntu/simulate.sh 192.168.56.20
```
It makes 6 failed SSH logons (D3, D4), then runs an nmap scan of the Windows VM (D8).

**3. Check the results** after about a minute:
```bash
sudo grep -oE 'LAB-D[0-9]' /var/ossec/logs/alerts/alerts.log | sort | uniq -c
```
Expected: about 5× D1, 1× D2, about 11× D3, 1× D4, 1× D5, 1× D7, and 1–2× D8.
- **D6 doesn't appear, and that's correct.** Wazuh reports each event once, from the most specific rule that matches. Because the account was just created, the group change is reported as D7.
- **D3 appears about twice per attempt,** because each failed SSH attempt writes two log lines.

**4. Refresh the dashboard.** Every panel should now be filled in.

---

## Part 5: Investigate and report

A short SOC-style workflow to practise:
1. **Triage:** in **Incident timeline**, start with the highest level, D7 at level 14.
2. **Investigate:** click **>** on the D7 row to expand it. Note:
   - `data.win.eventdata.subjectUserName`: who did it.
   - `data.win.eventdata.memberSid`: which account was promoted.
   - `data.win.eventdata.subjectLogonId`: which logon session it came from.

   Then expand the D5 row: its `targetSid` matches D7's `memberSid`, so it's the same account.
3. **Scope:** use **Affected hosts** to see which machines are involved.
4. **Export the timeline** (on Ubuntu, from `~/siem-lab`):
   ```bash
   INDEXER_PASS='<admin password>' scripts/timeline.sh 24 > timeline.md
   ```
   The number is how many hours back to include.

---

## Part 6 (optional): Isolate the lab

Once both VMs are set up and working, remove or disconnect the **NAT / internet** adapter from both VMs in your hypervisor. The lab keeps working on the 192.168.56.0/24 network alone.

## Part 7 (optional): Rerun everything with one command

`scripts/run-lab.sh` runs Part 4, checks the results and exports the timeline, all from a **Linux host**. If `virsh` is installed, it also starts and stops the VMs. It needs SSH key access to both VMs, which takes a one-time setup.

**1. Copy your SSH key to Ubuntu.** On the host, create a key first with `ssh-keygen -t ed25519` if you don't have one, then:
```bash
ssh-copy-id student@192.168.56.10
```
Replace `student` with your Ubuntu username throughout.

**2. Allow passwordless sudo on Ubuntu** (lab VM only):
```bash
echo "$USER ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/lab-automation
```

**3. Enable SSH on Windows with your key.**
- **On the host,** copy your public key to Ubuntu so Windows can download it:
  ```bash
  scp ~/.ssh/id_ed25519.pub student@192.168.56.10:/tmp/host.pub
  ```
- **On Ubuntu:**
  ```bash
  cd /tmp && python3 -m http.server 8000
  ```
- **In the Windows admin terminal** (needs internet):
  ```powershell
  Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0
  Set-Service sshd -StartupType Automatic; Start-Service sshd
  New-NetFirewallRule -Name lab-sshd -DisplayName "Lab SSH" -Protocol TCP -LocalPort 22 -Action Allow -ErrorAction SilentlyContinue
  iwr http://192.168.56.10:8000/host.pub -OutFile C:\ProgramData\ssh\administrators_authorized_keys
  icacls C:\ProgramData\ssh\administrators_authorized_keys /inheritance:r /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F"
  New-ItemProperty -Path "HKLM:\SOFTWARE\OpenSSH" -Name DefaultShell -Value "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -PropertyType String -Force
  ```
- **Stop the Ubuntu web server** with **Ctrl + C**.

**4. Check both logins work without a password.** On the host:
```bash
ssh student@192.168.56.10 'hostname; sudo -n true && echo sudo-ok'
ssh labuser@192.168.56.20 hostname
```
Replace `labuser` with your Windows username.

**5. Create your settings file.** In the repository on the host:
```bash
cp lab.env.example lab.env
chmod 600 lab.env
```
Edit `lab.env` with your usernames, the admin password, and (if you use `virsh`) your VM names. `lab.env` is git-ignored, so it never gets committed.

**6. Run it:**
```bash
scripts/run-lab.sh        # start VMs, run the attacks, show results, save timeline.md
scripts/run-lab.sh stop   # shut the VMs down
```

---

## Preview without VMs

To see the dashboard with sample data on any machine with Docker:
```bash
scripts/demo.sh
```
Then open http://localhost:5601/app/dashboards#/view/lab-siem-dashboard. Remove it with `scripts/demo.sh stop`.

## Troubleshooting
these are randomm problems i found while working

| Problem | Fix |
|---|---|
| Wazuh install fails with "No space left on device" | The Ubuntu disk is too small. Grow it to 50 GB or more, extend the partition (`sudo growpart /dev/vda 2 && sudo resize2fs /dev/vda2`, using your disk name), then clean up as in the next row. |
| Install fails, or a rerun says "Port 1515 is being used" | Clean up with `sudo bash wazuh/wazuh-install.sh -u`, reboot, then run `sudo wazuh/install-server.sh` again. |
| VMs have no internet on a Linux host running Docker | Docker blocks forwarded traffic. On the host, run `sudo iptables -I DOCKER-USER -i virbr0 -j ACCEPT` and `sudo iptables -I DOCKER-USER -o virbr0 -j ACCEPT` (use your NAT bridge's name). This resets on reboot. |
| Windows 11 setup says "The PC must support TPM 2.0" | Press Shift + F10 during setup and run `reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f`, then go back and continue. |
| Dashboard is empty, but `alerts.log` has alerts | Check the date with `date` on Ubuntu. If it's wrong (common after restoring a snapshot of a running VM), set it with `sudo date -s "<correct date and time>"`, then run `sudo systemctl restart wazuh-manager` and rerun Part 4. Also check the dashboard's time range in the top right. |
| Agent stays "Pending" or "Disconnected" | On Windows, check that `Get-Service WazuhSvc` shows Running and that `ping 192.168.56.10` works. Check the agent log in `C:\Program Files (x86)\ossec-agent\ossec.log`. |
| No D1/D2 | Run `runas /user:labattacker cmd` six times on Windows, typing any password. |
| No D3/D4 | `sshd` must be running on Ubuntu (`systemctl status ssh`). |
| No D8 | Windows Firewall must be on. `C:\Program Files (x86)\ossec-agent\ossec.conf` must no longer contain `5152`. The scan must come from Ubuntu, not from Windows itself. |
| `auditpol` errors in `setup-agent.ps1` | Windows isn't English (United States). Reinstall with the English ISO. |
| Windows shuts down every hour | The Evaluation license expired or was never activated. Run `slmgr /ato` while the VM has internet. |
