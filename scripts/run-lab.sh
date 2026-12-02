#!/usr/bin/env bash
# Rerun the real lab from the host: scripts/run-lab.sh   |   shut the VMs down: scripts/run-lab.sh stop
set -eu
cd "$(dirname "$0")/.."
source ./lab.env
V="virsh -c qemu:///system"
U="ssh -o BatchMode=yes -o ConnectTimeout=5 $UBUNTU@192.168.56.10"
W="ssh -o BatchMode=yes -o ConnectTimeout=5 $WINDOWS@192.168.56.20"

if [ "${1:-}" = stop ]; then
  command -v virsh >/dev/null || { echo "Shut the VMs down in your hypervisor."; exit 0; }
  for vm in "$WINDOWS_VM" "$UBUNTU_VM"; do $V shutdown "$vm" || true; done
  exit 0
fi

if command -v virsh >/dev/null; then
  for vm in "$UBUNTU_VM" "$WINDOWS_VM"; do [ "$($V domstate "$vm")" = running ] || $V start "$vm"; done
fi
echo "Waiting for both VMs to boot..."
until $U true 2>/dev/null && $W hostname >/dev/null 2>&1; do sleep 5; done
# A restored running snapshot brings back its old clock, and alerts get filed under that date
drift=$(( $(date -u +%s) - $($U 'date -u +%s') ))
if [ ${drift#-} -gt 60 ]; then
  echo "Ubuntu clock is off by ${drift}s, correcting it..."
  $U "sudo date -u -s @$(date -u +%s) >/dev/null && sudo systemctl restart wazuh-manager"
fi
echo "Waiting for the Windows agent to connect..."
until $U 'sudo /var/ossec/bin/agent_control -l' | grep -q 'WIN-LAB.*Active'; do sleep 5; done

start=$(date -u -d '-10 sec' +%Y-%m-%dT%H:%M:%S)
detections() {
  $U "sudo jq -rR 'fromjson? | select(.timestamp > \"$start\" and (.rule.groups | index(\"lab_detection\"))) | .rule.description[0:6]' /var/ossec/logs/alerts/alerts.json" | sort | uniq -c
}

$W 'Set-ExecutionPolicy -Scope Process Bypass -Force; & C:\lab\simulate.ps1'
$U "sudo $UBUNTU_REPO/ubuntu/simulate.sh 192.168.56.20"

echo "Waiting for the alerts to arrive..."
for i in $(seq 24); do detections | grep -q LAB-D8 && break; sleep 5; done

echo
echo "Detections from this run (expect D1, D2, D3, D4, D5, D7, D8):"
detections
$U "INDEXER_PASS='$INDEXER_PASS' $UBUNTU_REPO/scripts/timeline.sh 1" > timeline.md
echo
echo "Timeline saved to timeline.md"
echo "Dashboard: https://192.168.56.10  (user admin, password in lab.env)"
