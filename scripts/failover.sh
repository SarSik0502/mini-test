#!/bin/bash
# Intended for a running, healthy two-pod lab.
set -euo pipefail
cd "$(dirname "$0")/.."
pod=mini-test-api-a-app
python3 scripts/check.py load
trap 'sudo podman start "$pod" >/dev/null' EXIT
sudo podman stop -t 2 "$pod"
sleep 5
python3 scripts/check.py load --count 80 --single api-b
# Keep the failure visible through at least two scrape intervals and the alert's hold time.
sleep 20
sudo podman start "$pod"
trap - EXIT
sleep 5
python3 scripts/check.py load
