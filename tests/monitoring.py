"""Verify HTTPS access control, dashboards, exporter data and indexed events."""
import base64
import json
import os
import ssl
from http.cookiejar import CookieJar
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import HTTPCookieProcessor, HTTPSHandler, Request, build_opener, urlopen

state = Path(os.getenv("MINI_TEST_STATE", Path.home()/".local/share/mini-test"))
context = ssl.create_default_context(cafile=str(state/"ca/ca.crt"))
accounts = dict(line.split("=", 1) for line in (state/"exam.env").read_text().splitlines())
auth = base64.b64encode(("monitor:"+accounts["QUIZ_MONITOR_PASSWORD"]).encode()).decode()


def get(port, endpoint, authenticate=True):
    headers = {"Authorization": "Basic "+auth} if authenticate else {}
    request = Request(f"https://127.0.0.1:{port}"+endpoint, headers=headers)
    with urlopen(request, context=context, timeout=10) as response:
        return json.load(response)


def query(expression):
    result = get(9445, "/api/v1/query?"+urlencode({"query": expression}))
    return [float(v["value"][1]) for v in result["data"]["result"]]


def search(body):
    request = Request("http://172.29.143.6:9200/mini-test-*/_search",
                      json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urlopen(request, timeout=10) as response:
        return json.load(response)


def check_grafana():
    base = "https://localhost:9443"
    cookies = CookieJar()
    session = build_opener(HTTPSHandler(context=context), HTTPCookieProcessor(cookies))
    with session.open(base + "/d/mini-test", timeout=10) as page:
        assert page.url.startswith(base + "/login")
    login = Request(base + "/login", headers={"Content-Type": "application/json", "Origin": base},
                    data=json.dumps({"user": "grafana", "password": accounts["QUIZ_GRAFANA_PASSWORD"]}).encode())
    with session.open(login, timeout=10) as response:
        assert response.status == 200
    assert any(c.name == "grafana_session" and c.secure for c in cookies)
    with session.open(base + "/api/user", timeout=10) as response:
        user = json.load(response)
        assert user["login"] == "grafana" and user["isGrafanaAdmin"]
    with session.open(base + "/api/dashboards/uid/mini-test", timeout=10) as response:
        dashboard = json.load(response)
        assert dashboard["meta"]["canSave"]
        print("HTTPS 9443: Grafana login OK,", dashboard["dashboard"]["title"])
    session.open(base + "/logout", timeout=10).close()


check_grafana()
for port, path, key in [(9444, "/api/data_views/data_view/mini-test", "data_view"),
                        (9445, "/api/v1/targets", "data")]:
    try:
        get(port, path, False)
        raise AssertionError("Anonymous dashboard access")
    except HTTPError as error:
        assert error.code == 401
    result = get(port, path)[key]
    print(f"HTTPS {port}: anonymous 401, monitor 200", result.get("title","Prometheus"))

targets = result["activeTargets"]
down = [x["labels"] for x in targets if x["health"] != "up"]
print(f"Prometheus: {len(targets)-len(down)}/{len(targets)} UP", down or "")
assert not down and len(targets) >= 17
for minutes in (1, 5, 15):
    values = query(f'node_load{minutes}{{job="linux"}}')
    assert values and all(value >= 0 for value in values), f"Invalid LA {minutes}m"
    print(f"LA {minutes}m", values)
for name in ["pg_up","redis_up","nginx_up","kibana_up","logstash_up",
             "quiz_attempts_graded_total{job=\"worker\"}", "quiz_http_requests_total{job=\"api\"}"]:
    values = query(name)
    print(name, values)
    assert values and (not name.endswith("_up") or min(values) == 1)

buckets = search({"size":0,"aggs":{"sources":{"terms":{"field":"component.keyword","size":100}}}})
sources = {x["key"] for x in buckets["aggregations"]["sources"]["buckets"]}
print("ELK:", len(sources), "sources")
expected = {"mini-test-"+name+"-1" for name in [
    "frontend", "haproxy", "worker", "redis", "postgres", "postgres-standby",
    "nats", "nats-2", "nats-3", "prometheus", "grafana", "kibana", "elasticsearch",
    "alertmanager", "logstash", "elk-metrics"]}
expected.update(["mini-test-api-a-app","mini-test-api-b-app"])
assert expected <= sources, expected-sources
alarms = search({"size":30, "query":{"term":{"component.keyword":"mini-test-notifications"}},
                 "sort":[{"@timestamp":"desc"}], "_source":["alarm","severity","status","@timestamp"]})
for alarm in alarms["hits"]["hits"][:6]:
    item = alarm["_source"]
    print(item["@timestamp"], item["alarm"], item["severity"], item["status"])
