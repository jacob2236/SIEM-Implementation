#!/usr/bin/env bash
# Local preview with SAMPLE alerts (no VMs): scripts/demo.sh   |   remove it: scripts/demo.sh stop
set -eu
cd "$(dirname "$0")/.."

if [ "${1:-}" = stop ]; then
  docker rm -f siem-demo-os siem-demo-osd siem-demo-wazuh >/dev/null 2>&1 || true
  docker network rm siem-demo >/dev/null 2>&1 || true
  echo "Demo removed."; exit 0
fi

docker network create siem-demo >/dev/null 2>&1 || true
docker run -d --name siem-demo-os --network siem-demo -p 127.0.0.1:9200:9200 \
  -e discovery.type=single-node -e DISABLE_SECURITY_PLUGIN=true -e DISABLE_INSTALL_DEMO_CONFIG=true \
  -e OPENSEARCH_JAVA_OPTS="-Xms1g -Xmx1g" opensearchproject/opensearch:2.19.1 >/dev/null
docker run -d --name siem-demo-osd --network siem-demo -p 127.0.0.1:5601:5601 \
  -e OPENSEARCH_HOSTS='["http://siem-demo-os:9200"]' -e DISABLE_SECURITY_DASHBOARDS_PLUGIN=true \
  opensearchproject/opensearch-dashboards:2.19.1 >/dev/null
docker run -d --name siem-demo-wazuh wazuh/wazuh-manager:4.14.9 >/dev/null

echo "Waiting for Dashboards to start (1-2 minutes)..."
until curl -sf localhost:5601/api/status >/dev/null; do sleep 3; done

OS=localhost:9200
IDX=wazuh-alerts-4.x-sample
curl -sf -XPUT "$OS/$IDX" -H 'Content-Type: application/json' -d '{"mappings":{"properties":{
  "timestamp":{"type":"date"},"agent":{"properties":{"name":{"type":"keyword"}}},
  "rule":{"properties":{"id":{"type":"keyword"},"level":{"type":"long"},"description":{"type":"keyword"},
  "groups":{"type":"keyword"},"mitre":{"properties":{"id":{"type":"keyword"}}}}}}}}' >/dev/null
python3 - "$IDX" <<'EOF' | curl -sf -XPOST "$OS/_bulk?refresh=true" -H 'Content-Type: application/x-ndjson' --data-binary @- >/dev/null
import sys, json, datetime
now = datetime.datetime.now(datetime.timezone.utc)
W, U = "WIN-LAB", "ubuntu-lab"
events = [  # (minutes ago, host, rule, level, mitre, description), as the real rules would produce them
 (50, U, "100110", 5, ["T1110"], "LAB-D3 Failed SSH logon for labattacker from 127.0.0.1"),
 (49, U, "100110", 5, ["T1110"], "LAB-D3 Failed SSH logon for labattacker from 127.0.0.1"),
 (49, U, "100110", 5, ["T1110"], "LAB-D3 Failed SSH logon for labattacker from 127.0.0.1"),
 (48, U, "100110", 5, ["T1110"], "LAB-D3 Failed SSH logon for labattacker from 127.0.0.1"),
 (48, U, "100111", 10, ["T1110.001"], "LAB-D4 Brute force: 5+ failed SSH logons from 127.0.0.1 within 2 minutes"),
 (40, W, "100131", 10, ["T1046"], "LAB-D8 Port scan: 192.168.56.10 hit 15+ different blocked ports within 60 seconds"),
 (30, W, "100100", 5, ["T1110"], "LAB-D1 Failed Windows logon for labattacker from 192.168.56.10"),
 (29, W, "100100", 5, ["T1110"], "LAB-D1 Failed Windows logon for labattacker from 192.168.56.10"),
 (29, W, "100100", 5, ["T1110"], "LAB-D1 Failed Windows logon for labattacker from 192.168.56.10"),
 (28, W, "100100", 5, ["T1110"], "LAB-D1 Failed Windows logon for labattacker from 192.168.56.10"),
 (28, W, "100101", 10, ["T1110.001"], "LAB-D2 Brute force: 5+ failed Windows logons from 192.168.56.10 within 2 minutes"),
 (20, W, "100120", 8, ["T1136.001"], "LAB-D5 New Windows user labadmin created by Administrator"),
 (19, W, "100122", 14, ["T1136.001", "T1098"], "LAB-D7 New administrator account: Administrator created an account and added S-1-5-21-1111-2222-3333-1005 to Administrators"),
]
for mins, host, rid, lvl, mitre, desc in events:
    ts = (now - datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S.000+0000")
    print(json.dumps({"index": {"_index": sys.argv[1]}}))
    print(json.dumps({"timestamp": ts, "agent": {"name": host},
                      "rule": {"id": rid, "level": lvl, "description": desc, "groups": ["lab_detection"], "mitre": {"id": mitre}}}))
EOF

curl -sf -XPOST 'localhost:5601/api/saved_objects/index-pattern/wazuh-alerts-%2A?overwrite=true' -H 'osd-xsrf: true' \
  -H 'Content-Type: application/json' -d '{"attributes":{"title":"wazuh-alerts-*","timeFieldName":"timestamp"}}' >/dev/null
curl -sf -XPOST 'localhost:5601/api/saved_objects/_import?overwrite=true' -H 'osd-xsrf: true' \
  --form file=@dashboard/lab-dashboard.ndjson >/dev/null

echo
echo "Rule tests (real Wazuh engine):"
docker cp wazuh/local_rules.xml siem-demo-wazuh:/var/ossec/etc/rules/local_rules.xml
EXEC="docker exec -i siem-demo-wazuh" tests/run.sh || true

echo
echo "Incident timeline export:"
INDEXER_URL=http://$OS INDEXER_PASS=demo scripts/timeline.sh 24

echo
echo "Dashboard: http://localhost:5601/app/dashboards#/view/lab-siem-dashboard"
echo "Remove the demo with: scripts/demo.sh stop"
