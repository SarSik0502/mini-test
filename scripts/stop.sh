#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sudo podman pod rm --force --ignore mini-test-api-a mini-test-api-b
scripts/compose stop
sudo systemctl stop mini-test-logs
