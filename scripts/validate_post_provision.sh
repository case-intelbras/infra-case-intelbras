#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"
desired_nodes="${3:?desired node count required}"
ecr_repository="${4:?ECR repository name required}"

aws eks wait cluster-active --name "$cluster" --region "$region"
nodegroup_status="$(aws eks describe-nodegroup --cluster-name "$cluster" --nodegroup-name "${cluster}-workers" --region "$region" --query 'nodegroup.status' --output text)"
[[ "$nodegroup_status" == "ACTIVE" ]] || { echo "managed node group status=$nodegroup_status" >&2; exit 1; }

aws eks update-kubeconfig --name "$cluster" --region "$region" >/dev/null
kubectl wait --for=condition=Ready nodes --all --timeout=10m
ready_nodes="$(kubectl get nodes -o json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(sum(any(c["type"]=="Ready" and c["status"]=="True" for c in n["status"]["conditions"]) for n in d["items"]))')"
[[ "$ready_nodes" -ge "$desired_nodes" ]] || { echo "expected at least $desired_nodes Ready nodes, found $ready_nodes" >&2; exit 1; }

if [[ "${ENABLE_ALB_CONTROLLER:-true}" == "true" ]]; then
  kubectl rollout status deployment/aws-load-balancer-controller -n kube-system --timeout=10m
fi
if [[ "${ENABLE_METRICS_SERVER:-true}" == "true" ]]; then
  kubectl rollout status deployment/metrics-server -n kube-system --timeout=10m
  for attempt in $(seq 1 12); do
    if kubectl top nodes >/dev/null 2>&1; then break; fi
    [[ "$attempt" -lt 12 ]] || { echo "Metrics Server did not return node metrics" >&2; exit 1; }
    sleep 10
  done
fi
if [[ "${ENABLE_ARGOCD:-true}" == "true" ]]; then
  kubectl rollout status deployment/argocd-server -n argocd --timeout=10m
  kubectl rollout status deployment/argocd-repo-server -n argocd --timeout=10m
fi
if [[ "${ENABLE_PROMETHEUS:-true}" == "true" ]]; then
  kubectl rollout status deployment/monitoring-kube-prometheus-operator -n monitoring --timeout=10m
  kubectl rollout status deployment/monitoring-grafana -n monitoring --timeout=10m
  kubectl wait --for=condition=Ready pod -n monitoring -l app.kubernetes.io/name=prometheus --timeout=10m
fi

if [[ "${ENABLE_ECR:-true}" == "true" ]]; then
  aws ecr describe-repositories --repository-names "$ecr_repository" --region "$region" >/dev/null
fi
associations="$(aws eks list-pod-identity-associations --cluster-name "$cluster" --region "$region" --query 'length(associations)' --output text)"
if [[ "${ENABLE_ALB_CONTROLLER:-true}" == "true" || "${ENABLE_PARAMETER_STORE:-true}" == "true" ]]; then
  [[ "$associations" -ge 1 ]] || { echo "no EKS Pod Identity associations found" >&2; exit 1; }
fi
echo "Provisioning health checks passed: cluster=$cluster ready_nodes=$ready_nodes pod_identity_associations=$associations"
