#!/usr/bin/env bash
set -euo pipefail

action="${1:?usage: update_eks_endpoint_access.sh enable|disable CLUSTER REGION}"
cluster="${2:?cluster name required}"
region="${3:?region required}"
cidr="${RUNNER_PUBLIC_CIDR:-${TF_VAR_runner_public_cidr:-}}"

if [[ "$action" != "enable" && "$action" != "disable" ]]; then
  echo "action must be enable or disable" >&2
  exit 2
fi
if [[ "$action" == "enable" && -z "$cidr" ]]; then
  echo "runner /32 CIDR is required to enable public EKS API access" >&2
  exit 2
fi

set +e
cluster_info="$(aws eks describe-cluster --name "$cluster" --region "$region" 2>&1)"
describe_status=$?
set -e
if [[ $describe_status -ne 0 ]]; then
  if [[ "$cluster_info" == *ResourceNotFoundException* ]]; then
    echo "EKS cluster not found; endpoint update is not needed yet."
    exit 0
  fi
  echo "$cluster_info" >&2
  exit "$describe_status"
fi

if [[ "$action" == "disable" ]]; then
  endpoint_public_access="$(aws eks describe-cluster \
    --name "$cluster" \
    --region "$region" \
    --query 'cluster.resourcesVpcConfig.endpointPublicAccess' \
    --output text)"
  endpoint_private_access="$(aws eks describe-cluster \
    --name "$cluster" \
    --region "$region" \
    --query 'cluster.resourcesVpcConfig.endpointPrivateAccess' \
    --output text)"

  if [[ "${endpoint_public_access,,}" == "false" && "${endpoint_private_access,,}" == "true" ]]; then
    echo "EKS public endpoint access is already disabled; no update is needed."
    exit 0
  fi
fi

if [[ "$action" == "enable" ]]; then
  vpc_config="endpointPublicAccess=true,endpointPrivateAccess=true,publicAccessCidrs=$cidr"
else
  vpc_config="endpointPublicAccess=false,endpointPrivateAccess=true"
fi

update_id="$(aws eks update-cluster-config \
  --name "$cluster" \
  --region "$region" \
  --resources-vpc-config "$vpc_config" \
  --query 'update.id' \
  --output text)"

for attempt in $(seq 1 60); do
  status="$(aws eks describe-update --name "$cluster" --region "$region" --update-id "$update_id" --query 'update.status' --output text)"
  case "$status" in
    Successful) exit 0 ;;
    Failed|Cancelled)
      aws eks describe-update --name "$cluster" --region "$region" --update-id "$update_id" --query 'update.errors' --output json >&2
      exit 1
      ;;
  esac
  sleep 10
done

echo "EKS endpoint update timed out after 10 minutes" >&2
exit 1
