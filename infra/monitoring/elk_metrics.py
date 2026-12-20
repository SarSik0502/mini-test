"""Expose Kibana and Logstash statistics on the internal monitor network."""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.request import urlopen


def read_stats(url):
    with urlopen(url, timeout=1.5) as response:
        return json.load(response)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/metrics":
            return self.send_error(404)
        lines = []
        try:
            stats = read_stats("http://kibana:5601/api/stats")
            lines.append(f'kibana_heap_used_bytes {stats["process"]["memory"]["heap"]["used_bytes"]}')
            lines.append(f'kibana_concurrent_connections {stats["concurrent_connections"]}')
            lines.append("kibana_up 1")
        except (OSError, ValueError, KeyError, TypeError):
            lines.append("kibana_up 0")
        try:
            stats = read_stats("http://logstash:9600/_node/stats/events")
            for key in ("in", "out", "filtered"):
                lines.append(f'logstash_events_{key}_total {stats["events"][key]}')
            lines.append("logstash_up 1")
        except (OSError, ValueError, KeyError, TypeError):
            lines.append("logstash_up 0")
        payload = ("\n".join(lines)+"\n").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; version=0.0.4")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def log_request(self, code, size="-"):
        if code != 200:
            super().log_request(code, size)


print("ELK metrics listening on port 9102", flush=True)
ThreadingHTTPServer(("0.0.0.0", 9102), Handler).serve_forever()
