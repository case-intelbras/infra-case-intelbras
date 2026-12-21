resource "aws_ecr_repository" "application" {
  count                = local.controlroom.components.ecr ? 1 : 0
  name                 = local.controlroom.naming.ecr_repository
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }

  tags = local.controlroom.tags
}

resource "aws_ecr_lifecycle_policy" "application" {
  count      = local.controlroom.components.ecr ? 1 : 0
  repository = aws_ecr_repository.application[0].name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the most recent 30 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 30
      }
      action = { type = "expire" }
    }]
  })
}

output "repository_url" {
  description = "Persistent private ECR repository URL."
  value       = try(aws_ecr_repository.application[0].repository_url, null)
}
