#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"

aws eks update-kubeconfig --name "$cluster" --region "$region" >/dev/null

for attempt in $(seq 1 60); do
  ingress_json="$(kubectl get ingress --all-namespaces -o json)"
  target_group_bindings_json="$(kubectl get targetgroupbindings.elbv2.k8s.aws --all-namespaces -o json)"
  ingress_count="$(printf '%s' "$ingress_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("items", [])))')"
  target_group_binding_count="$(printf '%s' "$target_group_bindings_json" | python3 -c 'import json,sys; print(len(json.load(sys.stdin).get("items", [])))')"

  if [[ "$ingress_count" -eq 0 && "$target_group_binding_count" -eq 0 ]]; then
    echo "All Kubernetes Ingresses and AWS TargetGroupBindings are removed; the load balancer controller has finalized their AWS resources."
    exit 0
  fi

  echo "Waiting for Ingress/TargetGroupBinding cleanup (Ingresses=$ingress_count, TargetGroupBindings=$target_group_binding_count, attempt $attempt/60)..."
  [[ "$attempt" -lt 60 ]] && sleep 10
done

echo "Ingress or TargetGroupBinding resources remain after 10 minutes; stopping before platform destroy." >&2
printf '%s' "$ingress_json" | python3 -c 'import json,sys; [print("Ingress %s/%s deletionTimestamp=%s finalizers=%s" % (i["metadata"].get("namespace"), i["metadata"].get("name"), i["metadata"].get("deletionTimestamp"), i["metadata"].get("finalizers", []))) for i in json.load(sys.stdin).get("items", [])]' >&2
printf '%s' "$target_group_bindings_json" | python3 -c 'import json,sys; [print("TargetGroupBinding %s/%s deletionTimestamp=%s finalizers=%s targetGroupARN=%s" % (i["metadata"].get("namespace"), i["metadata"].get("name"), i["metadata"].get("deletionTimestamp"), i["metadata"].get("finalizers", []), i.get("spec", {}).get("targetGroupARN", ""))) for i in json.load(sys.stdin).get("items", [])]' >&2
exit 1
