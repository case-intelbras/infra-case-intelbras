variable "enabled" {
  description = "Create the workload role and Pod Identity association."
  type        = bool
}

variable "role_name" {
  description = "IAM role name for the application workload."
  type        = string
}

variable "account_id" {
  description = "AWS account ID used to constrain the Pod Identity trust policy."
  type        = string
}

variable "region" {
  description = "AWS region containing the EKS cluster."
  type        = string
}

variable "cluster_name" {
  description = "EKS cluster for the Pod Identity association."
  type        = string
}

variable "namespace" {
  description = "Kubernetes namespace for the workload service account."
  type        = string
}

variable "service_account" {
  description = "Kubernetes service account name for the workload identity."
  type        = string
}

variable "tags" {
  description = "Standard tags for IAM resources."
  type        = map(string)
  default     = {}
}

variable "load_balancer_controller_enabled" {
  description = "Create the AWS Load Balancer Controller role and Pod Identity association."
  type        = bool
}

variable "load_balancer_controller_role_name" {
  description = "IAM role name for AWS Load Balancer Controller."
  type        = string
}

resource "aws_iam_role" "application" {
  count              = var.enabled ? 1 : 0
  name               = var.role_name
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Condition = {
        StringEquals = { "aws:SourceAccount" = var.account_id }
        ArnEquals    = {
          "aws:SourceArn" = "arn:aws:eks:${var.region}:${var.account_id}:cluster/${var.cluster_name}"
        }
      }
    }]
  })
  tags = var.tags
}

resource "aws_eks_pod_identity_association" "application" {
  count           = var.enabled ? 1 : 0
  cluster_name    = var.cluster_name
  namespace       = var.namespace
  service_account = var.service_account
  role_arn        = aws_iam_role.application[0].arn
}

resource "aws_iam_role" "load_balancer_controller" {
  count              = var.load_balancer_controller_enabled ? 1 : 0
  name               = var.load_balancer_controller_role_name
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "pods.eks.amazonaws.com" }
      Action    = ["sts:AssumeRole", "sts:TagSession"]
      Condition = {
        StringEquals = { "aws:SourceAccount" = var.account_id }
        ArnEquals    = {
          "aws:SourceArn" = "arn:aws:eks:${var.region}:${var.account_id}:cluster/${var.cluster_name}"
        }
      }
    }]
  })
  tags = var.tags
}

resource "aws_iam_policy" "load_balancer_controller" {
  count       = var.load_balancer_controller_enabled ? 1 : 0
  name        = "${var.load_balancer_controller_role_name}-policy"
  description = "AWS Load Balancer Controller permissions from the upstream v2.17.1 policy."
  policy      = jsonencode(jsondecode(file("${path.module}/load_balancer_controller_policy.json")))
  tags        = var.tags
}

resource "aws_iam_role_policy_attachment" "load_balancer_controller" {
  count      = var.load_balancer_controller_enabled ? 1 : 0
  role       = aws_iam_role.load_balancer_controller[0].name
  policy_arn = aws_iam_policy.load_balancer_controller[0].arn
}

resource "aws_eks_pod_identity_association" "load_balancer_controller" {
  count           = var.load_balancer_controller_enabled ? 1 : 0
  cluster_name    = var.cluster_name
  namespace       = "kube-system"
  service_account = "aws-load-balancer-controller"
  role_arn        = aws_iam_role.load_balancer_controller[0].arn
}

output "application_role_arn" {
  description = "IAM role assumed by the workload through EKS Pod Identity."
  value       = try(aws_iam_role.application[0].arn, null)
}

output "application_role_name" {
  description = "IAM role name for policy attachments."
  value       = try(aws_iam_role.application[0].name, null)
}

output "load_balancer_controller_role_arn" {
  description = "IAM role used by the AWS Load Balancer Controller."
  value       = try(aws_iam_role.load_balancer_controller[0].arn, null)
}
