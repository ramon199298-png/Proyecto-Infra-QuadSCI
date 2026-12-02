variable "name" {
  description = "Name prefix for all resources."
  type        = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_id" {
  description = "Private (egress-only) subnet for the instance."
  type        = string
}

variable "instance_type" {
  type = string
}

variable "home_volume_size" {
  description = "Size in GiB of the persistent /home volume."
  type        = number
}

variable "code_server_port" {
  type = number
}

variable "app_url" {
  description = "Private URL of the web app (shown in the MOTD for quick testing)."
  type        = string
}
