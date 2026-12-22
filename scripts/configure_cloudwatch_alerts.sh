#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"
namespace="${3:?application namespace required}"
project="${4:?project name required}"
environment="${5:?environment name required}"
email="${6:?alert email required}"

account_id="$(aws sts get-caller-identity --query Account --output text)"
topic_name="${project}-${environment}-alerts"
topic_arn="arn:aws:sns:${region}:${account_id}:${topic_name}"
alarm_prefix="${project}-${environment}-application"

aws sns get-topic-attributes --region "$region" --topic-arn "$topic_arn" >/dev/null

subscriptions="$(aws sns list-subscriptions-by-topic --region "$region" --topic-arn "$topic_arn" --output json)"
subscription_state="$(printf '%s' "$subscriptions" | python3 -c '
import json, sys
email = sys.argv[1]
matches = [s for s in json.load(sys.stdin).get("Subscriptions", []) if s.get("Protocol") == "email" and s.get("Endpoint", "").lower() == email.lower()]
if any(s.get("SubscriptionArn") != "PendingConfirmation" for s in matches):
    print("confirmed")
elif matches:
    print("pending")
else:
    print("missing")
' "$email")"

if [[ "$subscription_state" == "missing" ]]; then
  aws sns subscribe \
    --region "$region" \
    --topic-arn "$topic_arn" \
    --protocol email \
    --notification-endpoint "$email" >/dev/null
  echo "SNS confirmation email requested for $email. Confirm the subscription to receive alarms."
elif [[ "$subscription_state" == "pending" ]]; then
  echo "SNS subscription for $email is still pending confirmation."
else
  echo "SNS email subscription for $email is confirmed."
fi

kubeconfig="$(mktemp)"
trap 'rm -f "$kubeconfig"' EXIT
KUBECONFIG="$kubeconfig" aws eks update-kubeconfig --name "$cluster" --region "$region" >/dev/null

ingress_hostname=""
for attempt in $(seq 1 30); do
  ingress_hostname="$(KUBECONFIG="$kubeconfig" kubectl get ingress intelbras-app -n "$namespace" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  [[ -n "$ingress_hostname" ]] && break
  echo "Waiting for application ALB hostname (attempt $attempt/30)..."
  [[ "$attempt" -lt 30 ]] && sleep 10
done
[[ -n "$ingress_hostname" ]] || { echo "Application ingress did not receive an ALB hostname" >&2; exit 1; }

load_balancer_arn="$(aws elbv2 describe-load-balancers \
  --region "$region" \
  --query "LoadBalancers[?DNSName=='${ingress_hostname}'].LoadBalancerArn | [0]" \
  --output text)"
[[ -n "$load_balancer_arn" && "$load_balancer_arn" != "None" ]] || { echo "Could not find ALB for ingress hostname $ingress_hostname" >&2; exit 1; }

target_group_arns="$(aws elbv2 describe-target-groups \
  --region "$region" \
  --load-balancer-arn "$load_balancer_arn" \
  --query 'TargetGroups[].TargetGroupArn' \
  --output json)"
target_group_count="$(printf '%s' "$target_group_arns" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
[[ "$target_group_count" -eq 1 ]] || { echo "Expected one application target group, found $target_group_count" >&2; exit 1; }
target_group_arn="$(printf '%s' "$target_group_arns" | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')"
load_balancer_dimension="${load_balancer_arn#*:loadbalancer/}"
target_group_dimension="${target_group_arn#*:targetgroup/}"

aws cloudwatch put-metric-alarm \
  --region "$region" \
  --alarm-name "${alarm_prefix}-elb-5xx" \
  --alarm-description "ALB generated at least five 5xx responses in five minutes." \
  --namespace AWS/ApplicationELB \
  --metric-name HTTPCode_ELB_5XX_Count \
  --dimensions "Name=LoadBalancer,Value=${load_balancer_dimension}" \
  --statistic Sum \
  --period 300 \
  --evaluation-periods 1 \
  --datapoints-to-alarm 1 \
  --threshold 5 \
  --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$topic_arn" \
  --ok-actions "$topic_arn"

aws cloudwatch put-metric-alarm \
  --region "$region" \
  --alarm-name "${alarm_prefix}-target-5xx" \
  --alarm-description "Application targets generated at least five 5xx responses in five minutes." \
  --namespace AWS/ApplicationELB \
  --metric-name HTTPCode_Target_5XX_Count \
  --dimensions "Name=LoadBalancer,Value=${load_balancer_dimension}" "Name=TargetGroup,Value=${target_group_dimension}" \
  --statistic Sum \
  --period 300 \
  --evaluation-periods 1 \
  --datapoints-to-alarm 1 \
  --threshold 5 \
  --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$topic_arn" \
  --ok-actions "$topic_arn"

aws cloudwatch put-metric-alarm \
  --region "$region" \
  --alarm-name "${alarm_prefix}-unhealthy-targets" \
  --alarm-description "At least one application target is unhealthy for two consecutive minutes." \
  --namespace AWS/ApplicationELB \
  --metric-name UnHealthyHostCount \
  --dimensions "Name=LoadBalancer,Value=${load_balancer_dimension}" "Name=TargetGroup,Value=${target_group_dimension}" \
  --statistic Maximum \
  --period 60 \
  --evaluation-periods 2 \
  --datapoints-to-alarm 2 \
  --threshold 1 \
  --comparison-operator GreaterThanOrEqualToThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$topic_arn" \
  --ok-actions "$topic_arn"

aws cloudwatch put-metric-alarm \
  --region "$region" \
  --alarm-name "${alarm_prefix}-latency-p95" \
  --alarm-description "Application target response time p95 is above two seconds for two consecutive five-minute periods." \
  --namespace AWS/ApplicationELB \
  --metric-name TargetResponseTime \
  --dimensions "Name=LoadBalancer,Value=${load_balancer_dimension}" "Name=TargetGroup,Value=${target_group_dimension}" \
  --extended-statistic p95 \
  --period 300 \
  --evaluation-periods 2 \
  --datapoints-to-alarm 2 \
  --threshold 2 \
  --comparison-operator GreaterThanThreshold \
  --treat-missing-data notBreaching \
  --alarm-actions "$topic_arn" \
  --ok-actions "$topic_arn"

echo "Configured CloudWatch ALB alarms for $ingress_hostname; SNS notifications target $email."
