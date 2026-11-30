resource "aws_ecr_repository" "app" {
  name                 = "${var.name_prefix}/app"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true # lab teardown must not be blocked by images

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
  })
}

# Account B may pull (not push) only when B is enabled. The B task execution
# role also needs ecr:GetAuthorizationToken, which AmazonECSTaskExecutionRolePolicy
# already grants (see iam.tf).
resource "aws_ecr_repository_policy" "b_pull" {
  count      = var.enable_account_b ? 1 : 0
  repository = aws_ecr_repository.app.name
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowAccountBPull"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${var.account_b_id}:root" }
      Action = [
        "ecr:BatchGetImage",
        "ecr:GetDownloadUrlForLayer",
        "ecr:BatchCheckLayerAvailability",
      ]
    }]
  })
}
