output "vpc_id" {
  value = module.network.vpc_id
}

output "nat_public_ip" {
  description = "The only public IP in the environment (NAT gateway egress address)."
  value       = module.network.nat_public_ip
}

output "devbox_instance_id" {
  value = module.devbox.instance_id
}

output "devbox_ssm_session" {
  description = "Open a shell on the dev environment."
  value       = "aws ssm start-session --region ${var.region} --target ${module.devbox.instance_id}"
}

output "devbox_code_server_tunnel" {
  description = "Port-forward code-server to localhost on your laptop (port = var.code_server_port)."
  value       = "aws ssm start-session --region ${var.region} --target ${module.devbox.instance_id} --document-name AWS-StartPortForwardingSession --parameters '{\"portNumber\":[\"${var.code_server_port}\"],\"localPortNumber\":[\"${var.code_server_port}\"]}'"
}

output "app_private_url" {
  description = "URL of the app, resolvable only inside the VPC."
  value       = module.app.private_url
}

output "app_image" {
  description = "Image currently deployed (ECR URI:tag)."
  value       = module.app.image
}

output "ecs_cluster" {
  value = module.app.ecs_cluster
}

output "codebuild_project" {
  value = module.app.codebuild_project
}

output "resource_group" {
  value = aws_resourcegroups_group.this.name
}

output "alerts_topic_arn" {
  value = module.monitoring.alerts_topic_arn
}

output "dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards/dashboard/${module.monitoring.dashboard_name}"
}
