#!/bin/zsh
set -euo pipefail

# Resolve the project even when launched via Finder or a symlink on PATH.
cd "${0:A:h}"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
vm=mini-test
url=https://localhost:8443
state=$(limactl list "$vm" --format '{{.Status}}')

case "${1:-start}" in
    stop)
        if [[ "$state" == Running ]]; then
            echo "Останавливаю сервисы и виртуальную машину…"
            limactl shell --workdir "$PWD" "$vm" -- bash scripts/stop.sh
            limactl stop "$vm"
        fi
        [[ $(limactl list "$vm" --format '{{.Status}}') == Stopped ]] || exit 1
        echo "Мини-тест остановлен. Данные сохранены."
        exit 0
        ;;
    start) ;;
    *) echo "Использование: mini-test [start|stop]" >&2; exit 2 ;;
esac

if [[ "$state" == Stopped ]]; then
    echo "Запускаю виртуальную машину…"
    limactl start --tty=false "$vm"
elif [[ "$state" != Running ]]; then
    echo "Не удалось запустить ВМ. Состояние Lima: $state" >&2
    exit 1
fi

echo "Проверяю сервисы Мини-теста…"
limactl shell --workdir "$PWD" "$vm" -- bash scripts/start.sh --if-needed

ca=$(mktemp)
trap 'rm -f "$ca"' EXIT
limactl shell "$vm" -- sh -c 'cat "$HOME/.local/share/mini-test/ca/ca.crt"' > "$ca"
curl --silent --show-error --fail --max-time 5 --retry 5 --retry-connrefused \
    --cacert "$ca" "$url/api/hello" | grep -qx hello-world
echo "Мини-тест готов. $url"
echo "Для полной остановки выполни в терминале Mac: mini-test stop"
if [[ "$0" == *.command ]]; then
    open "$url"
fi
