#!/usr/bin/env bash
# Usage: INDEXER_PASS=<wazuh admin password> scripts/timeline.sh [hours=24] > timeline.md
set -eu
HOURS=${1:-24}
URL=${INDEXER_URL:-https://localhost:9200}
: "${INDEXER_PASS:?set INDEXER_PASS to the Wazuh admin password}"

curl -sSfk -u "admin:$INDEXER_PASS" "$URL/wazuh-alerts-*/_search" -H 'Content-Type: application/json' -d @- <<EOF |
{"size": 1000, "sort": [{"timestamp": "asc"}],
 "query": {"bool": {"filter": [{"term": {"rule.groups": "lab_detection"}},
                               {"range": {"timestamp": {"gte": "now-${HOURS}h"}}}]}}}
EOF
jq -r '"| Time | Host | Rule | Level | MITRE | Description |", "|---|---|---|---|---|---|",
  (.hits.hits[]._source | "| \(.timestamp) | \(.agent.name) | \(.rule.id) | \(.rule.level) | \((.rule.mitre.id // []) | join(", ")) | \(.rule.description) |")'
