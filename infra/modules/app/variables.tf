variable "name" {
  description = "Name prefix for all resources."
  type        = string
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "vpc_cidr" {
  description = "Only this CIDR may reach the app port."
  type        = string
}

variable "build_subnet_ids" {
  description = "Private (NAT) subnets for CodeBuild: it needs to pull the base image."
  type        = list(string)
}

variable "runtime_subnet_ids" {
  description = "Isolated subnets (no internet route) where the Fargate tasks run."
  type        = list(string)
}

variable "app_name" {
  type = string
}

variable "app_port" {
  type = number
}

variable "desired_count" {
  type = number
}

variable "private_dns_namespace" {
  type = string
}

variable "source_dir" {
  description = "Directory containing the Dockerfile (build context)."
  type        = string
}
