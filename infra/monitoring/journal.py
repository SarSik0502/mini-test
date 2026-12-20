"""Forward only the lab's containers and firewall events, never the entire host journal."""
import json
import subprocess
import time
import urllib.request
from pathlib import Path

cursor = Path('/var/lib/mini-test-logs/cursor')
args = ['journalctl', '--follow', '--output=json', '--no-pager']
if cursor.exists():
    args += ['--after-cursor', cursor.read_text().strip()]
else:
    args += ['--since=-15min', '--no-tail']

with subprocess.Popen(args, stdout=subprocess.PIPE, text=True) as journal:
    for line in journal.stdout:
        entry = json.loads(line)
        name = entry.get('CONTAINER_NAME', '').lstrip('/')
        message = entry.get('MESSAGE', '')
        if not isinstance(message, str):
            continue
        if entry.get('_TRANSPORT') == 'kernel' and message.startswith('mini-test-drop'):
            name = 'mini-test-firewall'
        if not name.startswith('mini-test-'):
            continue
        # Avoid feeding the collector's own per-event codec diagnostics back into Logstash.
        if name.startswith('mini-test-logstash-') and (
                'logstash.codecs.json' in message or 'Could not index event' in message):
            continue
        event = {'component': name, 'message': message[:4096],
                 'journal_id': entry['__CURSOR'], 'time_us': int(entry['__REALTIME_TIMESTAMP'])}
        request = urllib.request.Request('http://172.29.143.7:8080', json.dumps(event).encode(),
                                         {'Content-Type': 'application/json'})
        while True:
            try:
                with urllib.request.urlopen(request, timeout=4):
                    break
            except OSError:
                time.sleep(2)
        cursor.write_text(entry['__CURSOR'])
