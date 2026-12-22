#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"

aws eks update-kubeconfig --name "$cluster" --region "$region" >/dev/null

stuck="false"
if application_json="$(kubectl get application intelbras-app -n argocd -o json 2>/dev/null)"; then
  printf '%s' "$application_json" | python3 -c 'import json,sys; m=json.load(sys.stdin).get("metadata",{}); print("Argo Application: deletionTimestamp=%s finalizers=%s" % (m.get("deletionTimestamp"), m.get("finalizers", [])))'
  if printf '%s' "$application_json" | python3 -c 'import json,sys; m=json.load(sys.stdin).get("metadata",{}); sys.exit(0 if m.get("deletionTimestamp") and m.get("finalizers") else 1)'; then
    stuck="true"
  fi
else
  echo "Argo Application intelbras-app is not present."
fi

echo "AWS Load Balancer Controller deployment:"
kubectl get deployment aws-load-balancer-controller -n kube-system -o wide 2>&1 || true

ingress_json="$(kubectl get ingress --all-namespaces -o json)"
printf '%s' "$ingress_json" | python3 -c 'import json,sys; items=json.load(sys.stdin).get("items", []); print("Ingresses:"); [print("%s/%s deletionTimestamp=%s finalizers=%s address=%s" % (i["metadata"]["namespace"], i["metadata"]["name"], i["metadata"].get("deletionTimestamp"), i["metadata"].get("finalizers", []), ",".join(x.get("hostname", "") for x in i.get("status",{}).get("loadBalancer",{}).get("ingress",[])))) for i in items]'
ingress_stuck="$(printf '%s' "$ingress_json" | python3 -c 'import json,sys; items=json.load(sys.stdin).get("items", []); print("true" if any(i["metadata"].get("deletionTimestamp") and i["metadata"].get("finalizers") for i in items) else "false")')"
[[ "$ingress_stuck" == "true" ]] && stuck="true"

target_group_bindings_json="$(kubectl get targetgroupbindings.elbv2.k8s.aws --all-namespaces -o json)"
printf '%s' "$target_group_bindings_json" | python3 -c 'import json,sys; items=json.load(sys.stdin).get("items", []); print("TargetGroupBindings:"); [print("%s/%s deletionTimestamp=%s finalizers=%s targetGroupARN=%s" % (i["metadata"].get("namespace"), i["metadata"].get("name"), i["metadata"].get("deletionTimestamp"), i["metadata"].get("finalizers", []), i.get("spec", {}).get("targetGroupARN", ""))) for i in items]'
target_group_binding_stuck="$(printf '%s' "$target_group_bindings_json" | python3 -c 'import json,sys; items=json.load(sys.stdin).get("items", []); print("true" if any(i["metadata"].get("deletionTimestamp") and i["metadata"].get("finalizers") for i in items) else "false")')"
[[ "$target_group_binding_stuck" == "true" ]] && stuck="true"

if [[ "$stuck" == "true" ]]; then
  echo "A Kubernetes resource is already terminating with finalizers. Stopping before Terraform removes controllers; inspect the finalizers and associated AWS load balancers first." >&2
  exit 1
fi
