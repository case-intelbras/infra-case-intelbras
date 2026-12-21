variable "enabled" {
  description = "Grant read access to the application parameter."
  type        = bool
}

variable "account_id" {
  description = "AWS account ID that owns the SSM parameter."
  type        = string
}

variable "region" {
  description = "AWS region that owns the SSM parameter."
  type        = string
}

variable "parameter_path" {
  description = "Exact SSM parameter path the workload can read."
  type        = string
}

variable "role_name" {
  description = "Workload IAM role receiving the parameter read policy."
  type        = string
}

variable "tags" {
  description = "Standard tags for IAM resources."
  type        = map(string)
  default     = {}
}

resource "aws_iam_policy" "parameter_read" {
  count       = var.enabled ? 1 : 0
  name        = "${var.role_name}-parameter-read"
  description = "Read only the configured Intelbras API token parameter."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ssm:GetParameter"]
      Resource = "arn:aws:ssm:${var.region}:${var.account_id}:parameter${var.parameter_path}"
    }]
  })
  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "parameter_read" {
  count      = var.enabled ? 1 : 0
  role       = var.role_name
  policy_arn = aws_iam_policy.parameter_read[0].arn
}

