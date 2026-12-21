#!/usr/bin/env bash
set -euo pipefail

ip=""
for attempt in 1 2 3 4 5; do
  ip="$(curl --fail --silent --show-error --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')" && break || true
  sleep 2
done

python3 - "$ip" <<'PY'
import ipaddress
import sys

address = ipaddress.ip_address(sys.argv[1])
if address.version != 4 or address.is_private or address.is_loopback or address.is_unspecified:
    raise SystemExit("runner egress endpoint did not return a public IPv4 address")
print(f"{address}/32")
PY

cidr="$(python3 - "$ip" <<'PY'
import ipaddress
import sys
print(f"{ipaddress.IPv4Address(sys.argv[1])}/32")
PY
)"
echo "runner_public_cidr=$cidr" >> "$GITHUB_OUTPUT"
echo "TF_VAR_runner_public_cidr=$cidr" >> "$GITHUB_ENV"
