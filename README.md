# Мини-тест

Преподаватель создаёт вопросы с тремя вариантами ответа. Студент проходит тест и получает балл. Веб-интерфейс написан на HTML, CSS и JavaScript, API и воркер на C++20. Для демонстрации всех десяти этапов достаточно одной Linux-ВМ.

## Запуск

На стенде используются Linux с systemd, Docker Engine с Compose v2 (поддержка `gw_priority`), Podman 5.7 с Netavark, nftables, Bash, OpenSSL, curl, Python 3 и sudo. ВМ Lima получила 6 виртуальных процессоров и 12 ГиБ памяти. Нужен доступ к реестрам образов при первой сборке. Подсети 172.29.141.0/24, 172.29.142.0/24 и 172.29.143.0/24 должны быть свободны.

На Mac запусти существующую ВМ, если она выключена. Перейди в каталог проекта и открой оболочку ВМ.

```sh
limactl start mini-test
limactl shell mini-test
```

В ВМ из корня проекта выполни команды ниже. Сценарий установит две службы systemd, применит таблицы nftables проекта, соберёт образы, запустит Compose и два пода Podman, дождётся Kibana и проверит API. Повторный запуск пересоздаёт поды. Тома PostgreSQL и JetStream сохраняются.

```sh
bash scripts/start.sh
scripts/compose ps
sudo podman pod ps
curl --cacert "$HOME/.local/share/mini-test/ca/ca.crt" https://127.0.0.1:8443/api/hello
```

Ожидаемый ответ API — `hello-world`. Для просмотра паролей на своём экране выполни в ВМ `grep '^QUIZ_' ~/.local/share/mini-test/exam.env`. Не показывай пароли на защите, не публикуй файл. Он нужен и после перезапуска. В новой установке пароли генерируются случайно. При обновлении стенда предзащиты сохраняются прежние реквизиты PostgreSQL. Не публикуй порты БД и брокера.

| Адрес с Mac | Доступ |
| --- | --- |
| [Сайт](https://localhost:8443/) | Вход под admin, teacher или student |
| [Тест](https://localhost:8443/quiz.html) | Все три роли |
| [Пользователи](https://localhost:8443/users.html) | admin |
| [Grafana](https://localhost:9443/d/mini-test) | monitor |
| [Kibana Discover](https://localhost:9444/app/discover) | monitor |
| [Prometheus](https://localhost:9445/targets) | monitor |

Сертификат подписан локальным центром. Для проверки с Mac скопируй **только публичный** сертификат. Проверь отпечаток с помощью `openssl x509 -in mini-test-ca.crt -noout -fingerprint -sha256` и сравни с отпечатком в ВМ. Для демонстрации в браузере импортируй проверенный CA в отдельный учебный профиль браузера с собственным хранилищем сертификатов. После защиты удали доверие. Для curl достаточно команды ниже.

```sh
limactl shell mini-test -- sh -c 'cat "$HOME/.local/share/mini-test/ca/ca.crt"' > mini-test-ca.crt
curl --cacert mini-test-ca.crt https://127.0.0.1:8443/api/hello
```

Остановить проект в ВМ можно командой `bash scripts/stop.sh`. Затем выйди из ВМ командой `exit` и на Mac выполни `limactl stop mini-test`. Включать ВМ между проверками не требуется.

## Этапы 1–3. Как проходит тест

1. Nginx отдаёт страницу и передаёт запросы к API через HAProxy. Оба пода обслуживают одну и ту же сессию.
2. Преподаватель читает, создаёт, меняет и удаляет вопросы через `GET/POST /api/questions` и `PUT/DELETE /api/questions/{id}`. Схема находится в [db](db) и [migrations](migrations).
3. `GET /api/quiz` возвращает вопросы без правильных ответов. API сверяет версию из PostgreSQL с записью Redis. Срок кэша 60 секунд. Изменение вопроса меняет версию и удаляет ключ. При сбое Redis API читает БД.
4. `POST /api/attempts` сохраняет попытку с владельцем и снимком ключа ответов. API публикует задание в JetStream и отвечает 202. Воркер записывает оценку в PostgreSQL, затем подтверждает сообщение. Повторная доставка не меняет готовый балл.
5. `GET /api/attempts/{id}` возвращает состояние и балл владельцу или администратору. Для другого пользователя ответ 404. При обновлении вопросов до отправки ответов API возвращает 409.

## Этапы 4–5. Сети и восстановление

| Сегмент | Соединения |
| --- | --- |
| web, 172.29.141.0/24 | Nginx → HAProxy → два пода API |
| data, 172.29.142.0/24 | API → PostgreSQL, Redis, NATS. Воркер → PostgreSQL и NATS |
| monitor, 172.29.143.0/24 | Prometheus, Grafana, Alertmanager, Elasticsearch, Logstash, Kibana и экспортёры |

[Правила nftables](infra/mini-test.nft) ограничивают web и data, включая опрос экспортёров. У monitor отдельная внутренняя сеть Docker. Вход с Mac только через опубликованные порты Nginx на loopback. Внутренние соединения стенда работают без TLS.

```sh
sudo nft list table bridge mini_test
sudo nft list table inet mini_test
bash scripts/network.sh
```

Для показа ошибки войди как teacher и открой редактор. Команда блокирует доступ обоих подов к обоим узлам БД на 30 секунд. Обнови список вопросов. API вернёт 503. Восстанови доступ второй командой или дождись истечения таймера и повтори запрос.

```sh
sudo nft 'add element bridge mini_test blocked_db_clients { 172.29.142.20 timeout 30s, 172.29.142.21 timeout 30s }'
sudo nft flush set bridge mini_test blocked_db_clients
```

[Переключение PostgreSQL, выбор лидера JetStream, бэкап, восстановление и цели обслуживания](infra/ha/README.md). При остановке всей ВМ недоступны оба пода и все реплики.

## Этапы 6–8. Балансировка и защита

```sh
python3 scripts/check.py load
bash scripts/failover.sh
python3 scripts/check.py roles
bash scripts/network.sh
# После минуты без запросов к сайту на 8443
python3 scripts/check.py waf
```

- Тест нагрузки делает 200 запросов к внутреннему HAProxy в 8 потоков, считает ответы каждого пода, ошибки и p95. Сценарий отказа выключает api-a, проверяет 80 ответов api-b, возвращает api-a и повторяет нагрузку. Внешний WAF проверяется отдельно.
- `POST /api/login`, `GET /api/me`, `POST /api/logout` управляют сессией. Пароли хранятся как bcrypt-хеши, в БД хранится хеш токена. Cookie действует 8 часов. Студент проходит тест, преподаватель дополнительно управляет вопросами, администратор создаёт пользователей и назначает роли через `GET/POST /api/users` и `PUT /api/users/{id}`. Проверка прав выполняется в C++ при каждом запросе.
- Проверка ролей создаёт временного пользователя и вопрос, удаляет их и оставляет одну учебную попытку. Для воспроизводимости во время проверки не редактируй тест параллельно.
- ACL Nginx принимает запросы с 127.0.0.1 и шлюза Docker 172.29.141.1. Запрос от 172.29.141.2 получает 403. Внешний IP клиента за NAT не различается.
- [ModSecurity](frontend/waf.conf) проверяет параметры и JSON на признаки SQL-инъекции и XSS. Тест отправляет два контрольных запроса на hello, оба получают 403. [Lua](frontend/limit.lua) ограничивает весь сайт на 8443 десятью допущенными запросами с IP за скользящие 60 секунд. Одиннадцатый получает 429 и Retry-After. После проверки подожди минуту перед показом сайта. Панели мониторинга имеют отдельный вход.

### Отзыв и замена сертификата

В ВМ выполни следующие команды. Ротация отзывает старый сертификат, выпускает CRL и новую пару ключа и сертификата. Закрытый ключ CA остаётся в ВМ.

```sh
state=$HOME/.local/share/mini-test
cp "$state/tls/server.crt" "$state/ca/old.crt"
bash scripts/tls.sh rotate
scripts/compose exec -T frontend nginx -t && scripts/compose exec -T frontend nginx -s reload
openssl verify -crl_check -CAfile "$state/ca/ca.crt" -CRLfile "$state/ca/ca.crl" "$state/tls/server.crt"
openssl verify -crl_check -CAfile "$state/ca/ca.crt" -CRLfile "$state/ca/ca.crl" "$state/ca/old.crt"
```

Для нового сертификата ожидается OK, для старого — ошибка 23, certificate revoked. Обнови CRL у проверяющих клиентов. Браузер без настроенной проверки CRL может продолжать доверять отозванному сертификату. При компрометации самого CA удали старое доверие и замени центр вместе с ключами.

## Этапы 9–10. Мониторинг

Запусти `python3 scripts/monitoring.py` после проверки ролей и сбора метрик. Скрипт проверяет вход на панели, доступность целей и данные Elasticsearch.

[Prometheus](infra/monitoring/prometheus.yml) каждые 5 секунд опрашивает Linux, PostgreSQL, Redis, NATS, Nginx, HAProxy, API, воркер и службы мониторинга. [Grafana](infra/monitoring/grafana/dashboards/quiz.json) показывает доступность, нагрузку, ошибки, задержку, работу кэша, оценки и ресурсы ВМ. Счётчики C++ описаны в [metrics.hpp](api/metrics.hpp). Показатели процесса обнуляются при перезапуске.

Для мониторинга ИБ выбран ELK. Служба mini-test-logs пересылает события контейнеров проекта и сообщения mini-test-drop из journald в Logstash. В Kibana Discover выбери «Мини-тест» и интервал последнего часа. Фильтр уведомлений — `component.keyword : "mini-test-notifications"`. Уведомления поступают через Alertmanager в Logstash и сохраняются в Elasticsearch. Внешних рассылок нет.

| Уведомление | Как воспроизвести | Ожидаемый результат |
| --- | --- | --- |
| QuizApiDown | `bash scripts/failover.sh` | После 10 секунд недоступности цели API возникает critical, после возврата пода — resolved |
| QuizAccessDenied | `python3 scripts/check.py roles` | Рост счётчика отказов минимум на три за минуту даёт warning. Когда события выйдут из окна, появится resolved |

[Сценарий защиты и результаты](DEMO.md)
