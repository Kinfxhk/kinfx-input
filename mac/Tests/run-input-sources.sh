#!/bin/bash
# Preference-list and input-source name checks. No Mac, no Swift, no package.
set -euo pipefail
cd "$(dirname "$0")"
node --test input-sources/normalize.test.js
python3 input-sources/test_names.py
python3 input-sources/integration.py
