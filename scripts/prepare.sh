#!/bin/bash
set -euo pipefail
umask 077
state_dir=${MINI_TEST_STATE:-"$HOME/.local/share/mini-test"}
mkdir -p "$state_dir/tls"

# При повторном запуске используем сохранённые пароли.
env_file="$state_dir/exam.env"
if [[ ! -s "$env_file" ]]; then
    docker info >/dev/null

    # Если генерация прервётся, не оставляем неполный exam.env.
    tmp_file=$(mktemp "$state_dir/exam.env.XXXXXX")
    trap 'rm -f "$tmp_file"' EXIT
    {
        # Пароли PostgreSQL нужны только при создании нового тома.
        if ! docker volume inspect mini-test_postgres-data >/dev/null 2>&1; then
            echo -n 'MINI_TEST_DB_PASSWORD='; openssl rand -hex 20
            echo -n 'MINI_TEST_POSTGRES_PASSWORD='; openssl rand -hex 20
            echo -n 'MINI_TEST_REPLICATION_PASSWORD='; openssl rand -hex 20
        fi

        # Пользователи приложения и доступ к мониторингу.
        echo -n 'QUIZ_ADMIN_PASSWORD='; openssl rand -hex 12
        echo -n 'QUIZ_TEACHER_PASSWORD='; openssl rand -hex 12
        echo -n 'QUIZ_STUDENT_PASSWORD='; openssl rand -hex 12
        echo -n 'QUIZ_MONITOR_PASSWORD='; openssl rand -hex 12
        echo -n 'QUIZ_GRAFANA_PASSWORD='; openssl rand -hex 12
    } > "$tmp_file"
    mv "$tmp_file" "$env_file"
    trap - EXIT
fi

# При обновлении стенда сохраняем остальные пароли.
if ! grep -q '^QUIZ_GRAFANA_PASSWORD=' "$env_file"; then
    grafana_password=$(openssl rand -hex 12)
    echo "QUIZ_GRAFANA_PASSWORD=$grafana_password" >> "$env_file"
fi
source "$env_file"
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
