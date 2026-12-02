#!/usr/bin/env bash
# Usage: sudo tests/run.sh   (or EXEC="docker exec -i <container>" tests/run.sh)
set -u
EXEC=${EXEC:-}
BASE=/var/ossec/ruleset/rules/0575-win-base_rules.xml

# logtest can't use Windows' internal eventchannel decoder, so decode test events as JSON (same as Wazuh's runtests.py)
$EXEC cp -p $BASE $BASE.labbak
trap '$EXEC mv $BASE.labbak $BASE' EXIT
$EXEC sed -i 's|<decoded_as>windows_eventchannel</decoded_as>|<decoded_as>json</decoded_as>|; \|<category>ossec</category>|d' $BASE

cd "$(dirname "$0")"
fail=0
for f in [0-9]*_*.log; do
  want=${f%%_*}
  got=$($EXEC /var/ossec/bin/wazuh-logtest < "$f" 2>&1 | grep -oP "^\s*id: '\K[0-9]+" | tail -1)
  if [[ "$got" == "$want" ]]; then echo "PASS $f"; else echo "FAIL $f (expected $want, got ${got:-none})"; fail=1; fi
done
exit $fail
