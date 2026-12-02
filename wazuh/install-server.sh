#!/usr/bin/env bash
# Usage: sudo wazuh/install-server.sh   (re-runs only redeploy the rules and dashboard)
set -eu
cd "$(dirname "$0")"

if [ ! -d /var/ossec ]; then
  apt-get install -y curl jq openssh-server
  curl -sSfO https://packages.wazuh.com/4.14/wazuh-install.sh
  bash wazuh-install.sh -a
fi

install -o wazuh -g wazuh -m 660 local_rules.xml /var/ossec/etc/rules/local_rules.xml
/var/ossec/bin/wazuh-analysisd -t
systemctl restart wazuh-manager

pass=$(tar -axf wazuh-install-files.tar wazuh-install-files/wazuh-passwords.txt -O \
  | grep -A1 "indexer_username: 'admin'" | grep -oP "indexer_password: '\K[^']+")
api() { curl -sk -u "admin:$pass" -H 'osd-xsrf: true' "$@"; }

echo "Waiting for the dashboard to start..."
until api -o /dev/null -w '%{http_code}' https://localhost/api/status | grep -q 200; do sleep 5; done
api -o /dev/null -X POST 'https://localhost/api/saved_objects/index-pattern/wazuh-alerts-%2A' \
  -H 'Content-Type: application/json' -d '{"attributes":{"title":"wazuh-alerts-*","timeFieldName":"timestamp"}}'
api -X POST 'https://localhost/api/saved_objects/_import?overwrite=true' \
  --form file=@../dashboard/lab-dashboard.ndjson | grep -q '"success":true'

echo
echo "Done. Dashboard: https://192.168.56.10"
echo "User: admin   Password: $pass"
