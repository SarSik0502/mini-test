#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/prepare.sh
scripts/compose build frontend worker
scripts/compose up -d --wait --wait-timeout 240
scripts/compose exec -T haproxy haproxy -c -f /usr/local/etc/haproxy/haproxy.cfg
bash scripts/pods.sh
scripts/compose restart haproxy prometheus
scripts/compose exec -T frontend nginx -s reload
bash scripts/kibana.sh
# Poll internal health checks without spending the student's WAF budget.
for ((i=0;i<60;i++)); do
    if curl -fsS --max-time 2 http://172.29.141.5:8404/metrics | \
        awk '/^haproxy_server_status.*state="UP".* 1$/ {n++} END {exit n!=2}'; then
        curl -fsS --cacert "${MINI_TEST_STATE:-$HOME/.local/share/mini-test}/ca/ca.crt" https://127.0.0.1:8443/api/hello
        echo
        exit 0
    fi
    sleep 1
done
echo "HAProxy: two healthy API pods required" >&2
exit 1
