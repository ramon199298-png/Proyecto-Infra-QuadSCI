output "private_url" {
  value = "http://${var.app_name}.${var.private_dns_namespace}:${var.app_port}"
}

output "image" {
  value = "${aws_ecr_repository.this.repository_url}:${local.image_tag}"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.this.repository_url
}

output "codebuild_project" {
  value = aws_codebuild_project.this.name
}

output "ecs_cluster" {
  value = aws_ecs_cluster.this.name
}

output "security_group_id" {
  value = aws_security_group.app.id
}

output "ecs_cluster_arn" {
  value = aws_ecs_cluster.this.arn
}

output "ecs_service_name" {
  value = aws_ecs_service.app.name
}
