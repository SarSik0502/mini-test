#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
for network in web data; do
    subnet=172.29.141.0/24
    if [[ $network == data ]]; then subnet=172.29.142.0/24; fi
    sudo podman network create --ignore --disable-dns --interface-name "mt-$network" \
        --opt mode=unmanaged --subnet "$subnet" "mt-$network"
done
docker save mini-test-app:exam | sudo podman load
# Keep the application's database settings in sync with the worker.
source "${MINI_TEST_STATE:-$HOME/.local/share/mini-test}/exam.env"
export PGPASSWORD=${MINI_TEST_DB_PASSWORD:-mini-test-local}
for replica in a b; do
    id=20
    if [[ $replica == b ]]; then id=21; fi
    name="mini-test-api-$replica"
    sudo podman pod rm --ignore --force "$name"
    sudo podman pod create --name "$name" \
        --network "mt-web:ip=172.29.141.$id,mac=02:00:00:00:41:$id" --network "mt-data:ip=172.29.142.$id,mac=02:00:00:00:42:$id"
    sudo --preserve-env=PGPASSWORD podman run -d --pod "$name" --name "$name-app" \
        --stop-timeout 2 --log-driver journald --restart on-failure --cpus=1 --memory=384m \
        -e PGHOST=172.29.142.3,172.29.142.8 -e PGUSER=mini_test_app -e PGPASSWORD \
        -e PGDATABASE=mini_test -e PGTARGETSESSIONATTRS=read-write -e PGCONNECT_TIMEOUT=3 \
        -e REDIS_HOST=172.29.142.4 \
        -e NATS_URL=nats://172.29.142.5:4222,nats://172.29.142.9:4222,nats://172.29.142.10:4222 \
        docker.io/library/mini-test-app:exam
done
