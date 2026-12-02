provider "aws" {
  region = var.region

  # Same tag set everywhere; aws_resourcegroups_group in main.tf filters on it.
  default_tags {
    tags = local.common_tags
  }
}
