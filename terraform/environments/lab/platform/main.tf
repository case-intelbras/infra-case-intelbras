locals {
  controlroom = yamldecode(file("../../../../controlroom.yaml"))
  azs         = local.controlroom.aws.availability_zones
  tags        = local.controlroom.tags
  api_cidrs   = [var.runner_public_cidr]
}

resource "aws_sns_topic" "cloudwatch_alerts" {
  count = local.controlroom.observability.cloudwatch_alerts_enabled ? 1 : 0

  name              = "${local.controlroom.project}-${local.controlroom.environment}-alerts"
  kms_master_key_id = aws_kms_key.cloudwatch_alerts[0].arn
  tags              = local.tags
}

resource "aws_kms_key" "cloudwatch_alerts" {
  count = local.controlroom.observability.cloudwatch_alerts_enabled ? 1 : 0

  description             = "KMS key for SNS notifications from CloudWatch application alarms."
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "EnableAccountIAMPolicies"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.controlroom.aws.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "AllowSNSToUseKeyForAlertTopic"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.controlroom.aws.account_id }
          ArnEquals    = { "aws:SourceArn" = "arn:aws:sns:${local.controlroom.aws.region}:${local.controlroom.aws.account_id}:${local.controlroom.project}-${local.controlroom.environment}-alerts" }
        }
      },
      {
        Sid       = "AllowCloudWatchToUseKeyForAlarmNotifications"
        Effect    = "Allow"
        Principal = { Service = "cloudwatch.amazonaws.com" }
        Action    = ["kms:Decrypt", "kms:GenerateDataKey*"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = local.controlroom.aws.account_id }
          ArnLike      = { "aws:SourceArn" = "arn:aws:cloudwatch:${local.controlroom.aws.region}:${local.controlroom.aws.account_id}:alarm:${local.controlroom.project}-${local.controlroom.environment}-*" }
        }
      }
    ]
  })
  tags = local.tags
}

resource "aws_sns_topic_policy" "cloudwatch_alerts" {
  count = local.controlroom.observability.cloudwatch_alerts_enabled ? 1 : 0

  arn = aws_sns_topic.cloudwatch_alerts[0].arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudWatchAlarmNotifications"
      Effect    = "Allow"
      Principal = { Service = "cloudwatch.amazonaws.com" }
      Action    = "sns:Publish"
      Resource  = aws_sns_topic.cloudwatch_alerts[0].arn
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.controlroom.aws.account_id }
        ArnLike      = { "aws:SourceArn" = "arn:aws:cloudwatch:${local.controlroom.aws.region}:${local.controlroom.aws.account_id}:alarm:${local.controlroom.project}-${local.controlroom.environment}-*" }
      }
    }]
  })
}

data "aws_iam_role" "infrastructure_plan" {
  name = local.controlroom.iam.plan_role_name
}

data "aws_iam_role" "infrastructure_apply" {
  name = local.controlroom.iam.apply_role_name
}

module "networking" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.5.1"

  name = "${local.controlroom.project}-${local.controlroom.environment}"
  cidr = local.controlroom.network.vpc_cidr

  azs             = local.azs
  public_subnets  = local.controlroom.network.public_subnets
  private_subnets = local.controlroom.network.private_subnets

  enable_nat_gateway     = true
  single_nat_gateway     = local.controlroom.network.single_nat_gateway
  one_nat_gateway_per_az = !local.controlroom.network.single_nat_gateway
  enable_dns_hostnames   = true
  enable_dns_support     = true

  public_subnet_tags = {
    "kubernetes.io/role/elb" = "1"
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
  }
  tags = local.tags
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.8.0"

  name               = local.controlroom.naming.cluster_name
  kubernetes_version = local.controlroom.eks.kubernetes_version

  vpc_id                   = module.networking.vpc_id
  subnet_ids               = module.networking.private_subnets
  control_plane_subnet_ids = module.networking.private_subnets

  endpoint_private_access      = local.controlroom.eks.endpoint_private_access
  endpoint_public_access       = local.controlroom.eks.endpoint_public_access
  endpoint_public_access_cidrs = local.api_cidrs

  authentication_mode = "API"
  # The plan role is declared explicitly below. Letting the EKS module also
  # create its implicit cluster_creator entry duplicates the same principal.
  enable_cluster_creator_admin_permissions = false

  access_entries = {
    infrastructure_plan = {
      principal_arn = data.aws_iam_role.infrastructure_plan.arn
      policy_associations = {
        view = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
          access_scope = { type = "cluster" }
        }
        helm_release_secrets = {
          policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSSecretReaderPolicy"
          access_scope = {
            type       = "namespace"
            namespaces = ["kube-system", "argocd", "monitoring"]
          }
        }
      }
    }
    infrastructure_apply = {
      principal_arn = data.aws_iam_role.infrastructure_apply.arn
      policy_associations = {
        cluster_admin = {
          policy_arn   = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }

  addons = {
    vpc-cni = {
      before_compute = true
    }
    coredns                = {}
    kube-proxy             = {}
    eks-pod-identity-agent = {}
  }

  eks_managed_node_groups = {
    workers = {
      name           = "${local.controlroom.naming.cluster_name}-workers"
      instance_types = local.controlroom.eks.node_group.instance_types
      capacity_type  = local.controlroom.eks.node_group.capacity_type
      min_size       = local.controlroom.eks.node_group.min_size
      desired_size   = local.controlroom.eks.node_group.desired_size
      max_size       = local.controlroom.eks.node_group.max_size
      disk_size      = local.controlroom.eks.node_group.disk_size_gib
      subnet_ids     = module.networking.private_subnets
    }
  }

  node_security_group_additional_rules = {
    egress_all = {
      description = "HTTPS egress for EKS, image pulls, and external APIs through NAT"
      protocol    = "tcp"
      from_port   = 443
      to_port     = 443
      type        = "egress"
      cidr_blocks = ["0.0.0.0/0"]
    }
    egress_self_all = {
      description = "Node-to-node traffic for Kubernetes workloads"
      protocol    = "-1"
      from_port   = 0
      to_port     = 0
      type        = "egress"
      self        = true
    }
  }

  tags = local.tags
}

resource "aws_iam_role" "eks_human_viewer" {
  name        = "${local.controlroom.project}-${local.controlroom.environment}-eks-viewer"
  description = "Short-lived role for the account root user to view Kubernetes workloads in EKS."
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowAccountRootToAssumeViewerRole"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${local.controlroom.aws.account_id}:root" }
      Action    = "sts:AssumeRole"
    }]
  })
  tags = local.tags
}

resource "aws_eks_access_entry" "human_viewer" {
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_iam_role.eks_human_viewer.arn
  type          = "STANDARD"
}

resource "aws_eks_access_policy_association" "human_viewer" {
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_iam_role.eks_human_viewer.arn
  policy_arn    = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"

  access_scope {
    type = "cluster"
  }

  depends_on = [aws_eks_access_entry.human_viewer]
}

module "waf" {
  count   = local.controlroom.components.waf ? 1 : 0
  source  = "terraform-aws-modules/wafv2/aws"
  version = "2.1.0"

  name                         = "${local.controlroom.project}-${local.controlroom.environment}"
  scope                        = "REGIONAL"
  default_action               = "allow"
  create_logging_configuration = false
  visibility_config = {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.controlroom.project}-${local.controlroom.environment}-waf"
    sampled_requests_enabled   = true
  }
  rules = {
    common_rules = {
      priority        = 10
      override_action = "none"
      statement = {
        managed_rule_group_statement = {
          name        = "AWSManagedRulesCommonRuleSet"
          vendor_name = "AWS"
        }
      }
    }
    rate_limit = {
      priority = 20
      action   = "block"
      statement = {
        rate_based_statement = {
          limit              = local.controlroom.security.waf_rate_limit
          aggregate_key_type = "IP"
        }
      }
    }
  }
  tags = local.tags
}

module "application_iam" {
  source = "../../../modules/iam"

  enabled                            = local.controlroom.security.parameter_store && local.controlroom.security.workload_identity == "pod_identity"
  role_name                          = "${local.controlroom.project}-${local.controlroom.environment}-application"
  account_id                         = local.controlroom.aws.account_id
  region                             = local.controlroom.aws.region
  cluster_name                       = module.eks.cluster_name
  namespace                          = local.controlroom.application.namespace
  service_account                    = local.controlroom.application.service_account
  tags                               = local.tags
  load_balancer_controller_enabled   = local.controlroom.components.alb_controller
  load_balancer_controller_role_name = "${local.controlroom.naming.cluster_name}-load-balancer-controller"
}

module "parameter_store" {
  source = "../../../modules/parameter-store"

  enabled        = local.controlroom.security.parameter_store
  account_id     = local.controlroom.aws.account_id
  region         = local.controlroom.aws.region
  parameter_path = local.controlroom.security.parameter_path
  role_name      = "${local.controlroom.project}-${local.controlroom.environment}-application"
  tags           = local.tags
  depends_on     = [module.application_iam]
}
