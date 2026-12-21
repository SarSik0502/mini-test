#!/bin/bash
set -euo pipefail
umask 077
state_dir=${MINI_TEST_STATE:-"$HOME/.local/share/mini-test"}
mkdir -p "$state_dir/tls"
if [[ ! -s "$state_dir/exam.env" ]]; then
    docker info >/dev/null
    if ! docker volume inspect mini-test_postgres-data >/dev/null 2>&1; then
        for role in DB POSTGRES REPLICATION; do
            printf 'MINI_TEST_%s_PASSWORD=%s\n' "$role" "$(openssl rand -hex 20)"
        done > "$state_dir/exam.env"
    fi
    for role in ADMIN TEACHER STUDENT MONITOR; do
        printf 'QUIZ_%s_PASSWORD=%s\n' "$role" "$(openssl rand -hex 12)"
    done >> "$state_dir/exam.env"
fi
source "$state_dir/exam.env"
bash scripts/tls.sh >"$state_dir/ca.log" 2>&1
printf 'monitor:%s\n' "$(printf '%s\n' "$QUIZ_MONITOR_PASSWORD" | openssl passwd -apr1 -stdin)" > "$state_dir/tls/htpasswd"
chmod 755 "$state_dir/tls"
chmod 644 "$state_dir/tls/htpasswd" "$state_dir/tls/server.crt"
sudo nft -c -f firewall/rules.nft
sudo install -m 0644 firewall/rules.nft /etc/mini-test.nft
sudo install -m 0644 firewall/firewall.service /etc/systemd/system/mini-test-firewall.service
sudo install -m 0644 monitoring/elk/mini-test-logs.service /etc/systemd/system/
sudo install -m 0644 monitoring/elk/journal.py /usr/local/lib/mini-test-journal.py
sudo systemctl daemon-reload
sudo systemctl enable mini-test-firewall mini-test-logs
sudo systemctl restart mini-test-firewall mini-test-logs
