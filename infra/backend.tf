# S3 backend with native lockfile locking (no DynamoDB table).
# bucket/region are passed at init: terraform init -backend-config=backend.hcl
terraform {
  backend "s3" {
    key          = "quadsci-challenge/infra.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
