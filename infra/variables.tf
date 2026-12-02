variable "project" {
  description = "Project name. Used as resource name prefix and as the Project tag."
  type        = string
  default     = "quadsci-challenge"
}

variable "environment" {
  description = "Environment name (dev, staging, ...)."
  type        = string
  default     = "dev"
}

variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

# --- Network -----------------------------------------------------------------

variable "vpc_cidr" {
  description = "CIDR block of the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones for the private and isolated subnet tiers."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 1 && var.az_count <= 3
    error_message = "az_count must be between 1 and 3."
  }
}

# --- Dev environment ---------------------------------------------------------

variable "devbox_instance_type" {
  description = "EC2 instance type of the cloud dev environment."
  type        = string
  default     = "t3.medium"
}

variable "devbox_home_volume_size" {
  description = "Size in GiB of the persistent EBS volume mounted at /home."
  type        = number
  default     = 30
}

variable "code_server_port" {
  description = "Port code-server listens on (localhost only, reached via SSM port forwarding)."
  type        = number
  default     = 8443
}

# --- Container app -----------------------------------------------------------

variable "app_name" {
  description = "Name of the web app (also the private DNS record)."
  type        = string
  default     = "hello"
}

variable "app_port" {
  description = "Port the container listens on."
  type        = number
  default     = 8080
}

variable "app_desired_count" {
  description = "Number of running tasks."
  type        = number
  default     = 1
}

variable "private_dns_namespace" {
  description = "Private DNS namespace (Cloud Map) used to reach the app inside the VPC."
  type        = string
  default     = "quadsci.internal"
}

# --- Monitoring ----------------------------------------------------------------

variable "alert_emails" {
  description = "Email addresses subscribed to the alerts SNS topic (each must confirm once)."
  type        = list(string)
  default     = []
}
