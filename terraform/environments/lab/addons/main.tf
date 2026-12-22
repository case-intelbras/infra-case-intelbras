resource "helm_release" "aws_load_balancer_controller" {
  count      = local.controlroom.components.alb_controller ? 1 : 0
  name       = "aws-load-balancer-controller"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = local.controlroom.versions.aws_load_balancer_controller_chart
  namespace  = "kube-system"
  wait       = true
  timeout    = 900

  set = [
    { name = "clusterName", value = local.controlroom.naming.cluster_name },
    { name = "region", value = local.controlroom.aws.region },
    { name = "vpcId", value = data.aws_eks_cluster.this.vpc_config[0].vpc_id },
    { name = "serviceAccount.create", value = "true" },
    { name = "serviceAccount.name", value = "aws-load-balancer-controller" }
  ]
}

resource "helm_release" "metrics_server" {
  count      = local.controlroom.components.metrics_server ? 1 : 0
  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = local.controlroom.versions.metrics_server_chart
  namespace  = "kube-system"
  wait       = true
  timeout    = 600
}

resource "helm_release" "argocd" {
  count            = local.controlroom.components.argocd ? 1 : 0
  name             = "argocd"
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = local.controlroom.versions.argocd_chart
  namespace        = "argocd"
  create_namespace = true
  wait             = true
  timeout          = 900

  values = [yamlencode({
    global = { domain = "" }
    server = {
      service = { type = "ClusterIP" }
      ingress = {
        enabled          = true
        controller       = "generic"
        ingressClassName = "alb"
        hostname         = ""
        path             = "/argocd"
        pathType         = "Prefix"
        annotations = {
          "alb.ingress.kubernetes.io/group.name"       = "intelbras-public"
          "alb.ingress.kubernetes.io/group.order"      = "5"
          "alb.ingress.kubernetes.io/scheme"           = "internet-facing"
          "alb.ingress.kubernetes.io/target-type"      = "ip"
          "alb.ingress.kubernetes.io/listen-ports"     = "[{\"HTTP\":80}]"
          "alb.ingress.kubernetes.io/healthcheck-path" = "/healthz"
          "alb.ingress.kubernetes.io/transforms.argocd-server" = jsonencode([{
            type = "url-rewrite"
            urlRewriteConfig = {
              rewrites = [{ regex = "^/argocd/?(.*)$", replace = "/$1" }]
            }
          }])
        }
      }
    }
    configs = { params = { "server.insecure" = true, "server.basehref" = "/argocd" } }
  })]

  depends_on = [helm_release.aws_load_balancer_controller]
}

resource "helm_release" "argocd_application" {
  count      = local.controlroom.components.argocd && local.controlroom.application.gitops_enabled ? 1 : 0
  name       = "intelbras-application"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = local.controlroom.versions.argocd_apps_chart
  namespace  = "argocd"
  wait       = true
  timeout    = 600

  values = [yamlencode({
    applications = {
      intelbras-app = {
        namespace  = "argocd"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        project    = "default"
        source = {
          repoURL        = local.controlroom.application.repository_url
          targetRevision = local.controlroom.github.application_branch
          path           = local.controlroom.application.manifests_path
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = local.controlroom.application.namespace
        }
        syncPolicy = {
          automated   = { prune = true, selfHeal = true }
          syncOptions = ["CreateNamespace=true"]
        }
      }
    }
  })]

  # During destroy, Argo CD must cascade-delete the application's Ingress while
  # the AWS Load Balancer Controller is still running to clean up its ALB.
  depends_on = [
    helm_release.argocd,
    helm_release.aws_load_balancer_controller,
  ]
}

resource "helm_release" "monitoring" {
  count            = local.controlroom.components.prometheus ? 1 : 0
  name             = "monitoring"
  repository       = "https://prometheus-community.github.io/helm-charts"
  chart            = "kube-prometheus-stack"
  version          = local.controlroom.versions.kube_prometheus_stack_chart
  namespace        = "monitoring"
  create_namespace = true
  wait             = true
  timeout          = 1200

  values = [yamlencode({
    grafana = {
      enabled     = local.controlroom.components.grafana
      persistence = { enabled = local.controlroom.observability.grafana_persistence }
      resources   = { requests = { cpu = "50m", memory = "128Mi" }, limits = { cpu = "250m", memory = "256Mi" } }
      ingress = {
        enabled          = true
        ingressClassName = "alb"
        path             = "/grafana"
        pathType         = "Prefix"
        annotations = {
          "alb.ingress.kubernetes.io/group.name"       = "intelbras-public"
          "alb.ingress.kubernetes.io/group.order"      = "10"
          "alb.ingress.kubernetes.io/scheme"           = "internet-facing"
          "alb.ingress.kubernetes.io/target-type"      = "ip"
          "alb.ingress.kubernetes.io/listen-ports"     = "[{\"HTTP\":80}]"
          "alb.ingress.kubernetes.io/healthcheck-path" = "/api/health"
          "alb.ingress.kubernetes.io/transforms.monitoring-grafana" = jsonencode([{
            type = "url-rewrite"
            urlRewriteConfig = {
              rewrites = [{ regex = "^/grafana/?(.*)$", replace = "/$1" }]
            }
          }])
        }
      }
    }
    prometheus = {
      prometheusSpec = {
        retention = local.controlroom.observability.prometheus_retention
        resources = { requests = { cpu = "100m", memory = "256Mi" }, limits = { cpu = "500m", memory = "512Mi" } }
      }
    }
    alertmanager     = { enabled = true }
    nodeExporter     = { resources = { requests = { cpu = "25m", memory = "32Mi" } } }
    kubeStateMetrics = { resources = { requests = { cpu = "25m", memory = "64Mi" } } }
  })]

  # Grafana owns an Ingress in the shared ALB group. Keep the controller alive
  # until monitoring is removed so its Ingress and target group are finalized.
  depends_on = [
    helm_release.metrics_server,
    helm_release.aws_load_balancer_controller,
  ]
}
