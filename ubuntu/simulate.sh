#!/usr/bin/env bash
# Usage: sudo ubuntu/simulate.sh <windows-vm-ip>
set -eu
WIN=${1:?usage: sudo $0 <windows-vm-ip>}
command -v nmap >/dev/null && command -v sshpass >/dev/null || apt-get install -y nmap sshpass

echo "[benign] normal admin activity"
logger "CYB3801 lab: benign maintenance run"
timeout 30 apt-get update -qq || true
ls -la /etc >/dev/null

echo "[D3/D4] 6 failed SSH logons against this host"
for i in $(seq 6); do
  sshpass -p "wrong$i" ssh -o StrictHostKeyChecking=no -o PubkeyAuthentication=no \
    -o PreferredAuthentications=password labattacker@127.0.0.1 true 2>/dev/null || true
  sleep 1
done

echo "[D8] TCP SYN scan of the Windows VM (top 200 ports)"
nmap -sS -Pn -T4 --top-ports 200 "$WIN"

echo "Done. Check the dashboard in ~1 minute."
