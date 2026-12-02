variable "project" {
  description = "Project name, used as prefix and as the Project tag."
  type        = string
  default     = "quadsci-challenge"
}

variable "region" {
  description = "AWS region for the state bucket (use the same one as infra/)."
  type        = string
  default     = "us-east-1"
}

variable "force_destroy" {
  description = "Allow destroying the bucket even if it still contains state files."
  type        = bool
  default     = false
}
