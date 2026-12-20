#!/bin/bash
set -euo pipefail
url=http://172.29.143.4:5601/api/data_views/data_view
for ((i=0;i<100;i++)); do
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$url/mini-test" || true)
    case "$code" in
        200) exit 0 ;;
        404)
            curl -fsS "$url" -H 'kbn-xsrf: quiz' -H 'Content-Type: application/json' \
              -d '{"data_view":{"title":"mini-test-*","name":"Мини-тест","timeFieldName":"@timestamp","id":"mini-test"}}' -o /dev/null && exit 0 ;;
    esac
    sleep 2
done
echo "Kibana data view unavailable" >&2
exit 1
