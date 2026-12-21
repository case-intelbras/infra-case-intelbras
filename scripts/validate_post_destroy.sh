#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"
project="${3:?project tag required}"
environment="${4:?environment tag required}"

for attempt in $(seq 1 20); do
  cluster_exists="$(aws eks list-clusters --region "$region" --query "contains(clusters, '$cluster')" --output text)"
  resources="$(aws resourcegroupstaggingapi get-resources \
    --region "$region" \
    --tag-filters "Key=Project,Values=$project" "Key=Environment,Values=$environment" \
    --query 'ResourceTagMappingList[].ResourceARN' --output json | \
    python3 -c 'import json,sys; arns=json.load(sys.stdin); print("\n".join(a for a in arns if ":repository/" not in a and ":bucket/" not in a))')"
  if [[ "$cluster_exists" == "False" && -z "$resources" ]]; then
    echo "Post-destroy verification passed: cluster and tagged disposable resources are absent. Persistent ECR and bootstrap state are excluded."
    exit 0
  fi
  echo "Waiting for tagged resources to disappear (attempt $attempt/20)"
  sleep 15
done

echo "Post-destroy verification found remaining resources:" >&2
echo "EKS cluster present: $cluster_exists" >&2
printf '%s\n' "$resources" >&2
exit 1
