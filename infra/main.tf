locals {
  name = "${var.project}-${var.environment}"

  common_tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  }
}

module "network" {
  source = "./modules/network"

  name     = local.name
  region   = var.region
  vpc_cidr = var.vpc_cidr
  az_count = var.az_count
}

module "devbox" {
  source = "./modules/devbox"

  name             = local.name
  vpc_id           = module.network.vpc_id
  subnet_id        = module.network.private_subnet_ids[0]
  instance_type    = var.devbox_instance_type
  home_volume_size = var.devbox_home_volume_size
  code_server_port = var.code_server_port
  app_url          = "http://${var.app_name}.${var.private_dns_namespace}:${var.app_port}"

  # user_data needs the NAT route; the SSM agent needs the endpoints.
  depends_on = [module.network]
}

module "app" {
  source = "./modules/app"

  name                  = local.name
  region                = var.region
  vpc_id                = module.network.vpc_id
  vpc_cidr              = module.network.vpc_cidr
  build_subnet_ids      = module.network.private_subnet_ids
  runtime_subnet_ids    = module.network.isolated_subnet_ids
  app_name              = var.app_name
  app_port              = var.app_port
  desired_count         = var.app_desired_count
  private_dns_namespace = var.private_dns_namespace
  source_dir            = "${path.root}/../app"

  # Tasks in the isolated subnets can only pull images once the endpoints exist.
  depends_on = [module.network]
}

module "monitoring" {
  source = "./modules/monitoring"

  name               = local.name
  region             = var.region
  vpc_id             = module.network.vpc_id
  alert_emails       = var.alert_emails
  app_url            = module.app.private_url
  probe_subnet_ids   = module.network.private_subnet_ids
  ecs_cluster_name   = module.app.ecs_cluster
  ecs_cluster_arn    = module.app.ecs_cluster_arn
  ecs_service_name   = module.app.ecs_service_name
  desired_count      = var.app_desired_count
  codebuild_project  = module.app.codebuild_project
  devbox_instance_id = module.devbox.instance_id
  nat_gateway_id     = module.network.nat_gateway_id
}

# Console > Resource Groups: everything tagged for this environment.
resource "aws_resourcegroups_group" "this" {
  name        = local.name
  description = "All resources of ${local.name}"

  resource_query {
    query = jsonencode({
      ResourceTypeFilters = ["AWS::AllSupported"]
      TagFilters = [
        { Key = "Project", Values = [var.project] },
        { Key = "Environment", Values = [var.environment] },
      ]
    })
  }
}
