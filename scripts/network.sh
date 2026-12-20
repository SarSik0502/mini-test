#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
code=$(scripts/compose exec -T frontend curl -sS --interface 172.29.141.2 \
  -o /dev/null -w '%{http_code}' --cacert /dev/stdin https://127.0.0.1:8443/api/hello \
  --connect-to 127.0.0.1:8443:172.29.141.2:8443 < "${MINI_TEST_STATE:-$HOME/.local/share/mini-test}/ca/ca.crt")
echo "ACL 172.29.141.2: HTTP $code"
test "$code" = 403
scripts/compose exec -T frontend curl -fsS --max-time 3 http://172.29.141.5:8080/api/hello
echo '  (Nginx -> HAProxy)'
# Run the probes from the worker's network namespace using the VM's Python.
pid=$(docker inspect -f '{{.State.Pid}}' "$(scripts/compose ps -q worker)")
sudo nsenter --net="/proc/$pid/ns/net" python3 - <<'PY'
import socket
for name, address, port, allowed in [('NATS','172.29.142.5',4222,True),('Redis','172.29.142.4',6379,False)]:
    try:
        socket.create_connection((address,port),2).close()
    except TimeoutError:
        assert not allowed
        print(f"Worker -> {name}: timeout")
    else:
        assert allowed
        print(f"Worker -> {name}: connected")
PY
