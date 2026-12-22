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
ingress_json=""
for attempt in $(seq 1 30); do
  ingress_json="$(KUBECONFIG="$kubeconfig" kubectl get ingress intelbras-app -n "$namespace" -o json 2>/dev/null || true)"
  ingress_hostname="$(printf '%s' "$ingress_json" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("status",{}).get("loadBalancer",{}).get("ingress",[{}])[0].get("hostname", ""))' 2>/dev/null || true)"
  [[ -n "$ingress_hostname" ]] && break
  echo "Waiting for application ALB hostname (attempt $attempt/30)..."
  [[ "$attempt" -lt 30 ]] && sleep 10
done
[[ -n "$ingress_hostname" ]] || { echo "Application ingress did not receive an ALB hostname" >&2; exit 1; }

read -r application_service_name application_service_port < <(printf '%s' "$ingress_json" | python3 -c '
import json, sys
ingress = json.load(sys.stdin)
backends = {
    (path["backend"]["service"]["name"], str(path["backend"]["service"]["port"].get("number", path["backend"]["service"]["port"].get("name", ""))))
    for rule in ingress.get("spec", {}).get("rules", [])
    for path in rule.get("http", {}).get("paths", [])
    if path.get("backend", {}).get("service")
}
if len(backends) != 1:
    raise SystemExit(f"Expected one application backend service, found {len(backends)}")
print(*next(iter(backends)))
')
[[ -n "$application_service_name" && -n "$application_service_port" ]] || { echo "Could not determine the application Ingress backend service" >&2; exit 1; }

load_balancer_arn="$(aws elbv2 describe-load-balancers \
  --region "$region" \
  --query "LoadBalancers[?DNSName=='${ingress_hostname}'].LoadBalancerArn | [0]" \
  --output text)"
[[ -n "$load_balancer_arn" && "$load_balancer_arn" != "None" ]] || { echo "Could not find ALB for ingress hostname $ingress_hostname" >&2; exit 1; }

target_group_arn=""
for attempt in $(seq 1 30); do
  target_group_bindings="$(KUBECONFIG="$kubeconfig" kubectl get targetgroupbindings.elbv2.k8s.aws -n "$namespace" -o json 2>/dev/null || printf '{"items":[]}')"
  if target_group_arn="$(printf '%s' "$target_group_bindings" | python3 -c '
import json, sys
service_name, service_port = sys.argv[1:]
bindings = json.load(sys.stdin).get("items", [])
matches = [
    binding.get("spec", {}).get("targetGroupARN", "")
    for binding in bindings
    if binding.get("spec", {}).get("serviceRef", {}).get("name") == service_name
    and str(binding.get("spec", {}).get("serviceRef", {}).get("port", "")) == service_port
]
matches = [arn for arn in matches if arn]
if len(matches) > 1:
    print(f"Expected one target group for service {service_name}:{service_port}, found {len(matches)}", file=sys.stderr)
    raise SystemExit(2)
if matches:
    print(matches[0])
' "$application_service_name" "$application_service_port")"; then
    [[ -n "$target_group_arn" ]] && break
  else
    echo "Could not uniquely select target group for application service ${application_service_name}:${application_service_port}" >&2
    exit 1
  fi
  echo "Waiting for the application TargetGroupBinding (attempt $attempt/30)..."
  [[ "$attempt" -lt 30 ]] && sleep 10
done
[[ -n "$target_group_arn" ]] || { echo "Application TargetGroupBinding did not appear within five minutes" >&2; exit 1; }

target_group_load_balancers="$(aws elbv2 describe-target-groups \
  --region "$region" \
  --target-group-arns "$target_group_arn" \
  --query 'TargetGroups[0].LoadBalancerArns' \
  --output json)"
printf '%s' "$target_group_load_balancers" | python3 -c '
import json, sys
expected, = sys.argv[1:]
load_balancers = json.load(sys.stdin)
if expected not in load_balancers:
    raise SystemExit("Application TargetGroupBinding target group is not attached to the application ALB")
' "$load_balancer_arn"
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
