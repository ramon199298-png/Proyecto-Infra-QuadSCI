variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "alert_emails" {
  description = "Addresses subscribed to the alerts topic. Each one must confirm the subscription email."
  type        = list(string)
  default     = []
}

variable "log_retention_days" {
  type    = number
  default = 14
}

# --- app ---

variable "app_url" {
  description = "Private URL the synthetic probe calls."
  type        = string
}

variable "probe_subnet_ids" {
  description = "Subnets for the probe Lambda (private tier: needs to reach CloudWatch Logs)."
  type        = list(string)
}

variable "latency_threshold_ms" {
  type    = number
  default = 500
}

variable "ecs_cluster_name" {
  type = string
}

variable "ecs_cluster_arn" {
  type = string
}

variable "ecs_service_name" {
  type = string
}

variable "desired_count" {
  type = number
}

variable "codebuild_project" {
  type = string
}

# --- devbox / network ---

variable "devbox_instance_id" {
  type = string
}

variable "nat_gateway_id" {
  type = string
}
