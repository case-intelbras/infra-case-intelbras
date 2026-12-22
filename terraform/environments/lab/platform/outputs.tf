output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint."
  value       = module.eks.cluster_endpoint
}

output "waf_web_acl_arn" {
  description = "WAF Web ACL ARN for the application Ingress annotation."
  value       = try(module.waf[0].web_acl_arn, null)
}

output "application_parameter_role_arn" {
  description = "Pod Identity role ARN for the application service account."
  value       = module.application_iam.application_role_arn
}

output "load_balancer_controller_role_arn" {
  description = "Pod Identity role ARN used by AWS Load Balancer Controller."
  value       = module.application_iam.load_balancer_controller_role_arn
}

output "cloudwatch_alerts_topic_arn" {
  description = "SNS topic receiving CloudWatch application alarm notifications."
  value       = try(aws_sns_topic.cloudwatch_alerts[0].arn, null)
}

output "eks_human_viewer_role_arn" {
  description = "Assume this short-lived role from the account root session to view EKS workloads."
  value       = aws_iam_role.eks_human_viewer.arn
}
