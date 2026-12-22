#!/usr/bin/env bash
set -euo pipefail

region="${1:?AWS region required}"
cluster="${2:?EKS cluster name required}"
desired_nodes="${3:?desired node count required}"
ecr_repository="${4:?ECR repository name required}"

aws eks wait cluster-active --name "$cluster" --region "$region"
nodegroup_prefix="${cluster}-workers"
nodegroup_name=""
nodegroup_status=""
for attempt in $(seq 1 30); do
  nodegroups="$(aws eks list-nodegroups --cluster-name "$cluster" --region "$region" --output json)"
  nodegroup_name="$(printf '%s' "$nodegroups" | python3 -c 'import json,sys; prefix=sys.argv[1]; names=json.load(sys.stdin).get("nodegroups", []); print(next((n for n in names if n == prefix or n.startswith(prefix + "-")), ""))' "$nodegroup_prefix")"
  nodegroup_status=""
  if [[ -n "$nodegroup_name" ]]; then
    nodegroup_status="$(aws eks describe-nodegroup \
      --cluster-name "$cluster" \
      --nodegroup-name "$nodegroup_name" \
      --region "$region" \
      --query 'nodegroup.status' \
      --output text)"
  fi

  if [[ "$nodegroup_status" == "ACTIVE" ]]; then
    break
  fi
  if [[ "$nodegroup_status" == "CREATE_FAILED" || "$nodegroup_status" == "DELETE_FAILED" || "$nodegroup_status" == "DEGRADED" ]]; then
    echo "managed node group $nodegroup_name entered status=$nodegroup_status" >&2
    exit 1
  fi

  if [[ "$attempt" -lt 30 ]]; then
    echo "Waiting for managed node group matching $nodegroup_prefix (found=${nodegroup_name:-none}, status=${nodegroup_status:-not visible yet}, attempt $attempt/30)..."
    sleep 20
  fi
done

if [[ "$nodegroup_status" != "ACTIVE" ]]; then
  existing_nodegroups="$(aws eks list-nodegroups --cluster-name "$cluster" --region "$region" --query 'nodegroups' --output text 2>&1 || true)"
  echo "managed node group matching $nodegroup_prefix did not become ACTIVE within 10 minutes (found=${nodegroup_name:-none}, last status=${nodegroup_status:-not found}); node groups reported by EKS: ${existing_nodegroups:-none or unavailable}" >&2
  exit 1
fi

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

if [[ "${ENABLE_GITOPS:-false}" == "true" ]]; then
  app_deployment_found="false"
  for attempt in $(seq 1 60); do
    if kubectl get deployment intelbras-app -n intelbras-app >/dev/null 2>&1; then
      app_deployment_found="true"
      break
    fi
    argo_status="$(kubectl get application intelbras-app -n argocd -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null || true)"
    echo "Waiting for Argo CD application intelbras-app to create its Deployment (status=${argo_status:-not visible}, attempt $attempt/60)..."
    [[ "$attempt" -lt 60 ]] && sleep 10
  done
  [[ "$app_deployment_found" == "true" ]] || { echo "Argo CD did not create deployment/intelbras-app within 10 minutes" >&2; exit 1; }
  kubectl rollout status deployment/intelbras-app -n intelbras-app --timeout=10m

  ingress_hostname=""
  for attempt in $(seq 1 60); do
    ingress_hostname="$(kubectl get ingress intelbras-app -n intelbras-app -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
    [[ -n "$ingress_hostname" ]] && break
    echo "Waiting for the application ALB hostname (attempt $attempt/60)..."
    [[ "$attempt" -lt 60 ]] && sleep 10
  done
  [[ -n "$ingress_hostname" ]] || { echo "Ingress intelbras-app did not receive an ALB hostname within 10 minutes" >&2; exit 1; }
  curl --fail --silent --show-error --retry 12 --retry-all-errors --retry-connrefused --retry-delay 10 --max-time 10 "http://${ingress_hostname}/health"
  echo "Application health endpoint passed through ALB: http://${ingress_hostname}/health"
fi

if [[ "${ENABLE_ECR:-true}" == "true" ]]; then
  aws ecr describe-repositories --repository-names "$ecr_repository" --region "$region" >/dev/null
fi
associations="$(aws eks list-pod-identity-associations --cluster-name "$cluster" --region "$region" --query 'length(associations)' --output text)"
if [[ "${ENABLE_ALB_CONTROLLER:-true}" == "true" || "${ENABLE_PARAMETER_STORE:-true}" == "true" ]]; then
  [[ "$associations" -ge 1 ]] || { echo "no EKS Pod Identity associations found" >&2; exit 1; }
fi
echo "Provisioning health checks passed: cluster=$cluster ready_nodes=$ready_nodes pod_identity_associations=$associations"
