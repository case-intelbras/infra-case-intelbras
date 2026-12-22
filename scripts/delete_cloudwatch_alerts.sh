#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
project="${2:?project name required}"
environment="${3:?environment name required}"
alarm_prefix="${project}-${environment}-application"

aws cloudwatch delete-alarms \
  --region "$region" \
  --alarm-names \
    "${alarm_prefix}-elb-5xx" \
    "${alarm_prefix}-target-5xx" \
    "${alarm_prefix}-unhealthy-targets" \
    "${alarm_prefix}-latency-p95"
echo "Deleted CloudWatch application alarms."
