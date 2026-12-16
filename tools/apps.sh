#!/bin/bash
# One entry point for installed Halcyon releases. No installation at build time.
set -euo pipefail
cd "$(dirname "$0")/.."
exec /usr/bin/python3 -IB tools/apps.py "$@"
