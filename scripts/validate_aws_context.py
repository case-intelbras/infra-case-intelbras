#!/usr/bin/env python3
"""Check the authenticated account and requested AZs using AWS read APIs."""

import json
import subprocess
from pathlib import Path

import yaml


def aws_json(*args: str):
    result = subprocess.run(["aws", *args, "--output", "json"], check=True, text=True, capture_output=True)
    return json.loads(result.stdout)


config = yaml.safe_load(Path("controlroom.yaml").read_text(encoding="utf-8"))
account = aws_json("sts", "get-caller-identity")["Account"]
expected = config["aws"]["account_id"]
if account != expected:
    raise SystemExit(f"AWS account mismatch: expected {expected}, authenticated {account}")

region = config["aws"]["region"]
available = set(aws_json("ec2", "describe-availability-zones", "--region", region, "--query", "AvailabilityZones[?State=='available'].ZoneName") )
requested = set(config["aws"]["availability_zones"])
missing = sorted(requested - available)
if missing:
    raise SystemExit(f"Configured AZs are not available to this account in {region}: {', '.join(missing)}")

print(f"AWS account and AZ validation passed: account={account} region={region} azs={','.join(sorted(requested))}")
