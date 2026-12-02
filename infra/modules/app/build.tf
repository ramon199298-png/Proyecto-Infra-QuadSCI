# app/ -> S3 -> CodeBuild (in the VPC) -> ECR

data "aws_caller_identity" "current" {}

# Content hash of app/ is the image tag: a change in app/ means a new build and
# a new task definition revision.
data "archive_file" "source" {
  type        = "zip"
  source_dir  = var.source_dir
  output_path = "${path.root}/.build/${var.app_name}-source.zip"
}

locals {
  image_tag = substr(data.archive_file.source.output_md5, 0, 12)
}

resource "aws_ecr_repository" "this" {
  name                 = "${var.name}/${var.app_name}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  repository = aws_ecr_repository.this.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 10
      }
      action = { type = "expire" }
    }]
  })
}

resource "aws_s3_bucket" "artifacts" {
  bucket        = "${var.name}-build-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "artifacts" {
  bucket                  = aws_s3_bucket.artifacts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "artifacts" {
  bucket = aws_s3_bucket.artifacts.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_object" "source" {
  bucket = aws_s3_bucket.artifacts.id
  key    = "source/${var.app_name}-${local.image_tag}.zip"
  source = data.archive_file.source.output_path
  etag   = data.archive_file.source.output_md5
}

resource "aws_cloudwatch_log_group" "build" {
  name              = "/codebuild/${var.name}-${var.app_name}"
  retention_in_days = 14
}

# --- CodeBuild -------------------------------------------------------------------

resource "aws_security_group" "build" {
  name        = "${var.name}-codebuild"
  description = "CodeBuild build containers: egress only"
  vpc_id      = var.vpc_id

  tags = { Name = "${var.name}-codebuild" }
}

resource "aws_vpc_security_group_egress_rule" "build_all" {
  security_group_id = aws_security_group.build.id
  description       = "Pull base image via NAT, push to ECR"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_iam_role" "build" {
  name = "${var.name}-codebuild"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "codebuild.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "build" {
  name = "build"
  role = aws_iam_role.build.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "Logs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.build.arn}:*"
      },
      {
        Sid      = "ReadSource"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource = "${aws_s3_bucket.artifacts.arn}/*"
      },
      {
        Sid      = "SourceBucket"
        Effect   = "Allow"
        Action   = ["s3:GetBucketAcl", "s3:GetBucketLocation"]
        Resource = aws_s3_bucket.artifacts.arn
      },
      {
        Sid      = "EcrAuth"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Sid    = "EcrPush"
        Effect = "Allow"
        Action = [
          "ecr:DescribeImages",
          "ecr:BatchCheckLayerAvailability",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
        ]
        Resource = aws_ecr_repository.this.arn
      },
      {
        Sid    = "VpcNetworking"
        Effect = "Allow"
        Action = [
          "ec2:CreateNetworkInterface",
          "ec2:DeleteNetworkInterface",
          "ec2:DescribeNetworkInterfaces",
          "ec2:DescribeDhcpOptions",
          "ec2:DescribeSubnets",
          "ec2:DescribeSecurityGroups",
          "ec2:DescribeVpcs",
        ]
        Resource = "*"
      },
      {
        Sid      = "VpcEniPermission"
        Effect   = "Allow"
        Action   = "ec2:CreateNetworkInterfacePermission"
        Resource = "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:network-interface/*"
        Condition = {
          StringEquals = {
            "ec2:AuthorizedService" = "codebuild.amazonaws.com"
          }
          ArnEquals = {
            "ec2:Subnet" = [for id in var.build_subnet_ids : "arn:aws:ec2:${var.region}:${data.aws_caller_identity.current.account_id}:subnet/${id}"]
          }
        }
      },
    ]
  })
}

resource "aws_codebuild_project" "this" {
  name          = "${var.name}-${var.app_name}"
  description   = "Builds ${var.app_name} from app/Dockerfile and pushes it to ECR"
  service_role  = aws_iam_role.build.arn
  build_timeout = 20

  source {
    type      = "S3"
    location  = "${aws_s3_bucket.artifacts.id}/${aws_s3_object.source.key}"
    buildspec = file("${path.module}/buildspec.yml")
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  environment {
    compute_type    = "BUILD_GENERAL1_SMALL"
    image           = "aws/codebuild/amazonlinux-x86_64-standard:5.0"
    type            = "LINUX_CONTAINER"
    privileged_mode = true # docker build

    environment_variable {
      name  = "REPO_URI"
      value = aws_ecr_repository.this.repository_url
    }
    environment_variable {
      name  = "REPO_NAME"
      value = aws_ecr_repository.this.name
    }
    environment_variable {
      name  = "IMAGE_TAG"
      value = local.image_tag
    }
  }

  vpc_config {
    vpc_id             = var.vpc_id
    subnets            = var.build_subnet_ids
    security_group_ids = [aws_security_group.build.id]
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.build.name
    }
  }

  depends_on = [aws_iam_role_policy.build]
}

# No native resource starts a build, so run it here and block until it finishes.
# The ECS service depends on this, so it never points at a tag that isn't pushed.
resource "terraform_data" "build" {
  triggers_replace = [local.image_tag, aws_codebuild_project.this.arn]

  provisioner "local-exec" {
    command     = "${path.module}/scripts/run_build.sh"
    interpreter = ["bash"]
    environment = {
      PROJECT   = aws_codebuild_project.this.name
      REGION    = var.region
      IMAGE_TAG = local.image_tag
    }
  }
}
